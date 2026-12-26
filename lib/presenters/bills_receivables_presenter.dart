import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/budgeted_expense.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/installment.dart';
import 'package:intermittent_fasting/models/finance/receivable.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/presenters/installment_presenter.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/presenters/stats_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_month_scope.dart';
import 'package:intermittent_fasting/services/notification_service.dart';
import 'package:intermittent_fasting/services/storage_service.dart';
import 'package:intermittent_fasting/utils/credit_cycle.dart';
import 'package:intermittent_fasting/utils/credit_statement_breakdown.dart';
import 'package:intermittent_fasting/utils/finance_format.dart';
import 'package:intermittent_fasting/utils/installment_receivables.dart';
import 'package:intermittent_fasting/utils/safe_notifier.dart';
import 'package:intermittent_fasting/utils/statement_card_view.dart';
import 'package:intermittent_fasting/utils/recurring_series.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lifecycle status of a bill relative to today — drives the web status badge
/// so the view never computes due-date conditionals in `build` (Rule 1).
enum BillStatus { paid, overdue, dueSoon, unpaid }

/// Outcome of a batch action: how many rows it changed, and how many it had to
/// leave alone (already settled, or a payment the ledger refuses). Views report
/// both, so a partly-applied batch never reads as a clean success.
typedef BatchResult = ({int applied, int skipped});

/// The obligation type behind one "Coming up" timeline row — drives the row's
/// accent dot and the sheet the view routes its action to.
enum ComingUpKind { bill, receivable, budgeted, installment }

/// One receivable row of the installment form's review step (Plan 067): what
/// saving the plan does to that month's receivable.
class InstallmentReceivablePreviewRow {
  /// "Feb 2027".
  final String month;

  /// "₱1,250.00".
  final String amount;

  /// "New", "Updated", "No change", "Received · kept" or "Removed".
  final String status;

  /// True for a receivable the save deletes.
  final bool isRemoval;

  const InstallmentReceivablePreviewRow({
    required this.month,
    required this.amount,
    required this.status,
    required this.isRemoval,
  });
}

/// The receivables section of the installment form's review step.
class InstallmentReceivablePreview {
  /// "Receivables from Papa", or "Receivables to remove" when the plan is no
  /// longer for someone else.
  final String title;

  /// "12 new" / "3 updated · 1 removed · 2 received, kept".
  final String summary;
  final List<InstallmentReceivablePreviewRow> rows;

  const InstallmentReceivablePreview({
    required this.title,
    required this.summary,
    required this.rows,
  });
}

/// One entry in the unified "Coming up" timeline — a pure value type merged
/// across bills, receivables, budgeted expenses, and installments so the view
/// renders the timeline without doing the merge/sort/slice in `build` (Rule 1).
///
/// Carries no Flutter types (keeping the presenter UI-free); [source] holds the
/// originating model (Bill/Receivable/BudgetedExpense/Installment) so the view
/// can route the row's tap back to the right existing sheet.
class ComingUpItem {
  final ComingUpKind kind;
  final String name;
  final double amount;

  /// True for money coming *in* (receivables) — the view renders a `+` and the
  /// success color; false for outflows (bills, set-asides, installments).
  final bool isInflow;

  /// Due/expected date when the item has one (bills, dated receivables); null
  /// for undated items (set-asides, installments), which sort to the end.
  final DateTime? date;

  /// Pre-formatted date/relation label, e.g. "Jun 28 · 3 days",
  /// "ASAP · incoming", "This month".
  final String dateLabel;

  /// The originating model, so the view can resolve the row's action.
  final Object source;

  const ComingUpItem({
    required this.kind,
    required this.name,
    required this.amount,
    required this.isInflow,
    required this.date,
    required this.dateLabel,
    required this.source,
  });
}

/// One account's share of what is still due this month — a row of
/// [BillsReceivablesPresenter.fundingBreakdown]. A null [account] is the
/// bucket for items with no account set.
typedef FundingRow = ({
  FinancialAccount? account,
  double billsDue,
  double setAsides,
  double total,
  int count,
});

/// How a "This month" summary line is colored; the view maps it to a theme
/// color so the presenter stays UI-free.
enum BillsSummaryTone { neutral, warning, positive }

/// One line of [BillsReceivablesPresenter.monthSummaryLines].
typedef BillsSummaryLine = ({
  String label,
  String value,
  String sub,
  BillsSummaryTone tone,
});

class BillsReceivablesPresenter extends ChangeNotifier with SafeNotifier {
  BillsReceivablesPresenter(
    StorageService storage,
    LedgerPresenter ledger,
    StatsPresenter stats, {
    NotificationService? notifications,
    TreasuryMonthScope? monthScope,
    DateTime Function()? clock,
    InstallmentPresenter? installments,
  })  : _storage = storage,
        _ledger = ledger,
        _stats = stats,
        _installments = installments,
        _monthScope = monthScope,
        _clock = clock ?? DateTime.now,
        _notifications = notifications ?? NotificationService() {
    if (monthScope != null) {
      _selectedMonth = monthScope.month;
      monthScope.addListener(_adoptScopeMonth);
    }
    // Receivables live here, so let the ledger delegate reimbursement-receivable
    // create/delete back to this presenter (keeps the in-memory list
    // authoritative instead of racing direct storage writes).
    _ledger.onSpawnReimbursementReceivable = createReimbursementReceivable;
    _ledger.onDeleteReimbursementReceivable = deleteReceivable;
    _ledger.onUpdateReimbursementReceivable = updateReimbursementReceivable;
    _ledger.reimbursementReceivableExpectedDateResolver =
        reimbursementReceivableExpectedDate;
    // Statement payment progress is read off the ledger (rule 8): a payment
    // logged there — from any page — settles the statement it pays.
    _ledger.addListener(_onLedgerChanged);
    // A plan bought for someone else owns one receivable per month here, so
    // its receivables follow the plans (rule 8) — whichever page saved them.
    installments?.addListener(_onInstallmentsChanged);
  }

  final StorageService _storage;
  final LedgerPresenter _ledger;
  final StatsPresenter _stats;
  final NotificationService _notifications;
  final InstallmentPresenter? _installments;

  /// "Now" for the credit-statement paths (generation, reconciliation, due
  /// reminders) and the `createdAt` stamp on new rows. Injected so tests can
  /// pin a date; [DateTime.now] otherwise.
  final DateTime Function() _clock;

  /// Shared "month being read" across the Treasury tabs; null when unshared.
  final TreasuryMonthScope? _monthScope;

  /// Another tab moved the shared month — follow it. [setMonth] is async
  /// (it regenerates recurring bills and credit statements for the new month),
  /// so this kicks it off and lets the resulting notify refresh the view.
  void _adoptScopeMonth() {
    final month = _monthScope?.month;
    if (month == null || month == _selectedMonth) return;
    unawaited(setMonth(month));
  }

  @override
  void dispose() {
    _monthScope?.removeListener(_adoptScopeMonth);
    _ledger.removeListener(_onLedgerChanged);
    _installments?.removeListener(_onInstallmentsChanged);
    super.dispose();
  }

  /// True once [load] has read the bills — before that there is nothing to
  /// reconcile against the ledger, and an empty list must not be saved.
  bool _billsLoaded = false;

  /// The ledger changed (a payment, an edit, a deleted transfer): re-derive
  /// every open credit statement's paid state from it, and persist only when
  /// something actually moved.
  void _onLedgerChanged() {
    if (!_billsLoaded || _ledger.isLoading) return;
    if (_installmentChargesPending) {
      // A statement run skipped billing installments while the ledger loaded;
      // now that it has, finish the job (it re-derives progress itself).
      _installmentChargesPending = false;
      unawaited(_autoGenerateCreditStatements().then((_) => safeNotify()));
      return;
    }
    // An edit to a line inside an open statement's cycle moves its amount
    // (the card's balance at close), so the amount follows before progress.
    final amountsMoved = _refreshStatementAmounts();
    if (!_refreshStatementProgress() && !amountsMoved) return;
    safeNotify();
    unawaited(_storage.saveBills(_allBills));
    unawaited(_syncCreditDueReminders());
  }

  /// Runs after every mutation of this presenter's own state.
  ///
  /// It used to also reload the dashboard and the budget presenter — a push
  /// that each new mutation had to remember, and that re-read storage for data
  /// the budget already receives live from the ledger. Both now subscribe
  /// instead (the dashboard's `_syncFromBills`), so all that remains
  /// is the reimbursement hand-off below, which stays a push because the ledger
  /// sits *below* this presenter and subscribing upward would be a cycle.
  Future<void> _notifyDependents() async {
    _syncReimbursementsToLedger();
    // Paying, unpaying, editing or deleting a statement changes what (if
    // anything) is due on the card, so the one-shot due reminder follows.
    await _syncCreditDueReminders();
  }

  /// Pushes the set of still-outstanding reimbursement receivables to the
  /// ledger so its "owed to you" total is sourced from authoritative receivable
  /// state (existence + received flag) rather than guessed from inflow legs.
  /// A reimbursement receivable drops out of the set the moment it's received,
  /// so paybacks recorded with or without a ledger entry both clear the owed.
  void _syncReimbursementsToLedger() {
    _ledger.setOutstandingReimbursementIds({
      for (final r in _allReceivables)
        if (r.receivableType == ReceivableType.reimbursement && !r.isReceived)
          r.id,
    });
  }

  String _selectedMonth = toMonthKey(DateTime.now());
  List<Bill> _allBills = [];
  List<Receivable> _allReceivables = [];
  List<BudgetedExpense> _allExpenses = [];

  /// Persisted one-time-XP-award guards (see [StorageService.keyAwardedXpKeys]).
  /// Without this, the all-bills-paid +50 XP was re-awardable via unpay/re-pay
  /// (or by adding one more bill and paying it).
  final Set<String> _awardedXpKeys = {};
  bool _awardedXpLoaded = false;

  /// Persisted dismissed auto-statement keys ("accountId|dueMonth").
  /// Prevents deleted auto-statements from regenerating on page reload.
  final Set<String> _dismissedAutoStatementKeys = {};

  /// Cached global bills-reminder preference (see load) — gates whether a bill's
  /// per-bill reminder is actually scheduled.
  bool _billsReminderEnabled = true;

  // ─── Public state ────────────────────────────────────────────────────────────

  String get selectedMonth => _selectedMonth;

  // ─── Delegate getters for sheets ─────────────────────────────────────────────

  List<FinancialAccount> get accounts => _ledger.accounts;
  List<FinanceCategory> get categories => _ledger.categories;

  /// The category for [id], or null when unknown — lets a bill/receivable card
  /// resolve its icon and color from the linked category without scanning the
  /// list in `build`.
  FinanceCategory? categoryById(String id) =>
      _ledger.categories.where((c) => c.id == id).firstOrNull;

  /// The palette slot a category's swatch falls back to when its own color is
  /// the legacy near-white default (see `resolveSliceColor`): its position among
  /// the categories of the same type — the slot `categoryColorAt` would have
  /// handed it at creation.
  ///
  /// Keyed to the category, never to the row. Cards used to pass their list
  /// index, so two entries sharing a category could draw different colors purely
  /// from where they sat, and every color shifted when the list re-sorted.
  int categoryPaletteSlot(String categoryId) {
    final category = categoryById(categoryId);
    if (category == null) return 0;
    final slot = _ledger.categories
        .where((c) => c.type == category.type)
        .toList()
        .indexWhere((c) => c.id == categoryId);
    return slot < 0 ? 0 : slot;
  }

  // ─── Bill getters ────────────────────────────────────────────────────────────

  /// Bills for the selected month, ordered unpaid-first then by due day, so the
  /// actionable items rise to the top and paid bills sink to the bottom.
  List<Bill> get bills => billsIn(_selectedMonth);

  /// [bills] for any [month], in the same order, so a reader can ask about a
  /// month the tab is not showing without paging it there.
  List<Bill> billsIn(String month) =>
      _allBills.where((b) => b.month == month).toList()
        ..sort((a, b) {
          if (a.isPaid != b.isPaid) return a.isPaid ? 1 : -1;
          final byDue = a.dueDay.compareTo(b.dueDay);
          return byDue != 0 ? byDue : a.name.compareTo(b.name);
        });

  /// Every stored bill regardless of month — this presenter owns them.
  ///
  /// Exposed, like [allReceivables] and [allBudgetedExpenses], so presenters
  /// that report on bills can mirror the in-memory list off a notify rather
  /// than keeping a private copy only their own `load()` refreshed. Also what
  /// assertions across month boundaries (e.g. statement due-month filing) need.
  List<Bill> get allBills => List.unmodifiable(_allBills);

  /// Deprecated alias for [allBills], kept so existing tests keep reading.
  @visibleForTesting
  List<Bill> get allBillsForTest => allBills;

  /// Every stored receivable regardless of month — this presenter owns them.
  List<Receivable> get allReceivables => List.unmodifiable(_allReceivables);

  /// Every stored budgeted expense regardless of month — this presenter owns
  /// them.
  List<BudgetedExpense> get allBudgetedExpenses =>
      List.unmodifiable(_allExpenses);

  double get totalBillsAmount => bills.fold(0.0, (sum, b) => sum + b.amount);

  double get totalBillsPaid => totalBillsPaidIn(_selectedMonth);

  /// [totalBillsPaid] for any [month].
  double totalBillsPaidIn(String month) => billsIn(month)
      .where((b) => b.isPaid)
      .fold(0.0, (sum, b) => sum + (b.paidAmount ?? b.amount));

  /// Still owed across the month's unpaid bills. A partly paid credit
  /// statement counts only what is left on it.
  double get totalBillsPending => totalBillsPendingIn(_selectedMonth);

  /// [totalBillsPending] for any [month].
  double totalBillsPendingIn(String month) => billsIn(month)
      .where((b) => !b.isPaid)
      .fold(0.0, (sum, b) => sum + _unpaidPortion(b));

  double _unpaidPortion(Bill b) => b.billType == BillType.creditCard
      ? creditStatementRemaining(b)
      : b.amount;

  /// What [markBillsPaid] pays on [bill] when no amount is given for it: its
  /// full amount, less anything already paid toward a credit statement.
  double unpaidPortionOf(Bill bill) => _unpaidPortion(bill);

  double get totalNextMonth {
    final billsNm = _allBills
        .where((b) => b.month == _selectedMonth)
        .fold(0.0, (sum, b) => sum + (b.nextMonthAmount ?? 0.0));
    final receivablesNm = _allReceivables
        .where((r) => r.month == _selectedMonth)
        .fold(0.0, (sum, r) => sum + (r.nextMonthAmount ?? 0.0));
    final expensesNm = _allExpenses
        .where((e) => e.month == _selectedMonth)
        .fold(0.0, (sum, e) => sum + (e.nextMonthAmount ?? 0.0));
    return billsNm + receivablesNm + expensesNm;
  }

  // ─── Due-soon hero (Nudgr redesign) ───────────────────────────────────────────

  /// The soonest-due unpaid bill in the selected month, or null when none is
  /// unpaid. [bills] is already ordered unpaid-first then by due day, so the
  /// first unpaid entry is the most imminent.
  Bill? get imminentUnpaidBill => bills.where((b) => !b.isPaid).firstOrNull;

  /// [bill]'s due date, derived from its month + dueDay. The due day is clamped
  /// to the month length (day 31 in a 30-day month), and a malformed month key
  /// falls back to the current year/month.
  DateTime billDueDate(Bill bill) {
    final now = DateTime.now();
    final parts = bill.month.split('-');
    final year = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? now.year;
    final mon = int.tryParse(parts.length > 1 ? parts[1] : '') ?? now.month;
    final lastDay = DateTime(year, mon + 1, 0).day;
    return DateTime(year, mon, bill.dueDay.clamp(1, lastDay));
  }

  /// Whole days until [bill]'s due date relative to today. Negative when
  /// overdue. The bill's own month is honoured so a past-month unpaid bill reads
  /// as overdue and a future-month one as far off.
  ///
  /// Reads the injected clock, so tests can pin which bills are due soon.
  int billDaysUntilDue(Bill bill) {
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    return billDueDate(bill).difference(today).inDays;
  }

  /// Due-status descriptor for the bills hero: a human label, whether the bill
  /// is overdue, and whether it is imminent (due within 3 days or overdue).
  ({String label, bool overdue, bool imminent}) billDueInfo(Bill bill) {
    final d = billDaysUntilDue(bill);
    if (d < 0) {
      final n = -d;
      return (
        label: n == 1 ? 'Overdue by 1 day' : 'Overdue by $n days',
        overdue: true,
        imminent: true,
      );
    }
    final label = d == 0
        ? 'Due today'
        : d == 1
            ? 'Due tomorrow'
            : 'Due in $d days';
    return (label: label, overdue: false, imminent: d <= 3);
  }

  /// Every unpaid bill that is overdue or due within a week, soonest-first — the
  /// data behind the swipeable due-soon stack at the top of the Bills tab. Empty
  /// when nothing is imminent, so the stack renders nothing.
  List<Bill> get imminentUnpaidBills =>
      bills.where((b) => !b.isPaid && billDaysUntilDue(b) <= 7).toList()
        ..sort((a, b) => billDaysUntilDue(a).compareTo(billDaysUntilDue(b)));

  // ─── Bills tab groups (Plan 071 Phase 6) ──────────────────────────────────────
  //
  // The Bills tab lists each bill once: the due-soon ones at the top of
  // Upcoming, the rest below them, and paid bills on their own tab. The most
  // imminent one is also spotlighted in the hero above the tabs, but it stays
  // in "Due soon" so its row actions (Mark unpaid, items, delete, batch
  // select) are always reachable. Web v2 reads the same lists.

  /// The one bill the Bills hero spotlights: the first of
  /// [imminentUnpaidBills]. Null when nothing is overdue or due within a week.
  Bill? get heroBill => imminentUnpaidBills.firstOrNull;

  /// Every overdue or due-within-a-week bill, soonest first — the "Due soon"
  /// group at the top of the mobile Upcoming tab. Includes [heroBill]: the
  /// hero card offers only Mark paid and Edit, so the bill's full row (and
  /// batch selection) lives here too, as on web v2.
  List<Bill> get unpaidDueSoon => imminentUnpaidBills;

  /// Unpaid bills due more than a week out, by due day — "Later this month".
  List<Bill> get unpaidLater {
    final soon = {for (final b in imminentUnpaidBills) b.id};
    return bills.where((b) => !b.isPaid && !soon.contains(b.id)).toList();
  }

  /// Every unpaid bill in Upcoming order: [unpaidDueSoon] ([heroBill]
  /// included) first, then [unpaidLater]. What the Upcoming tab lists on
  /// mobile and web v2.
  List<Bill> get unpaidBills => [...unpaidDueSoon, ...unpaidLater];

  /// The month's paid bills, by due day.
  List<Bill> get paidBills => bills.where((b) => b.isPaid).toList();

  /// What is still to move into this month's unfunded set-asides.
  double get setAsidePendingTotal => budgetedExpenses
      .where((e) => !e.isPaid)
      .fold(0.0, (s, e) => s + e.allocatedAmount);

  /// How many of this month's set-asides are still unfunded.
  int get setAsidePendingCount =>
      budgetedExpenses.where((e) => !e.isPaid).length;

  /// The row count of each Bills tab, mobile and web v2. Each one is the
  /// length of the list that tab shows: Upcoming is [unpaidBills] (the hero
  /// bill included, since it is listed in "Due soon" too), Paid is
  /// [paidBills].
  ///
  /// Installments live in their own presenter, so it is passed in, the same
  /// way [comingUpItems] takes it.
  ({int upcoming, int setAsides, int receivables, int installments, int paid})
      tabCounts(InstallmentPresenter installments) => (
            upcoming: unpaidBills.length,
            setAsides: budgetedExpenses.length,
            receivables: receivables.length,
            installments: installments.dueThisMonth.length,
            paid: paidBills.length,
          );

  /// What the Upcoming tab says when it has no rows. The hero bill is listed
  /// in Upcoming too, so an empty tab means no unpaid bill at all.
  String get upcomingEmptyMessage => 'No bills due. You are all caught up.';

  // ─── "This month" summary (mobile Bills tab) ──────────────────────────────────

  /// One line of the collapsible "This month" card on the mobile Bills tab:
  /// a label, the formatted figure, a short count line and a tone the view
  /// maps to a theme color.
  List<BillsSummaryLine> monthSummaryLines(InstallmentPresenter installments) {
    final unpaid = unpaidBills.length;
    final paid = paidBills.length;
    final pendingIn = pendingReceivables.length;
    final receivedIn = receivedReceivables.length;
    final toFund = setAsidePendingCount;
    final plans = installments.dueThisMonth.length;
    return [
      (
        label: 'Pending',
        value: formatPeso(totalBillsPending),
        sub: '$unpaid unpaid',
        tone: totalBillsPending > 0
            ? BillsSummaryTone.warning
            : BillsSummaryTone.neutral,
      ),
      (
        label: 'Paid',
        value: formatPeso(totalBillsPaid),
        sub: '$paid settled',
        tone: BillsSummaryTone.positive,
      ),
      (
        label: 'To receive',
        value: '+${formatPeso(totalReceivablesPending)}',
        sub: [
          '$pendingIn pending',
          if (receivedIn > 0) '$receivedIn received',
        ].join(' · '),
        tone: BillsSummaryTone.positive,
      ),
      (
        label: 'Set-asides to fund',
        value: formatPeso(setAsidePendingTotal),
        sub: '$toFund to fund',
        tone: setAsidePendingTotal > 0
            ? BillsSummaryTone.warning
            : BillsSummaryTone.neutral,
      ),
      (
        label: 'Installments',
        value: formatPeso(installments.totalDueThisMonth),
        sub: '$plans ${_plural(plans, 'plan')} due',
        tone: BillsSummaryTone.neutral,
      ),
    ];
  }

