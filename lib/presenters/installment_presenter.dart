import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/installment.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/presenters/stats_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_month_scope.dart';
import 'package:intermittent_fasting/services/storage_service.dart';
import 'package:intermittent_fasting/utils/credit_cycle.dart';
import 'package:intermittent_fasting/utils/finance_format.dart';
import 'package:intermittent_fasting/utils/safe_notifier.dart';
import 'package:intl/intl.dart';

// Sentinel for [InstallmentPresenter.buildInstallment]: "keep the category".
const Object _keepCategory = Object();

// Sentinel for [InstallmentPresenter.buildInstallment]: "keep the person".
const Object _keepPaidFor = Object();

/// [InstallmentPresenter.buildInstallment] sentinel: keep the existing plan's
/// received date (the web form has no field for it).
const Object _keepPosted = Object();

/// What the add/edit installment form shows under the interest-rate chips.
class InstallmentInterestPreview {
  final double totalInterest;
  final double totalPayable;

  /// "Interest: ₱1,440.00 (1%/mo) · Total payable: ₱13,440.00".
  final String label;

  const InstallmentInterestPreview({
    required this.totalInterest,
    required this.totalPayable,
    required this.label,
  });
}

/// The installment form's review step (Plan 067): what saving the plan
/// commits to, as display strings. Built by [InstallmentPresenter.reviewPlan].
class InstallmentReview {
  /// First and last payment month: "Feb 2027".
  final String firstMonth;
  final String lastMonth;

  /// "₱1,250.00 × 12".
  final String monthly;

  /// Monthly × months — what the card will bill, interest included.
  final String total;

  /// "None", "1 month", "3 months".
  final String deferral;

  /// Close date of the statement that bills the first payment ("Jan 15,
  /// 2027"), or why there is none ("No billing cycle on this card").
  final String statementClose;

  /// Due date of the first payment ("Feb 4, 2027"), or "Not set".
  final String firstDue;

  /// The first payment month is not the month the card's cycle gives: "Set
  /// by hand: Dec 2026 · computed: Feb 2027". Null when they agree or the
  /// card has no cycle.
  final String? startMonthWarning;

  /// The month the card's cycle gives ('YYYY-MM') when the plan may take it,
  /// for the "Use Feb 2027" button. Null when a month is already billed.
  final String? suggestedStartMonth;

  /// "Use Feb 2027".
  final String? suggestedStartLabel;

  const InstallmentReview({
    required this.firstMonth,
    required this.lastMonth,
    required this.monthly,
    required this.total,
    required this.deferral,
    required this.statementClose,
    required this.firstDue,
    this.startMonthWarning,
    this.suggestedStartMonth,
    this.suggestedStartLabel,
  });
}

/// One row of the start-month review list (Plan 068): a plan saved before
/// start months were computed, whose month differs from its card's cycle.
class StartMonthReviewItem {
  final String id;
  final String name;

  /// "Madness Limit · bought Sep 25 · deferred 3 mos".
  final String detail;

  /// "Saved: Dec 2026".
  final String stored;

  /// "Card cycle: Feb 2027".
  final String computed;

  /// "Use Feb 2027" / "Keep Dec 2026".
  final String useLabel;
  final String keepLabel;

  const StartMonthReviewItem({
    required this.id,
    required this.name,
    required this.detail,
    required this.stored,
    required this.computed,
    required this.useLabel,
    required this.keepLabel,
  });
}

class InstallmentPresenter extends ChangeNotifier with SafeNotifier {
  InstallmentPresenter(
    StorageService storage,
    LedgerPresenter ledger,
    StatsPresenter stats, {
    TreasuryMonthScope? monthScope,
  })  : _storage = storage,
        _ledger = ledger,
        _stats = stats,
        _monthScope = monthScope {
    if (monthScope != null) {
      _selectedMonth = monthScope.month;
      monthScope.addListener(_adoptScopeMonth);
    }
    _ledger.onSpawnInstallment = addInstallment;
    _ledger.onUpdateInstallment = updateInstallment;
    _ledger.onDeleteInstallment = _removePlan;
    _ledger.installmentResolver = findById;
    // A computed start month follows its card's cycle (Plan 068), and the
    // cycle lives on the ledger's accounts — so watch them (rule 8).
    _ledger.addListener(_syncStartMonths);
    load();
  }

  final StorageService _storage;
  final LedgerPresenter _ledger;
  final StatsPresenter _stats;

