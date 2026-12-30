import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:intermittent_fasting/models/extracted_food_item.dart';
import 'package:intermittent_fasting/models/finance/extracted_entry.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/finance_parse_result.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/installment.dart';
import 'package:intermittent_fasting/models/finance/receipt_parse_result.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/models/photo_classify_result.dart';
import 'package:intermittent_fasting/presenters/ai_coach_presenter.dart';
import 'package:intermittent_fasting/presenters/stats_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_month_scope.dart';
import 'package:intermittent_fasting/services/ai_coach_service.dart';
import 'package:intermittent_fasting/services/finance_personal_dictionary.dart';
import 'package:intermittent_fasting/services/storage_service.dart';
import 'package:intermittent_fasting/utils/capture_parser.dart'
    show accountForSuffixInAccounts;
import 'package:intermittent_fasting/utils/category_colors.dart';
import 'package:intermittent_fasting/utils/credit_cycle.dart';
import 'package:intermittent_fasting/utils/finance_flows.dart';
import 'package:intermittent_fasting/utils/finance_entry_extraction.dart';
import 'package:intermittent_fasting/utils/finance_format.dart';
import 'package:intermittent_fasting/utils/finance_list_sort.dart';
import 'package:intermittent_fasting/utils/finance_nlp_parser.dart';
import 'package:intermittent_fasting/utils/goal_lifecycle.dart';
import 'package:intermittent_fasting/utils/planning_intent.dart';
import 'package:intermittent_fasting/utils/safe_notifier.dart';

/// Field the ledger list is ordered by (reference "Filter & sort" sheet).
enum LedgerSortField { date, amount }

/// Result of [LedgerPresenter.logReceiptPhoto]. `seeded` means a receipt was
/// read and the confirm-before-commit chat pipeline now holds the draft — the
/// caller closes its sheet and the inline chat panel drives confirm/clarify.
/// Every other value is a failure the caller explains to the user in place.
enum ReceiptScanOutcome {
  seeded,
  notReceipt,
  rateLimited,
  networkError,
  serverError,
  unavailable,
  failed,
}

/// Outcome status of [LedgerPresenter.classifyAndLogPhotos].
enum PhotoLogStatus {
  /// One or more financial transactions (receipt or transaction history) were
  /// bound and placed on the confirm review card.
  financeSeeded,

  /// The photo(s) showed a meal — [PhotoLogOutcome.mealResult] holds the
  /// already-parsed food items so the caller can hand them straight to
  /// [NutritionPresenter.stagePhotoParseResult] with no second AI call.
  mealDetected,

  /// Neither readable financial transactions nor food was found.
  unrecognized,

  rateLimited,
  networkError,
  serverError,
  unavailable,
  failed,
}

/// Outcome of [LedgerPresenter.classifyAndLogPhotos].
class PhotoLogOutcome {
  const PhotoLogOutcome(
    this.status, {
    this.mealResult,
    this.transactionCount = 0,
    this.sourceLabel,
  });

  final PhotoLogStatus status;
  final PhotoParseResult? mealResult;
  final int transactionCount;
  final String? sourceLabel;
}

/// Which filter a [LedgerFilterChip] stands for.
enum LedgerFilterKind { day, owed, account, category }

/// Why the phone ledger list is empty: the month has no records, the filters
/// hide them all, or the search matches none. Drives the empty title, body
/// and button (see [LedgerPresenter.emptyListReason]).
enum LedgerEmptyReason { emptyMonth, filters, search }

/// One active ledger filter, shown as a removable chip under the controls
/// row. [id] is the account or category id (null for day and owed). Pass the
/// chip back to [LedgerPresenter.removeFilterChip] to clear just that filter.
@immutable
class LedgerFilterChip {
  final LedgerFilterKind kind;
  final String? id;
  final String label;

  const LedgerFilterChip({required this.kind, this.id, required this.label});

  @override
  bool operator ==(Object other) =>
      other is LedgerFilterChip &&
      other.kind == kind &&
      other.id == id &&
      other.label == label;

  @override
  int get hashCode => Object.hash(kind, id, label);
}

/// The four list orders the Filter & sort sheet offers, as one choice.
enum LedgerSortOption {
  newest('Newest'),
  oldest('Oldest'),
  largest('Largest'),
  smallest('Smallest');

  const LedgerSortOption(this.label);
  final String label;
}

/// One selectable account or category in the Filter & sort pickers.
@immutable
class LedgerFilterOption {
  final String id;
  final String label;

  /// The stored color and its palette slot, for the leading swatch.
  final String colorHex;
  final int paletteIndex;
  final bool selected;

  /// '12 this month', or '' when the option has no records this month.
  final String detail;

  const LedgerFilterOption({
    required this.id,
    required this.label,
    required this.colorHex,
    required this.paletteIndex,
    required this.selected,
    required this.detail,
  });
}

/// A titled section of [LedgerFilterOption]s ("Cash & bank", "Used this
/// month", …). Empty sections are never returned.
@immutable
class LedgerFilterGroup {
  final String title;
  final List<LedgerFilterOption> options;

  const LedgerFilterGroup({required this.title, required this.options});
}

/// The optional row actions for one ledger record, shared by the mobile
/// long-press sheet and the web v2 row menu so both show the same items.
/// Edit, Duplicate and Delete are always offered and are not listed here.
@immutable
class LedgerRowActions {
  /// "Split into installments": an expense on a credit (liability) account
  /// that may become, or already is, an installment purchase.
  final bool canSplit;

  /// 'Edit installment plan' for an existing purchase, else
  /// 'Split into installments'.
  final String splitLabel;

  /// "I'll get this back": an expense that is not a transfer leg and not an
  /// installment purchase.
  final bool canMarkReimbursable;

  /// 'Edit "I'll get this back"' when already reimbursable, else
  /// 'Mark "I'll get this back"'.
  final String reimbursableLabel;

  const LedgerRowActions({
    required this.canSplit,
    required this.splitLabel,
    required this.canMarkReimbursable,
    required this.reimbursableLabel,
  });
}

class LedgerPresenter extends ChangeNotifier with SafeNotifier {
  LedgerPresenter(
    StorageService storage,
    StatsPresenter stats, {
    AiCoachService? ai,
    AiCoachService? cloudAi,
    FinancePersonalDictionary? financeDict,
    TreasuryMonthScope? monthScope,
    DateTime Function()? clock,
  })  : _storage = storage,
        _stats = stats,
        _clock = clock ?? DateTime.now,
        _ai = ai,
        _cloudAi = cloudAi,
        _monthScope = monthScope,
        _financeDict = financeDict ?? FinancePersonalDictionary(storage) {
    // The month opens on the injected clock, so a test that pins the clock
    // sees its fixtures; without a clock this is DateTime.now, as before.
    _selectedMonth = toMonthKey(_clock());
    if (monthScope != null) {
      _selectedMonth = monthScope.month;
      monthScope.addListener(_adoptScopeMonth);
    }
    load();
  }

  /// Shared "month being read" across the Treasury tabs. Null in contexts that
  /// don't share one (tests, standalone views) — then the month is private to
  /// this presenter, exactly as before.
  final TreasuryMonthScope? _monthScope;

  /// Another tab moved the shared month — follow it.
  void _adoptScopeMonth() {
    final month = _monthScope?.month;
    if (month == null || month == _selectedMonth) return;
    setMonth(month);
  }

  @override
  void dispose() {
    _monthScope?.removeListener(_adoptScopeMonth);
    _planOwner?.removeListener(_onPlansChanged);
    super.dispose();
  }

  final StorageService _storage;
  final StatsPresenter _stats;

  /// "Now" for the [TransactionRecord.createdAt] stamp. Injected so tests can
  /// pin it; [DateTime.now] otherwise.
  final DateTime Function() _clock;

  /// [txn] stamped with the time it was created. A record that already carries
  /// a stamp keeps it, so a caller that re-adds a known record never resets it.
  TransactionRecord _created(TransactionRecord txn) =>
      txn.createdAt != null ? txn : txn.copyWith(createdAt: _clock());

  /// [txn] stamped for an add. When the add is an edit that [replacing] a
  /// record of another shape (the forms delete a transfer and add a single
  /// record, or the reverse), it takes that record's stamp exactly, null
  /// included: an edit never changes when a record was created.
  TransactionRecord _createdOrKept(
    TransactionRecord txn,
    TransactionRecord? replacing,
  ) =>
      replacing == null ? _created(txn) : _keepCreated(txn, replacing);

  /// [edited] with [stored]'s creation time. The edit forms build a fresh
  /// record, so without this every save would drop the stamp. An edit never
  /// changes when a record was created.
  TransactionRecord _keepCreated(
    TransactionRecord edited,
    TransactionRecord stored,
  ) =>
      edited.createdAt == stored.createdAt
          ? edited
          : edited.copyWith(createdAt: stored.createdAt);

  /// On-device classifier (Qwen3 0.6B). Always present; may not be downloaded.
  final AiCoachService? _ai;

  /// Cloud classifier (Bedrock Haiku). Preferred when the user has Cloud AI
  /// enabled and it's reachable; otherwise the on-device tier handles the turn.
  final AiCoachService? _cloudAi;

  final FinancePersonalDictionary _financeDict;

  // Cross-presenter hooks for reimbursable expenses. Receivables are owned by
  // BillsReceivablesPresenter, so the ledger delegates create/delete of the
  // linked reimbursement receivable to it. Wired once at construction (see
  // BillsReceivablesPresenter); null in contexts without a bills presenter
  // (e.g. unit tests) — the reimbursable flag still persists on the txn.
  Future<void> Function(TransactionRecord outflow, DateTime? expectedDate)?
      onSpawnReimbursementReceivable;
  Future<void> Function(String receivableId)? onDeleteReimbursementReceivable;
  Future<void> Function(
    TransactionRecord outflow, {
    bool updateExpectedDate,
    DateTime? expectedDate,
  })? onUpdateReimbursementReceivable;

  /// Spawns an installment when a purchase is split into installments from the ledger.
  Future<void> Function(Installment installment)? onSpawnInstallment;

  /// Removes an installment plan whose ledger records the ledger has already
  /// removed (deleting the purchase, or turning its split off). Plan-only: it
  /// must not call back into the ledger.
  Future<void> Function(String installmentId)? onDeleteInstallment;

  /// Replaces an installment plan in place when its ledger purchase is edited.
  Future<void> Function(Installment installment)? onUpdateInstallment;

  /// Resolves an installment by id when editing an installment transaction.
  Installment? Function(String installmentId)? installmentResolver;

  Installment? findInstallmentById(String? id) =>
      id == null ? null : installmentResolver?.call(id);

  /// Resolves the expected payback date of the receivable linked to a
  /// reimbursable expense — the date lives on the receivable, not the txn, so
  /// the edit form reads it back through here to pre-fill the picker.
  DateTime? Function(String receivableId)?
      reimbursementReceivableExpectedDateResolver;

  bool _isLoading = true;
  String _selectedMonth = toMonthKey(DateTime.now());
  // Multi-select filters — the "Filter & sort" sheet lets the user pick any
  // combination of categories and accounts. Empty set = no constraint (all).
  final Set<String> _selectedAccountIds = {};
  final Set<String> _selectedCategoryIds = {};
  // Sort applied to the transaction list (date newest/oldest, amount high/low).
  LedgerSortField _sortField = LedgerSortField.date;
  bool _sortDescending = true;
  // When true, the feed shows only outstanding reimbursable expenses — money
  // you've spent and are still owed back.
  bool _owedOnly = false;

  List<FinancialAccount> _accounts = [];
  List<FinanceCategory> _categories = [];
  List<TransactionRecord> _allTransactions = [];

  // ── Derived-row caches (Plan 052 P1) ────────────────────────────────────────
  // `ledgerSpreadsheetRows` reconstructs every account's balance history by
  // sorting all transactions per account — expensive, and the web grid reads it
  // on every build (the search box filters view-side via setState, so the page
  // rebuilds per keystroke without any presenter change). Cache the result and
  // clear it in [safeNotify], i.e. only when presenter state actually mutates —
  // so per-keystroke rebuilds reuse the cached rows instead of re-sorting all
  // history each character.
  List<({TransactionRecord txn, double runningBalance})>? _rowsForMonthCache;
  List<
      ({
        TransactionRecord txn,
        double runningBalance,
        double accountBalance,
      })>? _spreadsheetCache;
  List<
      ({
        TransactionRecord txn,
        double runningBalance,
        double accountBalance,
      })>? _spreadsheetAllCache;

  @override
  void safeNotify() {
    _rowsForMonthCache = null;
    _spreadsheetCache = null;
    _spreadsheetAllCache = null;
    // Account and category names feed the search matcher.
    _matcherCache = null;
    super.safeNotify();
  }

  // ── Chat-logging state (Plan 026 — ephemeral, never persisted) ──────────────
  LedgerChatState _chatState = const LedgerChatState.idle();
  FinanceParseError? _chatHardError;
  String? _lastCommittedSummary;
  String? _lastCommitSnappedFromMonth;
  ParsedTransaction? _pendingFormPrefill;
  DateTime? _pausedAt;
  static const _staleConversationThreshold = Duration(minutes: 5);

  /// Segments of a multi-transaction message that still need a clarify turn,
  /// in written order. Filled when a batch confirm card is built and drained
  /// one at a time after the confirmed transactions are committed. Cleared
  /// whenever the user cancels or a fresh message arrives — a queue that
  /// outlived its conversation would ambush the next entry.
  List<PreparseResult> _deferredSegments = const [];

  /// Leftovers waiting for the *form*, on surfaces that have no clarify UI (the
  /// web Quick Add). [_deferredSegments] can't serve these: it drives a clarify
  /// conversation, which is exactly what those surfaces lack. Drained one at a
  /// time by [takeNextFormPrefill] as each prefilled form closes, and cleared
  /// alongside [_deferredSegments] so a queue never outlives its message.
  List<ParsedTransaction> _queuedFormPrefills = const [];

  LedgerChatState get chatState => _chatState;
  FinanceParseError? get chatHardError => _chatHardError;
  String? get lastCommittedSummary => _lastCommittedSummary;

  /// Set when the last Quick-Add commit moved the view out of the month the
  /// user was reading (Quick Add always dates "today"). Holds the month they
  /// were on, so the view can explain the jump instead of just doing it.
  String? get lastCommitSnappedFromMonth => _lastCommitSnappedFromMonth;
  ParsedTransaction? get pendingFormPrefill => _pendingFormPrefill;

  /// How many leftovers are still queued behind [pendingFormPrefill]. Lets a
  /// one-shot surface say "2 more need details" instead of springing a second
  /// form on the user unannounced.
  int get queuedFormPrefillCount => _queuedFormPrefills.length;

  // --- Public state ---

  bool get isLoading => _isLoading;
  String get selectedMonth => _selectedMonth;

  /// Backward-compatible single-selection accessors (web table view + tests).
  /// Return the sole selected id, or null when zero or many are selected.
  String? get selectedAccountId =>
      _selectedAccountIds.length == 1 ? _selectedAccountIds.first : null;

  /// Optional category filter applied to both the mobile transaction list
  /// ([groupedTransactions]) and the web table view. Null = all categories.
  /// Independent of the chat view, which doesn't filter by category.
  String? get selectedCategoryId =>
      _selectedCategoryIds.length == 1 ? _selectedCategoryIds.first : null;

  // Multi-select filter + sort state for the "Filter & sort" sheet.
  Set<String> get selectedAccountIds => Set.unmodifiable(_selectedAccountIds);
  Set<String> get selectedCategoryIds => Set.unmodifiable(_selectedCategoryIds);
  LedgerSortField get sortField => _sortField;
  bool get sortDescending => _sortDescending;

  /// Number of active filters (each selected category/account, the owed flag,
  /// and a single-day filter) — drives the count badge on the Filter & sort
  /// button.
  int get activeFilterCount =>
      _selectedCategoryIds.length +
      _selectedAccountIds.length +
      (_owedOnly ? 1 : 0) +
      (_selectedDate != null ? 1 : 0);

  /// True when the sort is anything other than the default newest-first date.
  bool get isCustomSort =>
      _sortField != LedgerSortField.date || !_sortDescending;

  /// Every account, each liability carrying its live installment hold
  /// ([FinancialAccount.unbilledInstallments]).
  ///
  /// The hold is derived here, on the way out, from the plans (owned by
  /// `InstallmentPresenter`, see [watchInstallmentPlans]) and the payments in
  /// [allTransactions] — never stored. `_accounts` is the persisted shape and
  /// carries no hold. Memoised on the identity of the account list and of the
  /// holds, both of which are replaced rather than mutated, so a reader can
  /// never see a hold from before a change.
  List<FinancialAccount> get accounts {
    final holds = installmentHolds;
    final cached = _heldAccounts;
    if (cached != null &&
        identical(_heldAccountsFrom, _accounts) &&
        identical(_heldAccountsHolds, holds) &&
        identical(_heldAccountsUsageFrom, _allTransactions) &&
        _heldAccountsUsageLen == _allTransactions.length &&
        _heldAccountsSortMode == _accountSortMode) {
      return cached;
    }
    final withHolds = [
      for (final a in _accounts)
        _holdFor(a, holds) == a.unbilledInstallments
            ? a
            : a.copyWith(unbilledInstallments: _holdFor(a, holds)),
    ];
    final result = sortByFinanceUsage(
      items: withHolds,
      idOf: (a) => a.id,
      nameOf: (a) => a.name,
      mode: _accountSortMode,
      usage: accountUsage,
    );
    _heldAccounts = result;
    _heldAccountsFrom = _accounts;
    _heldAccountsHolds = holds;
    _heldAccountsUsageFrom = _allTransactions;
    _heldAccountsUsageLen = _allTransactions.length;
    _heldAccountsSortMode = _accountSortMode;
    return result;
  }

  static double _holdFor(FinancialAccount a, Map<String, double> holds) =>
      a.isLiability ? holds[a.id] ?? 0.0 : 0.0;

  List<FinanceCategory> get categories => _categories;

  // ── Usage-based ranking & sort modes for account/category lists ────────────

  List<TransactionRecord>? _usageFrom;
  int _usageLen = -1;
  ({FinanceUsageStats accounts, FinanceUsageStats categories})? _cachedUsage;
  FinanceListSortMode _accountSortMode = FinanceListSortMode.mostUsed;
  FinanceListSortMode _categorySortMode = FinanceListSortMode.mostUsed;

  ({FinanceUsageStats accounts, FinanceUsageStats categories}) get _usage {
    final cached = _cachedUsage;
    if (cached != null &&
        identical(_usageFrom, _allTransactions) &&
        _usageLen == _allTransactions.length) {
      return cached;
    }
    final computed = FinanceUsageStats.fromTransactions(_allTransactions);
    _cachedUsage = computed;
    _usageFrom = _allTransactions;
    _usageLen = _allTransactions.length;
    return computed;
  }

  FinanceUsageStats get accountUsage => _usage.accounts;
  FinanceUsageStats get categoryUsage => _usage.categories;

  FinanceListSortMode get accountSortMode => _accountSortMode;
  FinanceListSortMode get categorySortMode => _categorySortMode;

  void setAccountSortMode(FinanceListSortMode mode) {
    if (_accountSortMode == mode) return;
    _accountSortMode = mode;
    safeNotify();
  }

  void setCategorySortMode(FinanceListSortMode mode) {
    if (_categorySortMode == mode) return;
    _categorySortMode = mode;
    safeNotify();
  }

  /// Returns [subset] (defaulting to [accounts]) ordered by [mode] (defaulting
  /// to [accountSortMode]) using transaction history usage stats.
  List<FinancialAccount> sortedAccounts([
    List<FinancialAccount>? subset,
    FinanceListSortMode? mode,
  ]) =>
      sortByFinanceUsage(
        items: subset ?? accounts,
        idOf: (a) => a.id,
        nameOf: (a) => a.name,
        mode: mode ?? _accountSortMode,
        usage: accountUsage,
      );

  /// Returns [subset] (defaulting to [categories]) ordered by [mode]
  /// (defaulting to [categorySortMode]) using transaction history usage stats.
  List<FinanceCategory> sortedCategories([
    List<FinanceCategory>? subset,
    FinanceListSortMode? mode,
  ]) =>
      sortByFinanceUsage(
        items: subset ?? _categories,
        idOf: (c) => c.id,
        nameOf: (c) => c.name,
        mode: mode ?? _categorySortMode,
        usage: categoryUsage,
      );

  /// User categories matching [type] (never [CategoryType.transfer]), ranked
  /// by [categorySortMode].
  List<FinanceCategory> categoriesForType(CategoryType type) =>
      sortedCategories([
        for (final c in _categories)
          if (c.type == type) c,
      ]);