  /// The collapsed "This month" header line: what is due and what is coming
  /// in.
  String get monthSummaryHeadline => '${formatPeso(totalBillsPending)} due · '
      '+${formatPeso(totalReceivablesPending)} to receive';

  /// The detail line under a "By account" row: item count, the bills and
  /// set-asides behind the total, and a flag when no account is set. Shared
  /// by mobile and web v2.
  String fundingRowDetail(FundingRow row) => [
        '${row.count} ${_plural(row.count, 'item')}',
        if (row.billsDue > 0) '${formatPeso(row.billsDue)} bills',
        if (row.setAsides > 0) '${formatPeso(row.setAsides)} set-asides',
        if (row.account == null) 'no account set',
      ].join(' · ');

  static String _plural(int count, String noun) =>
      count == 1 ? noun : '${noun}s';

  // ─── Coming up (unified timeline) ─────────────────────────────────────────────

  /// The next few things across every obligation type, merged into one
  /// timeline: unpaid bills, un-received receivables, unpaid budgeted expenses,
  /// and due-but-unpaid installments. Sorted soonest-first with undated items
  /// (set-asides, installments) last, capped at five. Installments live in a
  /// separate presenter, so it is passed in rather than injected. The whole
  /// merge/sort/slice lives here so the view never computes it in `build`.
  ///
  /// An installment on a card with a billing cycle gets no row of its own: its
  /// month is billed onto the card when the statement closes, so it is already
  /// inside that statement's row — listing it again showed the same money
  /// twice. Only a plan on a card without statements is listed separately.
  ///
  /// [month] reads another month without paging the tab there.
  List<ComingUpItem> comingUpItems(InstallmentPresenter installments,
      {String? month}) {
    final m = month ?? _selectedMonth;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final items = <ComingUpItem>[];

    for (final b in billsIn(m).where((b) => !b.isPaid)) {
      final due = billDueDate(b);
      items.add(ComingUpItem(
        kind: ComingUpKind.bill,
        name: b.name,
        amount: b.amount,
        isInflow: false,
        date: due,
        dateLabel: _comingUpBillLabel(due.difference(today).inDays, due),
        source: b,
      ));
    }
    for (final r in receivablesIn(m).where((r) => !r.isReceived)) {
      final d = r.expectedDate;
      items.add(ComingUpItem(
        kind: ComingUpKind.receivable,
        name: r.name,
        amount: r.amount,
        isInflow: true,
        date: d,
        dateLabel: d == null
            ? 'ASAP · incoming'
            : '${DateFormat('MMM d').format(d)} · incoming',
        source: r,
      ));
    }
    for (final e in budgetedExpensesIn(m).where((e) => !e.isPaid)) {
      items.add(ComingUpItem(
        kind: ComingUpKind.budgeted,
        name: e.name,
        amount: e.allocatedAmount,
        isInflow: false,
        date: null,
        dateLabel: 'Set aside',
        source: e,
      ));
    }
    for (final i in installments
        .dueIn(m)
        .where((i) => installments.canMarkPaid(i, month: m))) {
      final due = installments.dueDate(i, month: m);
      items.add(ComingUpItem(
        kind: ComingUpKind.installment,
        name: i.name,
        amount: i.monthlyAmount,
        isInflow: false,
        date: due,
        dateLabel: due != null
            ? _comingUpBillLabel(due.difference(today).inDays, due)
            : 'This month',
        source: i,
      ));
    }

    // Dated items first, ascending; undated (set-asides, installments) last so
    // concrete due dates lead the timeline.
    items.sort((a, b) {
      if (a.date == null && b.date == null) return 0;
      if (a.date == null) return 1;
      if (b.date == null) return -1;
      return a.date!.compareTo(b.date!);
    });
    return items.take(5).toList();
  }

  /// Short "MMM d · <relation>" label for a coming-up bill row.
  String _comingUpBillLabel(int days, DateTime due) {
    final md = DateFormat('MMM d').format(due);
    if (days < 0) return '$md · overdue';
    if (days == 0) return '$md · today';
    if (days == 1) return '$md · tomorrow';
    return '$md · $days days';
  }

  // ─── Receivable getters ───────────────────────────────────────────────────────

  /// Receivables for the selected month, in display order:
  ///
  /// 1. still-owed before received — settled entries sink to the bottom;
  /// 2. the user's own arrangement ([Receivable.sortIndex]) when they have
  ///    dragged the list, so grouping by who owes you survives a reload. An
  ///    entry added after a reorder has no rank yet and lands after the ranked
  ///    ones;
  /// 3. otherwise "ASAP" (no expected date) first, then by expected **day**;
  /// 4. name, so equal days read alphabetically.
  ///
  /// Step 3 compares calendar days, not raw timestamps: `expectedDate` used to
  /// carry the time of day it was picked, so several entries all labelled
  /// "exp Aug 4" sorted by an invisible time and looked shuffled.
  List<Receivable> get receivables => receivablesIn(_selectedMonth);

  /// [receivables] for any [month], in the same order.
  List<Receivable> receivablesIn(String month) =>
      _allReceivables.where((r) => r.month == month).toList()
        ..sort((a, b) {
          if (a.isReceived != b.isReceived) return a.isReceived ? 1 : -1;
          final ai = a.sortIndex;
          final bi = b.sortIndex;
          if (ai != null || bi != null) {
            if (ai == null) return 1;
            if (bi == null) return -1;
            if (ai != bi) return ai.compareTo(bi);
          }
          final ad = a.expectedDate;
          final bd = b.expectedDate;
          if (ad == null && bd == null) return a.name.compareTo(b.name);
          if (ad == null) return -1;
          if (bd == null) return 1;
          final byDay = _dayOnly(ad).compareTo(_dayOnly(bd));
          return byDay != 0 ? byDay : a.name.compareTo(b.name);
        });