  /// Shared "month being read" across the Treasury tabs; null when unshared.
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
    _ledger.removeListener(_syncStartMonths);
    if (_ledger.onSpawnInstallment == addInstallment) {
      _ledger.onSpawnInstallment = null;
    }
    if (_ledger.onUpdateInstallment == updateInstallment) {
      _ledger.onUpdateInstallment = null;
    }
    if (_ledger.onDeleteInstallment == _removePlan) {
      _ledger.onDeleteInstallment = null;
    }
    if (_ledger.installmentResolver == findById) {
      _ledger.installmentResolver = null;
    }
    super.dispose();
  }

  bool _isLoading = true;
  String _selectedMonth = toMonthKey(DateTime.now());
  List<Installment> _installments = [];

  /// Persisted one-time-XP-award guards (see [StorageService.keyAwardedXpKeys]).
  /// Without this, the completion (+50) and all-due-paid (+20) XP were
  /// re-awardable via markUnpaid/markPaid cycles.
  final Set<String> _awardedXpKeys = {};
  bool _awardedXpLoaded = false;

  // ─── Public state ─────────────────────────────────────────────────────────────

  bool get isLoading => _isLoading;
  String get selectedMonth => _selectedMonth;
  List<FinancialAccount> get accounts => _ledger.accounts;
  List<FinanceCategory> get categories => _ledger.categories;

  /// Credit accounts (credit cards, credit lines, BNPL) eligible to hold
  /// installments. Non-liability accounts (savings, bank, cash) cannot hold
  /// borrowed installment debt.
  List<FinancialAccount> get creditAccounts =>
      _ledger.accounts.where((a) => a.isActive && a.isLiability).toList();

  void setMonth(String month) {
    _selectedMonth = month;
    _monthScope?.setMonth(month); // keep Ledger/Bills/Budget in step
    safeNotify();
  }

  // ─── Installment views ────────────────────────────────────────────────────────

  List<Installment> get installments =>
      _installments.where((i) => i.isActive).toList();

  List<Installment> get allInstallments => List.unmodifiable(_installments);

  List<Installment> get dueThisMonth => dueIn(_selectedMonth);

  /// [dueThisMonth] for any [month], so a reader can ask about a month the
  /// tab is not showing without paging it there.
  List<Installment> dueIn(String month) =>
      _installments.where((i) => i.isActive && i.isDueIn(month)).toList();

  /// Looks up an installment by id, or null when not found.
  Installment? findById(String id) =>
      _installments.where((i) => i.id == id).firstOrNull;

  /// Whether [selectedMonth]'s charge for [installmentId] is on the ledger.
  ///
  /// Counted, not keyed on a record's month: the plan has billed this month
  /// once its charges cover every schedule month up to it. A payment logged
  /// early (dated the month before) used to read as unpaid in its own month and
  /// get booked a second time.
  bool isPaidForMonth(String installmentId) =>
      isPaidIn(installmentId, _selectedMonth);

  /// [isPaidForMonth] for any [month].
  bool isPaidIn(String installmentId, String month) {
    final inst = findById(installmentId);
    if (inst == null) return false;
    final due = inst.chargesDueBy(month);
    return due > 0 && inst.paidCount(_ledger.allTransactions) >= due;
  }

  /// True when [inst]'s card has a billing cycle, so each month is billed onto
  /// the card automatically when its statement closes and paid by paying the
  /// statement — there is nothing to mark paid on the row itself.
  bool billsOnStatement(Installment inst) =>
      _billingAccountById(inst.accountId)?.hasBillingCycle ?? false;

  /// Whether the row offers "Mark paid": only a plan on a card without a
  /// billing cycle (a BNPL with no statement), only once the plan has reached
  /// [selectedMonth], and only while that month is still open.
  bool canMarkPaid(Installment inst, {String? month}) =>
      !billsOnStatement(inst) &&
      inst.chargesDueBy(month ?? _selectedMonth) > 0 &&
      !isPaidIn(inst.id, month ?? _selectedMonth);

  /// Whether the row offers undoing this month's payment — the manual
  /// counterpart of [canMarkPaid]. A charge billed by a statement is not
  /// undone here; the next statement run would only bill it again.
  bool canMarkUnpaid(Installment inst) =>
      !billsOnStatement(inst) && isPaidForMonth(inst.id);

  /// The web row checkbox's tooltip: what ticking it does, or — on a card with
  /// statements — why there is nothing to tick.
  String checkboxTooltip(Installment inst) {
    if (billsOnStatement(inst)) {
      // Nothing to tick: the month is paid only with the whole statement.
      return isPaidForMonth(inst.id)
          ? "On the card statement · can't be paid alone"
          : "Billed when the card statement closes · can't be paid alone";
    }
    return isPaidForMonth(inst.id) ? 'Mark unpaid this month' : 'Mark paid';
  }

  /// The row's status line: where this month's charge stands and which
  /// payment it is.
  String statusLabel(Installment inst) {
    final count = paidCount(inst.id);
    final total = inst.totalMonths;
    if (billsOnStatement(inst)) {
      return isPaidForMonth(inst.id)
          ? 'billed · $count/$total'
          : 'on statement · ${count + 1}/$total';
    }
    return isPaidForMonth(inst.id)
        ? 'paid · $count/$total'
        : 'payment ${count + 1}/$total';
  }

  int paidCount(String installmentId) =>
      _findById(installmentId).paidCount(_ledger.allTransactions);

  int remainingMonths(String installmentId) =>
      _findById(installmentId).remainingMonths(_ledger.allTransactions);

  double remainingAmount(String installmentId) =>
      _findById(installmentId).remainingAmount(_ledger.allTransactions);

  /// Fraction of payments made (0–1) for [installmentId], for progress bars.
  /// Kept here so views never compute it in `build`.
  double paymentProgress(String installmentId) {
    final inst = _findById(installmentId);
    if (inst.totalMonths <= 0) return 0.0;
    return (paidCount(installmentId) / inst.totalMonths).clamp(0.0, 1.0);
  }

  double get totalDueThisMonth => totalDueIn(_selectedMonth);

  /// [totalDueThisMonth] for any [month].
  double totalDueIn(String month) =>
      dueIn(month).fold(0.0, (sum, i) => sum + i.monthlyAmount);

  double get totalPaidThisMonth => totalPaidIn(_selectedMonth);

  /// [totalPaidThisMonth] for any [month].
  double totalPaidIn(String month) => dueIn(month)
      .where((i) => isPaidIn(i.id, month))
      .fold(0.0, (sum, i) => sum + i.monthlyAmount);

  // ─── Web helpers (Plan 050-C) ─────────────────────────────────────────────────

  /// Monthly installment cash load for the selected month — the web KPI strip's
  /// "Installment load". Alias of [totalDueThisMonth] for intent at the call site.
  double get monthlyInstallmentLoad => totalDueThisMonth;

  /// Human-readable account name for [accountId], or null when unknown. Keeps
  /// account lookups out of `build`.
  String? accountName(String? accountId) {
    if (accountId == null) return null;
    final match = accounts.where((a) => a.id == accountId).firstOrNull;
    return match?.name;
  }

  /// Formatted due date label (e.g. "Due Oct 5") when [inst] is linked
  /// to an account with a payment due date or cycle. Null when undated.
  String? dueLabel(Installment inst) {
    final due = dueDate(inst);
    if (due == null) return null;
    return 'Due ${DateFormat('MMM d').format(due)}';
  }

  /// Formatted interest rate badge label (e.g. "1%/mo int").
  /// Returns null when interestRate is 0 or not set.
  String? interestLabel(Installment inst) {
    if (!inst.hasInterest) return null;
    return '${rateText(inst.interestRate)}%/mo int';
  }

  /// "Bought Oct 19" for [inst], or null when no purchase date was recorded.
  String? purchasedLabel(Installment inst) {
    final date = inst.purchaseDate;
    if (date == null) return null;
    return 'Bought ${DateFormat('MMM d').format(date)}';
  }

  /// "Deferred 2 mos" for [inst], or null when the first payment wasn't
  /// deferred.
  String? deferralLabel(Installment inst) {
    final n = inst.deferralMonths;
    if (n <= 0) return null;
    return 'Deferred $n ${n == 1 ? 'mo' : 'mos'}';
  }

  /// The detail line under an installment row — account, purchase date,
  /// deferral, interest and due date, whichever apply — joined with " · ".
  /// Null when nothing applies. With [withRemaining] the amount still to be
  /// billed leads the line (the web row's layout).
  String? detailLine(Installment inst, {bool withRemaining = false}) {
    final parts = [
      if (withRemaining) '${formatPeso(remainingAmount(inst.id))} left',
      accountName(inst.accountId),
      purchasedLabel(inst),
      deferralLabel(inst),
      interestLabel(inst),
      dueLabel(inst),
    ].whereType<String>().toList();
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// The concrete due date of [inst] in the current [selectedMonth], or null
  /// if the linked account has no configured cycle or payment due day.
  ///
  /// [Installment.startMonth] (see [calculateInstallmentStartMonth]) counts
  /// months by when a payment is DUE, so on a billing-cycle account this is
  /// the due date of the statement that falls due in [selectedMonth] — not
  /// the one that closes in it, which under a "days after statement" rule is
  /// due the month after. Should no statement fall due in the month (a long
  /// days-after rule stepping over February) the date is unknown: null.
  ///
  /// [month] reads another month without paging the tab there.
  DateTime? dueDate(Installment inst, {String? month}) {
    final dueMonth = month ?? _selectedMonth;
    final account = _billingAccountById(inst.accountId);
    if (account == null) return null;
    final parts = dueMonth.split('-');
    if (parts.length != 2) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null) return null;

    if (account.hasBillingCycle) {
      return _cycleDueIn(account, y, m)?.due;
    }
    if (account.paymentDueDay != null) {
      final lastDay = DateTime(y, m + 1, 0).day;
      return DateTime(y, m, account.paymentDueDay!.clamp(1, lastDay));
    }
    return null;
  }

  // ─── Add / edit form ──────────────────────────────────────────────────────────
  //
  // The mobile sheet and the web dialog both drive these, so the two forms
  // cannot drift on what they compute or what they save.

  /// Interest-rate chips offered by the add/edit forms (monthly add-on %).
  static const ratePresets = [0.0, 0.5, 1.0, 1.5, 2.0];

  /// True when [rate] is one of [ratePresets] (so no custom value is shown).
  static bool isPresetRate(double rate) => ratePresets.contains(rate);

  /// [rate] the way a person writes it: "1", "1.5", "1.25".
  static String rateText(double rate) {
    if (rate == rate.roundToDouble()) return rate.round().toString();
    return rate
        .toStringAsFixed(4)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
  }

  /// Chip label for a preset [rate]: "0% (Promo)", "1%", "1.5%".
  static String ratePresetLabel(double rate) =>
      rate == 0 ? '0% (Promo)' : '${rateText(rate)}%';

  /// First payment month for a purchase on [purchaseDate] charged to
  /// [accountId], deferred by [deferralMonths].
  String suggestedStartMonth({
    required String? accountId,
    required DateTime purchaseDate,
    int deferralMonths = 0,
  }) =>
      calculateInstallmentStartMonth(
        _billingAccountById(accountId),
        purchaseDate,
        deferralMonths: deferralMonths,
      );

  /// The form's "which statement, due when" note, or null when the account
  /// has no billing cycle and nothing is deferred.
  String? cycleHint({
    required String? accountId,
    required DateTime purchaseDate,
    int deferralMonths = 0,
  }) =>
      installmentCycleExplanation(
        _billingAccountById(accountId),
        purchaseDate,
        deferralMonths: deferralMonths,
      );

  /// Interest and total payable for the form's current input, or null when
  /// there is nothing to show (0%, or no principal yet).
  ///
  /// Totals follow the monthly payment actually being saved — [monthlyAmount]
  /// when the form has one (auto-filled or typed over), else the computed
  /// add-on payment — so "Total payable" always equals monthly × months.
  InstallmentInterestPreview? interestPreview({
    required double? principal,
    required int months,
    required double rate,
    double? monthlyAmount,
  }) {
    if (rate <= 0 || principal == null || principal <= 0 || months <= 0) {
      return null;
    }
    final monthly = (monthlyAmount != null && monthlyAmount > 0)
        ? monthlyAmount
        : Installment.computeMonthlyAmount(
            principal: principal, months: months, monthlyRate: rate);
    final totalPayable = monthly * months;
    final totalInterest = max(0.0, totalPayable - principal);
    return InstallmentInterestPreview(
      totalInterest: totalInterest,
      totalPayable: totalPayable,
      label: 'Interest: ${formatPeso(totalInterest)} (${rateText(rate)}%/mo)'
          ' · Total payable: ${formatPeso(totalPayable)}',
    );
  }

  /// Builds the installment the add/edit form describes. Editing keeps
  /// [existing]'s id and active flag. Leaving [categoryId] out keeps
  /// [existing]'s category (the web dialog has no category picker, and saving
  /// there must not wipe the one set on mobile); passing null clears it.
  /// [paidForName] works the same way: left out keeps the person, null or
  /// blank makes the plan your own. [startMonthSource] left out keeps
  /// [existing]'s; the form passes `manual` once its stepper is used.
  Installment buildInstallment({
    Installment? existing,
    required String name,
    required String accountId,
    required double totalAmount,
    required double monthlyAmount,
    required int totalMonths,
    required String startMonth,
    required DateTime purchaseDate,
    int deferralMonths = 0,
    double interestRate = 0.0,
    String? note,
    Object? categoryId = _keepCategory,
    Object? paidForName = _keepPaidFor,
    StartMonthSource? startMonthSource,
    Object? postedDate = _keepPosted,
  }) {
    final trimmedNote = note?.trim() ?? '';
    final person = identical(paidForName, _keepPaidFor)
        ? existing?.paidForName
        : (paidForName as String?)?.trim();
    return Installment(
      id: existing?.id ?? _generateId(),
      name: name.trim(),
      accountId: accountId,
      totalAmount: totalAmount,
      monthlyAmount: monthlyAmount,
      totalMonths: totalMonths,
      startMonth: startMonth,
      purchaseDate: purchaseDate,
      // Left out (web) keeps the received date; null clears it (Plan 072).
      postedDate: identical(postedDate, _keepPosted)
          ? existing?.postedDate
          : postedDate as DateTime?,
      deferralMonths: deferralMonths,
      interestRate: interestRate,
      note: trimmedNote.isEmpty ? null : trimmedNote,
      categoryId: identical(categoryId, _keepCategory)
          ? existing?.categoryId
          : categoryId as String?,
      isActive: existing?.isActive ?? true,
      paidForName: person == null || person.isEmpty ? null : person,
      startMonthSource: startMonthSource ?? existing?.startMonthSource,
    );
  }

  /// Names the "Paying for someone" field offers: the people plans were bought
  /// for, then the people logged as owing a reimbursement. Each name once
  /// (ignoring case), most recent first, at most 8.
  List<String> get knownPeople {
    final names = <String>[];
    final seen = <String>{};
    void add(String? name) {
      final n = name?.trim() ?? '';
      if (n.isEmpty || !seen.add(n.toLowerCase())) return;
      names.add(n);
    }

    for (final p in _installments.reversed) {
      add(p.paidForName);
    }
    final owing = _ledger.allTransactions
        .where((t) => (t.owedBy?.trim() ?? '').isNotEmpty)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    for (final t in owing) {
      add(t.owedBy);
    }
    return names.take(8).toList();
  }

  /// The review step for [draft], the plan the form is about to save. It
  /// shows the plan as the save will store it ([_normalized]), so a computed
  /// month already follows the card. A month set by hand, or one waiting for
  /// review, that differs from the card's cycle is flagged with the computed
  /// month; a plan with a billed month is flagged without the button.
  InstallmentReview reviewPlan(Installment input) {
    final draft = _normalized(input);
    final account = _billingAccountById(draft.accountId);
    final start = DateTime.parse('${draft.startMonth}-01');
    final cycle = account != null && account.hasBillingCycle
        ? _cycleDueIn(account, start.year, start.month)
        : null;
    final due = cycle?.due ?? dueDate(draft, month: draft.startMonth);
    final dayFmt = DateFormat('MMM d, yyyy');
    final n = draft.deferralMonths;

    final computed = _computedStartMonth(draft);
    final differs = computed != null && computed != draft.startMonth;
    final billed = differs && _billed(draft);
    final suggested = differs && !billed ? computed : null;

    return InstallmentReview(
      firstMonth: _monthYearLabel(draft.startMonth),
      lastMonth: _monthYearLabel(draft.endMonth),
      monthly: '${formatPeso(draft.monthlyAmount)} × ${draft.totalMonths}',
      total: formatPeso(draft.monthlyAmount * draft.totalMonths),
      deferral: n <= 0 ? 'None' : '$n ${n == 1 ? 'month' : 'months'}',
      statementClose: cycle != null
          ? dayFmt.format(cycle.close)
          : account != null && account.hasBillingCycle
              ? 'No statement falls due in ${_monthYearLabel(draft.startMonth)}'
              : 'No billing cycle on this card',
      firstDue: due != null ? dayFmt.format(due) : 'Not set',
      startMonthWarning: !differs
          ? null
          : billed
              ? 'Billed from ${_monthYearLabel(draft.startMonth)} · '
                  "the card's cycle now gives ${_monthYearLabel(computed)}"
              : 'Set by hand: ${_monthYearLabel(draft.startMonth)} · '
                  'computed: ${_monthYearLabel(computed)}',
      suggestedStartMonth: suggested,
      suggestedStartLabel:
          suggested == null ? null : 'Use ${_monthYearLabel(suggested)}',
    );
  }

  /// Saves what the add/edit form built: updates it when [isEdit], else adds.
  Future<void> saveInstallment(Installment installment,
          {required bool isEdit}) =>
      isEdit ? updateInstallment(installment) : addInstallment(installment);

  // ─── Computed start month (Plan 068) ──────────────────────────────────────────
  //
  // A plan's first payment month is worked out from its card's cycle, its
  // purchase date and its deferral — unless it was set by hand. [_normalized]
  // is the one place that applies that rule; every plan write and every
  // change to a card's cycle runs through it.

  /// Whether account [accountId] posts charges when an order is received
  /// (Plan 072), so the plan form offers a received date.
  bool postsOnReceipt(String? accountId) =>
      _accountById(accountId)?.postsOnReceipt ?? false;

  /// The month the card's cycle gives [p], or null when its card has no
  /// cycle or the plan has no purchase date.
  String? _computedStartMonth(Installment p) {
    final account = _billingAccountById(p.accountId);
    // A received date (Plan 072) is when the lender posted the purchase, so
    // the first statement follows it.
    final bought = p.postedDate ?? p.purchaseDate;
    if (account == null || !account.hasBillingCycle || bought == null) {
      return null;
    }
    return calculateInstallmentStartMonth(account, bought,
        deferralMonths: p.deferralMonths);
  }

  /// True once a month of [p] is billed or paid. Moving its start then would
  /// change which months count as billed, so it is never recomputed.
  bool _billed(Installment p) => p.paidCount(_ledger.allTransactions) > 0;

  /// [p] as it should be stored: a computed month follows the card, and a
  /// plan with no source yet gets one. [fresh] decides the source again as
  /// for a plan saved before Plan 068 (an account that just got a cycle).
  ///
  /// - No cycle on the card → `manual`, month as given.
  /// - `manual` → unchanged.
  /// - `review` → `computed` once the months agree, else unchanged.
  /// - `computed` → month recomputed, unless a month is billed.
  /// - No source → `computed` when the months agree, else `manual` when a
  ///   month is billed, else `review`.
  Installment _normalized(Installment p, {bool fresh = false}) {
    if (_ledger.isLoading) return p;
    final computed = _computedStartMonth(p);
    if (computed == null) {
      return p.startMonthSource == StartMonthSource.manual
          ? p
          : p.copyWith(startMonthSource: StartMonthSource.manual);
    }
    final agrees = computed == p.startMonth;
    switch (fresh ? null : p.startMonthSource) {
      case StartMonthSource.manual:
        return p;
      case StartMonthSource.review:
        return agrees
            ? p.copyWith(startMonthSource: StartMonthSource.computed)
            : p;
      case StartMonthSource.computed:
        return agrees || _billed(p) ? p : p.copyWith(startMonth: computed);
      case null:
        return p.copyWith(
          startMonthSource: agrees
              ? StartMonthSource.computed
              : _billed(p)
                  ? StartMonthSource.manual
                  : StartMonthSource.review,
        );
    }
  }

  /// Each account's cycle as last seen, so a ledger notify re-reads only the
  /// plans on a card whose cycle changed. Null until the first look.
  Map<String, (int?, int?, int?)>? _cycleSignatures;

  /// The ledger notified, or plans loaded: give plans saved before Plan 068
  /// a source, and recompute the plans on any card whose cycle changed. A
  /// card that just got a cycle has its `manual` plans decided again — they
  /// were manual only because it had none.
  void _syncStartMonths() {
    if (_isLoading || _ledger.isLoading) return;
    final current = {
      for (final a in _ledger.accounts)
        a.id: (a.statementDay, a.paymentDueDay, a.dueDaysAfterStatement),
    };
    final seen = _cycleSignatures;
    _cycleSignatures = current;
    final changed = <String>{};
    final gainedCycle = <String>{};
    if (seen != null) {
      for (final e in current.entries) {
        final before = seen[e.key];
        if (before == null || before == e.value) continue;
        changed.add(e.key);
        if (before.$1 == null && e.value.$1 != null) gainedCycle.add(e.key);
      }
    }
    final unsourced = _installments.any((p) => p.startMonthSource == null);
    if (changed.isEmpty && !unsourced) return;

    var moved = false;
    final next = [
      for (final p in _installments)
        if (p.startMonthSource == null || changed.contains(p.accountId))
          () {
            final n = _normalized(
              p,
              fresh: gainedCycle.contains(p.accountId) &&
                  p.startMonthSource == StartMonthSource.manual,
            );
            if (n.startMonth != p.startMonth ||
                n.startMonthSource != p.startMonthSource) {
              moved = true;
            }
            return n;
          }()
        else
          p,
    ];
    if (!moved) return;
    _installments = next;
    safeNotify();
    unawaited(_persistStartMonths());
  }

  Future<void> _persistStartMonths() async {
    await _storage.saveInstallments(_installments);
    await _ledger.refreshInstallmentHolds();
  }

  /// Plans waiting for the user to pick a first payment month, as list rows.
  List<StartMonthReviewItem> get startMonthReviewItems => [
        for (final p in _installments)
          if (p.isActive && p.startMonthSource == StartMonthSource.review)
            if (_computedStartMonth(p) case final computed?)
              StartMonthReviewItem(
                id: p.id,
                name: p.name,
                detail: [
                  accountName(p.accountId),
                  purchasedLabel(p)?.replaceFirst('Bought', 'bought'),
                  deferralLabel(p)?.replaceFirst('Deferred', 'deferred'),
                ].whereType<String>().join(' · '),
                stored: 'Saved: ${_monthYearLabel(p.startMonth)}',
                computed: 'Card cycle: ${_monthYearLabel(computed)}',
                useLabel: 'Use ${_monthYearLabel(computed)}',
                keepLabel: 'Keep ${_monthYearLabel(p.startMonth)}',
              ),
      ];

  /// The Installments tab's banner over [startMonthReviewItems], or null when
  /// nothing waits.
  String? get startMonthReviewBanner {
    final n = startMonthReviewItems.length;
    if (n == 0) return null;
    return n == 1
        ? "1 plan's first payment month differs from its card's cycle"
        : "$n plans' first payment months differ from their cards' cycles";
  }

  /// The review list's "Use Feb 2027": the plan takes the computed month and
  /// follows the card from now on.
  Future<void> useComputedStartMonth(String id) async {
    final p = findById(id);
    final computed = p == null ? null : _computedStartMonth(p);
    if (p == null || computed == null) return;
    await updateInstallment(p.copyWith(
        startMonth: computed, startMonthSource: StartMonthSource.computed));
  }

  /// The review list's "Keep Dec 2026": the month stays, set by hand.
  Future<void> keepStartMonth(String id) async {
    final p = findById(id);
    if (p == null) return;
    await updateInstallment(
        p.copyWith(startMonthSource: StartMonthSource.manual));
  }

  /// Whether the form should treat [p]'s month as set by hand: a `manual` or
  /// `review` plan on a card with a cycle, or one with no source yet whose
  /// month differs (the migration will list it). On a card without a cycle
  /// the form keeps suggesting a month as before.
  bool isStartMonthPinned(Installment? p) {
    if (p == null) return false;
    final computed = _computedStartMonth(p);
    if (computed == null) return false;
    return switch (p.startMonthSource) {
      StartMonthSource.manual || StartMonthSource.review => true,
      StartMonthSource.computed => false,
      null => computed != p.startMonth,
    };
  }

  /// The form's line under a start month set by hand that differs from the
  /// card's cycle: "Set by hand · computed: Feb 2027". Null otherwise.
  String? pinnedStartMonthHint({
    required String? accountId,
    required DateTime purchaseDate,
    required int deferralMonths,
    required String startMonth,
  }) {
    final account = _billingAccountById(accountId);
    if (account == null || !account.hasBillingCycle) return null;
    final computed = calculateInstallmentStartMonth(account, purchaseDate,
        deferralMonths: deferralMonths);
    if (computed == startMonth) return null;
    return 'Set by hand · computed: ${_monthYearLabel(computed)}';
  }

  /// What Nudgy's `find` adds after the first payment month: where it comes
  /// from and, when it differs, the month the card's cycle gives.
  String? startMonthNote(Installment p) {
    final computed = _computedStartMonth(p);
    if (computed == null) return null;
    if (computed == p.startMonth) {
      return p.startMonthSource == StartMonthSource.computed
          ? 'computed from the card cycle'
          : null;
    }
    return switch (p.startMonthSource) {
      StartMonthSource.review =>
        'not confirmed; the card cycle gives $computed',
      StartMonthSource.computed =>
        'kept because a month is billed; the card cycle now gives $computed',
      _ => 'set by hand; the card cycle gives $computed',
    };
  }

  // ─── Load ─────────────────────────────────────────────────────────────────────

  Future<void> load() async {
    _isLoading = true;
    safeNotify();
    _installments = await _storage.loadInstallments();
    // Purchases rewritten by an outdated build lose their installment flag;
    // restore it while the ledger is ready (statement billing repeats this
    // for cards with statements).
    if (!_ledger.isLoading) {
      await _ledger.repairInstallmentPurchaseFlags(_installments);
    }
    _awardedXpKeys
      ..clear()
      ..addAll(await _storage.loadAwardedXpKeys());
    _awardedXpLoaded = true;
    _isLoading = false;
    safeNotify();
    await _ledger.refreshInstallmentHolds();
    _syncStartMonths();
  }

  /// Grants [xp] for [key] at most once (persisted), so unpay/re-pay cycles
  /// can't farm the completion / all-due-paid awards.
  Future<void> _awardOnce(String key, int xp) async {
    if (!_awardedXpLoaded) return;
    if (_awardedXpKeys.contains(key)) return;
    _awardedXpKeys.add(key);
    await _storage.saveAwardedXpKeys(_awardedXpKeys);
    await _stats.addXp(xp);
  }

  // ─── CRUD ─────────────────────────────────────────────────────────────────────

  Future<void> addInstallment(Installment plan) async {
    final i = _normalized(plan);
    _installments = [..._installments, i];
    safeNotify();
    await _storage.saveInstallments(_installments);
    await _ledger.refreshInstallmentHolds();
  }

  Future<void> updateInstallment(Installment plan) async {
    final i = _normalized(plan);
    _installments = [
      for (final inst in _installments) inst.id == i.id ? i : inst
    ];
    safeNotify();
    await _storage.saveInstallments(_installments);
    await _ledger.refreshInstallmentHolds();
  }

  /// Deletes the plan and every ledger record linked to it (its purchase and
  /// its payments). Single pass: one plan save, then one ledger mutation +
  /// persist — the ledger does not call back here.
  Future<void> deleteInstallment(String id) async {
    _installments = _installments.where((i) => i.id != id).toList();
    safeNotify();
    await _storage.saveInstallments(_installments);
    await _ledger.removeInstallmentRecords(id);
  }

  /// Ledger hook ([LedgerPresenter.onDeleteInstallment]): the ledger already
  /// removed the plan's records, so only the plan itself goes.
  Future<void> _removePlan(String id) async {
    if (!_installments.any((i) => i.id == id)) {
      // Not loaded into memory yet — remove it from storage directly rather
      // than saving a partial in-memory list over it.
      final stored = await _storage.loadInstallments();
      if (stored.any((i) => i.id == id)) {
        await _storage
            .saveInstallments(stored.where((i) => i.id != id).toList());
      }
      return;
    }
    _installments = _installments.where((i) => i.id != id).toList();
    safeNotify();
    await _storage.saveInstallments(_installments);
  }

  // ─── Mark paid / unpaid ───────────────────────────────────────────────────────

  /// Records this month of a plan on a card with no billing cycle — the same
  /// shape a statement close posts for a cycle card: the month is charged onto
  /// the card in the plan's category (raising its balance, releasing the hold),
  /// and when [fundingAccountId] names another account, a transfer from it pays
  /// that charge off. A no-op for a cycle card ([billsOnStatement]): its months
  /// are billed when the statement closes and settled by paying the statement.
  ///
  /// [month] marks another month than [selectedMonth] without paging the tab
  /// there (Nudgy names the month it means).
  Future<void> markPaid(
    String installmentId, {
    double? overrideAmount,
    DateTime? date,
    String? fundingAccountId,
    String? month,
  }) async {
    final inst = _findById(installmentId);
    final forMonth = month ?? _selectedMonth;
    if (!canMarkPaid(inst, month: forMonth)) return;
    final categoryId = inst.categoryId ?? kInstallmentCategoryId;
    if (inst.categoryId == null) {
      await _ensureInstallmentCategory();
    }

    final count = paidCount(installmentId) + 1;
    final when = date ?? DateTime.now();
    final txn = inst.chargeRecord(
      recordId: _generateId(),
      number: count,
      date: when,
      month: forMonth,
      categoryId: categoryId,
      amount: overrideAmount,
    );
    await _ledger.addTransaction(txn);
    if (fundingAccountId != null && fundingAccountId != inst.accountId) {
      await _ledger.addTransfer(
        fromAccountId: fundingAccountId,
        toAccountId: inst.accountId,
        amount: txn.amount,
        description: _paymentDescription(inst),
        date: when,
      );
    }

    if (count >= inst.totalMonths) {
      await _awardOnce('installment.complete/$installmentId', 50);
    }

    final due = dueIn(forMonth);
    final allDuePaid =
        due.every((i) => i.id == installmentId || isPaidIn(i.id, forMonth));
    if (allDuePaid && due.isNotEmpty) {
      await _awardOnce('installment.allDuePaid/$forMonth', 20);
    }

    safeNotify();
    await _ledger.refreshInstallmentHolds();
  }

  /// Reverses this month's payment by deleting the charge that records it — an
  /// installment has no separate paid flag, the charge IS the record — along
  /// with the funding transfer [markPaid] booked beside it, if any. Prefers the
  /// charge filed under this month, else the latest one. A no-op when the
  /// month is already unpaid (so a double-tap, or an undo racing a reload,
  /// can't throw) and for a cycle card, whose charges the statement owns.
  Future<void> markUnpaid(String installmentId) async {
    final inst = findById(installmentId);
    if (inst == null || !canMarkUnpaid(inst)) return;
    final charges = _ledger.allTransactions
        .where((t) => t.installmentId == installmentId && !t.isInstallment)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final txn = charges.where((t) => t.month == _selectedMonth).lastOrNull ??
        charges.lastOrNull;
    if (txn == null) return;
    await _ledger.deleteTransaction(txn.id);
    // The transfer is matched tightly — into this card, same day, same amount,
    // same description — so an unrelated payment is never unwound.
    final transfer = _ledger.allTransactions
        .where((t) =>
            t.transferGroupId != null &&
            t.type == TransactionType.inflow &&
            t.accountId == inst.accountId &&
            (t.amount - txn.amount).abs() < 0.005 &&
            _sameDay(t.date, txn.date) &&
            t.description == _paymentDescription(inst))
        .firstOrNull;
    if (transfer != null) {
      await _ledger.deleteTransactionOrGroup(transfer.id);
    }
    safeNotify();
    await _ledger.refreshInstallmentHolds();
  }

  // ─── Batch actions ────────────────────────────────────────────────────────────
  //
  // Driven by the Bills tab's selection mode. Each is tolerant: ids that are
  // unknown, inactive, or already in the target state are skipped rather than
  // throwing, so one bad row can't abandon the rest of the selection.

  /// Records this month's payment for every installment in [ids] that hasn't
  /// been paid yet, each from its own account for its own monthly amount.
  /// Returns how many were paid.
  Future<int> markManyPaid(Iterable<String> ids, {DateTime? date}) async {
    var applied = 0;
    for (final id in ids.toSet()) {
      final inst = _installments.where((i) => i.id == id).firstOrNull;
      if (inst == null || !canMarkPaid(inst)) continue;
      await markPaid(id, date: date);
      applied++;
    }
    return applied;
  }

  /// Reverses this month's payment for every installment in [ids]. Returns how
  /// many were reversed.
  Future<int> markManyUnpaid(Iterable<String> ids) async {
    var applied = 0;
    for (final id in ids.toSet()) {
      final inst = findById(id);
      if (inst == null || !canMarkUnpaid(inst)) continue;
      await markUnpaid(id);
      applied++;
    }
    return applied;
  }

  /// Deletes every installment in [ids] along with its payment transactions.
  /// Returns how many existed.
  Future<int> deleteInstallments(Iterable<String> ids) async {
    var applied = 0;
    for (final id in ids.toSet()) {
      if (!_installments.any((i) => i.id == id)) continue;
      await deleteInstallment(id);
      applied++;
    }
    return applied;
  }

  // ─── Private helpers ──────────────────────────────────────────────────────────

  Installment _findById(String id) =>
      _installments.firstWhere((i) => i.id == id);

  FinancialAccount? _accountById(String? id) =>
      id == null ? null : accounts.where((a) => a.id == id).firstOrNull;

  /// The account whose cycle bills a plan on account [id]: its card, for a
  /// sub-limit, else the account itself. Every "which statement, due when"
  /// question goes through here (see [billingAccountOf]).
  FinancialAccount? _billingAccountById(String? id) {
    final own = _accountById(id);
    return own == null ? null : billingAccountOf(own, _ledger.accounts);
  }

  /// The cycle of [account] whose payment falls due in [year]/[month], or
  /// null when none does.
  ///
  /// Due at most kMaxDueDaysAfterStatement days after close, so the close is
  /// in this month or one of the two before it. Should two cycles fall due in
  /// one month, the later statement wins (as in cycleForStatement).
  static CreditCycle? _cycleDueIn(
      FinancialAccount account, int year, int month) {
    final dueMonth = toMonthKey(DateTime(year, month));
    CreditCycle? match;
    for (var back = 2; back >= 0; back--) {
      final anchor = DateTime(year, month - back);
      final cycle = account.cycleClosingIn(anchor.year, anchor.month);
      if (cycle != null && cycle.dueMonthKey == dueMonth) {
        match = cycle;
      }
    }
    return match;
  }

  /// "Feb 2027" for a 'YYYY-MM' key.
  static String _monthYearLabel(String month) =>
      DateFormat('MMM yyyy').format(DateTime.parse('$month-01'));

  String _generateId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(9999)}';

  String _paymentDescription(Installment inst) => '${inst.name} payment';

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _ensureInstallmentCategory() async {
    final exists =
        _ledger.categories.any((c) => c.id == kInstallmentCategoryId);
    if (!exists) {
      await _ledger.addCategory(installmentFallbackCategory());
    }
  }
}