  /// Selectable categories for a review [entry]: scoped to Expense or Income
  /// once direction is known, or both (with colliding names disambiguated)
  /// when direction is still missing. System transfer categories are never
  /// offered.
  List<({String id, String label})> reviewCategoriesFor(ExtractedEntry entry) {
    final type = entry.txn.type;
    if (type == TransactionType.transfer) return const [];
    if (type != null && !entry.missing.contains(EntryField.type)) {
      final want = type == TransactionType.inflow
          ? CategoryType.income
          : CategoryType.expense;
      return [
        for (final c in categoriesForType(want)) (id: c.id, label: c.name),
      ];
    }
    final pickable = [
      for (final c in _categories)
        if (c.type != CategoryType.transfer) c,
    ];
    final counts = <String, int>{};
    for (final c in pickable) {
      final key = c.name.trim().toLowerCase();
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return [
      for (final c in pickable)
        (
          id: c.id,
          label: (counts[c.name.trim().toLowerCase()] ?? 0) > 1
              ? '${c.name} (${c.type == CategoryType.income ? 'Income' : 'Expense'})'
              : c.name,
        ),
    ];
  }

  List<TransactionRecord> get allTransactions =>
      List.unmodifiable(_allTransactions);

  // --- Filtered summary ---
  // These month/daily totals exclude internal transfer legs AND reimbursables/
  // loans: moving money between your own accounts (incl. paying down a credit
  // card), and money you front or lend and will get back, are neither income
  // nor spending — so they must not inflate the ledger's inflow/outflow figures.
  // A reimbursable's repayment inflow is likewise excluded from income (it's
  // your own money returning). Both still appear as rows in the list.
  // See [isSpendingOutflow] / [isIncomeInflow] in utils/finance_flows.dart.

  /// Receivable ids spawned by reimbursable/loan outflows — used to recognise
  /// (and exclude) their repayment inflows from income.
  Set<String> get _reimbursementIds =>
      reimbursementReceivableIds(_allTransactions);

  /// Category ids the user flagged to exclude from cash-flow totals.
  Set<String> get _excludedCategoryIds =>
      excludedCashFlowCategoryIds(_categories);

  double get filteredMonthInflow => _inflowOf(_filteredTransactions);

  double get filteredMonthOutflow => _outflowOf(_filteredTransactions);

  double get filteredMonthNet => filteredMonthInflow - filteredMonthOutflow;

  /// Income for [month] across every account, with no filter — the figure the
  /// filtered totals show when nothing is filtered, for a reader that must not
  /// page the tab or touch its filters.
  double monthInflowIn(String month) => _inflowOf(_transactionsIn(month));

  /// Spending for [month] across every account, with no filter.
  double monthOutflowIn(String month) => _outflowOf(_transactionsIn(month));

  /// [filteredMonthNet] for [month] across every account, with no filter.
  double monthNetIn(String month) =>
      monthInflowIn(month) - monthOutflowIn(month);

  double _inflowOf(Iterable<TransactionRecord> txns) {
    final reimb = _reimbursementIds;
    final excluded = _excludedCategoryIds;
    return txns
        .where((t) => isIncomeInflow(t, reimb, excluded))
        .fold(0.0, (sum, t) => sum + t.amount);
  }

  double _outflowOf(Iterable<TransactionRecord> txns) {
    final excluded = _excludedCategoryIds;
    return txns
        .where((t) => isSpendingOutflow(t, excluded))
        .fold(0.0, (sum, t) => sum + t.amount);
  }

  /// Map of 'yyyy-MM-dd' → total outflow for that day (respects account filter).
  Map<String, double> get dailyOutflowMap =>
      _dailyOutflowMapOf(_filteredTransactions);

  Map<String, double> _dailyOutflowMapOf(Iterable<TransactionRecord> txns) {
    final excluded = _excludedCategoryIds;
    final map = <String, double>{};
    for (final t in txns) {
      if (!isSpendingOutflow(t, excluded)) continue;
      final key = '${t.date.year.toString().padLeft(4, '0')}-'
          '${t.date.month.toString().padLeft(2, '0')}-'
          '${t.date.day.toString().padLeft(2, '0')}';
      map[key] = (map[key] ?? 0) + t.amount;
    }
    return map;
  }

  /// Map of 'yyyy-MM-dd' → total inflow for that day (respects account filter).
  Map<String, double> get dailyInflowMap {
    final reimb = _reimbursementIds;
    final excluded = _excludedCategoryIds;
    final map = <String, double>{};
    for (final t in _filteredTransactions) {
      if (!isIncomeInflow(t, reimb, excluded)) continue;
      final key = '${t.date.year.toString().padLeft(4, '0')}-'
          '${t.date.month.toString().padLeft(2, '0')}-'
          '${t.date.day.toString().padLeft(2, '0')}';
      map[key] = (map[key] ?? 0) + t.amount;
    }
    return map;
  }

  /// Average daily outflow for the selected month (excludes zero-spend days).
  double get averageDailyOutflow => _averageOf(dailyOutflowMap.values);

  /// [averageDailyOutflow] for [month] across every account, with no filter.
  double averageDailyOutflowIn(String month) =>
      _averageOf(_dailyOutflowMapOf(_transactionsIn(month)).values);

  static double _averageOf(Iterable<double> values) {
    if (values.isEmpty) return 0.0; // no spend this month → genuinely ₱0
    return values.reduce((a, b) => a + b) / values.length;
  }

  /// Optional date filter — when set, [groupedTransactions] shows only that day.
  DateTime? _selectedDate;
  DateTime? get selectedDate => _selectedDate;

  void setSelectedDate(DateTime? d) {
    _selectedDate = d;
    safeNotify();
  }

  /// Steps the selected date by [delta] days. If no date is selected, anchors
  /// at today (or the 1st of the selected month if today is in a different month).
  void stepDay(int delta) {
    final anchor = _selectedDate ??
        (() {
          final now = DateTime.now();
          final monthParts = _selectedMonth.split('-');
          final y = int.parse(monthParts[0]);
          final m = int.parse(monthParts[1]);
          return (now.year == y && now.month == m) ? now : DateTime(y, m, 1);
        })();
    final next = anchor.add(Duration(days: delta));
    _selectedDate = next;
    _selectedMonth =
        '${next.year.toString().padLeft(4, '0')}-${next.month.toString().padLeft(2, '0')}';
    _monthScope?.setMonth(_selectedMonth);
    safeNotify();
  }

  double get filteredAccountBalance => _accounts
      .where((a) => _selectedAccountIds.contains(a.id))
      .fold(0.0, (sum, a) => sum + a.balance);

  /// Transactions in [selectedMonth] after every active filter — accounts and
  /// categories (multi-select), the owed flag, and an optional single day. The
  /// shared base for both the grouped and flat list views.
  ///
  /// Transfers are NOT deduplicated: both legs are listed (see
  /// [_filteredTransactions]), so the destination account's increase is
  /// visible. Deleting one leg must therefore remove its partner too — that's
  /// what [deleteTransactionOrGroup] is for.
  ///
  /// A search (Plan 071 Phase 10a) narrows the same list: it keeps only the
  /// records that match [searchQuery], and with [searchAllMonths] it starts
  /// from every month instead of [selectedMonth]. The other filters still
  /// apply on top.
  List<TransactionRecord> get _visibleTransactions {
    var txns = _listBase;

    // Multi-select category filter (mirrors the web table view).
    if (_selectedCategoryIds.isNotEmpty) {
      txns = txns
          .where((t) => _selectedCategoryIds.contains(t.categoryId))
          .toList();
    }

    // Optional "money I'm owed" filter.
    if (_owedOnly) {
      txns = txns.where(isOutstandingReimbursable).toList();
    }

    // Optional single-day filter (from calendar tap).
    if (_selectedDate != null) {
      txns = txns
          .where((t) =>
              t.date.year == _selectedDate!.year &&
              t.date.month == _selectedDate!.month &&
              t.date.day == _selectedDate!.day)
          .toList();
    }

    if (isSearching) {
      txns = txns.where(_searchMatcher(_searchNeedle)).toList();
    }
    return txns;
  }

  /// Where the list starts before the filters: the selected month, or every
  /// month while a search reaches past it. The account filter applies either
  /// way.
  List<TransactionRecord> get _listBase {
    if (!searchSpansAllMonths) return _filteredTransactions;
    if (_selectedAccountIds.isEmpty) return _allTransactions;
    return _allTransactions
        .where((t) => _selectedAccountIds.contains(t.accountId))
        .toList();
  }

  /// Day-grouped transactions honouring the date sort direction. Used when
  /// [sortField] is [LedgerSortField.date].
  Map<DateTime, List<TransactionRecord>> get groupedTransactions {
    final asc = !_sortDescending;
    final grouped = <DateTime, List<TransactionRecord>>{};
    for (final txn in _visibleTransactions) {
      final day = DateTime(txn.date.year, txn.date.month, txn.date.day);
      grouped.putIfAbsent(day, () => []).add(txn);
    }
    for (final list in grouped.values) {
      list.sort(
          (a, b) => asc ? a.date.compareTo(b.date) : b.date.compareTo(a.date));
    }
    final sortedKeys = grouped.keys.toList()
      ..sort((a, b) => asc ? a.compareTo(b) : b.compareTo(a));
    return {for (final k in sortedKeys) k: grouped[k]!};
  }

  /// Flat transaction list sorted by the active [sortField]/[sortDescending].
  /// Used when sorting by amount (day grouping doesn't apply).
  List<TransactionRecord> get sortedTransactions {
    int cmp(TransactionRecord a, TransactionRecord b) {
      final c = switch (_sortField) {
        LedgerSortField.amount => a.amount.compareTo(b.amount),
        LedgerSortField.date => a.date.compareTo(b.date),
      };
      // Stable tiebreak on id so equal keys keep a deterministic order.
      return c != 0 ? c : a.id.compareTo(b.id);
    }

    return [..._visibleTransactions]
      ..sort((a, b) => _sortDescending ? cmp(b, a) : cmp(a, b));
  }

  // --- Web table view (Plan 050-B) ---

  /// Detailed-records rows for the web table, scoped to [selectedMonth],
  /// [selectedAccountId], and [selectedCategoryId]. Each row carries a running
  /// balance accumulated chronologically (oldest → newest) within the current
  /// filter, then the list is returned newest-first for display.
  ///
  /// The running balance is signed by transaction direction (inflow adds,
  /// outflow subtracts) and reflects the order transactions occurred within the
  /// filtered scope — it is purely derived, never persisted.
  List<({TransactionRecord txn, double runningBalance})>
      get ledgerRowsForMonth {
    final cached = _rowsForMonthCache;
    if (cached != null) return cached;
    var txns = _filteredTransactions;
    if (_selectedCategoryIds.isNotEmpty) {
      txns = txns
          .where((t) => _selectedCategoryIds.contains(t.categoryId))
          .toList();
    }

    // Accumulate chronologically (oldest first) so the running balance reads as
    // a true ledger; stable on date then id to keep same-day order deterministic.
    final chronological = [...txns]..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });

    final rows = <({TransactionRecord txn, double runningBalance})>[];
    var balance = 0.0;
    for (final t in chronological) {
      if (!t.isInstallment) {
        balance += t.type == TransactionType.inflow ? t.amount : -t.amount;
      }
      rows.add((txn: t, runningBalance: balance));
    }