  /// [date] with its time of day dropped. Local to the presenter so ordering
  /// stays UI-free (`DateUtils` lives in material).
  static DateTime _dayOnly(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  /// The still-owed slice of [receivables] — the part the Bills tab lets you
  /// drag. Settled entries are excluded so a manual arrangement can never fight
  /// the received-sinks-to-the-bottom rule.
  List<Receivable> get pendingReceivables =>
      receivables.where((r) => !r.isReceived).toList();

  /// The settled slice of [receivables], kept in display order after the
  /// pending ones.
  List<Receivable> get receivedReceivables =>
      receivables.where((r) => r.isReceived).toList();

  /// True when the selected month carries a hand-set arrangement — the cue for
  /// offering "Reset order".
  bool get hasManualReceivableOrder =>
      receivables.any((r) => r.sortIndex != null);

  /// Moves the pending receivable at [oldIndex] to [newIndex] — both indices into
  /// [pendingReceivables], already corrected for the dragged row's removal (the
  /// `onReorderItem` contract) — and stamps every pending entry of the month with
  /// its new rank, so the arrangement is total and survives a reload.
  Future<void> reorderPendingReceivables(int oldIndex, int newIndex) async {
    final ordered = pendingReceivables;
    if (oldIndex < 0 || oldIndex >= ordered.length) return;
    final target = newIndex.clamp(0, ordered.length - 1);
    if (target == oldIndex) return;
    ordered.insert(target, ordered.removeAt(oldIndex));

    final ranks = {for (var i = 0; i < ordered.length; i++) ordered[i].id: i};
    _allReceivables = [
      for (final r in _allReceivables)
        ranks.containsKey(r.id) ? r.copyWith(sortIndex: ranks[r.id]) : r,
    ];
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
  }

  /// Drops the selected month's manual arrangement, returning it to the
  /// automatic expected-date order.
  Future<void> resetReceivableOrder() async {
    final month = _selectedMonth;
    if (!_allReceivables.any((r) => r.month == month && r.sortIndex != null)) {
      return;
    }
    _allReceivables = [
      for (final r in _allReceivables)
        r.month == month ? r.copyWith(sortIndex: null) : r,
    ];
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
  }

  double get totalReceivablesAmount =>
      receivables.fold(0.0, (sum, r) => sum + r.amount);

  double get totalReceived => totalReceivedIn(_selectedMonth);

  /// [totalReceived] for any [month].
  double totalReceivedIn(String month) => receivablesIn(month)
      .where((r) => r.isReceived)
      .fold(0.0, (sum, r) => sum + (r.receivedAmount ?? r.amount));

  /// Outstanding (not-yet-received) receivable amount for the selected month —
  /// the web KPI strip's "Pending receivables".
  double get totalReceivablesPending =>
      totalReceivablesPendingIn(_selectedMonth);

  /// [totalReceivablesPending] for any [month].
  double totalReceivablesPendingIn(String month) => receivablesIn(month)
      .where((r) => !r.isReceived)
      .fold(0.0, (s, r) => s + r.amount);

  // ─── Web helpers (Plan 050-C) ─────────────────────────────────────────────────

  /// Human-readable account name for [accountId] (e.g. the bill's funding
  /// account), or null when unset/unknown. Keeps account lookups out of `build`.
  String? accountName(String? accountId) {
    if (accountId == null) return null;
    final match = accounts.where((a) => a.id == accountId).firstOrNull;
    return match?.name;
  }

  /// Money still to move *into* each funding account this month: the sum of
  /// still-due bills paid from it plus still-unfunded set-asides assigned to it.
  /// This answers "how much do I need to have in Maya to cover what's coming?"
  ///
  /// Buckets by [Bill.accountId] / [BudgetedExpense.accountId]; items with no
  /// assigned account fall into a single trailing `account == null` bucket.
  /// Sorted by descending total, with the unassigned bucket always last. All
  /// aggregation lives here so the view can render without doing math. (Rule 1)
  List<FundingRow> fundingBreakdown() {
    // key: accountId or '' for unassigned → mutable running totals.
    final bills = <String, double>{};
    final setAsides = <String, double>{};
    final counts = <String, int>{};

    for (final b in this.bills.where((b) => !b.isPaid)) {
      final key = b.accountId ?? '';
      bills[key] = (bills[key] ?? 0) + b.amount;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    for (final e in budgetedExpenses.where((e) => !e.isPaid)) {
      final key = e.accountId ?? '';
      setAsides[key] = (setAsides[key] ?? 0) + e.allocatedAmount;
      counts[key] = (counts[key] ?? 0) + 1;
    }

    final keys = {...bills.keys, ...setAsides.keys};
    final rows = [
      for (final key in keys)
        (
          account: key.isEmpty
              ? null
              : accounts.where((a) => a.id == key).firstOrNull,
          billsDue: bills[key] ?? 0,
          setAsides: setAsides[key] ?? 0,
          total: (bills[key] ?? 0) + (setAsides[key] ?? 0),
          count: counts[key] ?? 0,
        ),
    ];

    // Largest obligation first; the unassigned bucket (null account) sinks to
    // the bottom regardless of size so real accounts lead.
    rows.sort((a, b) {
      if ((a.account == null) != (b.account == null)) {
        return a.account == null ? 1 : -1;
      }
      return b.total.compareTo(a.total);
    });
    return rows;
  }

  /// Lifecycle status of a bill relative to today, used to drive the web status
  /// badge without conditionals in `build`.
  BillStatus billStatus(Bill bill) {
    if (bill.isPaid) return BillStatus.paid;
    final now = DateTime.now();
    final dueDay = bill.dueDay.clamp(1, 28);
    // Only compare day-of-month against today for the current month — past or
    // future months have no meaningful "overdue/due-soon" relative to now.
    if (bill.month == toMonthKey(now)) {
      if (now.day > dueDay) return BillStatus.overdue;
      if (dueDay - now.day <= 5) return BillStatus.dueSoon;
    }
    return BillStatus.unpaid;
  }

  // ─── Budgeted Expense getters ─────────────────────────────────────────────────

  /// Budgeted expenses for the selected month, ordered unpaid-first. These have
  /// no due day, so the secondary sort is alphabetical by name.
  List<BudgetedExpense> get budgetedExpenses =>
      budgetedExpensesIn(_selectedMonth);

  /// [budgetedExpenses] for any [month], in the same order.
  List<BudgetedExpense> budgetedExpensesIn(String month) =>
      _allExpenses.where((e) => e.month == month).toList()
        ..sort((a, b) {
          if (a.isPaid != b.isPaid) return a.isPaid ? 1 : -1;
          return a.name.compareTo(b.name);
        });

  // ─── Which month an entry belongs to ──────────────────────────────────────────
  //
  // Every list on the Bills tab is filtered by the stored `month`, so that key
  // has to follow when the entry actually happens — a bill's due date, a
  // receivable's expected date, a set-aside's chosen month. The forms used to
  // freeze it to the month that happened to be open, so a receivable created
  // in November for a December payout (or moved there later) showed
  // "exp Dec 15" while sitting in November's list forever.

  /// The month a receivable lives in: its expected date's month, or
  /// [asapMonth] when it has no set date ("ASAP").
  String receivableMonthFor({
    required DateTime? expectedDate,
    required String asapMonth,
  }) =>
      expectedDate != null ? toMonthKey(expectedDate) : asapMonth;

  /// Day [day] of [month], clamped to the month's length (the 31st in a
  /// 30-day month lands on the 30th).
  DateTime dateInMonth(String month, int day) => _dateInMonth(month, day);

  /// The date a new entry in [month] starts on: today when [month] is the
  /// current month, else the 1st — so adding while browsing December files the
  /// entry in December, not under today's date in November.
  DateTime defaultDateIn(String month) {
    final now = _clock();
    if (month == toMonthKey(now)) return DateTime(now.year, now.month, now.day);
    return _dateInMonth(month, 1);
  }

  /// The months a month picker offers: a year back to two years ahead of
  /// today, plus [including] and the open month when they fall outside it.
  List<String> monthChoices({required String including}) {
    var m = toMonthKey(_clock());
    for (var i = 0; i < 12; i++) {
      m = previousMonth(m);
    }
    final out = <String>{including, _selectedMonth};
    for (var i = 0; i <= 36; i++) {
      out.add(m);
      m = nextMonth(m);
    }
    return out.toList()..sort();
  }

  /// "Receivable saved to December 2026" when an entry was saved into a month
  /// other than the one on screen — the cue that it left the list — else null.
  String? savedElsewhereMessage(String month, String noun) =>
      month == _selectedMonth ? null : '$noun saved to ${monthLabel(month)}';

  // ─── Month navigation ─────────────────────────────────────────────────────────

  Future<void> setMonth(String month) async {
    _selectedMonth = month;
    _monthScope?.setMonth(month); // keep Ledger/Budget/Installments in step
    await _autoGenerateRecurringIfNeeded(month);
    // Re-run close-date detection so navigating into the current real month
    // (e.g., day 1 of a new month) sees the statement without requiring a
    // full reload.
    await _autoGenerateCreditStatements();
    await _syncCreditDueReminders();
    safeNotify();
  }

  // ─── Load ─────────────────────────────────────────────────────────────────────

  Future<void> load() async {
    _allBills = await _storage.loadBills();
    _allReceivables = await _storage.loadReceivables();
    _allExpenses = await _storage.loadBudgetedExpenses();
    _billsLoaded = true;
    // Plans read before this point had nothing to compare against yet.
    _onInstallmentsChanged();
    _awardedXpKeys
      ..clear()
      ..addAll(await _storage.loadAwardedXpKeys());
    _awardedXpLoaded = true;
    _dismissedAutoStatementKeys
      ..clear()
      ..addAll(await _storage.loadDismissedStatementKeys());

    // Join pre-existing recurring rows into series before anything reads them,
    // so a long-standing user's months can be propagated across too.
    await _backfillSeriesIds();

    // One-time removal of stale future-month credit-card statement copies the
    // recurring auto-copy used to proliferate before it excluded credit cards.
    await _cleanupFutureRecurringCreditStatements();

    // Schedule or cancel monthly bills reminder based on user preferences.
    final prefs = await _storage.loadNotificationPreferences();
    _billsReminderEnabled = prefs.billsReminderEnabled;
    if (prefs.billsReminderEnabled && _allBills.isNotEmpty) {
      await _notifications.scheduleBillsReminder(prefs.billsReminderDayOfMonth);
    } else {
      await _notifications.cancelBillsReminder();
    }

    // Snapshot closed credit statements into bills, reconcile paid-off cards,
    // and (re)schedule per-account due-date reminders. The one-time relocation
    // of mis-filed shifted-card statements must run first or the generator
    // would duplicate them under the corrected due month.
    await _migrateShiftedStatementDueMonths();
    await _autoGenerateCreditStatements();
    await _syncCreditDueReminders(prefs.billsReminderEnabled);

    // Make the ledger's "owed to you" total authoritative from the moment
    // receivables are loaded, not just after the next mutation.
    _syncReimbursementsToLedger();

    safeNotify();
  }

  bool _isAutoStatement(Bill b) => b.isAutoStatement;

  /// SharedPreferences flag gating the one-time cleanup below so it runs once
  /// (on the upgrade that shipped the fix) and never deletes a recurring
  /// credit-card bill a user might deliberately create in a future month later.
  static const String _kFutureRecurringCcCleanupDone =
      'bills.cleanup.future_recurring_cc_v1';

  /// Removes the stale future-month credit-card statement copies left behind by
  /// the old recurring auto-copy (which proliferated a frozen amount onto every
  /// future month). Scoped tightly to avoid touching anything the user acted on:
  /// only future-month, recurring, credit-card, unpaid, un-transacted bills.
  /// Runs at most once; safely no-ops in tests where SharedPreferences is absent.
  Future<void> _cleanupFutureRecurringCreditStatements() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_kFutureRecurringCcCleanupDone) ?? false) return;
      final currentMonth = toMonthKey(DateTime.now());
      final before = _allBills.length;
      _allBills = _allBills
          .where((b) => !(b.billType == BillType.creditCard &&
              b.isRecurring &&
              !b.isPaid &&
              b.transactionId == null &&
              b.month.compareTo(currentMonth) > 0))
          .toList();
      if (_allBills.length != before) {
        await _storage.saveBills(_allBills);
      }
      await prefs.setBool(_kFutureRecurringCcCleanupDone, true);
    } catch (e) {
      debugPrint('BillsReceivablesPresenter: CC cleanup skipped: $e');
    }
  }

  /// SharedPreferences flag gating the one-time relocation below.
  static const String _kShiftedStatementMonthMigrationDone =
      'bills.migration.shifted_cc_statement_month_v1';

  /// One-time migration for cards whose payment-due day is on/before the
  /// statement day ("shifted" cards, e.g. closes the 15th / due the 4th).
  /// Before the due-month fix, their auto-statements were filed under the
  /// cycle month, so a statement created on close day instantly showed as
  /// overdue even though it's due next month. Relocate unpaid, un-transacted
  /// auto-statements one month forward (their true due month); paid or
  /// transacted statements are records the user acted on and stay put — the
  /// generator's legacy guard recognises them at the old location. Without
  /// this, the fixed generator would create a duplicate next-month statement
  /// alongside the mis-filed one.
  Future<void> _migrateShiftedStatementDueMonths() async {
    if (_ledger.isLoading) return; // accounts unknown — retry next load
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_kShiftedStatementMonthMigrationDone) ?? false) return;

      var changed = false;
      final currentMonthKey = toMonthKey(_clock());
      // Fixed-day accounts only. A days-after-close account postdates the
      // due-month fix, so none of its statements were ever mis-filed — and its
      // due day says nothing about which month the payment falls in.
      final shiftedAccounts = _ledger.accounts.where((a) =>
          a.isLiability &&
          a.statementDay != null &&
          a.paymentDueDay != null &&
          a.dueDaysAfterStatement == null &&
          a.paymentDueDay!.clamp(1, 28) <= a.statementDay!.clamp(1, 28));
      for (final a in shiftedAccounts) {
        // Only current-or-past months: a future-month statement can only have
        // been filed by the fixed generator (already at its due month), so it
        // must never move — this also keeps the migration harmless if the
        // flag is ever lost (fresh device restoring synced bills). Newest
        // first so a bill never finds its target month transiently occupied
        // by the not-yet-moved bill of the following cycle.
        final toMove = _allBills
            .where((b) =>
                _isAutoStatement(b) &&
                b.accountId == a.id &&
                !b.isPaid &&
                b.transactionId == null &&
                b.month.compareTo(currentMonthKey) <= 0)
            .toList()
          ..sort((x, y) => y.month.compareTo(x.month));
        for (final b in toMove) {
          final target = nextMonth(b.month);
          final occupied = _allBills.any(
              (o) => o.id != b.id && o.accountId == a.id && o.month == target);
          if (occupied) continue;
          _allBills = [
            for (final x in _allBills)
              x.id == b.id ? x.copyWith(month: target) : x
          ];
          changed = true;
        }
      }
      if (changed) await _storage.saveBills(_allBills);
      await prefs.setBool(_kShiftedStatementMonthMigrationDone, true);
    } catch (e) {
      debugPrint('BillsReceivablesPresenter: statement month migration '
          'skipped: $e');
    }
  }

  // ─── Bill CRUD ────────────────────────────────────────────────────────────────

  /// Adds [bill]. When it recurs and [applyToFuture] is set, it is also seeded
  /// into every later month that already holds bills — those months are skipped
  /// by [_autoGenerateRecurringBills], which only seeds a month that is still
  /// empty, so without this a bill added today would silently never appear in a
  /// future month the user had already opened.
  Future<void> addBill(Bill bill, {bool applyToFuture = false}) async {
    final seeded = _withBillSeries(
        bill.createdAt != null ? bill : bill.copyWith(createdAt: _clock()));
    // Adding a recurring bill straight into an unvisited future month would
    // mark that month as seeded and block last month's recurring bills from
    // copying in later; carry them in first so nothing is lost.
    if (seeded.isRecurring) {
      _seedRecurringBillsInMemory(seeded.month,
          excludeSeriesId: seeded.seriesId);
    }
    _allBills = [..._allBills, seeded];
    final spread = applyToFuture
        ? _propagateBillToFuture(seeded)
        : (rewritten: <Bill>[], removedIds: <String>[]);
    safeNotify();
    await _storage.saveBills(_allBills);
    await _syncBillReminder(seeded);
    for (final b in spread.rewritten) {
      await _syncBillReminder(b);
    }
    await _notifyDependents();
  }

  /// Saves [bill]. When [applyToFuture] is set, the same change is written
  /// across every later month of its series that is still unsettled — the fix
  /// for an edit that used to stop at the month it was made in, leaving already
  /// generated future months frozen at the amount they were seeded with.
  ///
  /// Turning recurrence *off* with [applyToFuture] set removes those future
  /// copies instead of rewriting them: they exist only because the bill
  /// recurred, and the user has just said it no longer does.
  Future<void> updateBill(Bill bill, {bool applyToFuture = false}) async {
    final previous = _allBills.where((b) => b.id == bill.id).firstOrNull;
    // An edit never changes when the bill was created. The forms build a fresh
    // Bill, so the stored stamp is carried over here.
    final saved = _withBillSeries(
        previous == null ? bill : bill.copyWith(createdAt: previous.createdAt),
        previous: previous);
    if (saved.isRecurring) {
      _seedRecurringBillsInMemory(saved.month, excludeSeriesId: saved.seriesId);
    }
    _allBills = [for (final b in _allBills) b.id == saved.id ? saved : b];
    // Moving a bill to another month is a move, not a series edit: spreading
    // it forward from its new month would rewrite (or double up) copies the
    // user never touched.
    final moved = previous != null && previous.month != saved.month;
    final spread = applyToFuture && !moved
        ? _propagateBillToFuture(saved)
        : (rewritten: <Bill>[], removedIds: <String>[]);
    safeNotify();
    await _storage.saveBills(_allBills);
    await _syncBillReminder(saved);
    // A rewritten row may carry a new name, due day or lead time, so its
    // pending reminder is restated rather than left describing the old bill.
    for (final b in spread.rewritten) {
      await _syncBillReminder(b);
    }
    for (final id in spread.removedIds) {
      await _notifications.cancelBillReminder(id);
    }
    await _notifyDependents();
  }

  /// The generated statement that [bill] looks like a hand-keyed copy of: same
  /// card, same month, still unpaid and un-transacted. Null when there is
  /// nothing to reconcile — including when [bill] is itself that statement, or
  /// is not a credit-card bill at all (a bill merely payable FROM the card is
  /// not a copy of its statement).
  ///
  /// Surfaced so the View can offer the swap as a choice at save time. The
  /// auto-generation pass deliberately no longer removes anything the user made
  /// a bill for: it runs on app open, where a deleted row for money still owed
  /// can be neither noticed nor undone. A paid or transacted statement is
  /// authoritative and never offered.
  Bill? redundantAutoStatementFor(Bill bill) {
    final accountId = bill.accountId;
    if (accountId == null ||
        bill.billType != BillType.creditCard ||
        bill.isAutoStatement) {
      return null;
    }
    return _allBills
        .where((b) =>
            b.id != bill.id &&
            _isAutoStatement(b) &&
            !b.isPaid &&
            b.transactionId == null &&
            b.accountId == accountId &&
            b.month == bill.month)
        .firstOrNull;
  }

  /// Deletes [id]. With [applyToFuture] set, the unsettled later months of the
  /// same series go with it and the series stops recurring, so ending a
  /// subscription doesn't leave its already generated future copies behind as
  /// phantom obligations — or seed fresh ones.
  Future<void> deleteBill(String id, {bool applyToFuture = false}) async {
    final target = _allBills.where((b) => b.id == id).firstOrNull;
    final alsoRemove = applyToFuture && target != null
        ? futureSeriesBills(target).map((b) => b.id).toSet()
        : const <String>{};
    // Removing the rows is only half of ending a series. The auto-copy pass
    // seeds an empty month from the previous month's *recurring* rows, so the
    // earlier months left standing would put the deleted bill straight back the
    // next time the user paged into one of the months just cleared — the
    // "I have to delete it again every month" loop. Clearing the flag on what
    // survives is what actually stops it.
    final endedSeries = applyToFuture ? target?.seriesId : null;
    if (target != null &&
        _isAutoStatement(target) &&
        target.accountId != null) {
      _dismissedAutoStatementKeys.add('${target.accountId}|${target.month}');
      await _storage.saveDismissedStatementKeys(_dismissedAutoStatementKeys);
    }
    _allBills = _allBills
        .where((b) => b.id != id && !alsoRemove.contains(b.id))
        .map((b) => endedSeries != null && b.seriesId == endedSeries
            ? b.copyWith(isRecurring: false)
            : b)
        .toList();
    safeNotify();
    await _storage.saveBills(_allBills);
    await _notifications.cancelBillReminder(id);
    for (final removed in alsoRemove) {
      await _notifications.cancelBillReminder(removed);
    }
    await _notifyDependents();
  }

  /// Schedules or cancels a bill's per-bill "remind me N days before" reminder.
  /// Scheduled only for an unpaid bill that has a lead time and while the global
  /// bills-reminder preference is on; otherwise the reminder is cancelled.
  Future<void> _syncBillReminder(Bill bill) async {
    if (bill.reminderDaysBefore != null &&
        !bill.isPaid &&
        _billsReminderEnabled) {
      await _notifications.scheduleBillReminder(
        billId: bill.id,
        billName: bill.name,
        dueDate: billDueDate(bill),
        daysBefore: bill.reminderDaysBefore!,
      );
    } else {
      await _notifications.cancelBillReminder(bill.id);
    }
  }

  /// Marks [billId] paid. When [recordInLedger] is true (default) this also
  /// debits [accountId] via a ledger transaction (or a transfer for credit-card
  /// statements). Pass `recordInLedger: false` when the user already logged the
  /// expense in the ledger manually — the bill is still flagged paid, but no
  /// transaction is created and no account is touched (so [accountId] is
  /// optional and ignored in that case).
  Future<void> markBillPaid(
    String billId, {
    required double paidAmount,
    String? accountId,
    DateTime? paidDate,
    bool recordInLedger = true,
  }) async {
    final bill = _allBills.firstWhere((b) => b.id == billId);
    await _applyBillPayment(
      bill,
      paidAmount: paidAmount,
      accountId: accountId,
      paidDate: paidDate,
      recordInLedger: recordInLedger,
    );
    safeNotify();
    await _storage.saveBills(_allBills);
    // A paid bill needs no reminder; a statement paid only in part keeps it.
    final settled = _allBills.where((b) => b.id == billId).firstOrNull;
    if (settled == null || settled.isPaid) {
      await _notifications.cancelBillReminder(bill.id);
    } else {
      await _syncBillReminder(settled);
    }
    await _checkAllBillsPaidXp();
    await _notifyDependents();
  }

  /// Settles one bill in memory: writes the ledger entry (when asked) and flips
  /// the bill to paid. Deliberately does NOT save, notify, or fan out — the
  /// caller does that once, so settling ten bills in a batch costs one write
  /// instead of ten. Throws [ArgumentError] when the payment is impossible (a
  /// liability statement paid from itself).
  Future<void> _applyBillPayment(
    Bill bill, {
    required double paidAmount,
    String? accountId,
    DateTime? paidDate,
    bool recordInLedger = true,
  }) async {
    final date = paidDate ?? _clock();

    String? txnId;
    if (recordInLedger) {
      assert(accountId != null,
          'accountId is required when recording the payment in the ledger');
      final acct = accountId!;
      // Paying down ANY liability statement (credit card, credit line, BNPL) is
      // a *transfer*: cash leaves the funding account and the liability's owed
      // balance goes down. A plain outflow would shrink cash without clearing
      // the debt AND wrongly count as spending — the original charge already
      // booked the expense. So route any payment whose target account is a
      // liability through addTransfer, regardless of the bill's type.
      final liability =
          _ledger.accounts.where((a) => a.id == bill.accountId).firstOrNull;
      // A liability statement can never be paid FROM that same liability
      // account — that would book a plain outflow whose sign-flip *increases*
      // the owed balance and double-counts as spend. Require a funding account.
      if (liability != null &&
          liability.isLiability &&
          acct == bill.accountId) {
        throw ArgumentError(
            'Cannot pay a liability statement from the same liability account; '
            'choose a cash/funding account.');
      }
      if (liability != null &&
          liability.isLiability &&
          acct != bill.accountId) {
        // The whole amount paid moves to the card, nothing more. Installment
        // months are not booked here: each was already charged onto the card
        // when its statement closed (see [_billInstallmentCharges]), so the
        // statement is just the card's balance and paying it is a transfer.
        // This used to book every due installment IN FULL as spending from
        // the funding account and transfer only what was left — ₱850 toward a
        // statement holding a ₱2,000 installment took ₱2,000 out of the bank.
        await _ledger.addTransfer(
          fromAccountId: acct,
          toAccountId: bill.accountId!,
          amount: paidAmount,
          description: bill.name,
          date: date,
          // Stamp the legs with the bill so undoing the payment can find and
          // unwind them — a transfer leaves no id on the bill itself.
          billId: bill.id,
        );
      } else {
        final txn = _buildOutflowTxn(
          id: _generateId(),
          amount: paidAmount,
          accountId: acct,
          categoryId: bill.categoryId,
          description: bill.name,
          date: date,
          billId: bill.id,
        );
        await _ledger.addTransaction(txn);
        txnId = txn.id;
      }
    }
    // A credit statement's paid state is the ledger's payments since its
    // close, not this one entry: ₱850 on a ₱2,711 statement leaves ₱1,861
    // owing, and the statement stays open until the payments cover it.
    final current = _allBills.where((b) => b.id == bill.id).firstOrNull ?? bill;
    if (txnId == null && _statementCycle(current) != null) {
      if (!recordInLedger &&
          paidAmount >= creditStatementRemaining(current) - 0.005) {
        // Logged elsewhere and said to cover it: take the user's word, as for
        // any bill. (A ledger-derived refresh never reopens a paid statement.)
        _updateBill(current.copyWith(
          isPaid: true,
          paidDate: date,
          paidAmount: paidAmount,
        ));
      } else {
        _updateBill(_withLedgerProgress(current, paidOn: date));
      }
      return;
    }
    _updateBill(bill.copyWith(
      isPaid: true,
      paidDate: date,
      paidAmount: paidAmount,
      transactionId: txnId,
    ));
  }

  // ─── Credit statement payment progress ──────────────────────────────────────
  //
  // How much of a credit statement is paid is read off the ledger — every
  // payment into the card dated after the statement closed, capped at the
  // statement — so the Bills "Pay" button, the dashboard's quick pay and a
  // transfer typed into the ledger by hand all settle it the same way. It used
  // to be a flag: any amount at all marked it paid (hiding what was left), and
  // the dashboard's quick pay only marked it once the WHOLE card hit ₱0, so
  // paying the statement exactly while newer charges sat on the card left it
  // "due".

  /// The account a credit statement bill pays down, or null when [b] is not a
  /// credit-card bill for a liability.
  FinancialAccount? _statementAccount(Bill b) {
    if (b.billType != BillType.creditCard || b.accountId == null) return null;
    final a = _ledger.accounts.where((x) => x.id == b.accountId).firstOrNull;
    return a != null && a.isLiability ? a : null;
  }

  /// The billing cycle [b] is the statement of, or null when its paid state
  /// cannot be derived (no cycle on the account, or a hand-keyed bill filed
  /// under a month no cycle falls due in) — those keep the plain paid flag.
  CreditCycle? _statementCycle(Bill b) {
    final a = _statementAccount(b);
    return a == null ? null : cycleForStatement(a, b);
  }

  /// [b] with its paid state re-derived from the ledger. Paid in full once the
  /// payments since its close cover it; otherwise open, with what has been
  /// paid so far in [Bill.paidAmount]. Never reopens a statement already
  /// marked paid — that is only ever done by undoing the payment — so a
  /// statement settled before its payments reached the ledger stays settled.
  Bill _withLedgerProgress(Bill b, {DateTime? paidOn}) {
    if (b.isPaid || b.amount <= 0) return b;
    final a = _statementAccount(b);
    final cycle = a == null ? null : cycleForStatement(a, b);
    // Installment months are charges on the card, inside the statement's
    // amount, so paying them is paying the card like any other payment.
    final raw = (a != null && cycle != null)
        ? _ledger.paymentsToLiabilitySince(a.id, cycle.close)
        : 0.0;
    final paid = raw < b.amount ? raw : b.amount;
    if (paid >= b.amount - 0.005) {
      return b.copyWith(
        isPaid: true,
        paidAmount: b.amount,
        paidDate: paidOn ?? b.paidDate ?? _clock(),
      );
    }
    final started = paid > 0.005;
    final paidAmount = started ? paid : null;
    if (paidAmount == b.paidAmount) return b;
    return b.copyWith(
      paidAmount: paidAmount,
      paidDate: started ? (paidOn ?? b.paidDate ?? _clock()) : null,
    );
  }

  /// Keeps every open generated statement's amount equal to its card's
  /// balance at the close ([LedgerPresenter.payableAsOf]) — the figure the
  /// generator billed — so editing or deleting a charge inside the cycle
  /// (e.g. from the statement's item list) updates the statement right away
  /// rather than on the next generator run. Same scope as the generator's own
  /// refresh: unpaid, untransacted auto-statements whose cycle is not yet past
  /// due, and never down to ₱0 (the generator's sweep owns that). True when
  /// any changed.
  bool _refreshStatementAmounts() {
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    var changed = false;
    final next = <Bill>[];
    for (final b in _allBills) {
      next.add(b);
      if (!_isAutoStatement(b) || b.isPaid || b.transactionId != null) {
        continue;
      }
      final a = _statementAccount(b);
      final cycle = a == null ? null : cycleForStatement(a, b);
      if (a == null || cycle == null || cycle.due.isBefore(today)) continue;
      if (today.isBefore(cycle.close)) continue;
      final amount = _ledger.payableAsOf(a.id, cycle.close);
      if (amount <= 0 || (amount - b.amount).abs() <= 0.005) continue;
      next[next.length - 1] = b.copyWith(amount: amount);
      changed = true;
    }
    if (changed) _allBills = next;
    return changed;
  }

  /// Re-derives every open credit statement in memory. True when any changed.
  bool _refreshStatementProgress() {
    final next = [for (final b in _allBills) _withLedgerProgress(b)];
    var changed = false;
    for (var i = 0; i < next.length; i++) {
      if (!identical(next[i], _allBills[i])) changed = true;
    }
    if (changed) _allBills = next;
    return changed;
  }

  /// How far payment of credit statement [b] has got — paid so far, what is
  /// left, the minimum and whether it is covered — or null when [b] is not a
  /// credit-card bill for a liability account.
  CreditStatementProgress? statementProgress(Bill b) {
    final current = _allBills.where((x) => x.id == b.id).firstOrNull ?? b;
    final a = _statementAccount(current);
    return a == null ? null : CreditStatementProgress.ofBill(current, a);
  }

  /// [statementProgress] while a credit statement is part-paid — something
  /// paid, something still left — else null. The one state the plain
  /// paid/unpaid flag cannot show.
  CreditStatementProgress? _partialProgress(Bill b) {
    final p = statementProgress(b);
    return p != null && p.started && !p.fullyPaid ? p : null;
  }

  /// "Paid ₱850.00 of ₱2,711.35" for a part-paid credit statement, with
  /// " · min met" once a card's minimum is covered; null otherwise.
  String? statementProgressNote(Bill b) {
    final p = _partialProgress(b);
    if (p == null) return null;
    final minMet = p.minimumMet && p.minimum < p.amount;
    return 'Paid ${formatPeso(p.paid)} of ${formatPeso(p.amount)}'
        '${minMet ? ' · min met' : ''}';
  }

  /// Share of a part-paid credit statement already paid (0–1); null when the
  /// statement is unpaid, fully paid, or not a credit statement.
  double? statementProgressFraction(Bill b) {
    final p = _partialProgress(b);
    return p == null || p.amount <= 0 ? null : p.paid / p.amount;
  }

  /// What is on credit statement [b] — its cycle, the card's purchases,
  /// installment months, refunds and the payments since the close — with
  /// totals that add up to the bill amount and to [statementProgress]. Null
  /// when [b] is not a credit statement with a billing cycle behind it.
  ///
  /// Read straight off the ledger on every call, never cached, so an edit made
  /// from the item list (or anywhere else) shows on the next rebuild.
  StatementBreakdown? statementBreakdown(Bill b) {
    final current = _allBills.where((x) => x.id == b.id).firstOrNull ?? b;
    final a = _statementAccount(current);
    final cycle = a == null ? null : cycleForStatement(a, current);
    if (a == null || cycle == null) return null;
    return buildStatementBreakdown(
      account: a,
      bill: current,
      cycle: cycle,
      transactions: _ledger.allTransactions,
      paid: CreditStatementProgress.ofBill(current, a).paid,
    );
  }

  /// "View items · 10" for a credit statement whose items can be listed,
  /// "View items" when its cycle is empty; null for any other bill.
  String? statementItemsLabel(Bill b) {
    final breakdown = statementBreakdown(b);
    if (breakdown == null) return null;
    final n = breakdown.itemCount;
    return n == 0 ? 'View items' : 'View items · $n';
  }

  /// The Bills tab's statement card for [b], fully resolved; null when [b] is
  /// not a credit statement on a liability account (it then renders as an
  /// ordinary bill row).
  StatementCardView? statementCard(Bill b) {
    final current = _allBills.where((x) => x.id == b.id).firstOrNull ?? b;
    final account = _statementAccount(current);
    if (account == null) return null;
    final breakdown = statementBreakdown(current);
    final progress = statementProgress(current);
    final partial = _partialProgress(current);

    final due = billDueDate(current);
    final now = _clock();
    final days = DateTime(due.year, due.month, due.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    final dueDay = DateFormat('MMM d').format(due);
    final StatementDueTone tone;
    final String dueLabel;
    if (current.isPaid) {
      tone = StatementDueTone.paid;
      final paidOn = current.paidDate;
      dueLabel = paidOn == null
          ? 'Paid'
          : 'Paid ${DateFormat('MMM d').format(paidOn)}';
    } else if (days < 0) {
      tone = StatementDueTone.overdue;
      dueLabel = 'Overdue · $dueDay';
    } else if (days == 0) {
      tone = StatementDueTone.soon;
      dueLabel = 'Due today';
    } else {
      tone = days <= 3 ? StatementDueTone.soon : StatementDueTone.normal;
      dueLabel = 'Due $dueDay · in $days ${days == 1 ? 'day' : 'days'}';
    }

    String? composition;
    var itemsLabel = 'View items';
    if (breakdown != null) {
      String part(int n, String one, String many) =>
          '$n ${n == 1 ? one : many}';
      final parts = [
        if (breakdown.purchases.isNotEmpty)
          part(breakdown.purchases.length, 'purchase', 'purchases'),
        if (breakdown.installments.isNotEmpty)
          part(breakdown.installments.length, 'installment', 'installments'),
        if (breakdown.refunds.isNotEmpty)
          part(breakdown.refunds.length, 'refund', 'refunds'),
      ];
      composition = parts.isEmpty ? null : parts.join(' · ');
      final n = breakdown.itemCount;
      if (n > 0) itemsLabel = 'View $n ${n == 1 ? 'item' : 'items'}';
    }

    final minimumDue = progress?.minimumRemaining ?? 0;
    return StatementCardView(
      bill: current,
      account: account,
      periodLabel: breakdown == null
          ? 'Statement'
          : 'Statement · ${breakdown.periodLabel}',
      unpaid: current.isPaid ? 0 : (progress?.remaining ?? current.amount),
      amount: current.amount,
      dueLabel: dueLabel,
      dueTone: tone,
      progress: statementProgressFraction(current),
      progressLabel: partial == null ? null : statementProgressNote(current),
      minimumLabel: !current.isPaid &&
              minimumDue > 0.005 &&
              progress != null &&
              progress.minimum < progress.amount - 0.005
          ? 'Min ${formatPeso(minimumDue)}'
          : null,
      compositionLabel: composition,
      itemsLabel: itemsLabel,
    );
  }

  /// Where installment [inst] stands this month on a card that bills through
  /// statements: on the statement (and unpaid until that statement is paid),
  /// paid with it, or still to be billed. Null for a plan on a card without a
  /// billing cycle, whose row keeps its own Pay button.
  ///
  /// A billed month is not a paid month. The row used to show a billed month
  /// with the paid check while the statement holding it was still open, which
  /// read as the same debt twice: once "paid" here, once owed there.
  InstallmentStatementStatus? installmentStatementStatus(Installment inst) {
    final accounts = _ledger.accounts;
    final own = accounts.where((a) => a.id == inst.accountId).firstOrNull;
    // A plan on a sub-limit is billed on its card's statement.
    final account = own == null ? null : billingAccountOf(own, accounts);
    if (account == null || !account.hasBillingCycle) return null;
    final billed = inst.paidCount(_ledger.allTransactions);
    final total = inst.totalMonths;
    final note = "Linked to ${account.name} statement · can't be paid alone";
    double share(int months) =>
        total <= 0 ? 0 : (months / total).clamp(0.0, 1.0).toDouble();
    final statement = _allBills
        .where((b) =>
            b.billType == BillType.creditCard &&
            b.accountId == inst.accountId &&
            b.month == _selectedMonth)
        .firstOrNull;
    final line = statement == null
        ? null
        : statementBreakdown(statement)
            ?.installments
            .where((l) => l.txn.installmentId == inst.id)
            .firstOrNull;
    if (statement != null && line != null) {
      final n = line.installmentLabel ?? '$billed/$total';
      final link = 'View ${account.name} statement';
      if (statement.isPaid) {
        return InstallmentStatementStatus(
          statement: statement,
          paid: true,
          label: '$n · paid with statement',
          linkLabel: link,
          note: note,
          progress: share(billed),
        );
      }
      final due = DateFormat('MMM d').format(billDueDate(statement));
      return InstallmentStatementStatus(
        statement: statement,
        paid: false,
        label: '$n · on statement, due $due',
        linkLabel: link,
        note: note,
        // This month is billed but its statement is still open.
        progress: share(billed - 1),
      );
    }
    if (billed >= total) {
      return InstallmentStatementStatus(
        statement: null,
        paid: true,
        label: '$total/$total · all billed',
        linkLabel: null,
        note: note,
        progress: share(billed),
      );
    }
    return InstallmentStatementStatus(
      statement: null,
      paid: false,
      label: '${billed + 1}/$total · bills on the next statement',
      linkLabel: null,
      note: note,
      progress: share(billed),
    );
  }

  /// The ledger the statement items live in — what a bills surface hands the
  /// transaction edit form when one of those items is tapped.
  LedgerPresenter get ledger => _ledger;

  /// What is still owed on [b]: the unpaid remainder of a credit statement, or
  /// the full amount of any other bill.
  double billAmountOwed(Bill b) => statementProgress(b)?.remaining ?? b.amount;

  /// True when [b] has a payment that "Mark unpaid" can reverse — a paid bill,
  /// or a credit statement with a partial payment on it.
  bool hasUndoablePayment(Bill b) => b.isPaid || _partialProgress(b) != null;

  // ─── Undo a settlement ───────────────────────────────────────────────────────
  //
  // Marking something paid/received/funded used to be one-way: a mis-tap left a
  // wrong settlement (and often a wrong account balance) with no way back except
  // deleting the entry and re-creating it. These three methods reverse it.
  //
  // Each is idempotent (a no-op on an already-open entry) and each takes the
  // linked ledger entry back out by default, so the account balance returns to
  // what it was. Pass `removeTransaction: false` to keep the transaction — for
  // when the money really did move and only the bill's flag was wrong.
  //
  // XP is deliberately not rescinded: the all-bills-paid award is guarded by a
  // persisted one-per-month key, so undo/re-pay can't farm it, and taking a
  // level back over a correction would be worse than letting it stand.

  /// The ledger entries created when [bill] was marked paid, or empty when the
  /// payment was flagged without touching the ledger.
  ///
  /// Prefers the id stored on the bill, then the `billId` back-link on the
  /// transaction (which liability-statement transfers carry), and finally — for
  /// payments booked before that back-link existed — the transfer pair matching
  /// this settlement's target account, amount and day.
  List<String> _billSettlementTxnIds(Bill bill) {
    final direct = bill.transactionId;
    if (direct != null) return [direct];

    final linked =
        _ledger.allTransactions.where((t) => t.billId == bill.id).toList();
    if (linked.isNotEmpty) return [for (final t in linked) t.id];

    // Legacy transfer (no billId): match on what the payment must have looked
    // like. Scoped tightly — same destination account, same amount, same day —
    // so an unrelated transfer is never unwound.
    final paidOn = bill.paidDate;
    final target = bill.accountId;
    if (paidOn == null || target == null) return const [];
    final amount = bill.paidAmount ?? bill.amount;
    final match = _ledger.allTransactions
        .where((t) =>
            t.transferGroupId != null &&
            t.type == TransactionType.inflow &&
            t.accountId == target &&
            (t.amount - amount).abs() < 0.005 &&
            _dayOnly(t.date) == _dayOnly(paidOn) &&
            t.description == bill.name)
        .firstOrNull;
    return match == null ? const [] : [match.id];
  }

  /// True when undoing [bill]'s payment has a ledger entry to take back out, so
  /// the view can offer (and explain) the choice instead of guessing.
  bool billHasLedgerEntry(Bill bill) =>
      _hasPayment(bill) && _billSettlementTxnIds(bill).isNotEmpty;

  /// The ledger entries [markBillUnpaid] deletes for [bill], so a caller can
  /// name them before the undo. Empty when it has no payment to undo.
  List<TransactionRecord> billLedgerEntries(Bill bill) {
    if (!_hasPayment(bill)) return const [];
    final ids = _billSettlementTxnIds(bill).toSet();
    return [
      for (final t in _ledger.allTransactions)
        if (ids.contains(t.id)) t
    ];
  }

  /// True when [bill] has a payment for [markBillUnpaid] to undo.
  bool billHasPayment(Bill bill) => _hasPayment(bill);

  /// True when [bill] has a payment to undo: it is paid, or it is a credit
  /// statement paid in part.
  bool _hasPayment(Bill bill) => bill.isPaid || (bill.paidAmount ?? 0) > 0;

  /// Reverses [billId]'s payment: the bill returns to unpaid with its paid
  /// date/amount and ledger link cleared, and (unless [removeTransaction] is
  /// false) the transaction it created is deleted so the funding account's
  /// balance is restored. Transfer pairs unwind both legs.
  ///
  /// Note for credit-card statements: keeping the transaction leaves the card
  /// reading as fully paid, and the statement reconciliation on next load will
  /// mark the statement paid again. Removing it — the default — is what makes
  /// the undo stick.
  Future<void> markBillUnpaid(
    String billId, {
    bool removeTransaction = true,
  }) async {
    final bill = _allBills.where((b) => b.id == billId).firstOrNull;
    if (bill == null || !_hasPayment(bill)) return;

    final reopened =
        await _applyBillReversal(bill, removeTransaction: removeTransaction);
    safeNotify();
    await _storage.saveBills(_allBills);
    // An open bill wants its reminder back.
    await _syncBillReminder(reopened);
    await _notifyDependents();
  }

  /// Reopens one paid bill in memory and returns the reopened row. Like
  /// [_applyBillPayment], it leaves saving and fan-out to the caller.
  Future<Bill> _applyBillReversal(
    Bill bill, {
    required bool removeTransaction,
  }) async {
    if (removeTransaction) {
      for (final id in _billSettlementTxnIds(bill)) {
        await _ledger.deleteTransactionOrGroup(id);
      }
    }

    // A credit statement then re-reads whatever payments are still on the
    // ledger (one kept by `removeTransaction: false`, or another payment
    // altogether), so the undo leaves it exactly as paid as the money says.
    final reopened = _withLedgerProgress(bill.copyWith(
      isPaid: false,
      paidDate: null,
      paidAmount: null,
      transactionId: null,
    ));
    _updateBill(reopened);
    return reopened;
  }

  /// The ledger entry created when [receivable] was marked received. Receipts
  /// are always plain inflows, so the id on the receivable is authoritative;
  /// the `receivableId` back-link covers entries saved before it was stored.
  List<String> _receivableSettlementTxnIds(Receivable receivable) {
    final direct = receivable.transactionId;
    if (direct != null) return [direct];
    return [
      for (final t in _ledger.allTransactions)
        if (t.receivableId == receivable.id) t.id,
    ];
  }

  /// True when un-receiving [receivable] has a ledger entry to take back out.
  bool receivableHasLedgerEntry(Receivable receivable) =>
      receivable.isReceived &&
      _receivableSettlementTxnIds(receivable).isNotEmpty;

  /// The ledger entries [markReceivableUnreceived] deletes for [receivable],
  /// so a caller can name them before the undo.
  List<TransactionRecord> receivableLedgerEntries(Receivable receivable) {
    if (!receivable.isReceived) return const [];
    final ids = _receivableSettlementTxnIds(receivable).toSet();
    return [
      for (final t in _ledger.allTransactions)
        if (ids.contains(t.id)) t
    ];
  }

  /// Reverses [receivableId]'s receipt: it returns to still-owed with its
  /// received date/amount and ledger link cleared, and (unless
  /// [removeTransaction] is false) the inflow it created is deleted so the
  /// destination account's balance is restored.
  ///
  /// A reimbursement receivable re-enters the ledger's "owed to you" total,
  /// which [_notifyDependents] re-syncs from the still-outstanding set.
  Future<void> markReceivableUnreceived(
    String receivableId, {
    bool removeTransaction = true,
  }) async {
    final rec = _allReceivables.where((r) => r.id == receivableId).firstOrNull;
    if (rec == null || !rec.isReceived) return;

    await _applyReceivableReversal(rec, removeTransaction: removeTransaction);
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
  }

  /// Reopens one received receivable in memory, leaving saving and fan-out to
  /// the caller so a batch pays for them once.
  Future<void> _applyReceivableReversal(
    Receivable rec, {
    required bool removeTransaction,
  }) async {
    if (removeTransaction) {
      for (final id in _receivableSettlementTxnIds(rec)) {
        await _ledger.deleteTransactionOrGroup(id);
      }
    }

    _updateReceivable(rec.copyWith(
      isReceived: false,
      receivedDate: null,
      receivedAmount: null,
      transactionId: null,
    ));
  }

  /// The ledger entries created when [expense] was funded. A set-aside moved
  /// into a savings/goal account is a transfer and stores no id, so fall back to
  /// matching the transfer pair on its description, amount and destination.
  List<String> _expenseSettlementTxnIds(BudgetedExpense expense) {
    final direct = expense.transactionId;
    if (direct != null) return [direct];

    final amount = expense.spentAmount;
    if (amount <= 0) return const [];
    final candidates = _ledger.allTransactions
        .where((t) =>
            t.transferGroupId != null &&
            t.type == TransactionType.inflow &&
            t.description == expense.name &&
            (t.amount - amount).abs() < 0.005)
        .toList();
    if (candidates.isEmpty) return const [];
    // A recurring set-aside funds the same name and amount every month, so the
    // month is what tells them apart. Only when there is a single candidate in
    // the whole ledger is it safe to unwind one funded in another month (a
    // set-aside funded late, after the month rolled over).
    final match = candidates
            .where((t) => toMonthKey(t.date) == expense.month)
            .firstOrNull ??
        (candidates.length == 1 ? candidates.first : null);
    return match == null ? const [] : [match.id];
  }

  /// True when un-funding [expense] has a ledger entry to take back out.
  bool expenseHasLedgerEntry(BudgetedExpense expense) =>
      expense.isPaid && _expenseSettlementTxnIds(expense).isNotEmpty;

  /// Reverses [expenseId]'s funding: the set-aside returns to unfunded with its
  /// spent amount zeroed and its ledger link cleared, and (unless
  /// [removeTransaction] is false) the outflow — or both legs of the transfer —
  /// is deleted so the accounts it moved money between are restored.
  Future<void> markExpenseUnpaid(
    String expenseId, {
    bool removeTransaction = true,
  }) async {
    final expense = _allExpenses.where((e) => e.id == expenseId).firstOrNull;
    if (expense == null || !expense.isPaid) return;

    await _applyExpenseReversal(expense, removeTransaction: removeTransaction);
    safeNotify();
    await _storage.saveBudgetedExpenses(_allExpenses);
    await _notifyDependents();
  }

  /// Unfunds one set-aside in memory, leaving saving and fan-out to the caller
  /// so a batch pays for them once.
  Future<void> _applyExpenseReversal(
    BudgetedExpense expense, {
    required bool removeTransaction,
  }) async {
    if (removeTransaction) {
      for (final id in _expenseSettlementTxnIds(expense)) {
        await _ledger.deleteTransactionOrGroup(id);
      }
    }

    _updateExpense(expense.copyWith(
      isPaid: false,
      spentAmount: 0,
      transactionId: null,
    ));
  }

  // ─── Receivable CRUD ─────────────────────────────────────────────────────────

  /// Adds [receivable], optionally seeding it into later months that already
  /// hold receivables — see [addBill] for why that seeding is needed.
  Future<void> addReceivable(
    Receivable receivable, {
    bool applyToFuture = false,
  }) async {
    final seeded = _withReceivableSeries(receivable.createdAt != null
        ? receivable
        : receivable.copyWith(createdAt: _clock()));
    if (seeded.isRecurring) {
      _seedRecurringReceivablesInMemory(
        seeded.month,
        excludeSeriesId: seeded.seriesId,
      );
    }
    _allReceivables = [..._allReceivables, seeded];
    if (applyToFuture) _propagateReceivableToFuture(seeded);
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
  }

  /// Creates the reimbursement receivable linked to a reimbursable [outflow].
  /// Wired onto the ledger as [LedgerPresenter.onSpawnReimbursementReceivable].
  /// The receivable reuses the outflow's pre-generated id so the two stay
  /// linked; settling it later flows through [markReceivableReceived] like any
  /// other receivable, writing the offsetting inflow.
  Future<void> createReimbursementReceivable(
    TransactionRecord outflow,
    DateTime? expectedDate,
  ) async {
    final receivableId = outflow.reimbursementReceivableId;
    if (receivableId == null) return;
    await addReceivable(Receivable(
      id: receivableId,
      name: _reimbursementReceivableName(outflow),
      receivableType: ReceivableType.reimbursement,
      amount: outflow.amount,
      expectedDate: expectedDate,
      // Bucket into the month you'll be paid back when a date is set (e.g. a
      // company's fixed reimbursement-run day → it surfaces in that month);
      // otherwise into the month the debt arose, so an ASAP/no-date entry shows
      // up immediately. The list is month-filtered, so a wrong bucket hides the
      // entry — which is what made a just-logged reimbursable look untracked.
      month: expectedDate != null ? toMonthKey(expectedDate) : outflow.month,
      categoryId: outflow.categoryId,
      reimbursementForTxnId: outflow.id,
    ));
  }

  /// Re-syncs the linked receivable after a reimbursable [outflow] is edited:
  /// keeps its amount/name in step with the expense so "what you're owed" never
  /// drifts from what you actually spent. No-op if the receivable is gone or
  /// has already been received (don't disturb a settled payback). Wired onto
  /// the ledger as [LedgerPresenter.onUpdateReimbursementReceivable].
  ///
  /// The expected payback date lives only on the receivable, not the outflow.
  /// Amount-only syncs (e.g. the web grid's inline edit) leave [updateExpectedDate]
  /// false so the existing schedule is preserved; the edit form passes it true
  /// with the user's chosen [expectedDate] (null = "ASAP") so the date can
  /// actually be changed, re-bucketing the entry into the payback month — or
  /// back into the expense's own month for ASAP (mirrors create).
  Future<void> updateReimbursementReceivable(
    TransactionRecord outflow, {
    bool updateExpectedDate = false,
    DateTime? expectedDate,
  }) async {
    final receivableId = outflow.reimbursementReceivableId;
    if (receivableId == null) return;
    final existing =
        _allReceivables.where((r) => r.id == receivableId).firstOrNull;
    if (existing == null || existing.isReceived) return;
    await updateReceivable(existing.copyWith(
      name: _reimbursementReceivableName(outflow),
      amount: outflow.amount,
      categoryId: outflow.categoryId,
      expectedDate: updateExpectedDate ? expectedDate : existing.expectedDate,
      // When the receivable was already ASAP and moved to another month in
      // Bills, editing the outflow's description/amount in the Ledger (still
      // ASAP) must keep that chosen month; only clearing a previously set
      // payback date drops it back into the outflow's month.
      month: !updateExpectedDate
          ? existing.month
          : expectedDate != null
              ? toMonthKey(expectedDate)
              : (existing.expectedDate == null
                  ? existing.month
                  : outflow.month),
    ));
  }

  /// Expected payback date of the reimbursement receivable linked to a
  /// reimbursable expense, or null when none is set ("ASAP") or the receivable
  /// no longer exists. Lets the ledger edit form pre-fill the date it does not
  /// itself store — the receivable is the source of truth.
  DateTime? reimbursementReceivableExpectedDate(String receivableId) =>
      _allReceivables
          .where((r) => r.id == receivableId)
          .firstOrNull
          ?.expectedDate;

  /// Display name for a reimbursement receivable: prefers "<who owes you> —
  /// <expense>", falling back to the expense description, then a generic label.
  String _reimbursementReceivableName(TransactionRecord outflow) {
    final desc = outflow.description.trim();
    final who = outflow.owedBy?.trim() ?? '';
    if (who.isNotEmpty && desc.isNotEmpty) return '$who — $desc';
    if (who.isNotEmpty) return 'Reimbursement from $who';
    if (desc.isNotEmpty) return desc;
    return 'Reimbursement';
  }

  /// Saves [receivable], optionally writing the change across the unsettled
  /// later months of its series — see [updateBill] for the full contract.
  Future<void> updateReceivable(
    Receivable receivable, {
    bool applyToFuture = false,
  }) async {
    final previous =
        _allReceivables.where((r) => r.id == receivable.id).firstOrNull;
    final moved = previous != null && previous.month != receivable.month;
    final saved = _withReceivableSeries(
        previous == null
            ? receivable
            // A hand-set rank orders the old month's list; in the new month
            // the entry starts in automatic order.
            : receivable.copyWith(
                createdAt: previous.createdAt,
                sortIndex: moved ? null : receivable.sortIndex,
              ),
        previous: previous);
    if (saved.isRecurring) {
      _seedRecurringReceivablesInMemory(
        saved.month,
        excludeSeriesId: saved.seriesId,
      );
    }
    _allReceivables = [
      for (final r in _allReceivables) r.id == saved.id ? saved : r,
    ];
    // A move to another month is not a series edit — see [updateBill].
    if (applyToFuture && !moved) _propagateReceivableToFuture(saved);
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
  }

  /// Deletes [id], optionally taking the unsettled later months of its series
  /// with it and ending its recurrence — see [deleteBill].
  Future<void> deleteReceivable(String id, {bool applyToFuture = false}) async {
    final target = _allReceivables.where((r) => r.id == id).firstOrNull;
    final alsoRemove = applyToFuture && target != null
        ? futureSeriesReceivables(target).map((r) => r.id).toSet()
        : const <String>{};
    final endedSeries = applyToFuture ? target?.seriesId : null;
    _allReceivables = _allReceivables
        .where((r) => r.id != id && !alsoRemove.contains(r.id))
        .map((r) => endedSeries != null && r.seriesId == endedSeries
            ? r.copyWith(isRecurring: false)
            : r)
        .toList();
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
  }

  /// Marks [receivableId] received. When [recordInLedger] is true (default) this
  /// also credits [accountId] via a ledger inflow. Pass `recordInLedger: false`
  /// when the user already logged the income in the ledger manually — the
  /// receivable is still flagged received, but no transaction is created and no
  /// account is touched (so [accountId] is optional and ignored in that case).
  Future<void> markReceivableReceived(
    String receivableId, {
    required double receivedAmount,
    String? accountId,
    DateTime? receivedDate,
    bool recordInLedger = true,
  }) async {
    final rec = _allReceivables.firstWhere((r) => r.id == receivableId);
    await _applyReceivableReceipt(
      rec,
      receivedAmount: receivedAmount,
      accountId: accountId,
      receivedDate: receivedDate,
      recordInLedger: recordInLedger,
    );
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
  }

  /// Settles one receivable in memory, leaving saving and fan-out to the caller
  /// so a batch pays for them once.
  Future<void> _applyReceivableReceipt(
    Receivable rec, {
    required double receivedAmount,
    String? accountId,
    DateTime? receivedDate,
    bool recordInLedger = true,
  }) async {
    final date = receivedDate ?? DateTime.now();
    String? txnId;
    if (recordInLedger) {
      assert(accountId != null,
          'accountId is required when recording the receipt in the ledger');
      final txn = _buildInflowTxn(
        id: _generateId(),
        amount: receivedAmount,
        accountId: accountId!,
        categoryId: rec.categoryId,
        description: rec.name,
        date: date,
        receivableId: rec.id,
      );
      await _ledger.addTransaction(txn);
      txnId = txn.id;
    }
    _updateReceivable(rec.copyWith(
      isReceived: true,
      receivedDate: date,
      receivedAmount: receivedAmount,
      transactionId: txnId,
    ));
  }

  // ─── Receivables of plans bought for someone else (Plan 067) ─────────────────
  //
  // The rules live in `planInstallmentReceivables`; this section only decides
  // when they run and writes what they return.

  /// Each plan's [_receivableSignature] as last seen, so a notify reconciles
  /// only the plans that changed. Null until both sides have loaded: the first
  /// look only records, so a launch or a reload never rewrites receivables (a
  /// receivable deleted by hand stays deleted until its plan is edited).
  Map<String, Object>? _seenPlanSignatures;

  /// The plan fields its receivables are built from.
  static Object _receivableSignature(Installment p) => (
        p.paidForName,
        p.name,
        p.monthlyAmount,
        p.totalMonths,
        p.startMonth,
        p.accountId,
        p.categoryId,
        p.isActive,
      );

  /// The installment presenter notified: reconcile every plan that was added,
  /// removed or changed in a field its receivables use.
  void _onInstallmentsChanged() {
    final source = _installments;
    if (source == null || source.isLoading || !_billsLoaded) return;
    final current = {
      for (final p in source.allInstallments) p.id: _receivableSignature(p),
    };
    final seen = _seenPlanSignatures;
    _seenPlanSignatures = current;
    if (seen == null) return;
    final changed = {
      for (final e in current.entries)
        if (seen[e.key] != e.value) e.key,
      for (final id in seen.keys)
        if (!current.containsKey(id)) id,
    };
    if (changed.isEmpty) return;
    unawaited(_reconcileInstallmentReceivables(changed));
  }

  /// What reconciling plan [planId] does, with [plan] as its new state (null
  /// once deleted). The save and the form's review both read this.
  List<InstallmentReceivableStep> _installmentReceivableSteps(
    String planId,
    Installment? plan,
  ) {
    final source = _installments;
    return planInstallmentReceivables(
      planId: planId,
      plan: plan,
      linked: _allReceivables.where((r) => r.installmentId == planId),
      categoryId: plan?.categoryId ?? kInstallmentCategoryId,
      dueDateFor: plan == null || source == null
          ? null
          : (month) => source.dueDate(plan, month: month),
      billedCount: plan == null || plan.isActive
          ? 0
          : plan.paidCount(_ledger.allTransactions),
      now: _clock(),
    );
  }

  /// Brings the receivables of [planIds] in line with their plans, in one
  /// save (mutate → notify → persist).
  Future<void> _reconcileInstallmentReceivables(Set<String> planIds) async {
    final source = _installments;
    if (source == null) return;
    // A plan without a category files its receivables under the installment
    // fallback, which is created on first use.
    final needsFallback = planIds
        .map(source.findById)
        .any((p) => p != null && p.isPaidForSomeone && p.categoryId == null);
    if (needsFallback &&
        !_ledger.categories.any((c) => c.id == kInstallmentCategoryId)) {
      await _ledger.addCategory(installmentFallbackCategory());
    }

    // No `await` from here to the notify: the steps are computed against the
    // list they are applied to.
    final byId = {for (final r in _allReceivables) r.id: r};
    var wrote = false;
    for (final id in planIds) {
      for (final step in _installmentReceivableSteps(id, source.findById(id))) {
        if (!step.writes) continue;
        wrote = true;
        final r = step.receivable;
        if (step.change == InstallmentReceivableChange.remove) {
          byId.remove(r.id);
        } else {
          byId[r.id] = r;
        }
      }
    }
    if (!wrote) return;
    _allReceivables = byId.values.toList();
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
  }

  /// The receivables section of the installment form's review: what saving
  /// [draft] does to its receivables. Null when there is nothing to show (a
  /// plan for yourself that never had receivables).
  InstallmentReceivablePreview? installmentReceivablePreview(
      Installment draft) {
    final steps = _installmentReceivableSteps(draft.id, draft);
    if (steps.isEmpty) return null;
    int count(Set<InstallmentReceivableChange> changes) =>
        steps.where((s) => changes.contains(s.change)).length;
    final added = count({InstallmentReceivableChange.add});
    final updated = count({InstallmentReceivableChange.update});
    final unchanged = count({InstallmentReceivableChange.unchanged});
    final removed = count({InstallmentReceivableChange.remove});
    final received = count({
      InstallmentReceivableChange.keepReceived,
      InstallmentReceivableChange.unlinkReceived,
    });
    return InstallmentReceivablePreview(
      title: draft.isPaidForSomeone
          ? 'Receivables from ${draft.paidForName}'
          : 'Receivables to remove',
      summary: [
        if (added > 0) '$added new',
        if (updated > 0) '$updated updated',
        if (unchanged > 0) '$unchanged no change',
        if (removed > 0) '$removed removed',
        if (received > 0) '$received received, kept',
      ].join(' · '),
      rows: [
        for (final s in steps)
          InstallmentReceivablePreviewRow(
            month: _monthYearLabel(s.receivable.month),
            amount: formatPeso(s.receivable.amount),
            status: switch (s.change) {
              InstallmentReceivableChange.add => 'New',
              InstallmentReceivableChange.update => 'Updated',
              InstallmentReceivableChange.unchanged => 'No change',
              InstallmentReceivableChange.keepReceived ||
              InstallmentReceivableChange.unlinkReceived =>
                'Received · kept',
              InstallmentReceivableChange.remove => 'Removed',
            },
            isRemoval: s.change == InstallmentReceivableChange.remove,
          ),
      ],
    );
  }

  /// "Feb 2027" for a 'YYYY-MM' key.
  static String _monthYearLabel(String month) =>
      DateFormat('MMM yyyy').format(DateTime.parse('$month-01'));

  // ─── Budgeted Expense CRUD ────────────────────────────────────────────────────

  /// Adds [expense], optionally seeding it into later months that already hold
  /// set-asides — see [addBill] for why that seeding is needed.
  Future<void> addBudgetedExpense(
    BudgetedExpense expense, {
    bool applyToFuture = false,
  }) async {
    final seeded = _withExpenseSeries(expense.createdAt != null
        ? expense
        : expense.copyWith(createdAt: _clock()));
    if (seeded.isRecurring) {
      _seedRecurringExpensesInMemory(
        seeded.month,
        excludeSeriesId: seeded.seriesId,
      );
    }
    _allExpenses = [..._allExpenses, seeded];
    if (applyToFuture) _propagateExpenseToFuture(seeded);
    safeNotify();
    await _storage.saveBudgetedExpenses(_allExpenses);
    await _notifyDependents();
  }

  /// Saves [expense], optionally writing the change across the unfunded later
  /// months of its series — see [updateBill] for the full contract.
  Future<void> updateBudgetedExpense(
    BudgetedExpense expense, {
    bool applyToFuture = false,
  }) async {
    final previous = _allExpenses.where((e) => e.id == expense.id).firstOrNull;
    final saved = _withExpenseSeries(
        previous == null
            ? expense
            : expense.copyWith(createdAt: previous.createdAt),
        previous: previous);
    if (saved.isRecurring) {
      _seedRecurringExpensesInMemory(
        saved.month,
        excludeSeriesId: saved.seriesId,
      );
    }
    _allExpenses = [
      for (final e in _allExpenses) e.id == saved.id ? saved : e,
    ];
    // A move to another month is not a series edit — see [updateBill].
    final moved = previous != null && previous.month != saved.month;
    if (applyToFuture && !moved) _propagateExpenseToFuture(saved);
    safeNotify();
    await _storage.saveBudgetedExpenses(_allExpenses);
    await _notifyDependents();
  }

  /// Deletes [id], optionally taking the unfunded later months of its series
  /// with it and ending its recurrence — see [deleteBill].
  Future<void> deleteBudgetedExpense(
    String id, {
    bool applyToFuture = false,
  }) async {
    final target = _allExpenses.where((e) => e.id == id).firstOrNull;
    final alsoRemove = applyToFuture && target != null
        ? futureSeriesExpenses(target).map((e) => e.id).toSet()
        : const <String>{};
    final endedSeries = applyToFuture ? target?.seriesId : null;
    _allExpenses = _allExpenses
        .where((e) => e.id != id && !alsoRemove.contains(e.id))
        .map((e) => endedSeries != null && e.seriesId == endedSeries
            ? e.copyWith(isRecurring: false)
            : e)
        .toList();
    safeNotify();
    await _storage.saveBudgetedExpenses(_allExpenses);
    await _notifyDependents();
  }

  /// Marks a set-aside funded. Setting money aside is normally a *transfer*
  /// between your own accounts: cash leaves [accountId] (the funding source) and
  /// lands in [toAccountId] (a savings/goal destination), so it must never count
  /// as spending — hence the transfer, not an outflow. When [toAccountId] is null
  /// (or equals the source) it falls back to a plain outflow, for one-off plans
  /// that really are spent (gifts, etc.).
  Future<void> markExpensePaid(
    String expenseId, {
    required double paidAmount,
    required String accountId,
    String? toAccountId,
    DateTime? paidDate,
  }) async {
    final expense = _allExpenses.firstWhere((e) => e.id == expenseId);
    await _applyExpenseFunding(
      expense,
      paidAmount: paidAmount,
      accountId: accountId,
      toAccountId: toAccountId,
      paidDate: paidDate,
    );
    safeNotify();
    await _storage.saveBudgetedExpenses(_allExpenses);
    await _notifyDependents();
  }

  /// Funds one set-aside in memory, leaving saving and fan-out to the caller so
  /// a batch pays for them once.
  Future<void> _applyExpenseFunding(
    BudgetedExpense expense, {
    required double paidAmount,
    required String accountId,
    String? toAccountId,
    DateTime? paidDate,
  }) async {
    final date = paidDate ?? DateTime.now();

    String? txnId;
    if (toAccountId != null && toAccountId != accountId) {
      // Transfer legs carry the reserved transfer category (neither income nor
      // expense) and a shared group id; the expense keeps no single txn id, the
      // same way a credit-card bill paid via transfer does.
      await _ledger.addTransfer(
        fromAccountId: accountId,
        toAccountId: toAccountId,
        amount: paidAmount,
        description: expense.name,
        date: date,
      );
    } else {
      final txn = _buildOutflowTxn(
        id: _generateId(),
        amount: paidAmount,
        accountId: accountId,
        categoryId: expense.categoryId,
        description: expense.name,
        date: date,
      );
      await _ledger.addTransaction(txn);
      txnId = txn.id;
    }
    _updateExpense(expense.copyWith(
      isPaid: true,
      spentAmount: paidAmount,
      transactionId: txnId,
    ));
  }

  // ─── Batch actions ───────────────────────────────────────────────────────────
  //
  // The Bills tab lets you long-press a row to select several at once and act on
  // the lot. Each method below settles / reverses / deletes every id it is given,
  // then saves and fans out ONCE — a per-item loop over the single-entry methods
  // would rewrite storage and reload the dashboard and budget presenters for
  // every row, which is what made a ten-row selection crawl.
  //
  // Every one is tolerant: unknown ids and rows already in the target state are
  // skipped, and a row the ledger refuses (a liability statement paid from
  // itself) is counted in [BatchResult.skipped] rather than aborting the rest.
  // Partial success is reported honestly instead of failing silently.

  /// Accounts eligible to pay *every* bill in [bills] — the intersection of each
  /// bill's [payerAccountsFor]. A batch payment has one funding account, so the
  /// picker must only offer accounts that work for the whole selection;
  /// intersecting is also what keeps a credit-card statement from being paid
  /// from itself.
  List<FinancialAccount> payerAccountsForAll(Iterable<Bill> bills) {
    if (bills.isEmpty) return accounts;
    var eligible = accounts;
    for (final bill in bills) {
      final allowed = payerAccountsFor(bill).map((a) => a.id).toSet();
      eligible = eligible.where((a) => allowed.contains(a.id)).toList();
      if (eligible.isEmpty) break;
    }
    return eligible;
  }

  /// The funding account to pre-fill when paying [bills] as one batch: the one
  /// they all already name, when it can pay all of them, else the first eligible
  /// account. Null when no single account can pay the whole selection.
  String? preferredBatchPayerAccountId(Iterable<Bill> bills) {
    final eligible = payerAccountsForAll(bills);
    if (eligible.isEmpty) return null;
    final named = bills.map((b) => b.accountId).toSet();
    final shared = named.length == 1 ? named.first : null;
    if (shared != null && eligible.any((a) => a.id == shared)) return shared;
    return eligible.first.id;
  }

  /// Marks every still-unpaid bill in [billIds] paid for what is left on it
  /// (its full amount, less anything already paid toward a credit statement).
  /// [accountId] funds all of them (ignored, and not required, when
  /// [recordInLedger] is false). [paidAmounts] overrides the amount for the
  /// bills it names; the rest pay [unpaidPortionOf].
  Future<BatchResult> markBillsPaid(
    Iterable<String> billIds, {
    String? accountId,
    DateTime? paidDate,
    bool recordInLedger = true,
    Map<String, double> paidAmounts = const {},
  }) async {
    final ids = billIds.toSet();
    final targets = _allBills.where((b) => ids.contains(b.id) && !b.isPaid);
    var applied = 0;
    var skipped = 0;
    for (final bill in targets.toList()) {
      try {
        await _applyBillPayment(
          bill,
          paidAmount: paidAmounts[bill.id] ?? _unpaidPortion(bill),
          accountId: accountId,
          paidDate: paidDate,
          recordInLedger: recordInLedger,
        );
        await _notifications.cancelBillReminder(bill.id);
        applied++;
      } catch (e) {
        // e.g. a liability statement whose only eligible payer is itself.
        debugPrint('markBillsPaid: skipped "${bill.name}": $e');
        skipped++;
      }
    }
    if (applied == 0) return (applied: 0, skipped: skipped);
    safeNotify();
    await _storage.saveBills(_allBills);
    await _checkAllBillsPaidXp();
    await _notifyDependents();
    return (applied: applied, skipped: skipped);
  }

  /// Reopens every paid bill in [billIds]. See [markBillUnpaid] for what
  /// [removeTransaction] means.
  Future<BatchResult> markBillsUnpaid(
    Iterable<String> billIds, {
    bool removeTransaction = true,
  }) async {
    final ids = billIds.toSet();
    final targets =
        _allBills.where((b) => ids.contains(b.id) && _hasPayment(b)).toList();
    if (targets.isEmpty) return (applied: 0, skipped: 0);
    final reopened = <Bill>[];
    for (final bill in targets) {
      reopened.add(
        await _applyBillReversal(bill, removeTransaction: removeTransaction),
      );
    }
    safeNotify();
    await _storage.saveBills(_allBills);
    for (final bill in reopened) {
      await _syncBillReminder(bill);
    }
    await _notifyDependents();
    return (applied: reopened.length, skipped: 0);
  }

  /// Deletes every bill in [billIds], returning how many rows went. With
  /// [applyToFuture] set, each selected row takes the unsettled later months of
  /// its series with it and ends that series' recurrence — the multi-select
  /// equivalent of [deleteBill], so ticking a recurring bill in the batch bar
  /// is not a quieter delete than opening it and choosing "All months".
  ///
  /// The count can therefore exceed [billIds]'s length: it reports what was
  /// actually removed, which is what the caller tells the user.
  Future<int> deleteBills(
    Iterable<String> billIds, {
    bool applyToFuture = false,
  }) async {
    final ids = billIds.toSet();
    final selected = _allBills.where((b) => ids.contains(b.id)).toList();
    if (selected.isEmpty) return 0;
    final reach = seriesReach<Bill>(
      selected,
      seriesOf: (b) => b.seriesId,
      laterOpen: futureSeriesBills,
      idOf: (b) => b.id,
      applyToFuture: applyToFuture,
    );
    final doomed = _allBills.where((b) => reach.ids.contains(b.id)).toList();
    var dismissedChanged = false;
    for (final b in doomed) {
      if (_isAutoStatement(b) && b.accountId != null) {
        _dismissedAutoStatementKeys.add('${b.accountId}|${b.month}');
        dismissedChanged = true;
      }
    }
    if (dismissedChanged) {
      await _storage.saveDismissedStatementKeys(_dismissedAutoStatementKeys);
    }
    _allBills = _allBills
        .where((b) => !reach.ids.contains(b.id))
        .map((b) => reach.endedSeries.contains(b.seriesId)
            ? b.copyWith(isRecurring: false)
            : b)
        .toList();
    safeNotify();
    await _storage.saveBills(_allBills);
    for (final bill in doomed) {
      await _notifications.cancelBillReminder(bill.id);
    }
    await _notifyDependents();
    return doomed.length;
  }

  /// Marks every still-owed receivable in [receivableIds] received for its own
  /// full amount, depositing all of them into [accountId].
  Future<BatchResult> markReceivablesReceived(
    Iterable<String> receivableIds, {
    String? accountId,
    DateTime? receivedDate,
    bool recordInLedger = true,
  }) async {
    final ids = receivableIds.toSet();
    final targets = _allReceivables
        .where((r) => ids.contains(r.id) && !r.isReceived)
        .toList();
    if (targets.isEmpty) return (applied: 0, skipped: 0);
    for (final rec in targets) {
      await _applyReceivableReceipt(
        rec,
        receivedAmount: rec.amount,
        accountId: accountId,
        receivedDate: receivedDate,
        recordInLedger: recordInLedger,
      );
    }
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
    return (applied: targets.length, skipped: 0);
  }

  /// Puts every received receivable in [receivableIds] back to still-owed.
  Future<BatchResult> markReceivablesUnreceived(
    Iterable<String> receivableIds, {
    bool removeTransaction = true,
  }) async {
    final ids = receivableIds.toSet();
    final targets = _allReceivables
        .where((r) => ids.contains(r.id) && r.isReceived)
        .toList();
    if (targets.isEmpty) return (applied: 0, skipped: 0);
    for (final rec in targets) {
      await _applyReceivableReversal(rec, removeTransaction: removeTransaction);
    }
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
    return (applied: targets.length, skipped: 0);
  }

  /// Deletes every receivable in [receivableIds], returning how many rows went.
  /// [applyToFuture] carries each one's series with it — see [deleteBills].
  Future<int> deleteReceivables(
    Iterable<String> receivableIds, {
    bool applyToFuture = false,
  }) async {
    final ids = receivableIds.toSet();
    final selected = _allReceivables.where((r) => ids.contains(r.id)).toList();
    if (selected.isEmpty) return 0;
    final reach = seriesReach<Receivable>(
      selected,
      seriesOf: (r) => r.seriesId,
      laterOpen: futureSeriesReceivables,
      idOf: (r) => r.id,
      applyToFuture: applyToFuture,
    );
    final count = _allReceivables.where((r) => reach.ids.contains(r.id)).length;
    _allReceivables = _allReceivables
        .where((r) => !reach.ids.contains(r.id))
        .map((r) => reach.endedSeries.contains(r.seriesId)
            ? r.copyWith(isRecurring: false)
            : r)
        .toList();
    safeNotify();
    await _storage.saveReceivables(_allReceivables);
    await _notifyDependents();
    return count;
  }

  /// Funds every still-unfunded set-aside in [expenseIds] for its own allocated
  /// amount, all out of [accountId].
  ///
  /// Destination per row: its own saved [BudgetedExpense.destinationAccountId]
  /// when it has one and [preferSavedDestination] is set, else [toAccountId] —
  /// so a batch can honour "this one goes to Maya, that one to the goal jar"
  /// while still asking once for the rows that never named a destination. A row
  /// left with no destination (or one equal to the source) is funded as a plain
  /// outflow, exactly like the single-row flow.
  Future<BatchResult> markExpensesPaid(
    Iterable<String> expenseIds, {
    required String accountId,
    String? toAccountId,
    bool preferSavedDestination = true,
    DateTime? paidDate,
  }) async {
    final ids = expenseIds.toSet();
    final targets =
        _allExpenses.where((e) => ids.contains(e.id) && !e.isPaid).toList();
    if (targets.isEmpty) return (applied: 0, skipped: 0);
    for (final expense in targets) {
      final saved = preferSavedDestination
          ? preferredSetAsideDestinationId(expense, fromAccountId: accountId)
          : null;
      await _applyExpenseFunding(
        expense,
        paidAmount: expense.allocatedAmount,
        accountId: accountId,
        toAccountId: saved ?? toAccountId,
        paidDate: paidDate,
      );
    }
    safeNotify();
    await _storage.saveBudgetedExpenses(_allExpenses);
    await _notifyDependents();
    return (applied: targets.length, skipped: 0);
  }

  /// Unfunds every funded set-aside in [expenseIds].
  Future<BatchResult> markExpensesUnpaid(
    Iterable<String> expenseIds, {
    bool removeTransaction = true,
  }) async {
    final ids = expenseIds.toSet();
    final targets =
        _allExpenses.where((e) => ids.contains(e.id) && e.isPaid).toList();
    if (targets.isEmpty) return (applied: 0, skipped: 0);
    for (final expense in targets) {
      await _applyExpenseReversal(expense,
          removeTransaction: removeTransaction);
    }
    safeNotify();
    await _storage.saveBudgetedExpenses(_allExpenses);
    await _notifyDependents();
    return (applied: targets.length, skipped: 0);
  }

  /// Deletes every set-aside in [expenseIds], returning how many rows went.
  /// [applyToFuture] carries each one's series with it — see [deleteBills].
  Future<int> deleteBudgetedExpenses(
    Iterable<String> expenseIds, {
    bool applyToFuture = false,
  }) async {
    final ids = expenseIds.toSet();
    final selected = _allExpenses.where((e) => ids.contains(e.id)).toList();
    if (selected.isEmpty) return 0;
    final reach = seriesReach<BudgetedExpense>(
      selected,
      seriesOf: (e) => e.seriesId,
      laterOpen: futureSeriesExpenses,
      idOf: (e) => e.id,
      applyToFuture: applyToFuture,
    );
    final count = _allExpenses.where((e) => reach.ids.contains(e.id)).length;
    _allExpenses = _allExpenses
        .where((e) => !reach.ids.contains(e.id))
        .map((e) => reach.endedSeries.contains(e.seriesId)
            ? e.copyWith(isRecurring: false)
            : e)
        .toList();
    safeNotify();
    await _storage.saveBudgetedExpenses(_allExpenses);
    await _notifyDependents();
    return count;
  }

  // ─── Set-aside destinations ──────────────────────────────────────────────────

  /// Accounts a set-aside can be funded *from* — active and spendable, since
  /// funding debits one.
  List<FinancialAccount> get setAsideFundingAccounts =>
      _ledger.accounts.where((a) => a.isActive && a.isLiquid).toList();

  /// Accounts a set-aside can be funded *into*: savings/goal pockets first,
  /// then credit cards/lines/BNPL (for setting aside cash to pay off card
  /// purchases directly), then liquid accounts. Custodian holdings are excluded.
  ///
  /// Lives here (rather than in each sheet) so mobile, web, and the batch flow
  /// offer the same list.
  List<FinancialAccount> get setAsideDestinationAccounts {
    final list =
        _ledger.accounts.where((a) => a.isActive && !a.isCustodian).toList()
          ..sort((a, b) {
            int rank(FinancialAccount x) => switch (x.category) {
                  AccountCategory.savings => 0,
                  AccountCategory.goal => 1,
                  AccountCategory.timeDeposit => 2,
                  AccountCategory.investment => 3,
                  AccountCategory.creditCard => 4,
                  AccountCategory.creditLine => 4,
                  AccountCategory.bnpl => 4,
                  _ => 5,
                };
            return rank(a).compareTo(rank(b));
          });
    return list;
  }

  /// The destination to pre-fill when funding [expense]: the one saved on it,
  /// when that account is still eligible and isn't the funding source.
  ///
  /// Null means "no decision on file" — the funding sheet asks rather than
  /// guessing. It used to auto-pick the first savings account, which silently
  /// moved money somewhere the user never named.
  String? preferredSetAsideDestinationId(
    BudgetedExpense expense, {
    String? fromAccountId,
  }) {
    final saved = expense.destinationAccountId;
    if (saved == null || saved == fromAccountId) return null;
    return setAsideDestinationAccounts.any((a) => a.id == saved) ? saved : null;
  }

  // ─── Recurring series propagation ─────────────────────────────────────────────
  //
  // A recurring item is not one record: every month is its own row, seeded once
  // by the auto-generation pass and then frozen. Editing August therefore used
  // to leave an already-seeded September sitting at the amount it was born with,
  // forever. These helpers let a save carry forward instead.
  //
  // "This and future months" means: every later month that already exists ends
  // up carrying this item, matching what was just saved. That covers both
  // rewriting the copies that are there and seeding the months that are missing
  // one — a distinction the user has no reason to care about.
  //
  // Three rules hold throughout:
  //   * Only *later* months move. A past month is history and is never touched.
  //   * Only *unsettled* rows move. A paid bill, a received receivable or a
  //     funded set-aside is money that already changed hands and is backed by a
  //     ledger transaction; rewriting it would contradict the ledger.
  //   * Rows are matched by [Bill.seriesId], never by name — the edit being
  //     spread is very often a rename, which is exactly when name-matching
  //     would lose the series or, worse, hit a same-named unrelated item.

  /// True when [month] falls strictly after [reference]. `YYYY-MM` keys are
  /// fixed-width and zero-padded, so lexicographic order is chronological.
  bool _isLaterMonth(String month, String reference) =>
      month.compareTo(reference) > 0;

  /// A day pinned into [month], clamped to that month's length so a 31st-of-the
  /// -month entry copied into February lands on the 28th instead of drifting
  /// into March.
  DateTime _dateInMonth(String month, int day) {
    final parts = month.split('-');
    final year = int.parse(parts[0]);
    final monthNum = int.parse(parts[1]);
    final lastDay = DateTime(year, monthNum + 1, 0).day;
    return DateTime(year, monthNum, day.clamp(1, lastDay));
  }

  bool _billIsOpen(Bill b) => !b.isPaid && b.transactionId == null;

  bool _receivableIsOpen(Receivable r) =>
      !r.isReceived && r.transactionId == null;

  bool _expenseIsOpen(BudgetedExpense e) =>
      !e.isPaid && e.spentAmount == 0 && e.transactionId == null;

  /// Stamps a series onto a recurring row that has none, so a later edit can
  /// find its other months. The row's own id doubles as the series token: it is
  /// already unique, and reusing it keeps the value identical on every device
  /// rather than inventing a random one each would disagree about.
  ///
  /// An existing series is never overwritten or cleared — including when the
  /// user switches recurrence off, so switching it back on rejoins the same
  /// series instead of orphaning the months already generated from it.
  Bill _withBillSeries(Bill bill, {Bill? previous}) {
    final existing = bill.seriesId ?? previous?.seriesId;
    if (existing != null) {
      return bill.seriesId == existing
          ? bill
          : bill.copyWith(seriesId: existing);
    }
    return bill.isRecurring ? bill.copyWith(seriesId: bill.id) : bill;
  }

  Receivable _withReceivableSeries(
    Receivable receivable, {
    Receivable? previous,
  }) {
    final existing = receivable.seriesId ?? previous?.seriesId;
    if (existing != null) {
      return receivable.seriesId == existing
          ? receivable
          : receivable.copyWith(seriesId: existing);
    }
    return receivable.isRecurring
        ? receivable.copyWith(seriesId: receivable.id)
        : receivable;
  }

  BudgetedExpense _withExpenseSeries(
    BudgetedExpense expense, {
    BudgetedExpense? previous,
  }) {
    final existing = expense.seriesId ?? previous?.seriesId;
    if (existing != null) {
      return expense.seriesId == existing
          ? expense
          : expense.copyWith(seriesId: existing);
    }
    return expense.isRecurring
        ? expense.copyWith(seriesId: expense.id)
        : expense;
  }

  /// Every later-month row of [bill]'s series, settled ones included. Settled
  /// rows are excluded from *editing* but still count as months the series
  /// covers, so propagation never drops a second copy alongside a paid one.
  List<Bill> _laterSeriesBills(Bill bill) {
    final series = bill.seriesId;
    if (series == null) return const [];
    return _allBills
        .where((b) =>
            b.id != bill.id &&
            b.seriesId == series &&
            _isLaterMonth(b.month, bill.month))
        .toList();
  }

  List<Receivable> _laterSeriesReceivables(Receivable receivable) {
    final series = receivable.seriesId;
    if (series == null) return const [];
    return _allReceivables
        .where((r) =>
            r.id != receivable.id &&
            r.seriesId == series &&
            _isLaterMonth(r.month, receivable.month))
        .toList();
  }

  List<BudgetedExpense> _laterSeriesExpenses(BudgetedExpense expense) {
    final series = expense.seriesId;
    if (series == null) return const [];
    return _allExpenses
        .where((e) =>
            e.id != expense.id &&
            e.seriesId == series &&
            _isLaterMonth(e.month, expense.month))
        .toList();
  }

  /// The later-month rows a "this and future months" save of [bill] may edit or
  /// delete. Public so the View can offer the choice and name its blast radius
  /// without doing the filtering itself.
  List<Bill> futureSeriesBills(Bill bill) =>
      _laterSeriesBills(bill).where(_billIsOpen).toList()
        ..sort((a, b) => a.month.compareTo(b.month));

  List<Receivable> futureSeriesReceivables(Receivable receivable) =>
      _laterSeriesReceivables(receivable).where(_receivableIsOpen).toList()
        ..sort((a, b) => a.month.compareTo(b.month));

  List<BudgetedExpense> futureSeriesExpenses(BudgetedExpense expense) =>
      _laterSeriesExpenses(expense).where(_expenseIsOpen).toList()
        ..sort((a, b) => a.month.compareTo(b.month));

  /// What a batch delete of [selected] actually touches: every row id to
  /// remove, and every series whose recurrence ends. Shared by the three batch
  /// deletes so multi-select and single-row deletes can't drift apart.
  ///
  /// With [applyToFuture] off this is just the selection — the helper still
  /// runs, so there is one path through the delete rather than two.

  /// How far an "all months" batch delete of [billIds] would reach: how many
  /// of the selected rows recur (so the batch bar knows whether to ask at
  /// all), and how many *extra* later-month rows would go with them.
  ///
  /// The View asks rather than counting rows itself, and the count is resolved
  /// per series so two selected months of the same series don't double up.
  ({int recurring, int extraMonths}) billBatchSeriesReach(
      Iterable<String> billIds) {
    final ids = billIds.toSet();
    final selected = _allBills.where((b) => ids.contains(b.id)).toList();
    final reach = seriesReach<Bill>(
      selected,
      seriesOf: (b) => b.seriesId,
      laterOpen: futureSeriesBills,
      idOf: (b) => b.id,
      applyToFuture: true,
    );
    return (
      recurring: selected.where((b) => b.isRecurring).length,
      extraMonths: reach.ids.length - selected.length,
    );
  }

  /// See [billBatchSeriesReach].
  ({int recurring, int extraMonths}) receivableBatchSeriesReach(
      Iterable<String> receivableIds) {
    final ids = receivableIds.toSet();
    final selected = _allReceivables.where((r) => ids.contains(r.id)).toList();
    final reach = seriesReach<Receivable>(
      selected,
      seriesOf: (r) => r.seriesId,
      laterOpen: futureSeriesReceivables,
      idOf: (r) => r.id,
      applyToFuture: true,
    );
    return (
      recurring: selected.where((r) => r.isRecurring).length,
      extraMonths: reach.ids.length - selected.length,
    );
  }

  /// See [billBatchSeriesReach].
  ({int recurring, int extraMonths}) expenseBatchSeriesReach(
      Iterable<String> expenseIds) {
    final ids = expenseIds.toSet();
    final selected = _allExpenses.where((e) => ids.contains(e.id)).toList();
    final reach = seriesReach<BudgetedExpense>(
      selected,
      seriesOf: (e) => e.seriesId,
      laterOpen: futureSeriesExpenses,
      idOf: (e) => e.id,
      applyToFuture: true,
    );
    return (
      recurring: selected.where((e) => e.isRecurring).length,
      extraMonths: reach.ids.length - selected.length,
    );
  }

  /// How many later months a "this and future months" save would reach for an
  /// item saved into [month]: the open rows of its series it would rewrite,
  /// plus the already-seeded months it would create a copy in. Pass [existing]
  /// when editing; omit it for a brand-new item, which has no series yet and so
  /// can only reach months by seeding.
  ///
  /// Views call this once, off the build path, to decide whether the scope
  /// choice is worth showing at all — reaching nothing means there is nothing
  /// to choose between.
  int futureBillReach({required String month, Bill? existing}) {
    final later =
        existing == null ? const <Bill>[] : _laterSeriesBills(existing);
    return _reachCount(
      editableMonths: later.where(_billIsOpen).map((b) => b.month),
      coveredMonths: later.map((b) => b.month),
      seededMonths: seededFutureBillMonths(month),
    );
  }

  int futureReceivableReach({required String month, Receivable? existing}) {
    final later = existing == null
        ? const <Receivable>[]
        : _laterSeriesReceivables(existing);
    return _reachCount(
      editableMonths: later.where(_receivableIsOpen).map((r) => r.month),
      coveredMonths: later.map((r) => r.month),
      seededMonths: seededFutureReceivableMonths(month),
    );
  }

  int futureExpenseReach({required String month, BudgetedExpense? existing}) {
    final later = existing == null
        ? const <BudgetedExpense>[]
        : _laterSeriesExpenses(existing);
    return _reachCount(
      editableMonths: later.where(_expenseIsOpen).map((e) => e.month),
      coveredMonths: later.map((e) => e.month),
      seededMonths: seededFutureExpenseMonths(month),
    );
  }

  int _reachCount({
    required Iterable<String> editableMonths,
    required Iterable<String> coveredMonths,
    required Iterable<String> seededMonths,
  }) {
    final covered = coveredMonths.toSet();
    return {
      ...editableMonths,
      ...seededMonths.where((m) => !covered.contains(m)),
    }.length;
  }

  /// Spreads [bill] across its later months: open copies are restated to match
  /// it, and already-seeded months with no copy get one. Dropping recurrence
  /// instead removes the open copies — they exist only because the bill
  /// recurred, and the user has just said it no longer does.
  ///
  /// Returns the rows it added or rewrote, plus the ids it removed, so the
  /// caller can re-point the affected reminders.
  ({List<Bill> rewritten, List<String> removedIds}) _propagateBillToFuture(
    Bill bill,
  ) {
    final later = _laterSeriesBills(bill);
    if (bill.seriesId == null) {
      return (rewritten: <Bill>[], removedIds: <String>[]);
    }
    if (!bill.isRecurring) {
      final removable = later.where(_billIsOpen).map((b) => b.id).toSet();
      if (removable.isEmpty) {
        return (rewritten: <Bill>[], removedIds: <String>[]);
      }
      _allBills = _allBills.where((b) => !removable.contains(b.id)).toList();
      return (rewritten: <Bill>[], removedIds: removable.toList());
    }

    final covered = later.map((b) => b.month).toSet();
    final toSeed = [
      for (final month in seededFutureBillMonths(bill.month))
        if (!covered.contains(month)) month,
    ];
    // A future month that only held a one-off bill has not carried last month's
    // recurring series in yet; seed siblings before adding [bill] there so the
    // new recurring row doesn't mark that month as already seeded on its own.
    for (final month in toSeed) {
      _seedRecurringBillsInMemory(month, excludeSeriesId: bill.seriesId);
    }

    final targetIds = later.where(_billIsOpen).map((b) => b.id).toSet();
    final touched = <Bill>[];
    final next = <Bill>[];
    for (final b in _allBills) {
      if (!targetIds.contains(b.id)) {
        next.add(b);
        continue;
      }
      final updated = _rewriteBillFrom(b, bill);
      touched.add(updated);
      next.add(updated);
    }

    for (final month in toSeed) {
      final seed = _billForMonth(bill, month);
      touched.add(seed);
      next.add(seed);
    }
    _allBills = next;
    return (rewritten: touched, removedIds: <String>[]);
  }

  void _propagateReceivableToFuture(Receivable receivable) {
    final later = _laterSeriesReceivables(receivable);
    if (receivable.seriesId == null) return;
    if (!receivable.isRecurring) {
      final removable = later.where(_receivableIsOpen).map((r) => r.id).toSet();
      if (removable.isEmpty) return;
      _allReceivables =
          _allReceivables.where((r) => !removable.contains(r.id)).toList();
      return;
    }

    final covered = later.map((r) => r.month).toSet();
    final toSeed = [
      for (final month in seededFutureReceivableMonths(receivable.month))
        if (!covered.contains(month)) month,
    ];
    for (final month in toSeed) {
      _seedRecurringReceivablesInMemory(
        month,
        excludeSeriesId: receivable.seriesId,
      );
    }

    final targetIds = later.where(_receivableIsOpen).map((r) => r.id).toSet();
    final next = [
      for (final r in _allReceivables)
        targetIds.contains(r.id) ? _rewriteReceivableFrom(r, receivable) : r,
      for (final month in toSeed) _receivableForMonth(receivable, month),
    ];
    _allReceivables = next;
  }

  void _propagateExpenseToFuture(BudgetedExpense expense) {
    final later = _laterSeriesExpenses(expense);
    if (expense.seriesId == null) return;
    if (!expense.isRecurring) {
      final removable = later.where(_expenseIsOpen).map((e) => e.id).toSet();
      if (removable.isEmpty) return;
      _allExpenses =
          _allExpenses.where((e) => !removable.contains(e.id)).toList();
      return;
    }

    final covered = later.map((e) => e.month).toSet();
    final toSeed = [
      for (final month in seededFutureExpenseMonths(expense.month))
        if (!covered.contains(month)) month,
    ];
    for (final month in toSeed) {
      _seedRecurringExpensesInMemory(month, excludeSeriesId: expense.seriesId);
    }

    final targetIds = later.where(_expenseIsOpen).map((e) => e.id).toSet();
    final next = [
      for (final e in _allExpenses)
        targetIds.contains(e.id) ? _rewriteExpenseFrom(e, expense) : e,
      for (final month in toSeed) _expenseForMonth(expense, month),
    ];
    _allExpenses = next;
  }

  /// [target] restated from [template]: every planning field comes from the
  /// template, while identity ([Bill.id], [Bill.month]) and settlement state
  /// stay the target's own. A staged [Bill.nextMonthAmount] is dropped — the
  /// user has just named an amount for every future month, which supersedes an
  /// override staged against the old one.
  Bill _rewriteBillFrom(Bill target, Bill template) => Bill(
        id: target.id,
        month: target.month,
        name: template.name,
        billType: template.billType,
        amount: template.amount,
        dueDay: template.dueDay,
        categoryId: template.categoryId,
        accountId: template.accountId,
        paymentNote: template.paymentNote,
        isRecurring: template.isRecurring,
        recurrenceType: template.recurrenceType,
        seriesId: template.seriesId,
        reminderDaysBefore: template.reminderDaysBefore,
        isPaid: target.isPaid,
        paidDate: target.paidDate,
        paidAmount: target.paidAmount,
        transactionId: target.transactionId,
        createdAt: target.createdAt,
      );

  Receivable _rewriteReceivableFrom(Receivable target, Receivable template) =>
      Receivable(
        id: target.id,
        month: target.month,
        name: template.name,
        receivableType: template.receivableType,
        amount: template.amount,
        // The template's day-of-month, re-pinned into the target's own month.
        expectedDate: template.expectedDate == null
            ? null
            : _dateInMonth(target.month, template.expectedDate!.day),
        categoryId: template.categoryId,
        accountId: template.accountId,
        isRecurring: template.isRecurring,
        recurrenceType: template.recurrenceType,
        seriesId: template.seriesId,
        isReceived: target.isReceived,
        receivedDate: target.receivedDate,
        receivedAmount: target.receivedAmount,
        transactionId: target.transactionId,
        reimbursementForTxnId: target.reimbursementForTxnId,
        installmentId: target.installmentId,
        installmentNumber: target.installmentNumber,
        // Rank is the user's arrangement of *that* month's list, not a property
        // of the series, so it stays where they put it.
        sortIndex: target.sortIndex,
        createdAt: target.createdAt,
      );

  BudgetedExpense _rewriteExpenseFrom(
    BudgetedExpense target,
    BudgetedExpense template,
  ) =>
      BudgetedExpense(
        id: target.id,
        month: target.month,
        name: template.name,
        budgetedType: template.budgetedType,
        allocatedAmount: template.allocatedAmount,
        categoryId: template.categoryId,
        note: template.note,
        accountId: template.accountId,
        destinationAccountId: template.destinationAccountId,
        isRecurring: template.isRecurring,
        recurrenceType: template.recurrenceType,
        seriesId: template.seriesId,
        isPaid: target.isPaid,
        spentAmount: target.spentAmount,
        transactionId: target.transactionId,
        createdAt: target.createdAt,
      );

  /// A fresh copy of [template] for [month]. Nothing settlement-related is
  /// carried: a month this seeds into starts unpaid.
  Bill _billForMonth(Bill template, String month) => Bill(
        id: _generateId(),
        month: month,
        name: template.name,
        billType: template.billType,
        amount: template.amount,
        dueDay: template.dueDay,
        categoryId: template.categoryId,
        accountId: template.accountId,
        paymentNote: template.paymentNote,
        isRecurring: true,
        recurrenceType: template.recurrenceType,
        seriesId: template.seriesId,
        reminderDaysBefore: template.reminderDaysBefore,
        createdAt: _clock(),
      );

  Receivable _receivableForMonth(Receivable template, String month) =>
      Receivable(
        id: _generateId(),
        month: month,
        name: template.name,
        receivableType: template.receivableType,
        amount: template.amount,
        expectedDate: template.expectedDate == null
            ? null
            : _dateInMonth(month, template.expectedDate!.day),
        categoryId: template.categoryId,
        accountId: template.accountId,
        isRecurring: true,
        recurrenceType: template.recurrenceType,
        seriesId: template.seriesId,
        sortIndex: template.sortIndex,
        createdAt: _clock(),
      );

  BudgetedExpense _expenseForMonth(BudgetedExpense template, String month) =>
      BudgetedExpense(
        id: _generateId(),
        month: month,
        name: template.name,
        budgetedType: template.budgetedType,
        allocatedAmount: template.allocatedAmount,
        categoryId: template.categoryId,
        note: template.note,
        accountId: template.accountId,
        destinationAccountId: template.destinationAccountId,
        isRecurring: true,
        recurrenceType: template.recurrenceType,
        seriesId: template.seriesId,
        createdAt: _clock(),
      );

  /// Later months that already hold user entries, so an "all months" save of a
  /// recurring item can seed itself into them right away.
  List<String> seededFutureBillMonths(String month) => _allBills
      .where((b) => !_isAutoStatement(b) && _isLaterMonth(b.month, month))
      .map((b) => b.month)
      .toSet()
      .toList()
    ..sort();

  List<String> seededFutureReceivableMonths(String month) => _allReceivables
      .where((r) => _isLaterMonth(r.month, month))
      .map((r) => r.month)
      .toSet()
      .toList()
    ..sort();

  List<String> seededFutureExpenseMonths(String month) => _allExpenses
      .where((e) => _isLaterMonth(e.month, month))
      .map((e) => e.month)
      .toSet()
      .toList()
    ..sort();

  /// Joins recurring rows saved before [Bill.seriesId] existed into series, so
  /// propagation reaches the months a long-standing user already has on disk.
  ///
  /// Rows are grouped by the only thing that ever linked them — name and type —
  /// and each group adopts the id of its earliest month. That choice is what
  /// makes the repair safe to run on every device: two phones backfilling the
  /// same data independently arrive at the same series token and stay in step,
  /// where a freshly generated id would have left them disagreeing forever.
  Future<void> _backfillSeriesIds() async {
    final bills = _stampMissingSeries<Bill>(
      _allBills,
      // An auto-generated statement is reissued from the card's real balance
      // every month, so it is not a series anyone edits forward.
      isSeriesMember: (b) => b.isRecurring && !b.isAutoStatement,
      keyOf: (b) => '${b.name.trim().toLowerCase()}|${b.billType.name}',
      monthOf: (b) => b.month,
      idOf: (b) => b.id,
      seriesOf: (b) => b.seriesId,
      withSeries: (b, series) => b.copyWith(seriesId: series),
    );
    if (bills != null) {
      _allBills = bills;
      await _storage.saveBills(_allBills);
    }

    final receivables = _stampMissingSeries<Receivable>(
      _allReceivables,
      isSeriesMember: (r) => r.isRecurring,
      keyOf: (r) => '${r.name.trim().toLowerCase()}|${r.receivableType.name}',
      monthOf: (r) => r.month,
      idOf: (r) => r.id,
      seriesOf: (r) => r.seriesId,
      withSeries: (r, series) => r.copyWith(seriesId: series),
    );
    if (receivables != null) {
      _allReceivables = receivables;
      await _storage.saveReceivables(_allReceivables);
    }

    final expenses = _stampMissingSeries<BudgetedExpense>(
      _allExpenses,
      isSeriesMember: (e) => e.isRecurring,
      keyOf: (e) => '${e.name.trim().toLowerCase()}|${e.budgetedType.name}',
      monthOf: (e) => e.month,
      idOf: (e) => e.id,
      seriesOf: (e) => e.seriesId,
      withSeries: (e, series) => e.copyWith(seriesId: series),
    );
    if (expenses != null) {
      _allExpenses = expenses;
      await _storage.saveBudgetedExpenses(_allExpenses);
    }
  }

  /// Groups [rows] into series and stamps the ones missing a series id.
  /// Returns null — "nothing to save" — when every member already has one,
  /// which is the steady state after the first run.
  List<T>? _stampMissingSeries<T>(
    List<T> rows, {
    required bool Function(T) isSeriesMember,
    required String Function(T) keyOf,
    required String Function(T) monthOf,
    required String Function(T) idOf,
    required String? Function(T) seriesOf,
    required T Function(T, String) withSeries,
  }) {
    final groups = <String, List<T>>{};
    var anyMissing = false;
    for (final row in rows) {
      if (!isSeriesMember(row)) continue;
      groups.putIfAbsent(keyOf(row), () => []).add(row);
      if (seriesOf(row) == null) anyMissing = true;
    }
    if (!anyMissing) return null;

    final seriesByKey = <String, String>{};
    groups.forEach((key, group) {
      // An id already agreed on by part of the group wins, so a half-migrated
      // set converges on one series instead of splitting into two.
      final adopted = group.map(seriesOf).whereType<String>().toList()..sort();
      final earliestFirst = group.toList()
        ..sort((a, b) => monthOf(a).compareTo(monthOf(b)));
      seriesByKey[key] = adopted.firstOrNull ?? idOf(earliestFirst.first);
    });

    return [
      for (final row in rows)
        if (!isSeriesMember(row) || seriesOf(row) != null)
          row
        else
          withSeries(row, seriesByKey[keyOf(row)]!),
    ];
  }

  // ─── Private helpers ──────────────────────────────────────────────────────────

  String _generateId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(9999)}';

  void _updateBill(Bill updated) {
    _allBills = [for (final b in _allBills) b.id == updated.id ? updated : b];
  }

  void _updateReceivable(Receivable updated) {
    _allReceivables = [
      for (final r in _allReceivables) r.id == updated.id ? updated : r,
    ];
  }

  void _updateExpense(BudgetedExpense updated) {
    _allExpenses = [
      for (final e in _allExpenses) e.id == updated.id ? updated : e,
    ];
  }

  TransactionRecord _buildOutflowTxn({
    required String id,
    required double amount,
    required String accountId,
    required String categoryId,
    required String description,
    required DateTime date,
    String? billId,
    String? installmentId,
  }) {
    return TransactionRecord(
      id: id,
      date: date,
      accountId: accountId,
      categoryId: categoryId,
      amount: amount,
      type: TransactionType.outflow,
      description: description,
      month: toMonthKey(date),
      billId: billId,
      installmentId: installmentId,
    );
  }

  TransactionRecord _buildInflowTxn({
    required String id,
    required double amount,
    required String accountId,
    required String categoryId,
    required String description,
    required DateTime date,
    String? receivableId,
  }) {
    return TransactionRecord(
      id: id,
      date: date,
      accountId: accountId,
      categoryId: categoryId,
      amount: amount,
      type: TransactionType.inflow,
      description: description,
      month: toMonthKey(date),
      receivableId: receivableId,
    );
  }

  Future<void> _checkAllBillsPaidXp() async {
    if (!_awardedXpLoaded) return; // don't award before the guard set loads
    final monthBills = bills;
    if (monthBills.isEmpty) return;
    // Re-read updated state — bills getter reads from _allBills which was updated
    final allPaid = monthBills.every((b) => b.isPaid);
    if (!allPaid) return;
    // Award the "all bills paid" XP at most once per month. Without the guard,
    // unpay/re-pay (or adding one more bill and paying it) farmed 50 XP each
    // time. markUnpaid never rescinds the award — the simplest non-exploitable
    // rule (you earned it once that month).
    final key = 'bills.allPaid/$_selectedMonth';
    if (_awardedXpKeys.contains(key)) return;
    _awardedXpKeys.add(key);
    await _storage.saveAwardedXpKeys(_awardedXpKeys);
    await _stats.addXp(50);
  }

  Future<void> _autoGenerateRecurringIfNeeded(String month) async {
    await _autoGenerateRecurringBills(month);
    await _autoGenerateRecurringReceivables(month);
    await _autoGenerateRecurringBudgetedExpenses(month);
  }

  /// Snapshots closed credit statements into bills, one per closed cycle that
  /// actually left money owing.
  ///
  /// Every date comes from the account's billing cycle (`utils/credit_cycle`):
  /// the bill is filed under the month its payment is DUE ([CreditCycle.
  /// dueMonthKey]) with that day as its due day, so a fixed due day and a
  /// "N days after statement" rule both land on the right date, and a cycle
  /// that closes on the 20th and is due the 5th never reads as overdue the
  /// moment it is generated.
  ///
  /// The amount is always the balance as of the cycle's CLOSE
  /// ([LedgerPresenter.payableAsOf]), never today's: this runs whenever the app
  /// is next opened, and anything charged after the close belongs to the next
  /// statement. A cycle that closed owing nothing gets no bill at all.
  ///
  ///   - Current month: billed once today has reached the close.
  ///   - Past months (from just after the oldest stored statement, and always
  ///     the previous month): billed while the payment is not yet past due,
  ///     or while a past-due cycle is still the card's latest closed one —
  ///     see [_pastCycleBillable]. Once a newer statement exists, a past-due
  ///     cycle's unpaid balance rides on it, so billing the old cycle as well
  ///     would count the same debt twice.
  ///
  /// This used to backfill past months with a ₱0 "review me" placeholder
  /// whenever the card owed something TODAY. Today's balance says nothing about
  /// an old cycle — a charge made the day after a close made that closed,
  /// empty statement look unpaid — so the placeholders are gone, and any
  /// already stored (unpaid, untransacted, ₱0) are swept up here first.
  Future<void> _autoGenerateCreditStatements() async {
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    final currentMonthKey = toMonthKey(now);
    var changed = false;

    // ── Sweep the ₱0 placeholders the old backfill left behind. An unpaid,
    // untransacted auto-statement for nothing is never a record the user acted
    // on; it only made the card read as "due".
    //
    // Also any open, untransacted auto-statement of a SUB-LIMIT: it has no
    // statement of its own (its months bill on the card's), so one generated
    // before the account became a sub-limit is a duplicate of the card's.
    final subLimitIds = {
      for (final a in _ledger.accounts)
        if (a.isSubLimit) a.id,
    };
    final beforeSweep = _allBills.length;
    _allBills = _allBills
        .where((b) => !(_isAutoStatement(b) &&
            !b.isPaid &&
            b.transactionId == null &&
            (b.amount <= 0 || subLimitIds.contains(b.accountId))))
        .toList();
    if (_allBills.length != beforeSweep) changed = true;

    // Null when the user has no categories yet: statements cannot be filed
    // without one, but installment charges (which bring their own) still post.
    final categoryId = _defaultCreditCategoryId();

    // ── De-duplicate GENERATED statement bills. A card carries at most one
    // auto-statement per month; a stray second one is an internal duplicate, so
    // dropping it loses nothing and needs no telling.
    //
    // A bill the USER made never evicts one, even for the same card+month.
    // [Bill.accountId] means "preferred payment account", so an ordinary bill
    // merely payable FROM a card was indistinguishable from that card's own
    // statement — and the eviction ran here, in a background pass on app open,
    // where nothing could tell you a row had just disappeared. A statement for
    // money you still owe is not something to delete on a guess. Both bills now
    // stand, and you decide which to keep: deleting the auto copy sticks,
    // because the generator below already declines to recreate a statement your
    // own bill covers.
    //
    // Paid or transacted auto-statements are authoritative and never removed.
    final covered =
        <String>{}; // 'accountId|month' held by an authoritative statement
    String? billKey(Bill b) =>
        b.accountId == null ? null : '${b.accountId}|${b.month}';
    bool isRemovableAuto(Bill b) =>
        _isAutoStatement(b) && !b.isPaid && b.transactionId == null;
    for (final b in _allBills) {
      final key = billKey(b);
      if (key != null && _isAutoStatement(b) && !isRemovableAuto(b)) {
        covered.add(key);
      }
    }
    // Pick the keeper the same way on every device: the deterministic id
    // first, then the lowest id. Walking the list in storage order let two
    // devices each keep their OWN copy and tombstone the other's, so a sync
    // deleted the statement on both (BPI Madness, Dec 2026).
    final removable = _allBills.where(isRemovableAuto).toList()
      ..sort(_compareStatementKeepers);
    final duplicateIds = <String>{};
    for (final b in removable) {
      final key = billKey(b);
      if (key == null) continue;
      if (covered.contains(key)) {
        duplicateIds.add(b.id); // another bill already covers this card+month
      } else {
        covered.add(key); // this auto-statement is the sole keeper
      }
    }
    if (duplicateIds.isNotEmpty) {
      _allBills = _allBills.where((b) => !duplicateIds.contains(b.id)).toList();
      changed = true;
    }

    final creditAccts =
        _ledger.accounts.where((a) => a.isActive && a.hasBillingCycle);

    // Determine the earliest month to backfill from (one after the oldest
    // existing auto-statement, or the current month when there are none).
    final existingMonths =
        _allBills.where(_isAutoStatement).map((b) => b.month).toList()..sort();
    var startMonth = existingMonths.isEmpty
        ? currentMonthKey
        : nextMonth(existingMonths.first);

    // Never let the window close past today. The oldest auto-statement can sit
    // in the current month (the first card to close this month) or even a
    // future one (a shifted card files under its next-month due date), and
    // nextMonth() then pushed startMonth beyond currentMonthKey — which made
    // the loop below evaluate NO months and silently skip *every* card. A
    // second card whose statement day fell after the first card's then never
    // got billed for that month, and never would: the window stayed shut on
    // each later run too.
    //
    // And always reach back one month: the cycle that closed last month is
    // often still payable now (closes the 20th, due the 5th), and with no older
    // statement on file — a first run — it was never looked at.
    final prevMonthKey = previousMonth(currentMonthKey);
    if (startMonth.compareTo(prevMonthKey) > 0) startMonth = prevMonthKey;

    // Build the list of months to evaluate (startMonth … currentMonth).
    final monthsToCheck = <String>[];
    var cursor = startMonth;
    while (cursor.compareTo(currentMonthKey) <= 0) {
      monthsToCheck.add(cursor);
      cursor = nextMonth(cursor);
    }

    for (final month in monthsToCheck) {
      final isCurrentMonth = month == currentMonthKey;
      final monthStart = DateTime.parse('$month-01');

      for (final a in creditAccts) {
        // The statement closing in [month], and the month its payment is due
        // in — the cycle month itself, or a later one.
        final cycle = a.cycleClosingIn(monthStart.year, monthStart.month)!;
        final dueMonth = cycle.dueMonthKey;

        // Bill this cycle's installment months onto the card first, so the
        // statement amount below — the card's balance at close — includes
        // them. Only for a cycle that has closed and is not yet past due:
        // older cycles are never revisited, and a statement already settled
        // is left exactly as the user paid it.
        final closed = !(isCurrentMonth && today.isBefore(cycle.close));
        final billable =
            closed && (isCurrentMonth || _pastCycleBillable(a, cycle, today));
        if (billable && !_cycleSettled(a.id, dueMonth)) {
          await _billInstallmentCharges(a, cycle);
        }

        // If the user deleted/dismissed this statement, do not regenerate it.
        if (_dismissedAutoStatementKeys.contains('${a.id}|$dueMonth')) continue;

        // (A "legacy" guard used to sit here: it skipped a shifted card's past
        // cycle when a settled auto-statement was filed under the cycle month.
        // But the PREVIOUS cycle's statement is filed under that month by
        // design — closes Oct 15, due Nov 4, month 2026-11 — so once it was
        // paid, the Nov 15 cycle was never billed after Dec 1. Statements
        // filed the old way all predate July 2026 and lie far outside the
        // window that can still be billed, so the guard is gone.)

        // The user already tracks this card's statement for the due month (a
        // hand-keyed statement, or a recurring credit-card bill). Generating on
        // top would duplicate it — and keep coming back after they delete the
        // auto copy — so skip. (dupe-statement bug)
        //
        // Only a CREDIT-CARD-type bill counts. [Bill.accountId] is the
        // "preferred payment account", so this used to read any bill payable
        // FROM the card as that card's statement: setting an ordinary utility
        // bill to be paid from a card silently stopped that card being billed
        // for the month. Bill type is the one signal that separates "this IS
        // the card's statement" from "I pay this USING the card"; a bill filed
        // under another type falls through to generation, leaving a visible
        // duplicate to resolve rather than a missing statement.
        final userBillCoversCard = _allBills.any((b) =>
            !_isAutoStatement(b) &&
            b.billType == BillType.creditCard &&
            b.accountId == a.id &&
            b.month == dueMonth);
        if (userBillCoversCard) continue;

        // Current month: the statement does not exist until it closes. Past
        // months: see [_pastCycleBillable].
        if (!billable) continue;

        // Bill the balance as of the cycle's CLOSE date. Installment months
        // due this cycle are already in it — charged onto the card above —
        // so there is no separate installment sum to add, and no "paid this
        // month" exclusion to shrink the statement after a part payment.
        final amount = _ledger.payableAsOf(a.id, cycle.close);

        if (amount <= 0) continue;

        final existing = _allBills
            .where((b) =>
                _isAutoStatement(b) &&
                b.accountId == a.id &&
                b.month == dueMonth)
            .firstOrNull;

        if (existing != null) {
          if (!existing.isPaid &&
              existing.transactionId == null &&
              (existing.amount - amount).abs() > 0.005) {
            _allBills = [
              for (final b in _allBills)
                b.id == existing.id ? b.copyWith(amount: amount) : b
            ];
            changed = true;
          }
          continue;
        }
        if (categoryId == null) continue;

        _allBills = [
          ..._allBills,
          Bill(
            id: Bill.autoStatementIdFor(a.id, dueMonth),
            name: '${a.name} statement',
            billType: BillType.creditCard,
            amount: amount,
            dueDay: cycle.due.day,
            month: dueMonth,
            categoryId: categoryId,
            accountId: a.id,
            paymentNote: Bill.autoStatementNote,
            createdAt: _clock(),
          ),
        ];
        changed = true;
      }
    }

    // Settle what the ledger says is paid — payments made since each close,
    // including ones made before the statement was generated just now.
    if (_refreshStatementProgress()) changed = true;

    if (changed) await _storage.saveBills(_allBills);
  }

  /// True when the statement for [accountId]'s cycle due in [dueMonth] was
  /// already settled — paid, or paid through a linked entry — by an
  /// auto-statement or a hand-keyed credit-card bill. Such a cycle gets no
  /// installment charges posted after the fact: the user paid it as it stood.
  bool _cycleSettled(String accountId, String dueMonth) => _allBills.any((b) =>
      b.accountId == accountId &&
      (b.isPaid || b.transactionId != null) &&
      b.billType == BillType.creditCard &&
      b.month == dueMonth);

  /// Whether a cycle that closed in a PAST month can still be billed:
  ///
  ///   - its payment is not yet past due, or
  ///   - it is past due but still the card's LATEST closed cycle — the next
  ///     one has not closed yet — and the card was billed before.
  ///
  /// A past-due cycle used to be skipped outright, on the grounds that what
  /// it left unpaid rides on the newer statement. That only holds once a newer
  /// statement exists. Until the next close there is none, so a statement
  /// that failed to generate in time (a sync conflict deleted it, or the app
  /// was not opened between close and due) stayed missing — and with it the
  /// installment months due that cycle — while the bank's bill was real and
  /// overdue. Now it comes back, late, until the next close takes over.
  ///
  /// "Billed before" (an older statement for the card on file) keeps a first
  /// run quiet: a card added today has no record of what it owed at a close
  /// weeks ago, and an overdue statement made up from today's balance would be
  /// a guess.
  bool _pastCycleBillable(
      FinancialAccount a, CreditCycle cycle, DateTime today) {
    if (!cycle.due.isBefore(today)) return true;
    final next = a.cycleClosingIn(cycle.close.year, cycle.close.month + 1);
    if (next == null || !today.isBefore(next.close)) return false;
    final dueMonth = cycle.dueMonthKey;
    return _allBills.any((b) =>
        b.accountId == a.id &&
        b.billType == BillType.creditCard &&
        b.month.compareTo(dueMonth) < 0);
  }

  /// Orders duplicate auto-statements so the one to KEEP comes first, the
  /// same on every device: the deterministic [Bill.autoStatementIdFor] wins,
  /// then the lowest id.
  static int _compareStatementKeepers(Bill x, Bill y) {
    final xd = x.accountId != null &&
        x.id == Bill.autoStatementIdFor(x.accountId!, x.month);
    final yd = y.accountId != null &&
        y.id == Bill.autoStatementIdFor(y.accountId!, y.month);
    if (xd != yd) return xd ? -1 : 1;
    return x.id.compareTo(y.id);
  }

  /// Set when a generator run had to skip installment charges because the
  /// ledger was still loading; the ledger's next notify re-runs it.
  bool _installmentChargesPending = false;

  /// Bills every active installment month due on [account]'s statement
  /// [cycle] onto the card: one outflow per missing month, in the plan's
  /// category, dated the close (so [LedgerPresenter.payableAsOf] at the close
  /// includes it). Each raises the card balance and, counting toward
  /// [Installment.paidCount], releases that month from the hold — total owed
  /// is unchanged, the month just moves from unbilled to billed.
  ///
  /// Idempotent by COUNT, not month key: a plan should have
  /// [installmentChargesDueAt] charges by this statement; only the
  /// shortfall below [Installment.paidCount] is posted. Payment records booked
  /// under the old model (and manual "Mark paid" charges) count too, so they
  /// are never billed again. Ids are deterministic per plan and number, so a
  /// second device billing the same cycle writes the same rows.
  Future<void> _billInstallmentCharges(
    FinancialAccount account,
    CreditCycle cycle,
  ) async {
    // Counting against a half-loaded ledger would bill everything again.
    if (_ledger.isLoading) {
      _installmentChargesPending = true;
      return;
    }
    final source = _installments;
    final plans = (source == null || source.isLoading)
        ? await _storage.loadInstallments()
        : source.installments;
    // A purchase record that lost its flag counts as a billed month and would
    // stop its plan from being billed; put the flag back before counting.
    await _ledger.repairInstallmentPurchaseFlags(plans);
    // The card's own plans, and those of its sub-limits: a sub-limit holds
    // its plans' unbilled months against its own limit, but each month is
    // billed here, on the card's statement.
    final billedHere = {
      account.id,
      for (final a in _ledger.accounts)
        if (a.isSubLimit && a.billedWithAccountId == account.id) a.id,
    };
    final onCard = plans
        .where((i) =>
            i.isActive &&
            billedHere.contains(i.accountId) &&
            installmentChargesDueAt(account, i, cycle) > 0)
        .toList();
    if (onCard.isEmpty) return;
    if (onCard.any((i) => i.categoryId == null) &&
        !_ledger.categories.any((c) => c.id == kInstallmentCategoryId)) {
      await _ledger.addCategory(installmentFallbackCategory());
    }

    // From here to the post there is no `await`, so the shortfall is computed
    // and appended to the ledger in one synchronous step — a concurrent run
    // (load and a month change) sees these charges and posts nothing.
    final txns = _ledger.allTransactions;
    final ids = {for (final t in txns) t.id};
    final close =
        DateTime(cycle.close.year, cycle.close.month, cycle.close.day);
    final charges = <TransactionRecord>[];
    for (final plan in onCard) {
      final due = installmentChargesDueAt(account, plan, cycle);
      var number = plan.paidCount(txns);
      while (number < due) {
        number++;
        var n = number;
        while (ids.contains(plan.chargeId(n))) {
          n++;
        }
        final id = plan.chargeId(n);
        ids.add(id);
        charges.add(plan.chargeRecord(
          recordId: id,
          number: number,
          accountId: account.id,
          date: close,
          month: toMonthKey(close),
          categoryId: plan.categoryId ?? kInstallmentCategoryId,
        ));
      }
    }
    await _ledger.postSystemTransactions(charges);
  }

  // ─── Credit account helpers ───────────────────────────────────────────────────

  /// All active liability accounts (credit card, credit line, BNPL).
  /// What [cards] owe in total, installments included — the dashboard's
  /// "Owe" figure, so the two pages agree.
  double totalCreditOwed(Iterable<FinancialAccount> cards) =>
      cards.fold(0.0, (s, c) => s + c.totalDebt);

  List<FinancialAccount> get creditAccounts =>
      _ledger.accounts.where((a) => a.isActive && a.isLiability).toList();

  /// The [creditAccounts] that owe something right now — the rows of the
  /// credit cards card on the Bills tab, each with a Pay action.
  List<FinancialAccount> get creditAccountsWithBalance =>
      creditAccounts.where((c) => c.currentPayable > 0).toList();

  /// Unused credit across [creditAccounts]. A card over its limit counts as
  /// zero, not as negative room.
  double get totalCreditAvailable => creditAccounts.fold(
      0.0, (s, c) => s + (c.availableCredit ?? 0).clamp(0, double.infinity));

  /// What [creditAccounts] owe right now: the sum of each card's
  /// [FinancialAccount.currentPayable]. The same measure picks the rows of
  /// the credit cards card ([creditAccountsWithBalance]) and its empty state,
  /// so the summary and the rows never disagree.
  double get creditOwedNow =>
      creditAccounts.fold(0.0, (s, c) => s + c.currentPayable);

  /// Installment months [creditAccounts] will still bill, not yet on any
  /// statement. Named apart from [creditOwedNow], never added to it.
  double get creditUnbilledInstallments => creditAccounts.fold(
      0.0,
      (s, c) =>
          s + (c.unbilledInstallments > 0 ? c.unbilledInstallments : 0.0));

  /// The line under the credit cards card title: what is owed now across how
  /// many lines, any installments not yet billed (named separately), and what
  /// is still available. Shared by mobile and web v2.
  String get creditLinesDescription {
    final cards = creditAccounts;
    final owed = creditOwedNow;
    final unbilled = creditUnbilledInstallments;
    if (owed <= 0 && unbilled <= 0) return 'No outstanding balance';
    return [
      if (owed > 0)
        'Owe ${formatPeso(owed)} across '
            '${creditAccountsWithBalance.length} of ${cards.length} '
            '${_plural(cards.length, 'line')}'
      else
        'Nothing owed now',
      if (unbilled > 0)
        '${formatPeso(unbilled)} in installments not yet billed',
      '${formatPeso(totalCreditAvailable)} available · pay anytime',
    ].join(' · ');
  }

  /// The detail line under one credit card: how much of its limit is free,
  /// how much is used when that is half or more, and its statement and due
  /// days. Shared by mobile and web v2.
  String creditLineSubtitle(FinancialAccount card) {
    final limit = card.creditLimit;
    final parts = <String>[];
    if (limit == null) {
      parts.add('No credit limit set');
    } else {
      final u = card.utilization ?? 0;
      if (u >= 0.5) parts.add('${(u * 100).round()} % used');
      parts.add('${formatPeso((card.availableCredit ?? 0).clamp(0, limit))} '
          'of ${formatPeso(limit)} available');
    }
    if (card.isSubLimit) {
      // No statement of its own: its months appear on the card's.
      final billing = billingAccountOf(card, _ledger.accounts);
      parts.add(billing.id == card.id
          ? 'card not found'
          : 'billed with ${billing.name}');
      return parts.join(' · ');
    }
    if (card.statementDay != null) {
      parts.add('statement ${ordinalDay(card.statementDay!)}');
    }
    if (card.paymentDueDay != null) {
      parts.add('due ${ordinalDay(card.paymentDueDay!)}');
    } else if (card.dueDaysAfterStatement != null) {
      parts.add('due ${card.dueDaysAfterStatement} days after');
    }
    return parts.join(' · ');
  }

  /// Accounts a card payment ([quickPayCard]) can come from: active and not a
  /// liability — you can't pay one card from another. Shared by the mobile
  /// Settle sheet and the web card-payment dialog so they offer the same list.
  List<FinancialAccount> get cardPayerAccounts =>
      _ledger.accounts.where((a) => a.isActive && !a.isLiability).toList();

  /// Non-liability accounts eligible to fund payment of [bill]. For a bill
  /// whose target account is a liability (CC, BNPL) the payer must be a
  /// non-liability account — you can't pay a CC from itself. For other bills
  /// all accounts are returned.
  List<FinancialAccount> payerAccountsFor(Bill? bill) {
    final targetId = bill?.accountId;
    if (targetId == null) return _ledger.accounts;
    final targetIsLiability = _ledger.accounts
        .where((a) => a.id == targetId)
        .any((a) => a.isLiability);
    if (!targetIsLiability) return _ledger.accounts;
    return _ledger.accounts.where((a) => !a.isLiability).toList();
  }

  /// Accounts eligible to receive [receivable]'s money: active and
  /// non-liability. The inflow-direction mirror of [payerAccountsFor].
  ///
  /// Liabilities are excluded because [markReceivableReceived] posts a plain
  /// **inflow** — crediting a credit card would record income against the card
  /// instead of paying it down. (Paying a card down from a receipt is
  /// [quickPayCard], a transfer.) Everything else you can deposit into stays
  /// eligible, savings and goal pockets included: web previously restricted the
  /// destination to `isLiquid`, which is bank/ewallet/cash only, so a salary
  /// landing in savings could not be recorded there at all.
  ///
  /// [receivable] is accepted for symmetry with [payerAccountsFor] and for
  /// future per-record rules; the current rule does not depend on it.
  List<FinancialAccount> depositAccountsFor(Receivable? receivable) =>
      _ledger.accounts.where((a) => a.isActive && !a.isLiability).toList();

  /// The destination account to preselect for [receivable]: its saved default
  /// when still eligible, else the first liquid account, else the first
  /// eligible one, else null.
  ///
  /// Single source of truth for the rule so mobile and web cannot drift — they
  /// already had, offering different account sets for the same action.
  String? preferredDepositAccountId(Receivable? receivable) {
    final eligible = depositAccountsFor(receivable);
    if (eligible.isEmpty) return null;
    final saved = receivable?.accountId;
    if (saved != null && eligible.any((a) => a.id == saved)) return saved;
    // Falling back to liquid first keeps the default users see today; the wider
    // eligible set only widens what they can *choose*.
    final liquid = eligible.where((a) => a.isLiquid).toList();
    return liquid.isNotEmpty ? liquid.first.id : eligible.first.id;
  }

  /// Pays down a credit card balance directly without requiring a statement
  /// bill. Cash leaves [fromAccountId] and the card's owed balance decreases
  /// via [LedgerPresenter.addTransfer] (same path as paying a CC bill).
  Future<void> quickPayCard({
    required String accountId,
    required String fromAccountId,
    required double amount,
    DateTime? date,
    String? note,
  }) async {
    final account =
        _ledger.accounts.where((a) => a.id == accountId).firstOrNull;
    if (account == null || !account.isLiability) return;
    final when = date ?? _clock();
    // Stamp the transfer with the statement it pays, so undoing that
    // statement's payment takes this transfer back out too.
    final statement = findOpenCreditStatement(_allBills, accountId);
    await _ledger.addTransfer(
      fromAccountId: fromAccountId,
      toAccountId: accountId,
      amount: amount,
      description: '${account.name} payment',
      date: when,
      note: note,
      billId: statement?.id,
    );

    // Settle the statement from the ledger: paying it in full closes it even
    // with newer charges on the card, and a partial payment leaves it open
    // with what is left. (This used to wait for the WHOLE card to reach ₱0.)
    var changed = _refreshStatementProgress();

    // A hand-keyed credit-card bill that maps to no billing cycle has no
    // ledger-derived state, so it keeps the old rule: settled once the card
    // is cleared.
    final stillOwed = _ledger.accounts
            .where((a) => a.id == accountId)
            .firstOrNull
            ?.currentPayable ??
        0;
    if (stillOwed <= 0) {
      final month = toMonthKey(when);
      final flagOnly = _allBills
          .where((b) =>
              b.accountId == accountId &&
              !b.isPaid &&
              b.billType == BillType.creditCard &&
              b.month.compareTo(month) >= 0 &&
              _statementCycle(b) == null)
          .toList();
      for (final b in flagOnly) {
        _updateBill(b.copyWith(
          isPaid: true,
          paidDate: when,
          paidAmount: b.amount,
        ));
        changed = true;
      }
    }
    if (changed) {
      safeNotify();
      await _storage.saveBills(_allBills);
    }
    await _notifyDependents();
  }

  /// (Re)schedules or cancels each credit account's payment-due reminder,
  /// respecting the global bills-reminder toggle ([enabled], or the cached
  /// preference when omitted).
  ///
  /// One shot, at 9:00 on the due date of the account's open statement (see
  /// [findOpenCreditStatement]), and cancelled when no statement is waiting on
  /// payment. This used to repeat monthly on the account's due day whether or
  /// not anything was due — so a card whose statement closed at ₱0 still said
  /// "payment is due today" — and could not express a days-after-close rule.
  Future<void> _syncCreditDueReminders([bool? enabled]) async {
    if (_ledger.isLoading) return; // accounts unknown — next sync covers it
    final on = enabled ?? _billsReminderEnabled;
    for (final a in _ledger.accounts.where((a) => a.isLiability)) {
      final statement =
          on && a.isActive ? findOpenCreditStatement(_allBills, a.id) : null;
      // Once the minimum is covered nothing is DUE (no late fee), so there
      // is nothing to remind about.
      final minimumMet = statement != null &&
          CreditStatementProgress.ofBill(statement, a).minimumMet;
      final due = statement == null || minimumMet
          ? null
          : creditStatementDueDate(statement);
      if (due != null) {
        await _notifications.scheduleCreditStatementDueReminder(
          accountId: a.id,
          accountName: a.name,
          dueDate: due,
        );
      } else {
        await _notifications.cancelCreditDueReminder(a.id);
      }
    }
  }

  /// First expense category (or any category) to satisfy [Bill.categoryId];
  /// null when the user has no categories yet.
  String? _defaultCreditCategoryId() {
    final cats = _ledger.categories;
    if (cats.isEmpty) return null;
    final expense = cats.where((c) => c.type == CategoryType.expense).toList();
    return (expense.isEmpty ? cats.first : expense.first).id;
  }

  bool _seedRecurringBillsInMemory(String month, {String? excludeSeriesId}) {
    // Auto-generated credit statements and one-off entries placed into a future
    // month don't count as "recurring series already generated", otherwise a
    // single moved bill or closed statement would suppress recurring copies.
    final alreadySeeded = _allBills
        .any((b) => b.month == month && b.isRecurring && !_isAutoStatement(b));
    if (alreadySeeded) return false;

    final prev = previousMonth(month);
    // Credit-card statements are handled by the live auto-statement snapshot
    // (real balance for the current month, nothing for the future). Copying a
    // recurring credit-card bill forward would stamp a frozen amount onto every
    // future month the user opens — the proliferation bug — so exclude them.
    final recurringFromPrev = _allBills
        .where((b) =>
            b.month == prev &&
            b.isRecurring &&
            b.billType != BillType.creditCard &&
            (excludeSeriesId == null ||
                (b.seriesId ?? b.id) != excludeSeriesId))
        .toList();
    if (recurringFromPrev.isEmpty) return false;

    // A copy is created now: it gets its own stamp, not the source's.
    final now = _clock();
    final copies = recurringFromPrev.map((b) => Bill(
          id: _generateId(),
          name: b.name,
          billType: b.billType,
          amount: b.nextMonthAmount ?? b.amount,
          dueDay: b.dueDay,
          month: month,
          categoryId: b.categoryId,
          accountId: b.accountId,
          paymentNote: b.paymentNote,
          isRecurring: b.isRecurring,
          recurrenceType: b.recurrenceType,
          // Inherit the series so a later edit can find this copy again. Fall
          // back to the source's id for a row that predates seriesId and has
          // not been through the backfill yet.
          seriesId: b.seriesId ?? b.id,
          reminderDaysBefore: b.reminderDaysBefore,
          createdAt: now,
        ));
    _allBills = [..._allBills, ...copies];
    return true;
  }

  Future<void> _autoGenerateRecurringBills(String month) async {
    if (_seedRecurringBillsInMemory(month)) {
      await _storage.saveBills(_allBills);
    }
  }

  bool _seedRecurringReceivablesInMemory(
    String month, {
    String? excludeSeriesId,
  }) {
    // One-off receivables (reimbursements, installment payback rows, moved
    // entries) must not block recurring receivables like Salary from seeding.
    final alreadySeeded =
        _allReceivables.any((r) => r.month == month && r.isRecurring);
    if (alreadySeeded) return false;

    final prev = previousMonth(month);
    final recurringFromPrev = _allReceivables
        .where((r) =>
            r.month == prev &&
            r.isRecurring &&
            (excludeSeriesId == null ||
                (r.seriesId ?? r.id) != excludeSeriesId))
        .toList();
    if (recurringFromPrev.isEmpty) return false;

    final parts = month.split('-');
    final year = int.parse(parts[0]);
    final monthNum = int.parse(parts[1]);
    final lastDay = DateTime(year, monthNum + 1, 0).day;
    // A copy is created now: it gets its own stamp, not the source's.
    final now = _clock();
    final copies = recurringFromPrev.map((r) {
      // Clamp the day to the target month's length so a 31st-of-the-month
      // receivable copied into February doesn't silently drift into March.
      // A recurring entry without a set day defaults to the 1st.
      final day = (r.expectedDate?.day ?? 1).clamp(1, lastDay);
      final expectedDate = DateTime(year, monthNum, day);
      return Receivable(
        id: _generateId(),
        name: r.name,
        receivableType: r.receivableType,
        amount: r.nextMonthAmount ?? r.amount,
        expectedDate: expectedDate,
        month: month,
        categoryId: r.categoryId,
        accountId: r.accountId,
        isRecurring: r.isRecurring,
        recurrenceType: r.recurrenceType,
        seriesId: r.seriesId ?? r.id,
        // Carry the hand-set rank forward so a grouping the user arranged last
        // month isn't shuffled the moment the new month seeds itself.
        sortIndex: r.sortIndex,
        createdAt: now,
      );
    });
    _allReceivables = [..._allReceivables, ...copies];
    return true;
  }

  Future<void> _autoGenerateRecurringReceivables(String month) async {
    if (_seedRecurringReceivablesInMemory(month)) {
      await _storage.saveReceivables(_allReceivables);
    }
  }

  /// Whether [e] funds a goal that has already reached its target.
  ///
  /// A monthly set-aside is a contribution toward a long-term goal; once the
  /// goal is met the contribution is finished, so next month should not be
  /// generated. This is the right layer for it — the set-aside *is* the monthly
  /// commitment, where a budget row is only a view of one.
  ///
  /// Deliberately only stops the NEXT month. The current month's set-aside
  /// stands even if the goal completes today: it is a commitment already made,
  /// and making an obligation vanish mid-month would move the forecast with no
  /// action from the user — the same class of surprise as the double-count this
  /// change set removes. The user can still delete it if they want it gone now.
  ///
  /// Only goal accounts have a target. An ordinary savings fund runs
  /// indefinitely — a rainy-day fund is never "done".
  bool _goalIsFunded(BudgetedExpense e) {
    final destination = e.destinationAccountId;
    if (destination == null) return false;
    final account = accounts.where((a) => a.id == destination).firstOrNull;
    if (account == null) return false;
    // Reads the lifecycle stamp, not the live balance. Testing `balance >=
    // target` meant that spending a completed goal dropped it back under target
    // and the recurring set-aside resumed — quietly re-saving ₱2,000/month for
    // a phone already bought. Funded and redeemed both end the recurrence;
    // restarting the goal clears the stamp and starts it again.
    return account.goalStage == GoalStage.funded ||
        account.goalStage == GoalStage.redeemed;
  }

  bool _seedRecurringExpensesInMemory(
    String month, {
    String? excludeSeriesId,
  }) {
    // Only skip a month that already has recurring set-asides, so a one-off
    // set-aside created for or moved into a future month never blocks recurring
    // set-asides from generating when that month opens.
    final alreadySeeded =
        _allExpenses.any((e) => e.month == month && e.isRecurring);
    if (alreadySeeded) return false;

    final prev = previousMonth(month);
    final recurringFromPrev = _allExpenses
        .where((e) =>
            e.month == prev &&
            e.isRecurring &&
            !_goalIsFunded(e) &&
            (excludeSeriesId == null ||
                (e.seriesId ?? e.id) != excludeSeriesId))
        .toList();
    if (recurringFromPrev.isEmpty) return false;

    // A copy is created now: it gets its own stamp, not the source's.
    final now = _clock();
    final copies = recurringFromPrev.map((e) => BudgetedExpense(
          id: _generateId(),
          name: e.name,
          budgetedType: e.budgetedType,
          month: month,
          // Carry the pre-set next-month amount when the user staged one,
          // otherwise repeat this month's allocation. Never copy spentAmount —
          // the new month starts unfunded.
          allocatedAmount: e.nextMonthAmount ?? e.allocatedAmount,
          categoryId: e.categoryId,
          note: e.note,
          accountId: e.accountId,
          destinationAccountId: e.destinationAccountId,
          isRecurring: e.isRecurring,
          recurrenceType: e.recurrenceType,
          seriesId: e.seriesId ?? e.id,
          createdAt: now,
        ));
    _allExpenses = [..._allExpenses, ...copies];
    return true;
  }

  Future<void> _autoGenerateRecurringBudgetedExpenses(String month) async {
    if (_seedRecurringExpensesInMemory(month)) {
      await _storage.saveBudgetedExpenses(_allExpenses);
    }
  }
}