    // Display newest-first.
    return _rowsForMonthCache = rows.reversed.toList();
  }

  /// Inflow subtotal for the current table filter (month/account/category).
  /// Excludes transfer legs and reimbursable/loan repayments — neither is income.
  double get tableInflow {
    final reimb = _reimbursementIds;
    final excluded = _excludedCategoryIds;
    return ledgerRowsForMonth
        .where((r) => isIncomeInflow(r.txn, reimb, excluded))
        .fold(0.0, (sum, r) => sum + r.txn.amount);
  }

  /// Outflow subtotal for the current table filter (month/account/category).
  /// Excludes transfer legs and reimbursables/loans — neither is spending.
  double get tableOutflow {
    final excluded = _excludedCategoryIds;
    return ledgerRowsForMonth
        .where((r) => isSpendingOutflow(r.txn, excluded))
        .fold(0.0, (sum, r) => sum + r.txn.amount);
  }

  /// What was owed on liability [accountId] at the END of [asOf] (that day
  /// included), floored at zero like [FinancialAccount.currentPayable]. Zero for
  /// a missing or non-liability account.
  ///
  /// A credit statement bills the balance as of its close date, but the
  /// generator only runs when the app is next opened — which can be days later,
  /// with fresh charges already on the card. Reading the live balance then
  /// billed those charges into a cycle that had already closed.
  ///
  /// Derived by unwinding the account's CURRENT balance back across every
  /// transaction dated after [asOf] — the same technique as
  /// [_accountBalanceByTxnId], under the same sign rule as
  /// [_applyBalanceDelta], so spending on a card raises what is owed. Both legs
  /// of a card payment are separate records carrying the card's own
  /// `accountId`, so filtering on it captures payments as well as charges.
  double payableAsOf(String accountId, DateTime asOf) {
    final account = _accounts.where((a) => a.id == accountId).firstOrNull;
    if (account == null || !account.isLiability) return 0;
    // Start of the day after [asOf]: a transaction dated ON the close date is
    // part of the cycle that closed, not the next one.
    final cutoff = DateTime(asOf.year, asOf.month, asOf.day + 1);
    var owed = account.balance;
    for (final t in _allTransactions) {
      // The received date, when set, decides the statement (Plan 072): an
      // order placed before the close but received after it rides the next
      // statement, as the lender bills it.
      if (t.accountId != accountId ||
          t.statementDate.isBefore(cutoff) ||
          t.isInstallment) {
        continue;
      }
      final base = t.type == TransactionType.inflow ? t.amount : -t.amount;
      final delta = -base; // liability: spending raises what is owed
      owed -= delta; // unwind → the balance before this transaction
    }
    return owed > 0 ? owed : 0;
  }

  /// Total paid toward liability [accountId] AFTER the statement that closed on
  /// [closeExclusive]: every amount that reduced what is owed (payments,
  /// transfer-in legs, refunds) dated from the day after the close through
  /// [until] (that day included; open-ended when null). Zero for a missing or
  /// non-liability account.
  ///
  /// The close day itself belongs to the statement, as in [payableAsOf], so a
  /// payment made on or before it was already netted into the statement's
  /// amount and must not count toward settling it a second time. Same sign
  /// rule as [payableAsOf]: on a liability an inflow lowers the balance.
  double paymentsToLiabilitySince(
    String accountId,
    DateTime closeExclusive, {
    DateTime? until,
  }) {
    final account = _accounts.where((a) => a.id == accountId).firstOrNull;
    if (account == null || !account.isLiability) return 0;
    final from = DateTime(
        closeExclusive.year, closeExclusive.month, closeExclusive.day + 1);
    final to =
        until == null ? null : DateTime(until.year, until.month, until.day + 1);
    var paid = 0.0;
    for (final t in _allTransactions) {
      if (t.accountId != accountId ||
          t.statementDate.isBefore(from) ||
          t.isInstallment) {
        continue;
      }
      if (to != null && !t.statementDate.isBefore(to)) continue;
      if (t.type == TransactionType.inflow) paid += t.amount;
    }
    return paid;
  }

  /// Per-transaction account balance: the involved account's balance
  /// immediately *after* that transaction. Reconstructed by unwinding each
  /// account's CURRENT [FinancialAccount.balance] backward (newest → oldest)
  /// across every one of its transactions, so the value is correct for any
  /// month without needing a stored historical opening balance.
  ///
  /// Liability-aware: mirrors the sign rule in [_applyBalanceDelta] (spending on
  /// a card raises the owed balance). Keyed by transaction id. Purely derived,
  /// never persisted.
  Map<String, double> get _accountBalanceByTxnId {
    final byAccount = <String, List<TransactionRecord>>{};
    for (final t in _allTransactions) {
      byAccount.putIfAbsent(t.accountId, () => []).add(t);
    }
    final map = <String, double>{};
    for (final entry in byAccount.entries) {
      final account = _accounts.where((a) => a.id == entry.key).firstOrNull;
      final isLiability = account?.isLiability ?? false;
      // Newest first; stable on id for deterministic same-instant ordering.
      final txns = [...entry.value]..sort((a, b) {
          final byDate = b.date.compareTo(a.date);
          return byDate != 0 ? byDate : b.id.compareTo(a.id);
        });
      var running = account?.balance ?? 0.0;
      for (final t in txns) {
        map[t.id] = running; // balance AFTER this transaction
        if (!t.isInstallment) {
          final base = t.type == TransactionType.inflow ? t.amount : -t.amount;
          final delta = isLiability ? -base : base;
          running -= delta; // unwind → balance before, for the next older txn
        }
      }
    }
    return map;
  }

  /// Rows for the web spreadsheet view: every [ledgerRowsForMonth] row enriched
  /// with the involved account's post-transaction balance. The View applies
  /// transient filters/sorts on top — running balances stay stable regardless,
  /// matching the reference design.
  List<
      ({
        TransactionRecord txn,
        double runningBalance,
        double accountBalance,
      })> get ledgerSpreadsheetRows {
    final cached = _spreadsheetCache;
    if (cached != null) return cached;
    final acctMap = _accountBalanceByTxnId;
    return _spreadsheetCache = [
      for (final r in ledgerRowsForMonth)
        (
          txn: r.txn,
          runningBalance: r.runningBalance,
          accountBalance: acctMap[r.txn.id] ?? 0.0,
        ),
    ];
  }

  /// The same rows as [ledgerSpreadsheetRows] but over ALL history rather than
  /// the selected month.
  ///
  /// The web grid reads this whenever a cross-month filter is active (a search
  /// term, or a date range). Searching "Netflix" or asking for May→July while
  /// scoped to one month returned an empty grid, which read as "you have no
  /// such transactions" rather than "your filter can't see them".
  List<
      ({
        TransactionRecord txn,
        double runningBalance,
        double accountBalance,
      })> get ledgerSpreadsheetRowsAllMonths {
    final cached = _spreadsheetAllCache;
    if (cached != null) return cached;
    final acctMap = _accountBalanceByTxnId;

    // Same accumulation rule as ledgerRowsForMonth: chronological for the
    // running balance, displayed newest-first.
    final chronological = [..._allTransactions]..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });
    final rows = <({
      TransactionRecord txn,
      double runningBalance,
      double accountBalance,
    })>[];
    var balance = 0.0;
    for (final t in chronological) {
      if (!t.isInstallment) {
        balance += t.type == TransactionType.inflow ? t.amount : -t.amount;
      }
      rows.add((
        txn: t,
        runningBalance: balance,
        accountBalance: acctMap[t.id] ?? 0.0,
      ));
    }
    return _spreadsheetAllCache = rows.reversed.toList();
  }

  // --- Filter controls ---

  void setMonth(String month) {
    _selectedMonth = month;
    _selectedDate = null; // clear day filter when navigating months
    _monthScope?.setMonth(month); // keep Bills/Budget/Installments in step
    safeNotify();
  }

  /// Backward-compatible single setter (web + tests): selects exactly [id], or
  /// clears the account filter when null.
  void setAccount(String? id) {
    _selectedAccountIds.clear();
    if (id != null) _selectedAccountIds.add(id);
    safeNotify();
  }

  /// Sets the active category filter to exactly [id]. Null clears it.
  void setCategoryFilter(String? id) {
    _selectedCategoryIds.clear();
    if (id != null) _selectedCategoryIds.add(id);
    safeNotify();
  }

  /// Toggles a category in the multi-select filter.
  void toggleCategoryFilter(String id) {
    if (!_selectedCategoryIds.remove(id)) _selectedCategoryIds.add(id);
    safeNotify();
  }

  /// Toggles an account in the multi-select filter.
  void toggleAccountFilter(String id) {
    if (!_selectedAccountIds.remove(id)) _selectedAccountIds.add(id);
    safeNotify();
  }

  /// Sets the list sort field and direction.
  void setSort(LedgerSortField field, {required bool descending}) {
    _sortField = field;
    _sortDescending = descending;
    safeNotify();
  }

  /// Clears all filters (categories, accounts, owed, day); leaves sort untouched.
  void clearAllFilters() {
    _selectedCategoryIds.clear();
    _selectedAccountIds.clear();
    _owedOnly = false;
    _selectedDate = null;
    safeNotify();
  }

  bool get owedOnly => _owedOnly;

  /// Toggles the "money I'm owed" filter — shows only outstanding reimbursable
  /// expenses (spent, not yet paid back).
  void setOwedFilter(bool value) {
    _owedOnly = value;
    safeNotify();
  }

  // --- Ledger list helpers (Plan 071 Phase 4) ---

  /// One chip per active filter, in the order day, owed, accounts,
  /// categories. Its length always equals [activeFilterCount]; a filter on an
  /// account or category that no longer exists still gets a chip, so it can be
  /// removed.
  List<LedgerFilterChip> get activeFilterChips {
    final day = _selectedDate;
    return [
      if (day != null)
        LedgerFilterChip(
          kind: LedgerFilterKind.day,
          label: _filterChipDayLabel(day),
        ),
      if (_owedOnly)
        const LedgerFilterChip(
            kind: LedgerFilterKind.owed, label: 'Owed to you'),
      for (final id in _selectedAccountIds)
        LedgerFilterChip(
          kind: LedgerFilterKind.account,
          id: id,
          label: accountById(id)?.name ?? 'Removed account',
        ),
      for (final id in _selectedCategoryIds)
        LedgerFilterChip(
          kind: LedgerFilterKind.category,
          id: id,
          label: categoryById(id)?.name ?? 'Removed category',
        ),
    ];
  }

  static final _filterChipDayFmt = DateFormat('MMM d');

  static String _filterChipDayLabel(DateTime d) => _filterChipDayFmt.format(d);

  /// Clears only the filter [chip] stands for; the others stay.
  void removeFilterChip(LedgerFilterChip chip) {
    switch (chip.kind) {
      case LedgerFilterKind.day:
        _selectedDate = null;
      case LedgerFilterKind.owed:
        _owedOnly = false;
      case LedgerFilterKind.account:
        _selectedAccountIds.remove(chip.id);
      case LedgerFilterKind.category:
        _selectedCategoryIds.remove(chip.id);
    }
    safeNotify();
  }

  // --- Filter & sort sheet ---

  /// The current list order as one of the sheet's four choices.
  LedgerSortOption get sortOption => switch ((_sortField, _sortDescending)) {
        (LedgerSortField.date, true) => LedgerSortOption.newest,
        (LedgerSortField.date, false) => LedgerSortOption.oldest,
        (LedgerSortField.amount, true) => LedgerSortOption.largest,
        (LedgerSortField.amount, false) => LedgerSortOption.smallest,
      };

  /// Applies one of the sheet's four list orders.
  void setSortOption(LedgerSortOption option) => switch (option) {
        LedgerSortOption.newest =>
          setSort(LedgerSortField.date, descending: true),
        LedgerSortOption.oldest =>
          setSort(LedgerSortField.date, descending: false),
        LedgerSortOption.largest =>
          setSort(LedgerSortField.amount, descending: true),
        LedgerSortOption.smallest =>
          setSort(LedgerSortField.amount, descending: false),
      };

  /// 'November 2026' — the Month row's value.
  String get monthFilterLabel => monthLabel(_selectedMonth);

  /// 'Any day', or the picked day ('Nov 3') — the Day row's value.
  String get dayFilterLabel {
    final day = _selectedDate;
    return day == null ? 'Any day' : _filterChipDayLabel(day);
  }

  /// The Accounts row's value: 'All accounts', one name, two names, or
  /// 'N accounts'.
  String get accountFilterSummary => _selectionSummary(
        [
          for (final id in _selectedAccountIds)
            accountById(id)?.name ?? 'Removed account',
        ],
        all: 'All accounts',
        noun: 'accounts',
      );

  /// The Categories row's value, worded like [accountFilterSummary].
  String get categoryFilterSummary => _selectionSummary(
        [
          for (final id in _selectedCategoryIds)
            categoryById(id)?.name ?? 'Removed category',
        ],
        all: 'All categories',
        noun: 'categories',
      );

  static String _selectionSummary(
    List<String> names, {
    required String all,
    required String noun,
  }) {
    if (names.isEmpty) return all;
    if (names.length <= 2) return names.join(', ');
    return '${names.length} $noun';
  }

  /// Whether a day, account or category filter is on (shows that row's
  /// clear button in the sheet).
  bool get hasDayFilter => _selectedDate != null;
  bool get hasAccountFilter => _selectedAccountIds.isNotEmpty;
  bool get hasCategoryFilter => _selectedCategoryIds.isNotEmpty;

  /// Whether the "Only money owed to you" switch is shown: there is money
  /// owed this month, or the filter is already on (so it can be turned off).
  bool get showsOwedFilter => hasOutstandingOwed || _owedOnly;

  /// The owed switch's caption: what is still owed this month.
  String get owedFilterDetail =>
      '${formatPeso(outstandingOwedTotal)} not paid back yet';

  /// How many records the list shows with the current filters and search.
  int get visibleTransactionCount => _visibleTransactions.length;

  /// The sheet's main button: 'Show 23 transactions', 'Show 1 transaction',
  /// or 'No transactions match' when the filters hide everything.
  String get showResultsLabel {
    final n = visibleTransactionCount;
    if (n == 0) return 'No transactions match';
    return n == 1 ? 'Show 1 transaction' : 'Show $n transactions';
  }

  /// True when Reset would change anything: a filter is on or the order is
  /// not newest first.
  bool get canResetFilters => activeFilterCount > 0 || isCustomSort;

  /// Clears every filter and puts the list back to newest first.
  void resetFiltersAndSort() {
    _selectedCategoryIds.clear();
    _selectedAccountIds.clear();
    _owedOnly = false;
    _selectedDate = null;
    _sortField = LedgerSortField.date;
    _sortDescending = true;
    safeNotify();
  }

  /// Clears only the account filter.
  void clearAccountFilters() {
    if (_selectedAccountIds.isEmpty) return;
    _selectedAccountIds.clear();
    safeNotify();
  }

  /// Clears only the category filter.
  void clearCategoryFilters() {
    if (_selectedCategoryIds.isEmpty) return;
    _selectedCategoryIds.clear();
    safeNotify();
  }

  /// Records per account and per category in the selected month, transfer
  /// legs left out (a transfer is not spending in either category).
  ({Map<String, int> byAccount, Map<String, int> byCategory}) get _monthCounts {
    final byAccount = <String, int>{};
    final byCategory = <String, int>{};
    for (final t in _transactionsIn(_selectedMonth)) {
      byAccount[t.accountId] = (byAccount[t.accountId] ?? 0) + 1;
      if (t.transferGroupId != null) continue;
      byCategory[t.categoryId] = (byCategory[t.categoryId] ?? 0) + 1;
    }
    return (byAccount: byAccount, byCategory: byCategory);
  }

  static String _countDetail(int n) => n == 0 ? '' : '$n this month';

  /// The account picker's sections: Cash & bank, Savings & goals, Credit,
  /// Other, and Archived (only archived accounts used this month or already
  /// picked). Empty sections are left out.
  List<LedgerFilterGroup> get accountFilterGroups {
    final counts = _monthCounts.byAccount;
    final all = accounts;
    LedgerFilterOption option(FinancialAccount a) => LedgerFilterOption(
          id: a.id,
          label: a.name,
          colorHex: a.colorHex,
          paletteIndex: all.indexOf(a),
          selected: _selectedAccountIds.contains(a.id),
          detail: _countDetail(counts[a.id] ?? 0),
        );
    const savingsKinds = {
      AccountCategory.savings,
      AccountCategory.goal,
      AccountCategory.timeDeposit,
    };
    final cash = <LedgerFilterOption>[];
    final savings = <LedgerFilterOption>[];
    final credit = <LedgerFilterOption>[];
    final other = <LedgerFilterOption>[];
    final archived = <LedgerFilterOption>[];
    for (final a in all) {
      if (!a.isActive) {
        if ((counts[a.id] ?? 0) > 0 || _selectedAccountIds.contains(a.id)) {
          archived.add(option(a));
        }
      } else if (a.isLiability) {
        credit.add(option(a));
      } else if (savingsKinds.contains(a.category)) {
        savings.add(option(a));
      } else if (a.isLiquid) {
        cash.add(option(a));
      } else {
        other.add(option(a));
      }
    }
    return [
      if (cash.isNotEmpty)
        LedgerFilterGroup(title: 'Cash & bank', options: cash),
      if (savings.isNotEmpty)
        LedgerFilterGroup(title: 'Savings & goals', options: savings),
      if (credit.isNotEmpty)
        LedgerFilterGroup(title: 'Credit', options: credit),
      if (other.isNotEmpty) LedgerFilterGroup(title: 'Other', options: other),
      if (archived.isNotEmpty)
        LedgerFilterGroup(title: 'Archived', options: archived),
    ];
  }

  /// The category picker's sections for [query] (case-insensitive name
  /// match; blank shows all): "Used this month" first, busiest first, then
  /// the rest under Expense and Income. Transfer categories are left out.
  List<LedgerFilterGroup> categoryFilterGroups(String query) {
    final counts = _monthCounts.byCategory;
    final needle = query.trim().toLowerCase();
    final used = <(FinanceCategory, int)>[];
    final expense = <FinanceCategory>[];
    final income = <FinanceCategory>[];
    for (final c in _categories) {
      if (c.type == CategoryType.transfer) continue;
      if (needle.isNotEmpty && !c.name.toLowerCase().contains(needle)) {
        continue;
      }
      final n = counts[c.id] ?? 0;
      if (n > 0) {
        used.add((c, n));
      } else if (c.type == CategoryType.income) {
        income.add(c);
      } else {
        expense.add(c);
      }
    }
    used.sort((a, b) {
      final byCount = b.$2.compareTo(a.$2);
      return byCount != 0 ? byCount : a.$1.name.compareTo(b.$1.name);
    });
    LedgerFilterOption option(FinanceCategory c, int n) => LedgerFilterOption(
          id: c.id,
          label: c.name,
          colorHex: c.colorHex,
          paletteIndex: _categories.indexOf(c),
          selected: _selectedCategoryIds.contains(c.id),
          detail: _countDetail(n),
        );
    return [
      if (used.isNotEmpty)
        LedgerFilterGroup(
          title: 'Used this month',
          options: [for (final (c, n) in used) option(c, n)],
        ),
      if (expense.isNotEmpty)
        LedgerFilterGroup(
          title: 'Expense',
          options: [for (final c in expense) option(c, 0)],
        ),
      if (income.isNotEmpty)
        LedgerFilterGroup(
          title: 'Income',
          options: [for (final c in income) option(c, 0)],
        ),
    ];
  }

  /// Whether the category picker shows a search box (long lists only).
  bool get categoryFilterNeedsSearch =>
      _categories.where((c) => c.type != CategoryType.transfer).length > 8;

  /// True when at least one filter is on and nothing is left to list — the
  /// list then says "No transactions match these filters" and offers Clear
  /// filters, instead of claiming the month is empty.
  bool get filtersHideEverything =>
      activeFilterCount > 0 && _visibleTransactions.isEmpty;

  /// True when a search is on and nothing is left to list.
  bool get searchHidesEverything => isSearching && _visibleTransactions.isEmpty;

  /// Why the list is empty. A search is named first: it is what the user did
  /// last, and its text box sits right above the list. Only read this when
  /// the list is empty.
  LedgerEmptyReason get emptyListReason {
    if (searchHidesEverything) return LedgerEmptyReason.search;
    if (filtersHideEverything) return LedgerEmptyReason.filters;
    return LedgerEmptyReason.emptyMonth;
  }

  /// Title of the empty list: blames the search or the filters only when they
  /// are the cause.
  String get emptyListTitle => switch (emptyListReason) {
        LedgerEmptyReason.search => 'No transactions match "$_searchQuery"',
        LedgerEmptyReason.filters => 'No transactions match these filters',
        LedgerEmptyReason.emptyMonth => 'No transactions this month',
      };

  /// One line under the empty title, or null. A search that saw only one
  /// month points at the wider scope.
  String? get emptyListBody =>
      emptyListReason == LedgerEmptyReason.search && !_searchAllMonths
          ? 'Only ${monthLabel(_selectedMonth)} was searched. '
              'Try All months.'
          : null;

  /// Label of the empty list's button, or null for no button.
  String? get emptyListActionLabel => switch (emptyListReason) {
        LedgerEmptyReason.search => 'Clear search',
        LedgerEmptyReason.filters => 'Clear filters',
        LedgerEmptyReason.emptyMonth => null,
      };

  /// What the empty list's button does: clears the search or the filters,
  /// whichever [emptyListReason] names.
  void clearEmptyListCause() {
    switch (emptyListReason) {
      case LedgerEmptyReason.search:
        clearSearch();
      case LedgerEmptyReason.filters:
        clearAllFilters();
      case LedgerEmptyReason.emptyMonth:
        break;
    }
  }

  // --- Search (Plan 071 Phase 10a) ---
  //
  // One search for both apps. The phone list reads [groupedTransactions] /
  // [sortedTransactions] / [searchResults]; the web grid keeps its own
  // running-balance rows and asks [matchesSearch] per row. Both match with
  // [_searchMatcher], so the two apps find the same records.

  String _searchQuery = '';
  String _searchNeedle = '';
  bool _searchAllMonths = false;

  /// What the user typed, trimmed. Empty when no search is on.
  String get searchQuery => _searchQuery;

  /// The search's scope: false searches [selectedMonth], true every month.
  /// Kept when the query is cleared, so the next search uses the same scope.
  bool get searchAllMonths => _searchAllMonths;

  bool get isSearching => _searchQuery.isNotEmpty;

  /// True while a search reaches past [selectedMonth]. The web grid then
  /// reads [ledgerSpreadsheetRowsAllMonths] and swaps its month stepper for
  /// a scope pill.
  bool get searchSpansAllMonths => isSearching && _searchAllMonths;

  /// Matching records, after the other filters, newest first. Empty when no
  /// search is on.
  List<TransactionRecord> get searchResults {
    if (!isSearching) return const [];
    return [..._visibleTransactions]..sort((a, b) {
        final byDate = b.date.compareTo(a.date);
        return byDate != 0 ? byDate : b.id.compareTo(a.id);
      });
  }

  /// "3 matches" beside the phone's search scope. Empty with no search.
  String get searchSummary {
    if (!isSearching) return '';
    final n = _visibleTransactions.length;
    return '$n ${n == 1 ? 'match' : 'matches'}';
  }

  /// Sets the search text and, when [allMonths] is given, its scope. A
  /// blank [query] ends the search.
  void setSearch(String query, {bool? allMonths}) {
    final trimmed = query.trim();
    final scope = allMonths ?? _searchAllMonths;
    if (trimmed == _searchQuery && scope == _searchAllMonths) return;
    _searchQuery = trimmed;
    _searchNeedle = trimmed.toLowerCase();
    _searchAllMonths = scope;
    _notifySearchChanged();
  }

  /// Switches the scope between [selectedMonth] and every month.
  void setSearchAllMonths(bool value) =>
      setSearch(_searchQuery, allMonths: value);

  /// Ends the search. The scope stays as it was.
  void clearSearch() => setSearch('');

  /// A search changes no stored data and no derived row, so it keeps the row
  /// caches that [safeNotify] drops. The web grid reads the all-months rows on
  /// every keystroke pause; rebuilding them each time is what Plan 052 P1
  /// removed.
  void _notifySearchChanged() => super.safeNotify();

  /// Whether [t] matches the current search. True when no search is on.
  bool matchesSearch(TransactionRecord t) =>
      !isSearching || _searchMatcher(_searchNeedle)(t);

  /// Whether [t] matches [query] under the shared search rules. For a page
  /// that keeps its own query (the pre-v2 web Ledger).
  bool recordMatchesQuery(TransactionRecord t, String query) {
    final needle = query.trim().toLowerCase();
    return needle.isEmpty || _searchMatcher(needle)(t);
  }

  static final _searchAmountFmt = NumberFormat('#,##0.00', 'en_PH');

  bool Function(TransactionRecord)? _matcherCache;
  String? _matcherNeedle;

  /// The search rule, moved here from the web Ledger pages unchanged. A record
  /// matches when [needle] (trimmed, lower-case) is found in its
  /// description, note, category name or account name. When [needle] is a
  /// number once `₱`, spaces and commas are dropped, it also matches on the
  /// amount: equal ("1000" finds 1,000), or inside the amount as "1000.00" or
  /// "1,000.00" ("10" finds 10.00). Cached per needle; [safeNotify] drops it
  /// because names can change.
  bool Function(TransactionRecord) _searchMatcher(String needle) {
    final cached = _matcherCache;
    if (cached != null && _matcherNeedle == needle) return cached;

    final categoryNames = <String, String>{};
    for (final c in _categories) {
      categoryNames.putIfAbsent(c.id, () => c.name.toLowerCase());
    }
    final accountNames = <String, String>{};
    for (final a in _accounts) {
      accountNames.putIfAbsent(a.id, () => a.name.toLowerCase());
    }
    final cleaned =
        needle.replaceAll('₱', '').replaceAll(' ', '').replaceAll(',', '');
    final number = double.tryParse(cleaned);

    bool matcher(TransactionRecord t) {
      final hay = '${t.description.toLowerCase()} '
          '${(t.note ?? '').toLowerCase()} '
          '${categoryNames[t.categoryId] ?? ''} '
          '${accountNames[t.accountId] ?? '—'}';
      if (hay.contains(needle)) return true;
      if (number == null) return false;
      return t.amount == number ||
          t.amount.toStringAsFixed(2).contains(cleaned) ||
          _searchAmountFmt.format(t.amount).contains(needle);
    }

    _matcherNeedle = needle;
    return _matcherCache = matcher;
  }

  static final _groupDayFmt = DateFormat('EEEE, MMMM d');
  static final _groupDayYearFmt = DateFormat('EEEE, MMMM d, y');
  static final _rowDateFmt = DateFormat('MMM d, y');

  /// Header of a day group in the phone list: Today, Yesterday, or the
  /// weekday, month and day. A day in another year also gets its year, so an
  /// all-months search never leaves a date unclear.
  String dateGroupLabel(DateTime date) {
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return day.year == now.year
        ? _groupDayFmt.format(day)
        : _groupDayYearFmt.format(day);
  }

  /// The date to print on a row itself, or null. Only the flat list (sorted
  /// by amount) of an all-months search needs it: it has no day headers, and
  /// its rows come from many months.
  String? searchRowDateLabel(TransactionRecord t) =>
      searchSpansAllMonths && _sortField == LedgerSortField.amount
          ? _rowDateFmt.format(t.date)
          : null;

  /// The account with [id], or null when there is none (deleted, or no
  /// account on the record).
  FinancialAccount? accountById(String? id) {
    if (id == null) return null;
    for (final a in accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Position of the account with [id] in [accounts], or -1. The ledger's
  /// account colour falls back to the palette slot at this index.
  int accountIndexOf(String? id) =>
      id == null ? -1 : accounts.indexWhere((a) => a.id == id);

  /// The category with [id], or null when there is none.
  FinanceCategory? categoryById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final c in _categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// Net of a day's rows for the date header badge: income adds, expense
  /// subtracts. Transfer legs are stored as an outflow and an inflow, so a
  /// transfer inside the list nets to zero; a leg whose partner is filtered
  /// out counts like any other row.
  double dailyNetOf(Iterable<TransactionRecord> txns) => txns.fold(
        0.0,
        (sum, t) => switch (t.type) {
          TransactionType.inflow => sum + t.amount,
          TransactionType.outflow => sum - t.amount,
          TransactionType.transfer => sum,
        },
      );

  /// The two legs of [r]'s transfer: `from` is the outflow on the source
  /// account, `to` the inflow on the destination. Both are null when [r] is
  /// not part of a transfer group; one is null when its partner is missing.
  /// The edit and duplicate forms (phone sheet and web dialog) rebuild
  /// From/To from these, since neither leg's `type` is `transfer`.
  ({TransactionRecord? from, TransactionRecord? to}) transferLegsOf(
      TransactionRecord r) {
    final group = r.transferGroupId;
    if (group == null) return (from: null, to: null);
    TransactionRecord? from;
    TransactionRecord? to;
    for (final t in _allTransactions) {
      if (t.transferGroupId != group) continue;
      if (t.type == TransactionType.outflow) from = t;
      if (t.type == TransactionType.inflow) to = t;
    }
    return (from: from, to: to);
  }

  /// Which optional row actions [t] gets (see [LedgerRowActions]). Same rules
  /// as the web v2 row menu, which reads this too.
  LedgerRowActions rowActionsFor(TransactionRecord t) {
    final isExpense =
        t.transferGroupId == null && t.type == TransactionType.outflow;
    // The add/edit form only resolves active top-level accounts, so an
    // expense on an archived (or sub-) card can't be split there — don't
    // offer the action.
    final account = accountById(t.accountId);
    final splittableAccount = account != null &&
        account.isActive &&
        !account.isSubAccount &&
        account.isLiability;
    return LedgerRowActions(
      canSplit: isExpense && splittableAccount && canSplitIntoInstallments(t),
      splitLabel:
          t.isInstallment ? 'Edit installment plan' : 'Split into installments',
      canMarkReimbursable: isExpense && !t.isInstallment,
      reimbursableLabel: t.reimbursable
          ? 'Edit "I\'ll get this back"'
          : 'Mark "I\'ll get this back"',
    );
  }

  /// Reimbursement receivable ids that already have a settling inflow leg, i.e.
  /// the payback has landed. Derived purely from the transaction list.
  Set<String> get _settledReimbursementIds => {
        for (final t in _allTransactions)
          if (t.type == TransactionType.inflow && t.receivableId != null)
            t.receivableId!,
      };

  /// Authoritative set of reimbursement-receivable ids that are still
  /// outstanding (the linked receivable exists and hasn't been received).
  /// Pushed by [BillsReceivablesPresenter] via [setOutstandingReimbursementIds]
  /// whenever receivable state changes. Null until first pushed — in that state
  /// (no bills presenter, e.g. tests or a standalone ledger) the ledger falls
  /// back to inferring settlement from payback inflow legs.
  Set<String>? _outstandingReimbursementIds;

  /// Wired by [BillsReceivablesPresenter] so "owed to you" reflects the real
  /// receivable state (received, partially paid back, deleted, or never
  /// created) instead of guessing from transaction inflow legs.
  void setOutstandingReimbursementIds(Set<String> ids) {
    _outstandingReimbursementIds = ids;
    safeNotify();
  }

  /// A reimbursable outflow still awaiting payback.
  ///
  /// When the authoritative receivable set is available, an expense counts as
  /// owed only while a linked, unreceived receivable exists for it — so an
  /// expense with no receivable (never created, or since deleted) reads as
  /// already settled, and one whose receivable was marked received drops off
  /// even if the payback was recorded outside the ledger. Without that set
  /// (no bills presenter) it falls back to inferring settlement from the
  /// presence of a payback inflow leg.
  bool isOutstandingReimbursable(TransactionRecord t) {
    if (!t.reimbursable || t.type != TransactionType.outflow) return false;
    if (t.transferGroupId != null) return false;
    final receivableId = t.reimbursementReceivableId;
    final outstanding = _outstandingReimbursementIds;
    if (outstanding != null) {
      return receivableId != null && outstanding.contains(receivableId);
    }
    return receivableId == null ||
        !_settledReimbursementIds.contains(receivableId);
  }

  /// Total still owed to you this month across outstanding reimbursables.
  double get outstandingOwedTotal => outstandingOwedTotalIn(_selectedMonth);

  /// [outstandingOwedTotal] for any [month].
  double outstandingOwedTotalIn(String month) => _transactionsIn(month)
      .where(isOutstandingReimbursable)
      .fold(0.0, (sum, t) => sum + t.amount);

  bool get hasOutstandingOwed => outstandingOwedTotal > 0;

  // ── Installment holds ───────────────────────────────────────────────────────
  //
  // A credit account's installment hold is what its plans will still bill. It
  // is derived from two slices: the plans, which `InstallmentPresenter` owns,
  // and the payments recorded against them, which this presenter owns. It used
  // to be stamped onto `_accounts` and persisted, one write behind the plans,
  // so a cold start read back a stale hold. Now nothing stores it: [accounts]
  // derives it on the way out.

  /// The plan owner this presenter listens to, and how to read its plans.
  /// Wired by `TreasuryPresenters`; null when the ledger stands alone (tests,
  /// single-screen mounts), where [_storedPlans] stands in.
  Listenable? _planOwner;
  List<Installment> Function()? _readPlans;

  /// Plans read from storage, only used while no owner is wired.
  List<Installment> _storedPlans = const [];

  /// Bumped whenever the plans may have changed, so the memoised holds are
  /// recomputed even though the transaction list did not move.
  int _plansRevision = 0;

  Map<String, double> _holds = const {};
  List<TransactionRecord>? _holdsFromTxns;
  int _holdsFromRevision = -1;

  List<FinancialAccount>? _heldAccounts;
  List<FinancialAccount>? _heldAccountsFrom;
  Map<String, double>? _heldAccountsHolds;
  List<TransactionRecord>? _heldAccountsUsageFrom;
  int _heldAccountsUsageLen = -1;
  FinanceListSortMode? _heldAccountsSortMode;

  /// Subscribes to [owner], the presenter that owns the installment plans, and
  /// reads them through [plans] from now on. Holds follow the owner from here:
  /// it notifies, the holds are re-derived, and this presenter notifies only
  /// when a hold actually moved. Replaces any previous owner.
  void watchInstallmentPlans(
    Listenable owner,
    List<Installment> Function() plans,
  ) {
    _planOwner?.removeListener(_onPlansChanged);
    _planOwner = owner;
    _readPlans = plans;
    _storedPlans = const [];
    owner.addListener(_onPlansChanged);
    _onPlansChanged();
  }

  void _onPlansChanged() {
    final before = _holds;
    _plansRevision++;
    if (!mapEquals(before, installmentHolds)) safeNotify();
  }

  /// Account id → installment hold, for every account with an active plan.
  /// See [Installment.holdsByAccount]; memoised per transaction list and plan
  /// revision, so the scan runs once per change, not once per read.
  Map<String, double> get installmentHolds {
    if (identical(_holdsFromTxns, _allTransactions) &&
        _holdsFromRevision == _plansRevision) {
      return _holds;
    }
    final next = Installment.holdsByAccount(
      _readPlans?.call() ?? _storedPlans,
      _allTransactions,
    );
    // Keep the old map (and so the memoised [accounts]) when nothing moved.
    if (!mapEquals(next, _holds)) _holds = next;
    _holdsFromTxns = _allTransactions;
    _holdsFromRevision = _plansRevision;
    return _holds;
  }

  /// Re-derives the installment holds and notifies if any moved.
  ///
  /// With a plan owner wired the holds already follow it, and payments are
  /// this presenter's own transactions, so this is only a change check. A
  /// standalone ledger has no owner to follow and re-reads the stored plans.
  Future<void> refreshInstallmentHolds() async {
    if (_planOwner == null) {
      _storedPlans = await _storage.loadInstallments();
    }
    _onPlansChanged();
  }

  /// Refreshes the account list from storage. Call this before showing any
  /// sheet that needs accounts — TreasuryDashboardPresenter may have added
  /// or removed accounts since LedgerPresenter last loaded.
  Future<void> reloadAccounts() async {
    _accounts = await _storage.loadAccounts();
    safeNotify();
  }

  /// Creates and saves a new account directly to storage, updating the in-memory
  /// list and notifying listeners.
  Future<FinancialAccount> createQuickAccount({
    required String name,
    AccountCategory category = AccountCategory.bank,
    double balance = 0.0,
    String? colorHex,
  }) async {
    final id = _generateId();
    final account = FinancialAccount(
      id: id,
      name: name.trim(),
      category: category,
      balance: balance,
      colorHex: colorHex ?? '#2563EB',
      icon: 'account_balance',
    );
    _accounts = [..._accounts, account];
    await _storage.saveAccounts(_accounts);
    safeNotify();
    return account;
  }

  // --- Load ---

  bool _hasLoaded = false;

  Future<void> load() async {
    // After the first load this presenter is long-lived and already holds the
    // data. Re-entrant calls (e.g. switching back to the Ledger tab) do a silent
    // background refresh — no loading spinner, and skip the one-time dictionary
    // init + category migration — so the page stays on screen and just updates
    // in place. Flipping `_isLoading` here is what made tab-switching feel slow.
    if (_hasLoaded) {
      _accounts = await _storage.loadAccounts();
      _categories = await _storage.loadFinanceCategories();
      _allTransactions = await _storage.loadTransactions();
      await _loadStoredPlansIfStandalone();
      safeNotify();
      return;
    }

    _isLoading = true;
    safeNotify();

    _accounts = await _storage.loadAccounts();
    _categories = await _storage.loadFinanceCategories();
    _allTransactions = await _storage.loadTransactions();
    await _financeDict.init();
    await _loadStoredPlansIfStandalone();

    // One-time migration: reassign any category that still has the old
    // white default (#FFFFFF / near-white luminance > 0.65) to a palette color.
    final migrated = _migrateCategories(_categories);
    if (migrated != null) {
      _categories = migrated;
      await _storage.saveFinanceCategories(_categories);
    }

    await _migrateTransferLegCategories();
    await _migrateTransferInflowPartners();

    _isLoading = false;
    _hasLoaded = true;
    safeNotify();
  }

  /// Without a wired plan owner, the stored plans are the only source of the
  /// installment holds. With one, the owner's live list is, and storage is
  /// never read for them.
  Future<void> _loadStoredPlansIfStandalone() async {
    if (_planOwner != null) return;
    _storedPlans = await _storage.loadInstallments();
    _plansRevision++;
  }

  /// One-time backfill for the dedicated-transfer-category change. Earlier
  /// builds stamped transfer legs with the first expense category (or an empty
  /// id); re-point every transfer leg at the reserved transfer category so the
  /// stored data is semantically correct and no longer depends on the
  /// `transferGroupId` guard to stay out of spend totals. Idempotent: once every
  /// leg references the transfer id there is nothing left to change.
  Future<void> _migrateTransferLegCategories() async {
    final hasStrayLeg = _allTransactions.any((t) =>
        t.transferGroupId != null &&
        t.categoryId != FinanceCategory.transferCategoryId);
    if (!hasStrayLeg) return;

    final transferId = await _ensureTransferCategory();
    _allTransactions = [
      for (final t in _allTransactions)
        if (t.transferGroupId != null && t.categoryId != transferId)
          t.copyWith(categoryId: transferId)
        else
          t,
    ];
    await _saveAll();
  }

  /// Back-fills transferToAccountId on inflow legs that were created before the
  /// fix that stores it symmetrically. Without this, legacy inflow rows in the
  /// web ledger display "— → AccountB" instead of "AccountA → AccountB".
  /// Idempotent: stops as soon as no stray legs remain.
  Future<void> _migrateTransferInflowPartners() async {
    final hasStrayInflow = _allTransactions.any((t) =>
        t.transferGroupId != null &&
        t.type == TransactionType.inflow &&
        t.transferToAccountId == null);
    if (!hasStrayInflow) return;

    // Build a groupId → outflow-accountId lookup in one pass.
    final fromById = <String, String>{};
    for (final t in _allTransactions) {
      if (t.transferGroupId != null && t.type == TransactionType.outflow) {
        fromById[t.transferGroupId!] = t.accountId;
      }
    }

    _allTransactions = [
      for (final t in _allTransactions)
        if (t.transferGroupId != null &&
            t.type == TransactionType.inflow &&
            t.transferToAccountId == null &&
            fromById.containsKey(t.transferGroupId))
          t.copyWith(transferToAccountId: fromById[t.transferGroupId!])
        else
          t,
    ];
    await _saveAll();
  }

  /// Returns a new list with corrected colors if any category needed migration,
  /// or null if everything was already fine.
  List<FinanceCategory>? _migrateCategories(List<FinanceCategory> cats) {
    bool anyChanged = false;
    int expenseIdx = 0;
    int incomeIdx = 0;

    final result = cats.map((cat) {
      if (!isDefaultWhite(cat.colorHex)) return cat;

      anyChanged = true;
      final isExpense = cat.type == CategoryType.expense;
      final idx = isExpense ? expenseIdx++ : incomeIdx++;
      return cat.copyWith(colorHex: categoryColorAt(idx, isExpense: isExpense));
    }).toList();

    return anyChanged ? result : null;
  }

  // --- Transaction CRUD ---

  /// Adds [record]. Pass [replacing] when an edit removed that record first, so
  /// the new one keeps its `createdAt`.
  Future<void> addTransaction(
    TransactionRecord record, {
    TransactionRecord? replacing,
  }) async {
    final txn = _createdOrKept(record, replacing);
    final isFirstEver = _allTransactions.isEmpty;
    final isFirstToday = !_hasTransactionToday();

    _allTransactions = [..._allTransactions, txn];
    _applyBalanceDelta(txn.accountId, txn.amount, txn.type,
        isInstallment: txn.isInstallment);
    // Optimistic: repaint with the new transaction before the encode+write.
    safeNotify();
    await _saveAll();

    if (isFirstEver) await _stats.addXp(25);
    if (isFirstToday) await _stats.addXp(10);
    if (txn.installmentId != null) {
      await refreshInstallmentHolds();
    }
  }

  /// Books records the app posts on the user's behalf — installment charges
  /// billed when a statement closes — in one write. The in-memory append runs
  /// before the first `await`, so a caller that decided what is missing from
  /// [allTransactions] and calls this straight away cannot race a second run
  /// into posting the same records. Awards no XP: nothing was logged by hand.
  /// Restores the installment-purchase flag on records that lost it.
  ///
  /// A build older than the flag (an app or browser tab left open across an
  /// update) reads a purchase record without it and writes it back as an
  /// ordinary record. The record then counts as a billed month: its plan stops
  /// being billed and its statement drops to the revolving spend alone. That
  /// happened to six ShopeePay purchases on 2026-10-07.
  ///
  /// A record is restored only when its plan has no purchase record at all
  /// and exactly one record matches the purchase: same plan, same card, the
  /// plan's total amount, and the purchase day (when the plan has one). No
  /// balance effect is applied: a purchase record never had one, and the
  /// build that dropped the flag did not apply one either.
  ///
  /// Returns true when anything was restored.
  Future<bool> repairInstallmentPurchaseFlags(
      Iterable<Installment> plans) async {
    final fixedIds = <String>{};
    for (final plan in plans) {
      final linked = _allTransactions.where((t) => t.installmentId == plan.id);
      if (linked.any((t) => t.isInstallment)) continue;
      final day = plan.purchaseDate;
      final candidates = linked
          .where((t) =>
              t.accountId == plan.accountId &&
              t.transferGroupId == null &&
              t.type == TransactionType.outflow &&
              (t.amount - plan.totalAmount).abs() < 0.01 &&
              (day == null ||
                  (t.date.year == day.year &&
                      t.date.month == day.month &&
                      t.date.day == day.day)))
          .toList();
      if (candidates.length == 1) fixedIds.add(candidates.single.id);
    }
    if (fixedIds.isEmpty) return false;
    _allTransactions = [
      for (final t in _allTransactions)
        fixedIds.contains(t.id) ? t.copyWith(isInstallment: true) : t,
    ];
    debugPrint('LedgerPresenter: restored the installment-purchase flag on '
        '${fixedIds.length} record(s)');
    safeNotify();
    await _saveAll();
    return true;
  }

  Future<void> postSystemTransactions(List<TransactionRecord> records) async {
    if (records.isEmpty) return;
    final txns = [for (final r in records) _created(r)];
    _allTransactions = [..._allTransactions, ...txns];
    for (final txn in txns) {
      _applyBalanceDelta(txn.accountId, txn.amount, txn.type,
          isInstallment: txn.isInstallment);
    }
    safeNotify();
    await _saveAll();
    if (txns.any((t) => t.installmentId != null)) {
      await refreshInstallmentHolds();
    }
  }

  /// Re-adds a [txn] that was just removed via [deleteTransaction] (an Undo),
  /// restoring its linked reimbursement receivable too — otherwise undoing a
  /// reimbursable-expense delete brings the expense back but silently drops the
  /// "owed to you" tracking. Awards no XP: restoring isn't a fresh log.
  Future<void> restoreTransaction(TransactionRecord txn) async {
    _allTransactions = [..._allTransactions, txn];
    _applyBalanceDelta(txn.accountId, txn.amount, txn.type,
        isInstallment: txn.isInstallment);
    safeNotify();
    await _saveAll();
    if (txn.reimbursable &&
        txn.type == TransactionType.outflow &&
        txn.reimbursementReceivableId != null) {
      // Re-spawn with no set date so it resurfaces immediately (the original
      // expected date didn't survive the delete); the id is reused, keeping
      // the expense↔receivable link intact.
      await spawnReimbursementReceivable(txn, null);
    }
    await _restorePlansFor([txn]);
    if (txn.installmentId != null) {
      await refreshInstallmentHolds();
    }
  }

  /// Re-adds every record in [txns] — the Undo counterpart of
  /// [deleteTransactionOrGroup], which may have removed both legs of a
  /// transfer. Restoring the legs one at a time through [restoreTransaction]
  /// would work too, but this persists once instead of per leg.
  Future<void> restoreTransactions(List<TransactionRecord> txns) async {
    if (txns.isEmpty) return;
    if (txns.length == 1) return restoreTransaction(txns.first);
    _allTransactions = [..._allTransactions, ...txns];
    for (final txn in txns) {
      _applyBalanceDelta(txn.accountId, txn.amount, txn.type,
          isInstallment: txn.isInstallment);
    }
    safeNotify();
    await _saveAll();
    for (final txn in txns) {
      if (txn.reimbursable &&
          txn.type == TransactionType.outflow &&
          txn.reimbursementReceivableId != null) {
        await spawnReimbursementReceivable(txn, null);
      }
    }
    await _restorePlansFor(txns);
    if (txns.any((t) => t.installmentId != null)) {
      await refreshInstallmentHolds();
    }
  }

  /// Logs a reimbursable outflow — money you spent but expect to recover (e.g.
  /// a work expense). [outflow] must already carry `reimbursable: true` and a
  /// pre-generated `reimbursementReceivableId`. The outflow is persisted as a
  /// normal expense (so it still counts in headline Expenses) and, when a bills
  /// presenter is wired, a linked ReceivableType.reimbursement is spawned for
  /// the expected payback.
  Future<void> addReimbursableExpense(
    TransactionRecord outflow, {
    required DateTime? expectedReimbursementDate,
  }) async {
    await addTransaction(outflow);
    await spawnReimbursementReceivable(outflow, expectedReimbursementDate);
  }

  /// Logs a purchase split into installments from the ledger. Creates the
  /// installment plan, preserves the item's original category, records the
  /// installment transaction in the ledger (with isInstallment: true), and
  /// updates the account's installment credit hold immediately without
  /// inflating the current month's cash expenses.
  ///
  /// Pass [replacing] when an edit removed that record first, so the purchase
  /// record keeps its `createdAt`.
  Future<void> addInstallmentPurchase(
    Installment installment, {
    TransactionRecord? transaction,
    TransactionRecord? replacing,
  }) async {
    await _spawnPlan(installment);

    final txn = transaction ??
        TransactionRecord(
          id: _generateId(),
          date: installment.purchaseDate ?? DateTime.now(),
          accountId: installment.accountId,
          categoryId: installment.categoryId ?? '',
          amount: installment.totalAmount,
          type: TransactionType.outflow,
          description: installment.name,
          note: installment.note,
          month: toMonthKey(installment.purchaseDate ?? DateTime.now()),
          installmentId: installment.id,
          isInstallment: true,
        );

    final existingIndex = _allTransactions.indexWhere((t) => t.id == txn.id);
    if (existingIndex >= 0) {
      final stored = _allTransactions[existingIndex];
      _allTransactions = [
        for (var i = 0; i < _allTransactions.length; i++)
          if (i == existingIndex)
            _keepCreated(txn, stored)
          else
            _allTransactions[i],
      ];
    } else {
      _allTransactions = [
        ..._allTransactions,
        _createdOrKept(txn, replacing),
      ];
    }

    safeNotify();
    await _saveAll();
    await refreshInstallmentHolds();
  }

  /// Whether the add/edit form may offer "split into installments" for
  /// [existing] (null = a new entry). A plan's payment record can't become a
  /// purchase of its own; a new entry, a regular record, a transfer leg or an
  /// existing purchase can.
  bool canSplitIntoInstallments(TransactionRecord? existing) =>
      existing == null ||
      existing.isInstallment ||
      existing.installmentId == null;

  /// The add/edit form's "split into installments" save, shared by the phone
  /// sheet and the web dialog.
  ///
  /// - New entry: creates the plan and its purchase record.
  /// - Existing purchase: updates the plan and the record in place, so the
  ///   plan keeps its id, its recorded payments and the fields the form does
  ///   not edit (deferral, active flag, a hand-set monthly amount while the
  ///   terms are unchanged). Never delete-and-recreate: deleting the purchase
  ///   takes the plan's payments with it.
  /// - Regular record: becomes a purchase on a new plan. The old record's
  ///   balance effect is reversed exactly once (the purchase has none).
  /// - Transfer leg: the whole transfer is removed, then the purchase added.
  Future<void> saveInstallmentPurchase({
    TransactionRecord? existing,
    required String accountId,
    required double amount,
    required int months,
    required double interestRate,
    required DateTime date,
    required String description,
    String? note,
    String? categoryId,
    DateTime? postedDate,
  }) async {
    if (!canSplitIntoInstallments(existing)) {
      throw ArgumentError.value(existing?.id, 'existing',
          'is a payment of an installment plan, not a purchase');
    }
    final name = description.isEmpty ? 'Installment purchase' : description;
    final cleanNote = (note == null || note.isEmpty) ? null : note;
    final cleanCategory =
        (categoryId == null || categoryId.isEmpty) ? null : categoryId;
    final account = _accounts.where((a) => a.id == accountId).firstOrNull;
    final isPurchase = existing != null &&
        existing.isInstallment &&
        existing.installmentId != null;
    final previous =
        isPurchase ? await _resolvePlan(existing.installmentId!) : null;

    final plan = previous != null
        ? editedPlan(
            previous,
            previousDate: existing!.date,
            account: account,
            accountId: accountId,
            amount: amount,
            months: months,
            interestRate: interestRate,
            date: date,
            postedDate: postedDate,
            name: name,
            note: cleanNote,
            categoryId: cleanCategory,
          )
        : Installment(
            id: isPurchase ? existing.installmentId! : _generateId(),
            name: name,
            accountId: accountId,
            totalAmount: amount,
            monthlyAmount: _roundedMonthly(amount, months, interestRate),
            totalMonths: months,
            // A received date (Plan 072) decides the statement the plan
            // starts on, as the lender bills it.
            // A plan on a sub-limit starts on its card's cycle.
            startMonth: calculateInstallmentStartMonth(
                account == null ? null : billingAccountOf(account, _accounts),
                postedDate ?? date),
            purchaseDate: date,
            postedDate: postedDate,
            interestRate: interestRate,
            note: cleanNote,
            categoryId: cleanCategory,
            updatedAt: DateTime.now(),
          );
    final record = TransactionRecord(
      id: existing?.id ?? _generateId(),
      date: date,
      accountId: accountId,
      categoryId: cleanCategory ?? '',
      amount: amount,
      type: TransactionType.outflow,
      description: name,
      note: cleanNote,
      month: toMonthKey(date),
      installmentId: plan.id,
      isInstallment: true,
      postedDate: postedDate,
    );

    if (existing == null) {
      await addInstallmentPurchase(plan, transaction: record);
    } else if (previous != null) {
      await updateInstallmentPurchase(plan, record);
    } else if (existing.transferGroupId != null) {
      // Reachable: the edit form lets a transfer flip to an expense. Both legs
      // go, so neither account keeps half a transfer.
      await deleteTransactionOrGroup(existing.id);
      await addInstallmentPurchase(plan,
          transaction: record, replacing: existing);
    } else {
      // A regular record (or a purchase whose plan went missing). The plan
      // goes first so the hold refresh below already sees it; updateTransaction
      // then reverses the old record's balance effect once, applies none for
      // the purchase, and retires a reimbursement receivable the old record
      // carried.
      await _spawnPlan(plan);
      await updateTransaction(record);
    }
  }

  /// Saves an edited installment purchase: [plan] replaces the stored plan of
  /// the same id and [record] replaces the purchase record. Recorded payments
  /// are untouched, so the paid count survives and the credit hold becomes
  /// the new remaining amount.
  Future<void> updateInstallmentPurchase(
    Installment plan,
    TransactionRecord record,
  ) async {
    final update = onUpdateInstallment;
    if (update != null) {
      await update(plan);
    } else {
      final current = await _storage.loadInstallments();
      await _storage.saveInstallments(
          [for (final i in current) i.id == plan.id ? plan : i]);
    }
    await updateTransaction(record);
  }

  /// Turns an installment purchase back into an ordinary transaction — the
  /// edit form's split switched off, or the purchase moved to a non-credit
  /// account. [replacement] (same id, no installment fields) takes the full
  /// balance effect the purchase record never had, and the plan is removed.
  /// Keeping the plan would count the debt twice: once on the card, once as
  /// the plan's hold. Months the plan charged to the card are dropped (the
  /// full amount covers them); months paid from another account become
  /// transfers into the card, since that cash really left.
  Future<void> convertInstallmentPurchaseToRegular(
    TransactionRecord replacement,
  ) async {
    final old =
        _allTransactions.where((t) => t.id == replacement.id).firstOrNull;
    if (old == null) return;
    final planId = old.installmentId;
    if (!old.isInstallment || planId == null) {
      await updateTransaction(replacement);
      return;
    }
    // When the purchase leaves credit altogether (moved to a bank, say), the
    // replacement IS the payment, and every earlier payment goes.
    final payments = _planPayments(old);
    final onCredit = _accounts
            .where((a) => a.id == replacement.accountId)
            .firstOrNull
            ?.isLiability ==
        true;
    final cashPayments = onCredit
        ? payments.where((p) => p.accountId != replacement.accountId).toList()
        : const <TransactionRecord>[];
    final cashIds = cashPayments.map((p) => p.id).toSet();
    final dropped = payments.where((p) => !cashIds.contains(p.id)).toList();
    for (final p in dropped) {
      _reverseBalanceDelta(p.accountId, p.amount, p.type);
    }
    _applyBalanceDelta(
        replacement.accountId, replacement.amount, replacement.type,
        isInstallment: replacement.isInstallment);
    final transferCategoryId =
        cashPayments.isEmpty ? null : await _ensureTransferCategory();
    final now = _clock();
    final asTransfers = <String, TransactionRecord>{};
    final cardLegs = <TransactionRecord>[];
    for (final p in cashPayments) {
      // The cash leg keeps its id, date and balance effect; only its meaning
      // changes, from installment spending to a transfer into the card.
      final groupId = _generateId();
      asTransfers[p.id] = TransactionRecord(
        id: p.id,
        date: p.date,
        accountId: p.accountId,
        categoryId: transferCategoryId!,
        amount: p.amount,
        type: TransactionType.outflow,
        description: p.description,
        note: p.note,
        month: p.month,
        transferToAccountId: replacement.accountId,
        transferGroupId: groupId,
        billId: p.billId,
        createdAt: p.createdAt,
      );
      cardLegs.add(TransactionRecord(
        id: _generateId(),
        date: p.date,
        accountId: replacement.accountId,
        categoryId: transferCategoryId,
        amount: p.amount,
        type: TransactionType.inflow,
        description: p.description,
        note: p.note,
        month: p.month,
        transferToAccountId: p.accountId,
        transferGroupId: groupId,
        billId: p.billId,
        // A new record: the card side of the transfer did not exist before.
        createdAt: now,
      ));
      _applyBalanceDelta(
          replacement.accountId, p.amount, TransactionType.inflow);
    }
    final droppedIds = dropped.map((p) => p.id).toSet();
    _allTransactions = [
      for (final t in _allTransactions)
        if (!droppedIds.contains(t.id))
          t.id == old.id
              ? _keepCreated(replacement, old)
              : (asTransfers[t.id] ?? t),
      ...cardLegs,
    ];
    safeNotify();
    await _saveAll();
    await _removePlan(planId);
    await refreshInstallmentHolds();
  }

  /// Inline (web grid) edit of one record. An installment purchase carries its
  /// plan along — amount, account, date, name, category and note all update
  /// the plan in place — instead of drifting from it.
  ///
  /// Returns false, changing nothing, when the edit would end the purchase:
  /// flipping it to income or moving it off a credit account. That needs the
  /// full form, which says what happens to the plan.
  Future<bool> updateRecordInline(TransactionRecord edited) async {
    final old = _allTransactions.where((t) => t.id == edited.id).firstOrNull;
    if (old == null) return false;
    final planId = old.installmentId;
    if (!old.isInstallment || planId == null) {
      await updateTransaction(edited);
      return true;
    }
    final account =
        _accounts.where((a) => a.id == edited.accountId).firstOrNull;
    if (edited.type != TransactionType.outflow ||
        account?.isLiability != true) {
      return false;
    }
    final plan = await _resolvePlan(planId);
    await saveInstallmentPurchase(
      existing: old,
      accountId: edited.accountId,
      amount: edited.amount,
      months: plan?.totalMonths ?? 1,
      interestRate: plan?.interestRate ?? 0.0,
      date: edited.date,
      description: edited.description,
      note: edited.note,
      categoryId: edited.categoryId,
    );
    return true;
  }

  /// [plan] with the form's edits applied. The schedule (start month) is only
  /// recomputed when the purchase date or the card changed, and the monthly
  /// amount only when the terms did — so a rename keeps a hand-set monthly
  /// amount and a deferred start.
  ///
  /// Public so Nudgy's `editInstallment` row is drawn from the same rule
  /// that saves it, also for a plan with no purchase record in the ledger.
  Installment editedPlan(
    Installment plan, {
    required DateTime previousDate,
    required FinancialAccount? account,
    required String accountId,
    required double amount,
    required int months,
    required double interestRate,
    required DateTime date,
    required String name,
    required String? note,
    required String? categoryId,
    DateTime? postedDate,
  }) {
    // The received date, when set, is what the statement follows (Plan 072).
    final before = plan.postedDate ?? previousDate;
    final after = postedDate ?? date;
    final scheduleMoved = accountId != plan.accountId ||
        before.year != after.year ||
        before.month != after.month ||
        before.day != after.day;
    final termsChanged = amount != plan.totalAmount ||
        months != plan.totalMonths ||
        interestRate != plan.interestRate;
    return Installment(
      id: plan.id,
      name: name,
      accountId: accountId,
      totalAmount: amount,
      monthlyAmount: termsChanged
          ? _roundedMonthly(amount, months, interestRate)
          : plan.monthlyAmount,
      totalMonths: months,
      // A month set by hand (or waiting for review) does not follow the
      // purchase date (Plan 068).
      startMonth: scheduleMoved && !_startMonthPinned(plan)
          ? calculateInstallmentStartMonth(
              account == null ? null : billingAccountOf(account, _accounts),
              after,
              deferralMonths: plan.deferralMonths)
          : plan.startMonth,
      purchaseDate: date,
      postedDate: postedDate,
      deferralMonths: plan.deferralMonths,
      interestRate: interestRate,
      note: note,
      categoryId: categoryId,
      isActive: plan.isActive,
      paidForName: plan.paidForName,
      startMonthSource: plan.startMonthSource,
      updatedAt: DateTime.now(),
    );
  }

  static bool _startMonthPinned(Installment plan) =>
      plan.startMonthSource == StartMonthSource.manual ||
      plan.startMonthSource == StartMonthSource.review;

  static double _roundedMonthly(
          double amount, int months, double interestRate) =>
      double.parse(Installment.computeMonthlyAmount(
        principal: amount,
        months: months,
        monthlyRate: interestRate,
      ).toStringAsFixed(2));

  /// Stores a new plan through the installment presenter when wired, or
  /// straight to storage otherwise (tests, standalone contexts).
  Future<void> _spawnPlan(Installment plan) async {
    final spawn = onSpawnInstallment;
    if (spawn != null) {
      await spawn(plan);
    } else {
      final current = await _storage.loadInstallments();
      await _storage.saveInstallments([...current, plan]);
    }
  }

  /// Removes a plan whose ledger records are already gone.
  Future<void> _removePlan(String id) async {
    final remove = onDeleteInstallment;
    if (remove != null) {
      await remove(id);
    } else {
      final current = await _storage.loadInstallments();
      await _storage
          .saveInstallments(current.where((i) => i.id != id).toList());
    }
  }

  /// Spawns the reimbursement receivable for an already-persisted [outflow].
  /// [expectedDate] is null for "ASAP / no set date". No-op when no bills
  /// presenter is wired.
  Future<void> spawnReimbursementReceivable(
    TransactionRecord outflow,
    DateTime? expectedDate,
  ) async {
    final spawn = onSpawnReimbursementReceivable;
    if (spawn != null) await spawn(outflow, expectedDate);
  }

  /// Deletes a reimbursement receivable by id (used when a reimbursable expense
  /// is un-flagged or removed). No-op when no bills presenter is wired.
  Future<void> deleteReimbursementReceivable(String receivableId) async {
    final remove = onDeleteReimbursementReceivable;
    if (remove != null) await remove(receivableId);
  }

  /// Re-syncs the linked receivable's amount/name after a reimbursable [outflow]
  /// is edited. No-op when no bills presenter is wired.
  ///
  /// Pass [updateExpectedDate] true (from the edit form) to also write the
  /// user's chosen [expectedDate] — null meaning "ASAP" — so the payback date
  /// can be changed. Amount-only callers (e.g. inline grid edits) leave it
  /// false so the existing schedule is untouched.
  Future<void> syncReimbursementReceivable(
    TransactionRecord outflow, {
    bool updateExpectedDate = false,
    DateTime? expectedDate,
  }) async {
    final sync = onUpdateReimbursementReceivable;
    if (sync != null) {
      await sync(outflow,
          updateExpectedDate: updateExpectedDate, expectedDate: expectedDate);
    }
  }

  /// Expected payback date of the receivable linked to a reimbursable expense,
  /// or null when unset ("ASAP") / no bills presenter is wired. The edit form
  /// uses this to pre-fill the date the transaction record itself doesn't store.
  DateTime? reimbursementReceivableExpectedDate(String receivableId) =>
      reimbursementReceivableExpectedDateResolver?.call(receivableId);

  /// Books a transfer as two linked legs. [billId] stamps both legs with the
  /// bill they settle — a liability statement is paid via transfer, so without
  /// the back-link the payment was untraceable from the bill and undoing one
  /// could not find the ledger entries to unwind.
  ///
  /// Pass [replacing] when an edit removed that record first, so both legs keep
  /// its `createdAt`.
  Future<void> addTransfer({
    required String fromAccountId,
    required String toAccountId,
    required double amount,
    required String description,
    required DateTime date,
    String? note,
    String? billId,
    TransactionRecord? replacing,
  }) async {
    final groupId = _generateId();
    final monthKey = toMonthKey(date);
    // Both legs carry the reserved transfer category — a transfer is neither an
    // expense nor income, so it must never be stamped with a real category.
    final categoryId = await _ensureTransferCategory();
    final createdAt = replacing == null ? _clock() : replacing.createdAt;

    final outflow = TransactionRecord(
      id: _generateId(),
      date: date,
      accountId: fromAccountId,
      categoryId: categoryId,
      amount: amount,
      type: TransactionType.outflow,
      description: description,
      note: note,
      month: monthKey,
      transferToAccountId: toAccountId,
      transferGroupId: groupId,
      billId: billId,
      createdAt: createdAt,
    );
    final inflow = TransactionRecord(
      id: _generateId(),
      date: date,
      accountId: toAccountId,
      categoryId: categoryId,
      amount: amount,
      type: TransactionType.inflow,
      description: description,
      note: note,
      month: monthKey,
      transferToAccountId: fromAccountId,
      transferGroupId: groupId,
      billId: billId,
      createdAt: createdAt,
    );

    _allTransactions = [..._allTransactions, outflow, inflow];
    _applyBalanceDelta(fromAccountId, amount, TransactionType.outflow);
    _applyBalanceDelta(toAccountId, amount, TransactionType.inflow);
    safeNotify();
    await _saveAll();
  }

  Future<void> updateTransaction(TransactionRecord edited) async {
    // Guard against a vanished id (reachable via fast successive inline edits
    // or an interleaved delete) — `firstWhere` would otherwise throw. (C9)
    final old = _allTransactions.where((t) => t.id == edited.id).firstOrNull;
    if (old == null) return;
    final txn = _keepCreated(edited, old);
    _reverseBalanceDelta(old.accountId, old.amount, old.type,
        isInstallment: old.isInstallment);
    _applyBalanceDelta(txn.accountId, txn.amount, txn.type,
        isInstallment: txn.isInstallment);
    _allTransactions = [
      for (final t in _allTransactions) t.id == txn.id ? txn : t,
    ];
    safeNotify();
    await _saveAll();
    // Keep a linked reimbursement receivable in step with edits that bypass the
    // add/edit form — notably the web grid's inline cell edits, which call
    // updateTransaction directly. Without this, correcting a reimbursable's
    // amount inline leaves "owed to you" stuck at the old figure. Form paths
    // also call syncReimbursementReceivable themselves; a double-sync is
    // idempotent. If the edit flipped it away from a reimbursable outflow,
    // retire the now-orphaned receivable instead.
    if (txn.reimbursable &&
        txn.type == TransactionType.outflow &&
        txn.reimbursementReceivableId != null) {
      await syncReimbursementReceivable(txn);
    } else if (old.reimbursable && old.reimbursementReceivableId != null) {
      await deleteReimbursementReceivable(old.reimbursementReceivableId!);
    }
    if (old.installmentId != null || txn.installmentId != null) {
      await refreshInstallmentHolds();
    }
  }

  // --- Received date (Plan 072) ---

  /// Whether account [accountId] posts charges when an order is received
  /// (Shopee PayLater style), so its purchases offer a received date.
  bool postsOnReceipt(String? accountId) =>
      accountById(accountId)?.postsOnReceipt ?? false;

  /// Sets (or, with null, clears) when the lender posted record [id]. Only
  /// the statement cycle reads it; balances and spending do not move, so no
  /// balance delta is applied. The open statement's amount follows through
  /// the bills presenter's ledger listener.
  Future<void> setPostedDate(String id, DateTime? postedDate) async {
    if (!_allTransactions.any((t) => t.id == id)) return;
    final day = postedDate == null
        ? null
        : DateTime(postedDate.year, postedDate.month, postedDate.day);
    _allTransactions = [
      for (final t in _allTransactions)
        t.id == id ? t.copyWith(postedDate: day) : t,
    ];
    safeNotify();
    await _saveAll();
  }

  /// Confirms that records [ids] were received on the day they were ordered,
  /// in one write. Stores the order date as the received date, which also
  /// clears their "confirm received date" notice.
  Future<void> markReceivedOnOrderDay(Iterable<String> ids) async {
    final wanted = ids.toSet();
    if (wanted.isEmpty) return;
    _allTransactions = [
      for (final t in _allTransactions)
        wanted.contains(t.id)
            ? t.copyWith(
                postedDate: DateTime(t.date.year, t.date.month, t.date.day))
            : t,
    ];
    safeNotify();
    await _saveAll();
  }

  /// Deletes a transaction. An installment purchase takes its plan and the
  /// plan's recorded payments with it, all in one pass: one mutation, one
  /// persist, then the plan alone is removed.
  Future<void> deleteTransaction(String id) async {
    final txn = _allTransactions.where((t) => t.id == id).firstOrNull;
    if (txn == null) return; // already gone — no-op (C9)
    await _removeRecords([txn, ..._planPayments(txn)]);
    if (txn.isInstallment && txn.installmentId != null) {
      await _deletePlanOf(txn);
    }
    if (txn.installmentId != null) {
      await refreshInstallmentHolds();
    }
  }

  /// Removes every ledger record of plan [installmentId] — its purchase and
  /// its payments — in one mutation + persist. The installment presenter calls
  /// this when the plan itself is deleted; it never calls back into the plan.
  Future<void> removeInstallmentRecords(String installmentId) async {
    final linked = _allTransactions
        .where((t) => t.installmentId == installmentId)
        .toList(growable: false);
    if (linked.isNotEmpty) await _removeRecords(linked);
    await refreshInstallmentHolds();
  }

  /// Drops [records] in one mutation + persist, reversing each balance effect
  /// once and retiring linked reimbursement receivables so deleting an expense
  /// doesn't leave an orphaned "you're owed" entry behind.
  Future<void> _removeRecords(List<TransactionRecord> records) async {
    for (final t in records) {
      _reverseBalanceDelta(t.accountId, t.amount, t.type,
          isInstallment: t.isInstallment);
    }
    final ids = records.map((t) => t.id).toSet();
    _allTransactions =
        _allTransactions.where((t) => !ids.contains(t.id)).toList();
    safeNotify();
    await _saveAll();
    for (final t in records) {
      final receivableId = t.reimbursementReceivableId;
      if (receivableId != null) {
        await deleteReimbursementReceivable(receivableId);
      }
    }
  }

  /// Plans removed along with their ledger purchase record, kept so an Undo
  /// can put the plan back. Restoring only the purchase record left a record
  /// whose plan was gone: it held no credit and was never billed again.
  final Map<String, Installment> _deletedPlans = {};

  Future<Installment?> _resolvePlan(String id) async =>
      installmentResolver?.call(id) ??
      (await _storage.loadInstallments()).where((i) => i.id == id).firstOrNull;

  /// The payments recorded against the plan behind installment purchase
  /// [txn]. Deleting the purchase deletes the plan, and the plan takes these
  /// with it, so they belong in the removed set an Undo restores.
  List<TransactionRecord> _planPayments(TransactionRecord txn) =>
      txn.isInstallment && txn.installmentId != null
          ? _allTransactions
              .where(
                  (t) => t.installmentId == txn.installmentId && t.id != txn.id)
              .toList()
          : const [];

  /// Deletes the plan behind installment purchase [txn], remembering it for
  /// [_restorePlansFor].
  Future<void> _deletePlanOf(TransactionRecord txn) async {
    final id = txn.installmentId!;
    final plan = await _resolvePlan(id);
    if (plan != null) _deletedPlans[id] = plan;
    await _removePlan(id);
  }

  /// Re-creates the plan of every restored installment purchase in [txns]
  /// that [_deletePlanOf] removed.
  Future<void> _restorePlansFor(Iterable<TransactionRecord> txns) async {
    for (final t in txns) {
      if (!t.isInstallment || t.installmentId == null) continue;
      final plan = _deletedPlans.remove(t.installmentId);
      if (plan == null || await _resolvePlan(plan.id) != null) continue;
      await _spawnPlan(plan);
    }
  }

  /// Deletes a transaction; if it belongs to a transfer pair, removes BOTH legs
  /// so the two accounts unwind cleanly and neither side is left orphaned.
  ///
  /// Returns every record actually removed, so an Undo can put the whole set
  /// back via [restoreTransactions] — restoring only the swiped leg would leave
  /// the partner missing and the two account balances out of step.
  Future<List<TransactionRecord>> deleteTransactionOrGroup(String id) async {
    final txn = _allTransactions.where((t) => t.id == id).firstOrNull;
    if (txn == null) return const [];
    final groupId = txn.transferGroupId;
    if (groupId == null) {
      final payments = _planPayments(txn);
      await deleteTransaction(id);
      return [txn, ...payments];
    }
    final legs = _allTransactions
        .where((t) => t.transferGroupId == groupId)
        .toList(growable: false);
    for (final leg in legs) {
      _reverseBalanceDelta(leg.accountId, leg.amount, leg.type,
          isInstallment: leg.isInstallment);
    }
    _allTransactions =
        _allTransactions.where((t) => t.transferGroupId != groupId).toList();
    safeNotify();
    await _saveAll();
    return legs;
  }

  /// Bulk-deletes the given transaction ids in ONE mutation + ONE persist,
  /// instead of N fire-and-forget calls each doing a full-list write. Transfer
  /// pairs are expanded so both legs go (matches [deleteTransactionOrGroup]).
  /// (Plan 052 C8)
  ///
  /// Returns every record removed so an Undo can restore the exact set via
  /// [restoreTransactions] — including transfer partners the caller never
  /// selected.
  Future<List<TransactionRecord>> deleteTransactions(Set<String> ids) async {
    if (ids.isEmpty) return const [];
    // Expand any transfer legs whose partner is in the selection set.
    final groupIds = _allTransactions
        .where((t) => ids.contains(t.id) && t.transferGroupId != null)
        .map((t) => t.transferGroupId)
        .toSet();
    // An installment purchase takes its plan with it, and the plan takes its
    // recorded payments. Skipping the plan here left it alive with no ledger
    // record: it kept holding credit and kept being billed.
    final planIds = _allTransactions
        .where((t) =>
            ids.contains(t.id) && t.isInstallment && t.installmentId != null)
        .map((t) => t.installmentId)
        .toSet();
    final toRemove = _allTransactions
        .where((t) =>
            ids.contains(t.id) ||
            (t.transferGroupId != null &&
                groupIds.contains(t.transferGroupId)) ||
            (t.installmentId != null && planIds.contains(t.installmentId)))
        .toList();
    if (toRemove.isEmpty) return const [];
    for (final t in toRemove) {
      _reverseBalanceDelta(t.accountId, t.amount, t.type,
          isInstallment: t.isInstallment);
    }
    final removeIds = toRemove.map((t) => t.id).toSet();
    _allTransactions =
        _allTransactions.where((t) => !removeIds.contains(t.id)).toList();
    safeNotify();
    await _saveAll();
    for (final t in toRemove) {
      if (t.isInstallment && t.installmentId != null) await _deletePlanOf(t);
    }
    if (toRemove.any((t) => t.installmentId != null)) {
      await refreshInstallmentHolds();
    }
    return toRemove;
  }

  /// Upserts an account (used for filter chips and add-sheet in ledger view).
  Future<void> saveAccount(FinancialAccount account) async {
    final previous = _accounts.where((a) => a.id == account.id).firstOrNull;
    // Whatever installment hold [account] carries is ignored: [accounts]
    // derives it from the plans on the way out, and storage never keeps it.
    final incoming = reconcileGoalStamps(account, previous, DateTime.now());
    final exists = _accounts.any((a) => a.id == incoming.id);
    _accounts = exists
        ? [for (final a in _accounts) a.id == incoming.id ? incoming : a]
        : [..._accounts, incoming];
    _stampFundedGoals();
    safeNotify();
    await _storage.saveAccounts(_accounts);
  }

  /// Marks a funded goal as spent on what it was for. Explicit user action only
  /// — see [redeemGoal].
  Future<void> markGoalRedeemed(String accountId, {double? amount}) async {
    final now = DateTime.now();
    _accounts = [
      for (final a in _accounts)
        if (a.id == accountId) redeemGoal(a, now, amount: amount) else a,
    ];
    safeNotify();
    await _storage.saveAccounts(_accounts);
  }

  /// Starts a completed goal over against a fresh target, keeping the account
  /// (and therefore its whole transaction history) intact.
  Future<void> restartGoalAccount(String accountId,
      {required double newTarget}) async {
    final now = DateTime.now();
    _accounts = [
      for (final a in _accounts)
        if (a.id == accountId) restartGoal(a, now, newTarget: newTarget) else a,
    ];
    // A restart onto a target the balance already clears is funded immediately;
    // nothing else would stamp it until the next transaction.
    _stampFundedGoals();
    safeNotify();
    await _storage.saveAccounts(_accounts);
  }

  // --- Category CRUD ---

  Future<void> addCategory(FinanceCategory category) async {
    // Stamp a real creation time so the row syncs up (categories default to
    // epoch-0 updatedAt otherwise, which loses to any remote copy under
    // last-write-wins).
    _categories = [
      ..._categories,
      category.copyWith(updatedAt: DateTime.now())
    ];
    safeNotify();
    await _storage.saveFinanceCategories(_categories);
  }

  /// Replaces the stored category that shares [category]'s id — used by the web
  /// Setup categories table for inline rename / recolor / type change. A no-op
  /// if the id isn't present.
  Future<void> updateCategory(FinanceCategory category) async {
    // Bump updatedAt on every edit (rename, recolor, type, icon, exclude-toggle)
    // so the change wins under last-write-wins sync — the call sites use
    // copyWith without touching the timestamp.
    final stamped = category.copyWith(updatedAt: DateTime.now());
    _categories = [
      for (final c in _categories)
        if (c.id == stamped.id) stamped else c
    ];
    safeNotify();
    await _storage.saveFinanceCategories(_categories);
  }

  /// Throws [StateError('has_transactions')] if any transaction still
  /// references this category — refusing to delete prevents broken category
  /// references in the ledger feed and pie chart.
  ///
  /// Cascade-clears any personal-dict entries that pointed at this category,
  /// so re-typing a learned token after delete won't resolve to a dead id.
  Future<void> deleteCategory(String id) async {
    final inUse = _allTransactions.any((t) => t.categoryId == id);
    if (inUse) throw StateError('has_transactions');
    _categories = _categories.where((c) => c.id != id).toList();
    safeNotify();
    await _storage.saveFinanceCategories(_categories);
    await _financeDict.removeForCategory(id);
  }

  // ── Chat-logging state machine (Plan 026 §7) ────────────────────────────────

  /// Whether the rule-based preparser can already see a transaction in [text] —
  /// an amount together with an account or a category it recognises.
  ///
  /// Used to decide whether a message typed into the assistant is something to
  /// log or something to answer. It is far stronger evidence than a keyword
  /// list, because it is the very layer that would do the logging: it knows the
  /// user's real account and category names. "207 lunch at alturas maya credit
  /// card" reads as a log with no spend verb anywhere in it, while "i have 12k
  /// saved" does not, because nothing in it names an account or a category.
  ///
  /// A question is never a log, however much of one the parser can see in it:
  /// "can I afford a ₱4000 dinner?" is asking, not reporting.
  bool recognisesLoggableEntry(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    // Same carve-out as looksLikeExpenseLog: a question mark blocks a log
    // unless the sentence is asking *you* to make one.
    if (trimmed.contains('?') &&
        !AiCoachPresenter.isPoliteLogRequest(trimmed)) {
      return false;
    }
    // Same planning-word veto too: a plan names real accounts and amounts but
    // reports nothing spent.
    if (hasPlanningIntent(trimmed)) return false;
    // `viewingPastDate` is deliberately false: whether the ledger is parked on
    // an old day changes whether a log is ALLOWED, not whether the words are
    // one. sendChatInput re-parses with the real value and reports that error.
    final batch = preparseFinanceBatch(
      input: trimmed,
      categories: _categories,
      accounts: _accounts,
      learnedDict: _financeDict.snapshot(),
    );
    if (batch.hardError != null) return false;
    return batch.segments.any((s) =>
        s.amount != null && (s.accountId != null || s.categoryId != null));
  }

  /// Handles every user message in the chat input row — whether starting a
  /// new conversation or replying to a clarifying question.
  ///
  /// Flow:
  /// 1. Preprocess the input (regex + dict). If hard-errored → set
  ///    [chatHardError], no AI call, no state change.
  /// 2. If fully resolved AND no live conversation → commit + snackbar.
  /// 3. Otherwise enter `classifying` phase and invoke the AI for one turn.
  /// 4. Map the [ClassifierStep] to the next [LedgerChatState] phase.
  ///
  /// [autoResolve] is for surfaces without a multi-turn clarify UI (the web
  /// Quick Add box): a confident `resolved` step is committed immediately and
  /// anything ambiguous opens the prefilled form, all in one shot — no chat
  /// drawer. Mobile leaves it false and drives the clarify conversation.
  /// Scan a receipt photo into a pending expense.
  ///
  /// Vision is cloud-only, so this uses the cloud tier directly. On a
  /// successful read it seeds the SAME confirm-before-commit chat pipeline the
  /// typed quick-log uses — the merchant becomes the description, the grand
  /// total the amount, and the classifier resolves the category (from the
  /// receipt's hint) and asks for the account if it can't be inferred. The
  /// transaction is stamped today, like the typed quick-log; edit the date in
  /// the form if the receipt is for another day.
  ///
  /// Returns [ReceiptScanOutcome.seeded] when the confirm card is ready (caller
  /// dismisses its sheet); any other value is a failure to surface in place.
  Future<ReceiptScanOutcome> logReceiptPhoto(
    Uint8List bytes,
    String mimeType, {
    String? note,
  }) async {
    // Prefer whichever tier can actually do vision (cloud). The on-device tier
    // returns `unavailable`, so trying it too costs nothing and future-proofs.
    final service = _cloudAi ?? _ai;
    if (service == null) return ReceiptScanOutcome.unavailable;

    final result = await service.parseReceiptFromImage(bytes, mimeType, note);
    switch (result.status) {
      case ReceiptParseStatus.rateLimited:
        return ReceiptScanOutcome.rateLimited;
      case ReceiptParseStatus.networkError:
        return ReceiptScanOutcome.networkError;
      case ReceiptParseStatus.serverError:
        return ReceiptScanOutcome.serverError;
      case ReceiptParseStatus.unavailable:
        return ReceiptScanOutcome.unavailable;
      case ReceiptParseStatus.failed:
        return ReceiptScanOutcome.failed;
      case ReceiptParseStatus.notReceipt:
        return ReceiptScanOutcome.notReceipt;
      case ReceiptParseStatus.ok:
        break;
    }

    final total = result.total;
    if (total == null || total <= 0) return ReceiptScanOutcome.notReceipt;

    // Match the receipt's printed card/account last-4 digits if present;
    // otherwise auto-fill only when there's a single loggable account.
    final loggable = _accounts
        .where((a) => a.isActive && !a.isSubAccount && !a.isCustodian)
        .toList();
    final matchedByLast4 = result.cardLast4 != null
        ? accountForSuffixInAccounts(loggable, result.cardLast4!)
        : null;
    final soleAccountId =
        matchedByLast4 ?? (loggable.length == 1 ? loggable.first.id : null);

    final merchant = result.merchant?.trim() ?? '';
    final draft = ParsedTransaction(
      amount: total,
      type: TransactionType.outflow,
      accountId: soleAccountId,
      description: merchant,
      descriptionIsClean: merchant.isNotEmpty,
    );

    // A human-readable seed turn so the classifier can categorise from the
    // merchant + hint. The amount/type are passed authoritatively via preparse,
    // so digits in a merchant name ("7-Eleven") never confuse extraction.
    final seedParts = <String>[
      if (merchant.isNotEmpty) merchant,
      total.toStringAsFixed(2),
      if (result.categoryHint != null) result.categoryHint!,
    ];
    _chatHardError = null;
    _chatState = LedgerChatState(
      phase: ChatPhase.classifying,
      turns: [
        LedgerChatTurn(
          text: 'Receipt — ${seedParts.join(' · ')}',
          isUser: true,
          at: DateTime.now(),
        ),
      ],
      draft: draft,
      turnCount: 0,
    );
    safeNotify();

    final preparse = PreparseResult(
      rawInput: merchant.isEmpty ? seedParts.join(' ') : merchant,
      amount: draft.amount,
      type: draft.type,
      accountId: draft.accountId,
      categoryId: draft.categoryId,
    );
    await _runClassifier(preparse);
    return ReceiptScanOutcome.seeded;
  }

  /// Unified photo-logging entry point for 1..5 photos.
  ///
  /// Classifies the image(s) internally (receipt, bank/Shopee transaction
  /// history, meal, or other) in one vision call. Financial photos bind every
  /// extracted transaction against the live accounts and categories and place
  /// them on the confirm review card (`EntryReviewCard`); meal photos return
  /// [PhotoLogStatus.mealDetected] with the pre-parsed [PhotoParseResult] so
  /// the UI can hand it to [NutritionPresenter] with no second API call.
  Future<PhotoLogOutcome> classifyAndLogPhotos(
    List<PhotoUploadImage> images, {
    String? note,
  }) async {
    final service = _cloudAi ?? _ai;
    if (service == null) {
      return const PhotoLogOutcome(PhotoLogStatus.unavailable);
    }
    if (images.isEmpty) {
      return const PhotoLogOutcome(PhotoLogStatus.unrecognized);
    }

    final result = await service.classifyPhoto(
      images: images,
      note: note,
      accounts: _accounts,
      categories: _categories,
    );

    switch (result.status) {
      case PhotoClassifyStatus.rateLimited:
        return const PhotoLogOutcome(PhotoLogStatus.rateLimited);
      case PhotoClassifyStatus.networkError:
        return const PhotoLogOutcome(PhotoLogStatus.networkError);
      case PhotoClassifyStatus.serverError:
        return const PhotoLogOutcome(PhotoLogStatus.serverError);
      case PhotoClassifyStatus.unavailable:
        return const PhotoLogOutcome(PhotoLogStatus.unavailable);
      case PhotoClassifyStatus.failed:
        return const PhotoLogOutcome(PhotoLogStatus.failed);
      case PhotoClassifyStatus.unrecognized:
        return const PhotoLogOutcome(PhotoLogStatus.unrecognized);
      case PhotoClassifyStatus.meal:
        if (!result.isMeal) {
          return const PhotoLogOutcome(PhotoLogStatus.unrecognized);
        }
        return PhotoLogOutcome(
          PhotoLogStatus.mealDetected,
          mealResult: result.mealResult,
        );
      case PhotoClassifyStatus.receipt:
      case PhotoClassifyStatus.transactionHistory:
        break;
    }

    if (result.transactions.isEmpty) {
      return const PhotoLogOutcome(PhotoLogStatus.unrecognized);
    }

    final loggable = _accounts
        .where((a) => a.isActive && !a.isSubAccount && !a.isCustodian)
        .toList();
    final soleAccountId = loggable.length == 1 ? loggable.first.id : null;
    final dict = _financeDict.snapshot();

    final entries = <ExtractedEntry>[];
    for (final raw in result.transactions) {
      final missing = <EntryField>{};

      final accountId = _matchPhotoAccount(raw.accountName, loggable) ??
          _matchPhotoAccount(result.sourceLabel, loggable) ??
          soleAccountId;
      if (accountId == null) missing.add(EntryField.account);

      String? transferToId;
      String? categoryId;
      if (raw.type == TransactionType.transfer) {
        transferToId = _matchPhotoAccount(
          raw.transferToAccountName,
          loggable,
          excludeId: accountId,
        );
        if (transferToId == null) missing.add(EntryField.transferTo);
      } else {
        final expectedCatType = raw.type == TransactionType.inflow
            ? CategoryType.income
            : CategoryType.expense;
        categoryId = _matchPhotoCategory(
          categoryName: raw.categoryName,
          categoryHint: raw.categoryHint,
          description: raw.description,
          expectedType: expectedCatType,
          learnedDict: dict,
        );
        if (categoryId == null) missing.add(EntryField.category);
      }

      final desc = raw.description?.trim() ?? '';
      final draft = ParsedTransaction(
        amount: raw.amount,
        type: raw.type,
        accountId: accountId,
        transferToAccountId: transferToId,
        categoryId: categoryId,
        description: desc,
        descriptionIsClean: desc.isNotEmpty,
        date: raw.date,
      );

      entries.add(ExtractedEntry(
        txn: draft,
        missing: missing,
        confidence: raw.confidence,
      ));
    }

    presentEntriesForReview(entries);
    return PhotoLogOutcome(
      PhotoLogStatus.financeSeeded,
      transactionCount: entries.length,
      sourceLabel: result.sourceLabel,
    );
  }

  String? _matchPhotoAccount(
    String? name,
    List<FinancialAccount> loggable, {
    String? excludeId,
  }) {
    final needle = name?.trim().toLowerCase();
    if (needle == null || needle.isEmpty) return null;
    // 1. Exact case-insensitive match.
    for (final a in loggable) {
      if (a.id == excludeId) continue;
      if (a.name.trim().toLowerCase() == needle) return a.id;
    }
    // 2. Unique substring match (e.g. "GCash" → "GCash Main").
    final partial = loggable
        .where((a) =>
            a.id != excludeId &&
            (a.name.trim().toLowerCase().contains(needle) ||
                needle.contains(a.name.trim().toLowerCase())))
        .toList();
    if (partial.length == 1) return partial.first.id;
    return null;
  }

  String? _matchPhotoCategory({
    required String? categoryName,
    required String? categoryHint,
    required String? description,
    required CategoryType expectedType,
    required Map<String, String> learnedDict,
  }) {
    final eligible = _categories.where((c) => c.type == expectedType).toList();
    if (eligible.isEmpty) return null;

    String? findByLabel(String? label) {
      final needle = label?.trim().toLowerCase();
      if (needle == null || needle.isEmpty) return null;
      for (final c in eligible) {
        if (c.name.trim().toLowerCase() == needle) return c.id;
      }
      final partial = eligible
          .where((c) =>
              c.name.trim().toLowerCase().contains(needle) ||
              needle.contains(c.name.trim().toLowerCase()))
          .toList();
      if (partial.length == 1) return partial.first.id;
      return null;
    }

    // 1. Model's exact category choice.
    final direct = findByLabel(categoryName);
    if (direct != null) return direct;

    // 2. User's learned dictionary on description or hint tokens.
    final tokens = <String>[
      if (description != null)
        ...description.toLowerCase().split(RegExp(r'[^a-z0-9]+')),
      if (categoryHint != null)
        ...categoryHint.toLowerCase().split(RegExp(r'[^a-z0-9]+')),
    ];
    for (final token in tokens) {
      if (token.length < 3) continue;
      final mappedId = learnedDict[token];
      if (mappedId != null && eligible.any((c) => c.id == mappedId)) {
        return mappedId;
      }
    }

    // 3. Fallback: match categoryHint directly against category names.
    return findByLabel(categoryHint);
  }

  /// Handles a message the user typed at the assistant.
  ///
  /// Plan 058: the cloud extractor reads the WHOLE message in one call and
  /// returns every transaction in it. That is the primary path. The regex
  /// pipeline below it is the fallback for when the extractor has no transport
  /// (offline, over the daily cap) or its response can't be parsed — it is no
  /// longer allowed to split the message before the model reads it, which is
  /// what dropped context stated once across a list.
  Future<void> sendChatInput(String text, {bool autoResolve = false}) async {
    final isReply = _chatState.phase == ChatPhase.clarifying;

    if (!isReply) {
      // Viewing a past month is a whole-message error that doesn't depend on
      // how the text parses, so it is answered before either path runs.
      if (!isSelectedDateToday) {
        _chatHardError = FinanceParseError.viewingPastDate;
        safeNotify();
        return;
      }
      if (await _tryLocalFastPath(text, autoResolve: autoResolve)) return;
      final extracted = await _extractEntries(text);
      if (extracted != null) {
        await _presentExtraction(extracted, text, autoResolve: autoResolve);
        return;
      }
    }
    await _legacyChatInput(text, autoResolve: autoResolve);
  }

  /// Resolves a single, unambiguous entry locally and instantly, skipping the
  /// model. Returns true when it handled the message.
  ///
  /// Fast means no Bedrock call, NOT no confirmation. The saving here is the
  /// ~1-2s round trip on the most common entry there is ("-500 food gcash");
  /// the confirm card costs nothing and is what keeps a misread from becoming
  /// a saved row. It used to commit on the spot on the grounds that the regex
  /// infers nothing — but it does: a prefix is not an exact name, and the
  /// learned dictionary tolerates a typo. "Charged on BPI Credit Card" resolved
  /// through those to BPI SAVINGS and was filed before the user could see it.
  /// A card the user dismisses in one tap is the cheaper error.
  ///
  /// [autoResolve] surfaces have no review UI (the home-screen quick log, the
  /// widget), so there they still commit directly — that is the contract those
  /// callers are written against.
  ///
  /// Deliberately narrow. Anything the regex is bad at goes to the model:
  ///
  ///  * More than one entry — segmentation is the very thing it gets wrong.
  ///  * Any unresolved field — an inferred category is a guess, and the model
  ///    is better at guessing than the dictionary is.
  ///  * Any hard error — "-500 -300 food gcash" is not a broken message, it is
  ///    two entries the extractor reads fine. Only the fallback path still
  ///    reports it as an error, and only when there is no model to ask.
  Future<bool> _tryLocalFastPath(String text,
      {required bool autoResolve}) async {
    final batch = preparseFinanceBatch(
      input: text,
      categories: _categories,
      accounts: _accounts,
      learnedDict: _financeDict.snapshot(),
    );
    if (batch.hardError != null || batch.isMulti) return false;

    final preparse = batch.segments.first;
    if (preparse.hardError != null || !preparse.isFullyResolved) return false;

    // A new message supersedes leftovers from the previous one, exactly as the
    // other paths do — an abandoned entry must not open its form on top of the
    // one being typed now.
    _chatHardError = null;
    _deferredSegments = const [];
    _queuedFormPrefills = const [];
    _pendingFormPrefill = null;

    // Clean the label now rather than at commit, so the card shows the row the
    // way it will be saved.
    final draft = _withCleanDescription(preparse.toDraft());
    if (autoResolve) {
      await _commitParsed(draft);
      return true;
    }
    _chatState = LedgerChatState(
      phase: ChatPhase.reviewing,
      entries: [ExtractedEntry(txn: draft)],
      draft: draft,
      turns: [LedgerChatTurn(text: text, isUser: true, at: DateTime.now())],
      turnCount: 0,
    );
    safeNotify();
    return true;
  }

  /// Puts regex-resolved [drafts] on the review card, the confirm surface
  /// every other path uses. Labels are cleaned now, so the card shows each row
  /// the way it will be saved.
  void _presentDraftsForReview(List<ParsedTransaction> drafts, String text) {
    final entries = [
      for (final d in drafts) ExtractedEntry(txn: _withCleanDescription(d)),
    ];
    _chatState = LedgerChatState(
      phase: ChatPhase.reviewing,
      entries: entries,
      draft: entries.first.txn,
      turns: [LedgerChatTurn(text: text, isUser: true, at: DateTime.now())],
      turnCount: 0,
    );
    safeNotify();
  }

  /// One extraction call. Returns null when the tier is unavailable or the
  /// response was unreadable — the caller then falls back to the regex path.
  Future<ExtractionResult?> _extractEntries(String text) async {
    final cloud = _cloudAi;
    if (cloud == null) return null;
    _chatHardError = null;
    _chatState = LedgerChatState(
      phase: ChatPhase.classifying,
      turns: [LedgerChatTurn(text: text, isUser: true, at: DateTime.now())],
      turnCount: 0,
    );
    safeNotify();
    try {
      return await cloud.extractFinanceEntries(
        message: text,
        categories: _categories,
        accounts: _accounts,
        learnedMappings: _financeDict.snapshot(),
        categoryNameFor: _categoryNameFor,
      );
    } catch (_) {
      // A transport blow-up is the fallback's cue, not an error to show.
      return null;
    }
  }

  String _categoryNameFor(String categoryId) {
    for (final c in _categories) {
      if (c.id == categoryId) return c.name;
    }
    return '';
  }

  /// Puts the extracted rows on the confirm card.
  ///
  /// Nothing commits here. Even a set of rows with no gaps waits for the user,
  /// because the card is the honesty surface: it is where they see what the
  /// model understood before it becomes money in the ledger.
  Future<void> _presentExtraction(
    ExtractionResult result,
    String rawText, {
    bool autoResolve = false,
  }) async {
    if (result.entries.isEmpty) {
      // Nothing to log. If the model asked something, put that in the
      // conversation; otherwise let the regex path have a try — it may still
      // recognise a shape the model didn't.
      final question = result.unclear;
      if (question == null || question.isEmpty) {
        await _legacyChatInput(rawText, autoResolve: autoResolve);
        return;
      }
      _chatState = _chatState.copyWith(
        phase: ChatPhase.idle,
        unclear: question,
        turns: [
          ..._chatState.turns,
          LedgerChatTurn(text: question, isUser: false, at: DateTime.now()),
        ],
      );
      safeNotify();
      return;
    }

    // One-shot surfaces with no review UI commit what is ready and send the
    // first gap to the prefilled form, as they always have.
    if (autoResolve) {
      await _commitEntries(result.entries.where((e) => e.isReady).toList());
      final leftover = result.entries.where((e) => !e.isReady).toList();
      if (leftover.isNotEmpty) {
        _fallbackToForm(leftover.first.txn, 'Needs more detail.');
      }
      return;
    }

    _chatState = _chatState.copyWith(
      phase: ChatPhase.reviewing,
      entries: result.entries,
      draft: result.entries.first.txn,
      clearLastStep: true,
      clearUnclear: true,
    );
    safeNotify();
  }

  // ── Inline resolution (Plan 058) ──────────────────────────────────────────
  //
  // A missing account or category is answered with a picker, not a question.
  // The old clarify loop spent a Bedrock call and a user turn asking "which
  // account?" on a three-turn budget that dead-ended at the form; a dropdown
  // answers it instantly and for free. These setters are what the card's chips
  // call.

  /// Puts already-bound rows on the review card, with no extractor call.
  ///
  /// The entry point for a caller that has read the message itself — Nudgy's
  /// `logTransactions` tool, which arrives with entries already bound against
  /// the live account and category lists. It commits nothing: the card is
  /// still the confirm surface, so an entry the model got wrong is caught in
  /// exactly the same place as one the extractor got wrong.
  ///
  /// Rows already waiting on the card are kept, and the new ones join them.
  /// One Nudgy turn may call the tool more than once, and each call is told
  /// its rows are on the card — replacing the earlier batch made that untrue
  /// for every call but the last. An identical row is not stacked twice.
  ///
  /// New rows also supersede an error left by an earlier message, exactly as a
  /// newly typed message does. The error card outranks the review card, so a
  /// stale one hid the rows that had just been put there.
  void presentEntriesForReview(List<ExtractedEntry> entries) {
    if (entries.isEmpty) return;
    final waiting = _chatState.phase == ChatPhase.reviewing
        ? _chatState.entries
        : const <ExtractedEntry>[];
    // Compared against the rows already waiting only: two identical charges in
    // one batch ("₱120 coffee, twice") are two real rows.
    final waitingKeys = {for (final e in waiting) _reviewKey(e.txn)};
    final merged = [
      ...waiting,
      for (final e in entries)
        if (!waitingKeys.contains(_reviewKey(e.txn))) e,
    ];
    _chatHardError = null;
    _chatState = _chatState.copyWith(
      phase: ChatPhase.reviewing,
      entries: merged,
      draft: merged.first.txn,
      clearLastStep: true,
      clearUnclear: true,
    );
    safeNotify();
  }

  /// What makes two review rows the same row.
  static String _reviewKey(ParsedTransaction t) => [
        t.type?.name,
        t.amount,
        t.description.trim().toLowerCase(),
        t.accountId,
        t.transferToAccountId,
        t.categoryId,
        t.date?.toIso8601String(),
      ].join('|');

  /// Seeds the review card without a round trip through the extractor, so a
  /// widget test can drive the real presenter rather than a stand-in.
  @visibleForTesting
  void debugSeedReview(List<ExtractedEntry> entries) {
    _chatState = _chatState.copyWith(
      phase: ChatPhase.reviewing,
      entries: entries,
      draft: entries.isEmpty ? const ParsedTransaction() : entries.first.txn,
    );
    safeNotify();
  }

  void _updateEntry(int index, ExtractedEntry Function(ExtractedEntry) f) {
    final entries = _chatState.entries;
    if (index < 0 || index >= entries.length) return;
    final next = [...entries];
    next[index] = f(entries[index]);
    _chatState = _chatState.copyWith(entries: next, draft: next.first.txn);
    safeNotify();
  }

  void setEntryAccount(int index, String accountId) => _updateEntry(
        index,
        (e) =>
            e.resolve(EntryField.account, e.txn.copyWith(accountId: accountId)),
      );

  void setEntryTransferTo(int index, String accountId) => _updateEntry(
        index,
        (e) => e.resolve(EntryField.transferTo,
            e.txn.copyWith(transferToAccountId: accountId)),
      );

  /// Setting a category also settles the direction, since an income category
  /// can only be an inflow and an expense category an outflow.
  void setEntryCategory(int index, String categoryId) =>
      _updateEntry(index, (e) {
        final cat = _categories.where((c) => c.id == categoryId).firstOrNull;
        final type = cat == null
            ? e.txn.type
            : (cat.type == CategoryType.income
                ? TransactionType.inflow
                : TransactionType.outflow);
        return e.copyWith(
          txn: e.txn.copyWith(categoryId: categoryId, type: type),
          missing: {...e.missing}
            ..remove(EntryField.category)
            ..remove(EntryField.type),
        );
      });

  void setEntryAmount(int index, double amount) => _updateEntry(
        index,
        (e) => amount <= 0
            ? e
            : e.resolve(EntryField.amount, e.txn.copyWith(amount: amount)),
      );

  void setEntryDate(int index, DateTime date) =>
      _updateEntry(index, (e) => e.copyWith(txn: e.txn.copyWith(date: date)));

  /// Dropping one row of a multi-entry message. Clearing the last row ends the
  /// review rather than leaving an empty card on screen.
  void removeEntry(int index) {
    final entries = _chatState.entries;
    if (index < 0 || index >= entries.length) return;
    final next = [...entries]..removeAt(index);
    if (next.isEmpty) {
      cancelChat();
      return;
    }
    _chatState = _chatState.copyWith(entries: next, draft: next.first.txn);
    safeNotify();
  }

  /// User tapped "Log all" on the review card.
  ///
  /// Commits every ready row. Rows still holding a gap stay on the card rather
  /// than being dropped, so confirming the good ones never silently loses the
  /// rest — the button is disabled while any gap remains, so in practice this
  /// commits the lot.
  Future<void> confirmEntries() async {
    final entries = _chatState.entries;
    if (entries.isEmpty) return;
    final ready = entries.where((e) => e.isReady).toList();
    if (ready.isEmpty) return;

    final leftover = entries.where((e) => !e.isReady).toList();
    await _commitEntries(ready);

    if (leftover.isNotEmpty) {
      _chatState = _chatState.copyWith(
        phase: ChatPhase.reviewing,
        entries: leftover,
        draft: leftover.first.txn,
      );
      safeNotify();
    }
  }

  /// Commits rows as one user action, then learns from them.
  ///
  /// Each token is learned against ITS OWN row's category — pairing one row's
  /// description with another row's category would persist a mapping the user
  /// never confirmed. Only single-word descriptions are learned: a phrase is a
  /// label for one purchase, not a token worth matching later.
  Future<void> _commitEntries(List<ExtractedEntry> entries) async {
    if (entries.isEmpty) return;
    for (final e in entries) {
      await _commitParsed(e.txn, announce: false);
    }
    for (final e in entries) {
      final categoryId = e.txn.categoryId;
      if (categoryId == null || !e.txn.descriptionIsClean) continue;
      final token = e.txn.description.trim().toLowerCase();
      if (token.isEmpty || token.contains(' ')) continue;
      await _financeDict.learn(token, categoryId);
    }
    _lastCommittedSummary = entries.length == 1
        ? _summaryFor(entries.first.txn)
        : 'Logged ${entries.length} transactions';
    safeNotify();
  }

  /// The pre-058 pipeline: regex split, then one classifier call per fragment.
  /// Reached only when the extractor is unavailable or unreadable, and for
  /// replies inside a clarify conversation it started.
  Future<void> _legacyChatInput(String text, {bool autoResolve = false}) async {
    final isReply = _chatState.phase == ChatPhase.clarifying;
    final viewingPast = !isSelectedDateToday;

    if (!isReply) {
      // Fresh input — preprocess. One message may describe several
      // transactions; a single one is just the length-1 batch.
      final batch = preparseFinanceBatch(
        input: text,
        categories: _categories,
        accounts: _accounts,
        learnedDict: _financeDict.snapshot(),
        viewingPastDate: viewingPast,
      );
      // A brand-new message supersedes any leftovers still queued from a
      // previous one — whether they were waiting on a question or on a form.
      // The pending prefill goes too: left standing, an entry the user walked
      // away from would open its form on top of the next thing they typed.
      _deferredSegments = const [];
      _queuedFormPrefills = const [];
      _pendingFormPrefill = null;
      if (batch.hardError != null) {
        _chatHardError = batch.hardError;
        safeNotify();
        return;
      }
      _chatHardError = null;

      if (batch.isMulti) {
        await _startBatch(batch, text, autoResolve: autoResolve);
        return;
      }

      final preparse = batch.segments.first;
      if (preparse.hardError != null) {
        _chatHardError = preparse.hardError;
        safeNotify();
        return;
      }
      // A fully-resolved parse needs no AI, but it still waits for a tap:
      // this fallback runs when the extractor is unavailable, which is when a
      // regex binding ("BPI Credit Card" → BPI Savings) is likeliest to be
      // wrong. Only a surface with no review UI commits directly. (Plan 065)
      if (preparse.isFullyResolved) {
        if (autoResolve) {
          await _commitParsed(preparse.toDraft());
        } else {
          _presentDraftsForReview([preparse.toDraft()], text);
        }
        return;
      }
      _chatState = _chatState.copyWith(
        phase: ChatPhase.classifying,
        turns: [
          LedgerChatTurn(text: text, isUser: true, at: DateTime.now()),
        ],
        draft: preparse.toDraft(),
        turnCount: 0,
      );
      safeNotify();
      await _runClassifier(preparse, autoResolve: autoResolve);
    } else {
      // Reply turn — append, advance the AI.
      final updatedTurns = [
        ..._chatState.turns,
        LedgerChatTurn(text: text, isUser: true, at: DateTime.now()),
      ];
      _chatState = _chatState.copyWith(
        phase: ChatPhase.classifying,
        turns: updatedTurns,
        turnCount: _chatState.turnCount + 1,
        clearLastStep: true,
      );
      safeNotify();
      // Rebuild a preparse summary from the current draft for the prompt.
      final preparse = PreparseResult(
        rawInput: text,
        amount: _chatState.draft.amount,
        type: _chatState.draft.type,
        accountId: _chatState.draft.accountId,
        transferToAccountId: _chatState.draft.transferToAccountId,
        categoryId: _chatState.draft.categoryId,
      );
      await _runClassifier(preparse, autoResolve: autoResolve);
    }
  }

  /// Handles a message that described more than one transaction.
  ///
  /// Segments the regex+dictionary layer already resolved cost nothing, so when
  /// *every* segment resolved the whole lot commits straight away — the same
  /// rule the single-entry path uses, applied to the list.
  ///
  /// Otherwise each unresolved segment gets its own classifier turn, run
  /// concurrently. One call per segment rather than one call describing the
  /// whole list is deliberate: it reuses the single-transaction prompt and its
  /// entity validation unchanged, so a batch can't degrade into a shape the
  /// response parser has to guess at. Segments the AI couldn't pin down are
  /// carried on [StepResolved.deferred] and handed to the ordinary clarify loop
  /// once the confirmed ones are logged — a batch never blocks on its worst
  /// segment.
  Future<void> _startBatch(
    PreparseBatch batch,
    String rawText, {
    bool autoResolve = false,
  }) async {
    if (batch.allResolved) {
      final drafts = [for (final s in batch.segments) s.toDraft()];
      // The same rule as one entry: resolved is not confirmed. (Plan 065)
      if (autoResolve) {
        await _commitBatch(drafts);
      } else {
        _presentDraftsForReview(drafts, rawText);
      }
      return;
    }

    _chatState = LedgerChatState(
      phase: ChatPhase.classifying,
      turns: [LedgerChatTurn(text: rawText, isUser: true, at: DateTime.now())],
      draft: batch.segments.first.toDraft(),
      turnCount: 0,
    );
    safeNotify();

    // A segment with its own hard error (two amounts, a sign that contradicts
    // its category) can't be fixed by asking a question — it needs a retype —
    // so it never reaches the AI and never joins the clarify queue. It is
    // reported on the confirm card instead, where the user can see it and
    // retype just that entry.
    final askable = batch.unresolved.where((s) => s.hardError == null).toList();
    final malformed =
        batch.unresolved.where((s) => s.hardError != null).toList();
    final steps = await Future.wait(
      askable.map((s) => _classifyOnce(s, rawText)),
    );

    final drafts = <ParsedTransaction>[];
    final deferred = <PreparseResult>[];
    final learnedPairs = <String, String>{};

    // Walk the segments in written order so the confirm card reads like the
    // message, rather than grouping by which layer answered.
    for (final segment in batch.segments) {
      if (segment.hardError != null) continue;
      // Identity lookup: `askable` holds the very instances from
      // `batch.segments`, and PreparseResult has no value equality.
      final i = askable.indexOf(segment);
      if (i < 0) {
        drafts.add(segment.toDraft()); // resolved by the parser alone
        continue;
      }
      final step = steps[i];
      if (step is StepResolved) {
        // Merged onto this segment's own draft, for the same reason the
        // single-entry path merges: the preparser's date/note/debtor/
        // reimbursable findings are not restated by the model.
        final merged = segment.toDraft().mergeWith(step.transaction);
        drafts.add(merged);
        final token = step.learnedToken;
        final categoryId = merged.categoryId;
        // Pair each token with ITS OWN segment's category. Collecting bare
        // tokens and pairing them with the batch's first category would teach
        // the dictionary a mapping the user never confirmed.
        if (token != null && categoryId != null) {
          learnedPairs[token] = categoryId;
        }
      } else {
        deferred.add(segment);
      }
    }

    if (drafts.isEmpty) {
      // Nothing survived. Treat it as the single-entry ambiguous case so the
      // user gets the normal clarify conversation rather than a dead end.
      final first = batch.segments.first;
      _chatState = _chatState.copyWith(draft: first.toDraft());
      await _runClassifier(first, autoResolve: autoResolve);
      // On a one-shot surface _runClassifier has just sent `first` to the form.
      // The rest of the message would otherwise end here, unlogged and unsaid.
      if (autoResolve) {
        _queuedFormPrefills = [
          for (final s in batch.segments.skip(1))
            _withCleanDescription(s.toDraft()),
        ];
        safeNotify();
      }
      return;
    }

    final step = StepResolved.batch(
      transactions: drafts,
      summaryText: _batchSummaryFor(drafts, deferred.length, malformed.length),
      deferred: deferred,
      learnedPairs: learnedPairs,
    );

    // One-shot surfaces (web Quick Add) have no clarify UI, so an unresolved
    // leftover would vanish. Commit what's confirmed, then hand the leftovers
    // to the prefilled form — all of them, in written order. Only the first
    // used to be kept, so "coffee 150 gcash, taxi, lunch" logged the coffee and
    // dropped the lunch without a word.
    if (autoResolve) {
      await _commitBatch(drafts);
      _queueForForm([...deferred, ...malformed]);
      return;
    }

    _chatState = _chatState.copyWith(
      phase: ChatPhase.clarifying,
      lastStep: step,
      draft: drafts.first,
      turns: [
        ..._chatState.turns,
        LedgerChatTurn(
            text: step.summaryText, isUser: false, at: DateTime.now()),
      ],
    );
    safeNotify();
  }

  /// One classifier turn for [segment], independent of the chat transcript.
  /// Used only by the batch path, where segments are resolved side by side.
  Future<ClassifierStep?> _classifyOnce(
      PreparseResult segment, String rawText) async {
    Future<ClassifierStep?> run(AiCoachService svc) =>
        svc.runFinanceClassifierStep(
          conversation: [
            LedgerChatTurn(
                text: segment.rawInput, isUser: true, at: DateTime.now()),
          ],
          preparse: segment,
          categories: _categories,
          accounts: _accounts,
          learnedMappings: _financeDict.snapshot(),
          turnCount: 0,
        );

    final cloud = _cloudAi;
    final onDevice = _ai;
    ClassifierStep? step;
    if (cloud != null) step = await run(cloud);
    if (step == null && onDevice != null && onDevice.isAvailable) {
      step = await run(onDevice);
    }
    return step;
  }

  /// Commits several drafts as one user action, then reports them as one line.
  Future<void> _commitBatch(List<ParsedTransaction> drafts) async {
    final complete = drafts.where((d) => d.isComplete).toList();
    if (complete.isEmpty) {
      if (drafts.isNotEmpty) {
        _fallbackToForm(drafts.first, 'Missing required fields.');
      }
      return;
    }
    for (final draft in complete) {
      await _commitParsed(draft, announce: false);
    }
    _lastCommittedSummary = complete.length == 1
        ? _summaryFor(complete.first)
        : 'Logged ${complete.length} transactions';
    safeNotify();
  }

  String _batchSummaryFor(
    List<ParsedTransaction> drafts,
    int deferredCount,
    int malformedCount,
  ) {
    final lines = [for (final d in drafts) '\u2022 ${_summaryFor(d)}'];
    final parts = <String>['Log these ${drafts.length}?', ...lines];
    if (deferredCount > 0) {
      parts.add('$deferredCount more need${deferredCount == 1 ? 's' : ''} '
          'a detail \u2014 I\'ll ask after.');
    }
    // Malformed entries can't be asked about, so say so here: this is the only
    // place the user learns they didn't log, and it names how many to retype.
    if (malformedCount > 0) {
      parts.add(malformedCount == 1
          ? "1 entry I couldn't read \u2014 retype that one."
          : "$malformedCount entries I couldn't read \u2014 retype those.");
    }
    return parts.join('\n');
  }

  Future<void> _runClassifier(
    PreparseResult preparse, {
    bool autoResolve = false,
  }) async {
    Future<ClassifierStep?> run(AiCoachService svc) =>
        svc.runFinanceClassifierStep(
          conversation: _chatState.turns,
          preparse: preparse,
          categories: _categories,
          accounts: _accounts,
          learnedMappings: _financeDict.snapshot(),
          turnCount: _chatState.turnCount,
        );

    // Tier cascade (per product decision): Bedrock is the default classifier
    // (on by default, no Cloud AI toggle required) whenever it has transport;
    // else the on-device model (which may not be downloaded yet); else the
    // manual form. A null result from a tier — transport error, model not
    // loaded, unparseable output — falls through to the next tier.
    final cloud = _cloudAi;
    final onDevice = _ai;
    ClassifierStep? step;
    if (cloud != null) step = await run(cloud);
    if (step == null && onDevice != null && onDevice.isAvailable) {
      step = await run(onDevice);
    }
    if (step == null) {
      _fallbackToForm(_chatState.draft, 'AI unavailable.');
      return;
    }
    // A resolved step refines the draft; it does not replace it. The clarify and
    // give-up branches already merged, and taking the resolved one wholesale was
    // the odd one out: fields the preparser derived deterministically — the
    // reimbursable flag, a parsed date, a note, the debtor — are not things the
    // model is asked to restate, so overwriting the draft with its answer
    // silently dropped them.
    step = switch (step) {
      StepResolved s when !s.isBatch => StepResolved(
          transaction: _chatState.draft.mergeWith(s.transaction),
          learnedToken: s.learnedToken,
          summaryText: s.summaryText,
        ),
      _ => step,
    };
    _chatState = _chatState.copyWith(
      phase: ChatPhase.clarifying,
      lastStep: step,
      draft: switch (step) {
        StepResolved s => s.transaction,
        StepClarify s => _chatState.draft.mergeWith(s.partialDraft),
        StepGiveUp s => _chatState.draft.mergeWith(s.partialDraft),
      },
      turns: [
        ..._chatState.turns,
        LedgerChatTurn(
          text: switch (step) {
            StepResolved s => s.summaryText,
            StepClarify s => s.question,
            StepGiveUp s => s.reason,
          },
          isUser: false,
          quickReplies: step is StepClarify ? step.quickReplies : null,
          at: DateTime.now(),
        ),
      ],
    );
    if (step is StepGiveUp) {
      _fallbackToForm(_chatState.draft, step.reason);
      return;
    }
    // One-shot surfaces (web Quick Add) have no clarify UI: commit a confident
    // resolve straight away, and hand an ambiguous one to the prefilled form.
    if (autoResolve) {
      if (step is StepResolved) {
        await confirmResolved();
      } else {
        _fallbackToForm(_chatState.draft, 'Needs more detail.');
      }
      return;
    }
    safeNotify();
  }

  /// User tapped "Yes" on the resolving turn — commit + learn + reset.
  ///
  /// Commits every transaction the step carries, which is one in the ordinary
  /// case and several when the message described a list. Any segment the AI
  /// couldn't resolve is then handed to the clarify loop, so confirming the
  /// good ones never silently drops the rest.
  Future<void> confirmResolved() async {
    final step = _chatState.lastStep;
    if (step is! StepResolved) return;

    final deferred = step.deferred;
    if (step.isBatch) {
      await _commitBatch(step.transactions);
    } else {
      await _commitParsed(step.transaction);
    }
    for (final pair in step.learnedPairs.entries) {
      await _financeDict.learn(pair.key, pair.value);
    }
    // Queue this step's leftovers behind anything already waiting, then take
    // the next one. _commitBatch/_commitParsed reset the chat to idle, so each
    // leftover gets a clean conversation of its own.
    if (deferred.isNotEmpty) {
      _deferredSegments = [..._deferredSegments, ...deferred];
    }
    await _advanceDeferred();
  }

  /// Starts a clarify conversation for the next queued segment of a
  /// multi-transaction message, if any. No-op when the queue is empty.
  Future<bool> _advanceDeferred() async {
    // Only clarifiable segments are ever queued (malformed ones are reported on
    // the confirm card instead), but skip any that slipped through rather than
    // stalling the queue on one that can't be asked about.
    final queue = _deferredSegments.where((s) => s.hardError == null).toList();
    if (queue.isEmpty) {
      _deferredSegments = const [];
      return false;
    }
    final next = queue.first;
    _deferredSegments = queue.skip(1).toList();
    _chatHardError = null;
    _chatState = LedgerChatState(
      phase: ChatPhase.classifying,
      turns: [
        LedgerChatTurn(text: next.rawInput, isUser: true, at: DateTime.now()),
      ],
      draft: next.toDraft(),
      turnCount: 0,
    );
    safeNotify();
    await _runClassifier(next);
    return true;
  }

  /// User tapped "Edit" — close drawer and surface a draft for the form to
  /// read on its next open. [pendingFormPrefill] is consumed by the view.
  void editResolved() {
    final step = _chatState.lastStep;
    final draft = step is StepResolved ? step.transaction : _chatState.draft;
    _pendingFormPrefill = draft;
    _chatState = const LedgerChatState.idle();
    // Editing takes the user into the form, away from the conversation, so any
    // queued leftovers are abandoned rather than fired at an absent chat.
    _deferredSegments = const [];
    _queuedFormPrefills = const [];
    safeNotify();
  }

  /// User tapped Cancel — drop conversation, clear input. No commit, no learn.
  /// Also drops any queued leftovers from a multi-transaction message: cancel
  /// means cancel the message, not just the segment on screen.
  void cancelChat() {
    _chatState = const LedgerChatState.idle();
    _chatHardError = null;
    _pendingFormPrefill = null;
    _deferredSegments = const [];
    _queuedFormPrefills = const [];
    safeNotify();
  }

  /// Called by the view after it consumes [pendingFormPrefill].
  void consumeFormPrefill() {
    if (_pendingFormPrefill == null) return;
    _pendingFormPrefill = null;
    safeNotify();
  }

  void clearChatHardError() {
    if (_chatHardError == null) return;
    _chatHardError = null;
    safeNotify();
  }

  void clearLastCommittedSummary() {
    if (_lastCommittedSummary == null) return;
    _lastCommittedSummary = null;
    _lastCommitSnappedFromMonth = null;
    safeNotify();
  }

  /// View calls this when the app backgrounds. We record the timestamp so
  /// [notifyAppResumed] can decide whether to reset the in-flight conversation.
  void notifyAppPaused() {
    _pausedAt = DateTime.now();
  }

  /// Resets the chat state when the app has been backgrounded longer than
  /// [_staleConversationThreshold]. Ledger entries should be deliberate —
  /// resuming a half-typed conversation an hour later is worse than starting
  /// fresh.
  void notifyAppResumed() {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (pausedAt == null) return;
    if (_chatState.phase == ChatPhase.idle) return;
    if (DateTime.now().difference(pausedAt) > _staleConversationThreshold) {
      _chatState = const LedgerChatState.idle();
      _deferredSegments = const [];
      _queuedFormPrefills = const [];
      safeNotify();
    }
  }

  /// Same calendar day, ignoring time of day.
  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  bool get isSelectedDateToday {
    final d = _selectedDate;
    if (d == null) return true;
    final now = DateTime.now();
    return d.year == now.year && d.month == now.month && d.day == now.day;
  }

  /// [announce] false suppresses the per-transaction toast summary so a batch
  /// commit can report once ("Logged 3 transactions") instead of flashing a
  /// separate confirmation for every entry.
  Future<void> _commitParsed(ParsedTransaction draft,
      {bool announce = true}) async {
    if (!draft.isComplete) {
      _fallbackToForm(draft, 'Missing required fields.');
      return;
    }
    // A date named in the message wins; otherwise "now", as chat always did.
    // The time-of-day is kept for today's entries so same-day ordering still
    // reflects when you logged; a back-dated entry lands at midday, which keeps
    // it clear of both day boundaries whatever the reader's timezone.
    final now = DateTime.now();
    final parsed = draft.date;
    final date = parsed == null
        ? now
        : (_isSameDay(parsed, now)
            ? now
            : DateTime(parsed.year, parsed.month, parsed.day, 12));
    final note = draft.note?.trim();
    // The AI classifier writes a clean, meaningful label — use it as-is. Only
    // raw chat input needs the extraction tokens (amount/account/…) stripped.
    final description = draft.descriptionIsClean
        ? _truncateDescription(draft.description)
        : _truncateDescription(_cleanDescription(draft));
    if (draft.type == TransactionType.transfer) {
      await addTransfer(
        fromAccountId: draft.accountId!,
        toAccountId: draft.transferToAccountId!,
        amount: draft.amount!,
        description: description,
        date: date,
        note: (note == null || note.isEmpty) ? null : note,
      );
    } else if (draft.reimbursable && draft.type == TransactionType.outflow) {
      // Chat suggested a reimbursable expense — log it as one (spawns the
      // linked receivable). A payback date is only set when the message named
      // one behind a payback cue; otherwise null keeps the form's "ASAP"
      // default. Reversible via edit either way.
      final owedBy = draft.owedBy?.trim();
      await addReimbursableExpense(
        TransactionRecord(
          id: _generateId(),
          date: date,
          accountId: draft.accountId!,
          categoryId: draft.categoryId!,
          amount: draft.amount!,
          type: TransactionType.outflow,
          description: description,
          note: (note == null || note.isEmpty) ? null : note,
          month: toMonthKey(date),
          reimbursable: true,
          reimbursementReceivableId: _generateId(),
          owedBy: (owedBy == null || owedBy.isEmpty) ? null : owedBy,
        ),
        expectedReimbursementDate: draft.expectedReimbursementDate,
      );
    } else {
      await addTransaction(TransactionRecord(
        id: _generateId(),
        date: date,
        accountId: draft.accountId!,
        categoryId: draft.categoryId!,
        amount: draft.amount!,
        type: draft.type!,
        description: description,
        note: (note == null || note.isEmpty) ? null : note,
        month: toMonthKey(date),
      ));
    }
    if (announce) _lastCommittedSummary = _summaryFor(draft);
    _chatState = const LedgerChatState.idle();
    _chatHardError = null;
    // Snap the ledger to the month the entry actually landed in, if the user is
    // reading a different one, so the new row is visible instead of silently
    // landing off-screen (the toast fired but no row appeared). With dates now
    // parseable from the text, that month is the entry's — not necessarily this
    // one: "500 food gcash yesterday" on the 1st belongs to last month.
    final nowKey = toMonthKey(date);
    final snappedFrom = _selectedMonth;
    _lastCommitSnappedFromMonth = null;
    if (_selectedMonth != nowKey) {
      _selectedMonth = nowKey;
      _selectedDate = null; // clear any day filter so the new row isn't hidden
      _monthScope?.setMonth(nowKey);
      // Record the jump so the view can say so. Moving the user's reading
      // position without a word is what made this feel like a glitch.
      _lastCommitSnappedFromMonth = snappedFrom;
    }
    // A search the entry doesn't match would hide it the same way: end it,
    // so the row the toast announced is on screen. The phone's search field
    // follows the cleared query.
    if (isSearching) clearSearch();
    safeNotify();
  }

  String _summaryFor(ParsedTransaction draft) {
    final accountName = _accounts
        .where((a) => a.id == draft.accountId)
        .map((a) => a.name)
        .firstOrNull;
    final categoryName = _categories
        .where((c) => c.id == draft.categoryId)
        .map((c) => c.name)
        .firstOrNull;
    if (draft.type == TransactionType.transfer) {
      final toName = _accounts
          .where((a) => a.id == draft.transferToAccountId)
          .map((a) => a.name)
          .firstOrNull;
      return 'Transferred ₱${draft.amount!.toStringAsFixed(0)} '
          '${accountName ?? '?'} → ${toName ?? '?'}';
    }
    final verb = draft.type == TransactionType.inflow ? 'Received' : 'Logged';
    return '$verb ₱${draft.amount!.toStringAsFixed(0)} → '
        '${categoryName ?? '?'} (${accountName ?? '?'})';
  }

  /// Hands [leftovers] to the form: the first becomes [pendingFormPrefill], the
  /// rest wait their turn. No-op on an empty list, so the caller needn't guard.
  void _queueForForm(List<PreparseResult> leftovers) {
    if (leftovers.isEmpty) return;
    _queuedFormPrefills = [
      for (final s in leftovers.skip(1)) _withCleanDescription(s.toDraft()),
    ];
    _fallbackToForm(leftovers.first.toDraft(), 'Needs more detail.');
  }

  /// Pops the next queued leftover for a one-shot surface to open the form
  /// with, or null when the queue is empty. The view calls this after each
  /// prefilled form closes; abandoning the flow means simply not calling it,
  /// and the next message clears whatever is left.
  ParsedTransaction? takeNextFormPrefill() {
    if (_queuedFormPrefills.isEmpty) return null;
    final next = _queuedFormPrefills.first;
    _queuedFormPrefills = _queuedFormPrefills.skip(1).toList();
    safeNotify();
    return next;
  }

  /// Falls back to the form prefilled with the partial draft, clears chat.
  ///
  /// The draft's description is still the raw message at this point — that is
  /// what `PreparseResult.toDraft` puts there — so it is cleaned on the way in.
  /// Only the commit path used to clean it, which left the form showing
  /// "207 lunch at alturas maya credit card" in a Description field sitting
  /// right beside the Amount and Account fields holding those very values.
  void _fallbackToForm(ParsedTransaction draft, String reason) {
    _pendingFormPrefill = _withCleanDescription(draft);
    _chatState = const LedgerChatState.idle();
    safeNotify();
  }

  /// [draft] with its description reduced to what the user actually described.
  /// A draft the AI wrote already carries a clean label, so it is left alone.
  ParsedTransaction _withCleanDescription(ParsedTransaction draft) {
    if (draft.descriptionIsClean || draft.description.isEmpty) return draft;
    return draft.copyWith(
      description: _truncateDescription(_cleanDescription(draft)),
      descriptionIsClean: true,
    );
  }

  /// Longest description chat will store. The manual form is uncapped, but a
  /// chat description is derived from free text that can run to 500 characters,
  /// so some ceiling is needed. 120 fits every realistic entry.
  static const _maxDescriptionLength = 120;

  /// Caps the description, cutting on a word boundary and marking the cut.
  ///
  /// The old 60-character hard slice was silent and mid-word: a long entry lost
  /// its tail with nothing to say so had happened. An ellipsis makes the
  /// truncation visible in the ledger row, which is the difference between a
  /// shortened label and a corrupted one.
  String _truncateDescription(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length <= _maxDescriptionLength) return trimmed;
    final cut = trimmed.substring(0, _maxDescriptionLength);
    final lastSpace = cut.lastIndexOf(' ');
    // Only honour a word boundary that isn't hacking the label in half.
    final body = lastSpace > _maxDescriptionLength * 0.6
        ? cut.substring(0, lastSpace)
        : cut;
    return '${body.trimRight()}…';
  }

  /// Strips the parsed amount, account name(s), and parser connector/verb words
  /// out of the raw input so the stored description is just what the user
  /// actually described (e.g. "-500 jollibee gcash" → "jollibee"). Falls back to
  /// the category name when nothing descriptive remains.
  String _cleanDescription(ParsedTransaction draft) {
    // A label the user typed themselves is the label. Nothing below should
    // touch it: the connector-word pass alone would turn `title "Hotel to
    // Pier"` into "Hotel Pier".
    final titled = chatDescriptionTitle(draft.description);
    if (titled != null) return titled;

    // Drop the spans the preparser already turned into a note and a date, so
    // the label doesn't repeat fields the transaction now carries structurally.
    var s = chatDescriptionSource(
      rawInput: draft.description.trim(),
      accounts: _accounts,
    );
    if (s.isEmpty) return s;

    // Amount token (optional ₱/p prefix, optional sign, thousands commas).
    s = s.replaceAll(
      RegExp(r'(?<=^|\s)[₱p]?[+-]?\d[\d,]*(?:\.\d+)?(?=\s|$)',
          caseSensitive: false),
      ' ',
    );

    // Account names for both legs (case-insensitive, handles multi-word names).
    for (final id in [draft.accountId, draft.transferToAccountId]) {
      if (id == null) continue;
      final name =
          _accounts.where((a) => a.id == id).map((a) => a.name).firstOrNull;
      if (name != null && name.trim().isNotEmpty) {
        s = s.replaceAll(
            RegExp(RegExp.escape(name), caseSensitive: false), ' ');
      }
    }

    // Parser connector / verb words that carry no description meaning. The
    // payback phrasing goes too: it is why the entry is reimbursable, which the
    // toggle already records, so leaving it in made labels like
    // "jana she'll pay me back".
    s = s.replaceAll(
      RegExp(r'\b(?:from|to|transfer|paid|pay|settle)\b', caseSensitive: false),
      ' ',
    );
    s = s.replaceAll(
      RegExp(
        r"(?:i'?ll\s+|she'?ll\s+|he'?ll\s+|they'?ll\s+|will\s+|gonna\s+)?"
        r'(?:pay|pays|paying)\s+(?:me\s+)?back'
        r'|paid\s+(?:me\s+)?back|payback|owes?\s+me'
        // Stemmed and bounded. `reimbursed?` matched the "reimburse" inside
        // "Reimburseable" and left the "able" behind, so a perfectly ordinary
        // message was filed as "Log able by Alphaus on .".
        r'|\breimburs\w*\b',
        caseSensitive: false,
      ),
      ' ',
    );
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();

    if (s.isEmpty) {
      final cat = _categories
          .where((c) => c.id == draft.categoryId)
          .map((c) => c.name)
          .firstOrNull;
      return cat ?? '';
    }
    return s;
  }

  /// Returns the id of the reserved transfer category, lazily creating and
  /// persisting it the first time a transfer is recorded. The category is
  /// system-owned: hidden from every picker/breakdown (it is neither expense
  /// nor income) and protected from deletion while transfers reference it.
  Future<String> _ensureTransferCategory() async {
    final existing =
        _categories.where((c) => c.type == CategoryType.transfer).firstOrNull;
    if (existing != null) return existing.id;
    final category = FinanceCategory.transfer();
    _categories = [..._categories, category];
    await _storage.saveFinanceCategories(_categories);
    return category.id;
  }

  // --- Private helpers ---

  String _generateId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(9999)}';

  bool _hasTransactionToday() {
    final today = DateTime.now();
    return _allTransactions.any((t) =>
        t.date.year == today.year &&
        t.date.month == today.month &&
        t.date.day == today.day);
  }

  void _applyBalanceDelta(String accountId, double amount, TransactionType type,
      {bool isInstallment = false}) {
    if (isInstallment) return;
    // Sub-accounts share the same real-world money as their parent, so any
    // transaction-driven delta on a sub also moves the parent. Transfers
    // between a parent and its own sub net to zero on the parent (re-tagging),
    // while external inflows/outflows on a sub correctly hit both accounts.
    final account = _accounts.where((a) => a.id == accountId).firstOrNull;
    final parentId = account?.parentAccountId;
    // Asset accounts: inflow raises the balance, outflow lowers it.
    // Liability accounts (credit card / credit line / BNPL): balance = debt
    // owed, so the sign inverts — spending (outflow) raises the debt and paying
    // it down (inflow) lowers it. This matches the user's mental model and keeps
    // net-worth math correct. Liabilities are always top-level (no parent) and
    // sub-accounts are always assets, so deriving the sign from this account
    // also yields the right delta for its parent leg.
    final base = type == TransactionType.inflow ? amount : -amount;
    final delta = (account?.isLiability ?? false) ? -base : base;

    _accounts = [
      for (final a in _accounts)
        if (a.id == accountId)
          a.copyWith(balance: a.balance + delta)
        else if (parentId != null && a.id == parentId)
          a.copyWith(balance: a.balance + delta)
        else
          a,
    ];
    _stampFundedGoals();
  }

  /// XP for fully funding a savings goal. Sized against the other Treasury
  /// award (50 for clearing a month of bills) — months of setting money aside
  /// is at least that.
  static const int _kGoalFundedXp = 50;

  /// Records the moment a goal first reaches its target, and pays out for it.
  ///
  /// Hangs off [_applyBalanceDelta] because that is the single choke point every
  /// balance change flows through, so no funding route can miss it. The rule
  /// itself lives in `goal_lifecycle.dart`, shared with the dashboard presenter.
  ///
  /// The award needs no `_awardedXpKeys` bookkeeping: the stamp is write-once
  /// per cycle, so "newly stamped" already means "not paid for yet". Restarting
  /// a goal clears the stamp and can earn it again, which is correct — that is
  /// a second goal reached, not the same one re-counted.
  void _stampFundedGoals() {
    final now = DateTime.now();
    final before = {
      for (final a in _accounts)
        if (a.goalFundedAt != null) a.id,
    };
    _accounts = [for (final a in _accounts) stampIfFunded(a, now)];
    final newlyFunded = _accounts
        .where((a) => a.goalFundedAt != null && !before.contains(a.id))
        .length;
    if (newlyFunded > 0) {
      // ignore: unawaited_futures
      _stats.addXp(_kGoalFundedXp * newlyFunded);
    }
  }

  void _reverseBalanceDelta(
      String accountId, double amount, TransactionType type,
      {bool isInstallment = false}) {
    if (isInstallment) return;
    _applyBalanceDelta(
      accountId,
      amount,
      type == TransactionType.inflow
          ? TransactionType.outflow
          : TransactionType.inflow,
    );
  }

  Future<void> _saveAll() async {
    await Future.wait([
      _storage.saveTransactions(_allTransactions),
      _storage.saveAccounts(_accounts),
    ]);
  }

  List<TransactionRecord> _transactionsIn(String month) =>
      _allTransactions.where((t) => t.month == month).toList();

  List<TransactionRecord> get _filteredTransactions {
    final inMonth = _transactionsIn(_selectedMonth);

    if (_selectedAccountIds.isNotEmpty) {
      return inMonth
          .where((t) => _selectedAccountIds.contains(t.accountId))
          .toList();
    }

    // All-accounts view: show every transaction, including BOTH transfer legs
    // (outflow on the source account and inflow on the destination account) so
    // the destination's increase is visible. Income/expense totals still
    // exclude transfer legs via transferGroupId == null guards in the summary
    // getters, so this does not affect those figures.
    return inMonth;
  }
}
