import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/budget.dart';
import 'package:intermittent_fasting/models/finance/budget_group_def.dart';
import 'package:intermittent_fasting/models/finance/budgeted_expense.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/installment.dart';
import 'package:intermittent_fasting/models/finance/monthly_summary.dart';
import 'package:intermittent_fasting/models/finance/receivable.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/presenters/bills_receivables_presenter.dart';
import 'package:intermittent_fasting/presenters/budget_presenter.dart';
import 'package:intermittent_fasting/presenters/installment_presenter.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/services/storage_service.dart';
import 'package:intermittent_fasting/utils/account_category_label.dart';
import 'package:intermittent_fasting/utils/credit_cycle.dart';
import 'package:intermittent_fasting/utils/finance_flows.dart';
import 'package:intermittent_fasting/utils/goal_lifecycle.dart';
import 'package:intermittent_fasting/utils/finance_format.dart';
import 'package:intermittent_fasting/utils/safe_notifier.dart';
import 'package:intermittent_fasting/utils/treasury_history_backfill.dart';
import 'package:intl/intl.dart';

class DailySpend {
  final DateTime date;
  final double amount;
  const DailySpend(this.date, this.amount);
}

/// One bucket of [TreasuryDashboardPresenter.accountInventory]: a set of
/// accounts plus a plain statement of where the dashboard surfaces them.
@immutable
class AccountInventoryGroup {
  /// Bucket name, e.g. `'Cash & banks'`.
  final String title;

  /// Where these accounts show up, phrased for the user rather than the code.
  final String surfacedIn;

  /// True when the dashboard's Accounts section renders these as tiles.
  final bool onDashboard;

  final List<FinancialAccount> accounts;

  const AccountInventoryGroup({
    required this.title,
    required this.surfacedIn,
    required this.onDashboard,
    required this.accounts,
  });

  /// Summed balance of the bucket. For `Credit & BNPL` this is money **owed**,
  /// not money held — the dialog labels it accordingly.
  double get total => accounts.fold(0.0, (sum, a) => sum + a.balance);
}

/// A flattened account-balance row for the web dashboard accounts table.
/// Liquid rows show [balance] and the [held]-for-others slice; credit rows
/// show the current payable as [balance] and the available limit as [yours].
class DashboardAccountRow {
  final String name;
  final double balance;
  final double held;
  final double yours;
  final bool isCredit;

  const DashboardAccountRow({
    required this.name,
    required this.balance,
    required this.held,
    required this.yours,
    required this.isCredit,
  });
}

/// The next month's cash outlook, built from the same lines as the Month-End
/// Outlook so the two cards compare row for row. See
/// [TreasuryDashboardPresenter.nextMonthForecast] for where each figure comes
/// from.
@immutable
class NextMonthForecast {
  /// The 'YYYY-MM' key of the month forecast.
  final String month;

  /// The 'YYYY-MM' key of the current month — the month [startingCash] ends.
  final String fromMonth;

  /// This month's projected ending cash
  /// ([TreasuryDashboardPresenter.forecastedNetBalance]).
  final double startingCash;

  /// Receivables expected next month, stored or still to be copied from a
  /// recurring series.
  final double toReceive;

  /// Bills due next month: stored bills, recurring bills not copied yet, and
  /// credit statements due next month — filed already, or estimated from the
  /// cycle still open when the statement does not exist yet.
  final double bills;

  /// Installment months that bill next month and are not already inside a
  /// statement counted in [bills].
  final double installments;

  /// Set-asides still to fund next month.
  final double setAsides;

  /// Budget still to spend next month, less the slice already reserved by a
  /// bill or set-aside in the same category (as in the Month-End Outlook).
  final double budget;

  /// True when next month has no budget of its own yet, so [budget] repeats
  /// the recurring rows of the latest month that has one.
  final bool budgetCarriedForward;

  const NextMonthForecast({
    required this.month,
    required this.fromMonth,
    required this.startingCash,
    required this.toReceive,
    required this.bills,
    required this.installments,
    required this.setAsides,
    required this.budget,
    required this.budgetCarriedForward,
  });

  /// Projected cash at the end of [month].
  double get ending =>
      startingCash + toReceive - bills - installments - setAsides - budget;

  /// [ending] against this month's projected end ([startingCash]).
  double get change => ending - startingCash;

  bool get endsNegative => ending < 0;

  bool get changeIsNegative => change < -0.005;

  /// "November 2026" — the month the card forecasts.
  String get monthName => monthLabel(month);

  /// "Projected end of Nov" — the label of the ending figure.
  String get endingTitle => 'Projected end of ${monthShortLabel(month)}';

  /// [startingCash] as shown: `₱X`, or `−₱X` below zero.
  String get startingCashLabel => formatPesoMinus(startingCash);

  /// [ending] as shown: `₱X`, or `−₱X` below zero.
  String get endingLabel => formatPesoMinus(ending);

  /// "+₱1,200.00 vs Oct" / "−₱800.00 vs Oct".
  String get changeLabel {
    final sign = changeIsNegative ? '−' : '+';
    return '$sign${formatPeso(change.abs())} vs ${monthShortLabel(fromMonth)}';
  }

  /// Caption under the budget line: next month's own budget, or a repeat of
  /// this month's.
  String get budgetCaption => budgetCarriedForward
      ? "Repeats this month's budget"
      : 'Still budgeted to spend';

  /// The chain as statement lines, in order, for the mobile and web cards:
  /// Starts at + To receive − Bills − Installments − Set-asides − Budget.
  List<StatementLine> get lines => [
        StatementLine(
          label: 'Starts at',
          caption: "This month's projected end",
          amount: startingCashLabel,
          tone: StatementTone.neutral,
        ),
        StatementLine(
          label: 'To receive',
          caption: 'Expected next month',
          amount: '+${formatPeso(toReceive)}',
          tone: StatementTone.income,
        ),
        StatementLine(
          label: 'Bills',
          caption: 'Incl. card statements',
          amount: '−${formatPeso(bills)}',
          tone: StatementTone.bills,
        ),
        StatementLine(
          label: 'Installments',
          caption: 'Not on a statement yet',
          amount: '−${formatPeso(installments)}',
          tone: StatementTone.bills,
        ),
        StatementLine(
          label: 'Set-asides',
          caption: 'Still to fund',
          amount: '−${formatPeso(setAsides)}',
          tone: StatementTone.setAside,
        ),
        StatementLine(
          label: 'Budget',
          caption: budgetCaption,
          amount: '−${formatPeso(budget)}',
          tone: StatementTone.budget,
        ),
      ];

  /// Tone of the ending figure: good while next month ends in the black.
  StatementTone get endingTone =>
      endsNegative ? StatementTone.bad : StatementTone.good;
}

/// What a statement line's amount means, so each app picks its own accent
/// for it without deciding anything in `build()`.
enum StatementTone {
  /// A starting balance — no accent.
  neutral,

  /// Money coming in.
  income,

  /// Bills and installments going out.
  bills,

  /// Set-asides still to fund.
  setAside,

  /// Budget still to spend.
  budget,

  /// An ending figure that stays at or above zero.
  good,

  /// An ending figure below zero.
  bad,
}

/// What a rate badge (the savings rate) means, so each app picks its own
/// accent without deciding anything in `build()`.
enum RateTone {
  /// Above zero — the good accent.
  positive,

  /// Below zero — a warning accent.
  warning,

  /// Zero, or no rate to show — no accent.
  neutral,
}

/// One line of a signed statement (the Month-End Outlook, the Next Month
/// Forecast): a label, a caption under it, and the amount already formatted
/// with its sign — `+₱X` added, `−₱X` taken off, `−₱X` for a negative balance.
@immutable
class StatementLine {
  final String label;
  final String caption;
  final String amount;
  final StatementTone tone;

  const StatementLine({
    required this.label,
    required this.caption,
    required this.amount,
    required this.tone,
  });
}

/// The Month-End Outlook as a signed statement:
///
///   Liquid now + To receive − Upcoming bills − Set-asides due − Budget left
///     = Projected month-end
///
/// Built by [TreasuryDashboardPresenter.monthEndOutlook]; the cards only lay
/// it out.
@immutable
class MonthEndOutlook {
  final double liquidNow;
  final double toReceive;
  final double upcomingBills;
  final double setAsidesDue;
  final double reimbursableCardReserve;
  final double budgetLeft;

  /// [TreasuryDashboardPresenter.forecastedNetBalance].
  final double projected;

  const MonthEndOutlook({
    required this.liquidNow,
    required this.toReceive,
    required this.upcomingBills,
    required this.setAsidesDue,
    this.reimbursableCardReserve = 0,
    required this.budgetLeft,
    required this.projected,
  });

  List<StatementLine> get lines => [
        StatementLine(
          label: 'Liquid now',
          caption: 'Cash across accounts',
          amount: formatPesoMinus(liquidNow),
          tone: StatementTone.neutral,
        ),
        StatementLine(
          label: 'To receive',
          caption: 'Money owed to you',
          amount: '+${formatPeso(toReceive)}',
          tone: StatementTone.income,
        ),
        StatementLine(
          label: 'Upcoming bills',
          caption: 'Unpaid this month',
          amount: '−${formatPeso(upcomingBills)}',
          tone: StatementTone.bills,
        ),
        StatementLine(
          label: 'Set-asides due',
          caption: 'Still to fund',
          amount: '−${formatPeso(setAsidesDue)}',
          tone: StatementTone.setAside,
        ),
        if (reimbursableCardReserve > 0)
          StatementLine(
            label: 'Card reimbursables',
            caption: 'Reserved for unbilled card payback',
            amount: '−${formatPeso(reimbursableCardReserve)}',
            tone: StatementTone.setAside,
          ),
        StatementLine(
          label: 'Budget left',
          caption: 'Still budgeted to spend',
          amount: '−${formatPeso(budgetLeft)}',
          tone: StatementTone.budget,
        ),
      ];

  String get projectedTitle => 'Projected month-end';
  String get projectedCaption => 'After bills, budget & savings';

  /// [projected] as shown: `₱X`, or `−₱X` below zero.
  String get projectedLabel => formatPesoMinus(projected);

  StatementTone get projectedTone =>
      projected >= 0 ? StatementTone.good : StatementTone.bad;
}

/// The spending card's window.
enum SpendRange {
  last7('7D'),
  last30('30D'),
  thisMonth('This mo'),
  lastMonth('Last mo');

  const SpendRange(this.label);
  final String label;
}

/// Daily spend and its summary figures for one [SpendRange], as the spending
/// card shows them. Built by [TreasuryDashboardPresenter.spendingSummary].
@immutable
class SpendingRangeSummary {
  final List<DailySpend> days;

  /// The largest single day.
  final double peak;

  /// The day [peak] fell on; null when nothing was spent.
  final DateTime? peakDay;

  /// Average over the days that had any spend.
  final double avgDaily;
  final double total;

  const SpendingRangeSummary({
    required this.days,
    required this.peak,
    required this.peakDay,
    required this.avgDaily,
    required this.total,
  });

  bool get hasData => peakDay != null;
  String get totalLabel => formatPesoCompact(total);
  String get avgDailyLabel => formatPesoCompact(avgDaily);
  String get peakAmountLabel => formatPesoCompact(peak);

  /// "Tue, Nov 4", or "—" when nothing was spent.
  String get peakDayLabel {
    final d = peakDay;
    return d == null ? '—' : DateFormat('EEE, MMM d').format(d);
  }
}

/// The views of the mobile Trends switch on the spending card.
enum DashboardTrend {
  spending('Spending', 'Spending'),
  netWorth('Net worth', 'Net worth'),
  incomeExpenses('In vs out', 'Income vs expenses');

  const DashboardTrend(this.label, this.semanticLabel);

  /// Short segment label; fits three segments at 360 dp.
  final String label;

  /// The full name, read out by screen readers.
  final String semanticLabel;

  /// Only the spending view has a full history sheet ("View full").
  bool get hasFullHistory => this == DashboardTrend.spending;
}

/// Net worth at each month-end and the change across them. Built by
/// [TreasuryDashboardPresenter.netWorthTrendSummary]; read by the mobile
/// Trends switch and the web Trends card.
@immutable
class NetWorthTrendSummary {
  final List<({String label, String month, double value})> points;

  /// Live net worth, shown when there is no chart yet.
  final double current;

  const NetWorthTrendSummary({required this.points, required this.current});

  String get caption => 'Last 6 months · your overall position';
  String get emptyText => 'Your net-worth trend will appear as months accrue.';

  /// A line needs two points.
  bool get hasChart => points.length >= 2;

  List<double> get values => [for (final p in points) p.value];
  List<String> get labels => [for (final p in points) p.label];

  /// The chart's value range. The lowest and highest points, widened to take
  /// in zero once the series dips below it, so a negative net worth sits under
  /// the zero line instead of looking like a small positive one.
  (double, double) get _range {
    final vs = values;
    final lo = vs.reduce(math.min);
    final hi = vs.reduce(math.max);
    return lo < 0 ? (lo, math.max(hi, 0.0)) : (lo, hi);
  }

  /// Each value placed between the bottom (0) and the top (1) of the chart's
  /// range: the lowest and highest points, or down to the lowest and up to at
  /// least zero once the series goes negative. All 0.5 when the series is
  /// flat at or above zero.
  List<double> get normalizedValues {
    if (points.isEmpty) return const [];
    final (lo, hi) = _range;
    final span = hi - lo;
    return [for (final v in values) span == 0 ? 0.5 : (v - lo) / span];
  }

  /// Where the area fill stops, on the same 0–1 scale as [normalizedValues]:
  /// the bottom (0) while every point is at or above zero, else the zero
  /// line, so the fill of a negative stretch hangs below zero, not above the
  /// lowest point.
  double get normalizedBaseline {
    if (points.isEmpty) return 0.0;
    final (lo, hi) = _range;
    final span = hi - lo;
    if (lo >= 0 || span == 0) return 0.0;
    return (0 - lo) / span;
  }

  /// Last point minus first; 0 without a chart.
  double get change => hasChart ? points.last.value - points.first.value : 0;
  bool get isUp => change >= 0;
  StatementTone get changeTone => isUp ? StatementTone.good : StatementTone.bad;

  /// "↑ ₱12.5k (6 mo)", or "—" without a chart.
  String get changeLabel => hasChart
      ? '${isUp ? '↑ ' : '↓ '}${formatPesoCompact(change.abs())} (${points.length} mo)'
      : '—';

  /// [current] in full: the web badge before there is a chart. A negative
  /// net worth reads "−₱12,500.00", never "₱-12,500.00".
  String get currentLabel => formatPesoMinus(current);

  /// [current] compact: "₱45k", or "−₱12.5k" when negative.
  String get currentCompactLabel => formatPesoCompactMinus(current);

  /// The first month-end in the series ("−₱12.5k" when negative), or "—"
  /// without a chart.
  String get startLabel =>
      hasChart ? formatPesoCompactMinus(points.first.value) : '—';
}

/// Income and expenses per month and their averages. Built by
/// [TreasuryDashboardPresenter.incomeExpenseTrendSummary]; read by the
/// mobile Trends switch and the web Trends card.
@immutable
class IncomeExpenseTrendSummary {
  final List<({String month, String label, double income, double expense})>
      months;

  /// The live month's 'YYYY-MM' key. That month is still in progress, so it
  /// stays in the chart but is left out of the averages.
  final String? currentMonth;

  const IncomeExpenseTrendSummary({required this.months, this.currentMonth});

  String get caption => 'Last 6 months · monthly comparison';
  String get emptyText =>
      'Your income vs expenses trend will appear as months accrue.';

  /// A comparison needs two months.
  bool get hasChart => months.length >= 2;

  List<String> get labels => [for (final m in months) m.label];

  /// The tallest bar, income or expense; the top of the axis.
  double get maxValue => months.fold(
        0.0,
        (m, e) => math.max(m, math.max(e.income, e.expense)),
      );

  /// Each month's income as a share of [maxValue] (0–1).
  List<double> get incomeFractions => _fractions((m) => m.income);

  /// Each month's expenses as a share of [maxValue] (0–1).
  List<double> get expenseFractions => _fractions((m) => m.expense);

  List<double> _fractions(
    double Function(
            ({String month, String label, double income, double expense}))
        pick,
  ) {
    final top = maxValue;
    return [for (final m in months) top <= 0 ? 0.0 : pick(m) / top];
  }

  /// The months the averages cover: every month but the live one. Two days
  /// into November, a ₱0 November would drag five ₱50k months down to ₱41.7k.
  List<({String month, String label, double income, double expense})>
      get closedMonths => [
            for (final m in months)
              if (m.month != currentMonth) m,
          ];

  /// False when no month has closed yet; the averages then read "—".
  bool get hasAverages => closedMonths.isNotEmpty;

  double get avgIncome => _average((m) => m.income);
  double get avgExpense => _average((m) => m.expense);
  double get avgNet => avgIncome - avgExpense;

  double _average(
    double Function(
            ({String month, String label, double income, double expense}))
        pick,
  ) {
    final closed = closedMonths;
    if (closed.isEmpty) return 0.0;
    return closed.fold(0.0, (s, m) => s + pick(m)) / closed.length;
  }

  String get avgIncomeLabel => hasAverages ? formatPesoCompact(avgIncome) : '—';
  String get avgExpenseLabel =>
      hasAverages ? formatPesoCompact(avgExpense) : '—';

  /// "+₱4k" or "−₱1.2k"; "—" before any month has closed.
  String get avgNetLabel => hasAverages
      ? '${avgNet < 0 ? '−' : '+'}${formatPesoCompact(avgNet.abs())}'
      : '—';
  StatementTone get avgNetTone => !hasAverages
      ? StatementTone.neutral
      : avgNet < 0
          ? StatementTone.bad
          : StatementTone.good;
}

class TreasuryDashboardPresenter extends ChangeNotifier with SafeNotifier {
  TreasuryDashboardPresenter(
    StorageService storage, [
    LedgerPresenter? ledger,
    BudgetPresenter? budget,
    BillsReceivablesPresenter? bills,
    DateTime Function()? clock,
    InstallmentPresenter? installments,
  ])  : _storage = storage,
        _ledger = ledger,
        _budget = budget,
        _billsPresenter = bills,
        _installmentsOwner = installments,
        _clock = clock ?? DateTime.now {
    load();
    _ledger?.addListener(_syncFromLedger);
    _budget?.addListener(_syncFromBudget);
    _billsPresenter?.addListener(_syncFromBills);
    _installmentsOwner?.addListener(_syncFromInstallments);
  }

  final StorageService _storage;
  final LedgerPresenter? _ledger;

  /// "Now" for the credit due/cycle lines. Injected so tests can pin a date;
  /// [DateTime.now] otherwise.
  final DateTime Function() _clock;

  /// The owner of the budgets this presenter reports on. Optional so the
  /// dashboard still builds standalone (tests, single-screen mounts), where it
  /// falls back to whatever [load] read from storage.
  final BudgetPresenter? _budget;

  /// The owner of the bills, receivables and budgeted expenses this presenter
  /// reports on. Optional on the same terms as [_budget]. Named apart from the
  /// `_bills` list below, which is this presenter's mirrored copy.
  final BillsReceivablesPresenter? _billsPresenter;

  /// The owner of the installment plans, which [nextMonthForecast] reads to
  /// see which installment months bill next month. Optional on the same terms
  /// as [_budget].
  final InstallmentPresenter? _installmentsOwner;

  /// Mirror accounts/transactions/categories from LedgerPresenter so that
  /// dashboard summaries reflect ledger mutations without waiting for a tab
  /// switch or app restart.
  ///
  /// This is the pattern every slice of borrowed state follows here — see also
  /// [_syncFromBudget] and [_syncFromBills]. The rule: whoever displays data
  /// someone else owns subscribes to the owner. Never a private copy refreshed
  /// only by this presenter's own [load].
  void _syncFromLedger() {
    final ledger = _ledger;
    if (ledger == null) return;
    _accounts = ledger.accounts;
    _transactions = ledger.allTransactions;
    _categories = ledger.categories;
    safeNotify();
  }

  /// Mirror budgets and groups from their owner, [BudgetPresenter].
  ///
  /// These used to be read only in [load], so an allocation edited on the
  /// Budget page left every budget-derived figure here stale: Budget Overview,
  /// "Budget Left", and — through [forecastedNetBalance] — the projected
  /// month-end cash on the Hub's Finance card, which never reloads on its own.
  ///
  /// Subscribing rather than having the budget presenter push means the
  /// dependency is declared once, here, by the presenter that actually needs
  /// it: a new budget mutation cannot forget to announce itself.
  void _syncFromBudget() {
    final budget = _budget;
    if (budget == null) return;
    final budgets = budget.allBudgets;
    final groups = budget.groups;
    // BudgetPresenter also notifies for month changes and its own ledger sync.
    // Skip the repaint when the mirrored data is unchanged, so those don't
    // rebuild the dashboard for nothing. Budget/BudgetGroupDef don't override
    // `==`, so this compares element identity — and every mutation rebuilds the
    // list with at least one fresh element, which is exactly the signal wanted.
    if (listEquals(budgets, _budgets) && listEquals(groups, _budgetGroups)) {
      return;
    }
    _budgets = budgets;
    _budgetGroups = groups;
    safeNotify();
  }

  /// Mirror bills, receivables and budgeted expenses from their owner,
  /// [BillsReceivablesPresenter].
  ///
  /// The last slice to move off the push model: bills used to reload this
  /// presenter itself after each of its ~28 mutations, which every new mutation
  /// had to remember to do. Subscribing puts the dependency where it belongs —
  /// with the presenter that needs the data — and costs an in-memory list swap
  /// instead of a full re-read of storage.
  void _syncFromBills() {
    final owner = _billsPresenter;
    if (owner == null) return;
    final bills = owner.allBills;
    final receivables = owner.allReceivables;
    final expenses = owner.allBudgetedExpenses;
    // Same guard as _syncFromBudget: the owner also notifies for month changes
    // and selection state, which don't change what this presenter shows.
    if (listEquals(bills, _bills) &&
        listEquals(receivables, _receivables) &&
        listEquals(expenses, _budgetedExpenses)) {
      return;
    }
    _bills = bills;
    _receivables = receivables;
    _budgetedExpenses = expenses;
    safeNotify();
  }

  /// Mirror installment plans from their owner, [InstallmentPresenter], on
  /// the same terms as [_syncFromBills].
  void _syncFromInstallments() {
    final owner = _installmentsOwner;
    if (owner == null) return;
    final plans = owner.allInstallments;
    if (listEquals(plans, _installmentPlans)) return;
    _installmentPlans = plans;
    safeNotify();
  }

  @override
  void dispose() {
    _ledger?.removeListener(_syncFromLedger);
    _budget?.removeListener(_syncFromBudget);
    _billsPresenter?.removeListener(_syncFromBills);
    _installmentsOwner?.removeListener(_syncFromInstallments);
    super.dispose();
  }

  bool _isLoading = true;
  List<FinancialAccount> _accounts = [];
  List<TransactionRecord> _transactions = [];
  List<Bill> _bills = [];
  List<Receivable> _receivables = [];
  List<Budget> _budgets = [];
  List<BudgetGroupDef> _budgetGroups = BudgetGroupDef.defaultGroups;
  List<BudgetedExpense> _budgetedExpenses = [];
  List<Installment> _installmentPlans = [];
  List<FinanceCategory> _categories = [];
  List<MonthlySummary> _summaries = [];
  String _currentMonth = toMonthKey(DateTime.now());

  // --- Public state ---

  bool get isLoading => _isLoading;
  String get currentMonth => _currentMonth;
  bool get hasAccounts => _accounts.any((a) => a.isActive);
  List<FinancialAccount> get accounts => List.unmodifiable(_accounts);

  /// True only for a brand-new Treasury: no account at all (active or
  /// archived) and nothing logged this month — no bills, budgets or
  /// transactions. The dashboard then shows one empty state instead of cards
  /// that would all read ₱0.00. A user who archived every account but still
  /// has bills or a budget this month keeps the full dashboard.
  bool get showsOnlyEmptyState =>
      _accounts.isEmpty &&
      !_bills.any((b) => b.month == _currentMonth) &&
      !hasBudget &&
      !_transactions.any((t) => t.month == _currentMonth);

  /// True when every account the user has is archived.
  bool get hasOnlyArchivedAccounts => _accounts.isNotEmpty && !hasAccounts;

  /// The Accounts slot's empty-state title when no account is active.
  String get accountsEmptyTitle =>
      hasOnlyArchivedAccounts ? 'No active accounts' : 'No accounts yet';

  /// The Accounts slot's empty-state body when no account is active.
  String get accountsEmptyBody => hasOnlyArchivedAccounts
      ? 'Your accounts are archived. Add an account to track balances here.'
      : 'Add your first account to get started';

  // --- Account views ---

  List<FinancialAccount> get liquidAccounts => _accounts
      .where((a) => a.isActive && a.isLiquid && a.parentAccountId == null)
      .toList();

  List<FinancialAccount> get liabilityAccounts =>
      _accounts.where((a) => a.isActive && a.isLiability).toList();

  /// The cards a credit account can be a sub-limit of (the account form's
  /// "Bills with" picker): active credit accounts with a statement of their
  /// own, other than [accountId] itself. A card that already has a sub-limit
  /// cannot become one — a limit billed on a limit has no statement to land
  /// on.
  List<FinancialAccount> billedWithOptions({String? accountId}) {
    final hasSubLimits = accountId != null &&
        _accounts.any((a) => a.billedWithAccountId == accountId);
    if (hasSubLimits) return const [];
    return _accounts
        .where((a) => a.isActive && a.hasBillingCycle && a.id != accountId)
        .toList();
  }

  /// Credit accounts (cards / lines / BNPL) for the dedicated Credit section.
  /// Same set as [liabilityAccounts] today; named for the section that renders
  /// remaining limit + current payable per row.
  List<FinancialAccount> get creditAccounts => liabilityAccounts;

  /// Total owed across all credit accounts (sum of total debt, including unbilled installments).
  double get totalCreditOwed =>
      creditAccounts.fold(0.0, (sum, a) => sum + a.totalDebt);

  /// Total remaining credit across accounts that have a limit set. Each card
  /// counts at most down to zero: a card over its limit has no room left, and
  /// its overage must not cancel out another card's room.
  double get totalCreditAvailable => creditAccounts.fold(
        0.0,
        (sum, a) => sum + (a.availableCredit ?? 0).clamp(0.0, double.infinity),
      );

  /// The statement of [a] still waiting on payment — the earliest-due unpaid
  /// credit-card bill for it, generated or hand-keyed, with money left on it —
  /// or null when no statement is owed.
  ///
  /// The single source for "is anything due on this card". A balance alone is
  /// not: money charged since the last close sits on the NEXT statement, and a
  /// statement that closed at ₱0 asks for nothing.
  Bill? openCreditStatement(FinancialAccount a) =>
      findOpenCreditStatement(_bills, a.id);

  /// The due line for a credit account, self-contained — the views render the
  /// label as-is. [imminent] is true within 3 days of the due date or once
  /// overdue, while the minimum is still unpaid. Null for non-credit accounts.
  ///
  ///   - nothing paid yet: "Due in 5 days · min ₱850.00" (pay-in-full:
  ///     "Due in 5 days · ₱10,006.00 in full")
  ///   - paid, but short of the minimum: "Due in 5 days · ₱350.00 left of min"
  ///     (pay-in-full: "Due in 5 days · ₱4,000.00 left to pay")
  ///   - minimum covered, statement not: "Min paid · ₱1,861.00 left to avoid
  ///     interest" — never imminent, even past the due date: no late fee.
  ///   - paid in full, or no statement owed: "No payment due".
  ///
  /// Driven by the open statement ([openCreditStatement]) and how much of it
  /// is paid — kept on the bill by its owner, which reads the payments off the
  /// ledger — not by the calendar. It used to count down to the account's due
  /// day every month regardless, so a card whose statement closed at ₱0 still
  /// read "Due tomorrow · min ₱850" against a balance not due for a month.
  ({String label, bool imminent})? creditDueInfo(FinancialAccount a) {
    if (!a.isLiability) return null;
    final statement = openCreditStatement(a);
    final days = statement == null ? null : _daysUntilDue(statement);
    if (statement == null || days == null) {
      return (label: 'No payment due', imminent: false);
    }
    final progress = CreditStatementProgress.ofBill(statement, a);
    final payInFull = a.effectiveMinimumRule == CreditMinimumRule.payInFull;
    if (progress.minimumMet && !payInFull) {
      return (
        label: 'Min paid · ${formatPeso(progress.remaining)} left to avoid '
            'interest',
        imminent: false,
      );
    }
    final String suffix;
    if (!progress.started) {
      suffix = payInFull
          ? ' · ${formatPeso(progress.remaining)} in full'
          : ' · min ${formatPeso(progress.minimumRemaining)}';
    } else {
      suffix = payInFull
          ? ' · ${formatPeso(progress.remaining)} left to pay'
          : ' · ${formatPeso(progress.minimumRemaining)} left of min';
    }
    return (label: '${_dueWhenLabel(days)}$suffix', imminent: days <= 3);
  }

  /// Just the when of [a]'s open statement — "Due in 4 days", "Overdue by 1
  /// day" — without the amount, or null when no statement is owed. For
  /// consumers that report the minimum separately (the advisor snapshot).
  String? creditDueWhenLabel(FinancialAccount a) {
    if (!a.isLiability) return null;
    final statement = openCreditStatement(a);
    final days = statement == null ? null : _daysUntilDue(statement);
    return days == null ? null : _dueWhenLabel(days);
  }

  /// Whole days from today to [statement]'s due date; negative once overdue.
  int? _daysUntilDue(Bill statement) {
    final due = creditStatementDueDate(statement);
    if (due == null) return null;
    final now = _clock();
    // UTC midnights: a DST shift between the two dates cannot shave a day.
    return DateTime.utc(due.year, due.month, due.day)
        .difference(DateTime.utc(now.year, now.month, now.day))
        .inDays;
  }

  String _dueWhenLabel(int days) {
    if (days < 0) return 'Overdue by ${-days} ${days == -1 ? 'day' : 'days'}';
    if (days == 0) return 'Due today';
    if (days == 1) return 'Due tomorrow';
    return 'Due in $days days';
  }

  /// Where a credit account sits in its statement cycle, as a line under the
  /// due date. Null for non-credit accounts.
  ///
  ///   - No billing cycle (no statement day, or neither a due day nor a
  ///     days-after-close rule): a warning, since the generator skips the
  ///     account entirely and it is never billed — silently, until this line.
  ///   - Otherwise always the cycle running today: "Statement closes Oct 20 ·
  ///     due Nov 4" — where anything charged now will be billed.
  ///
  /// It used to go quiet once the month's close day passed, assuming the
  /// statement was a bill by then. When that statement closed at ₱0 there was
  /// no bill, and the card's balance had no visible home at all.
  ({String label, bool warning})? creditCycleNote(FinancialAccount a) {
    if (!a.isLiability) return null;
    if (a.isSubLimit) {
      // No statement of its own: say where its months are billed instead of
      // warning that it lacks a statement day.
      final card = billingAccountOf(a, _accounts);
      return card.id == a.id
          ? (
              label: 'Its card is gone — set the card it bills with',
              warning: true
            )
          : (
              label: 'Installments billed on the ${card.name} statement',
              warning: false
            );
    }
    final cycle = a.cycleContaining(_clock());
    if (cycle == null) {
      return (
        label: 'Needs a statement day and due date to bill automatically',
        warning: true,
      );
    }
    return (
      label: 'Statement closes ${monthDayLabel(cycle.close)}'
          ' · due ${monthDayLabel(cycle.due)}',
      warning: false,
    );
  }

  /// What is still owed toward the minimum on [a]'s open statement, under
  /// its minimum rule ([FinancialAccount.effectiveMinimumRule]): a share of the
  /// statement with a floor (brand preset or BSP defaults), a fixed amount
  /// capped at the statement, or the whole statement — less anything already
  /// paid toward it. Null when no statement is owed (a balance on a cycle that
  /// has not closed yet has no minimum) or once the minimum is covered.
  /// Display-only — finance charges are not auto-posted to the balance.
  double? creditMinimumDue(FinancialAccount a) {
    if (!a.isLiability) return null;
    final statement = openCreditStatement(a);
    if (statement == null) return null;
    final left = CreditStatementProgress.ofBill(statement, a).minimumRemaining;
    return left > 0 ? left : null;
  }

  /// Where the debt on credit account [a] sits, for the advisor: the open
  /// statement (its amount, what is paid toward it, what is left, the day it
  /// closed), what was charged after that close and so waits for the next
  /// statement, and when that next statement closes. Null for non-credit
  /// accounts.
  ///
  /// The advisor used to see only the total owed and the minimum. It could
  /// not say what to pay to avoid interest — the statement balance — and told
  /// the user to go and look it up in the bank's app, though the app had it.
  ///
  /// [sinceClose] is the balance less every unpaid statement on the card, so
  /// an older statement still open is not counted as new spending. It leaves
  /// out installment months not yet billed; those are
  /// [FinancialAccount.unbilledInstallments].
  ({
    double? statementAmount,
    double? statementPaid,
    double? statementRemaining,
    DateTime? statementClose,
    double sinceClose,
    DateTime? nextClose,
  })? creditStatementBreakdown(FinancialAccount a) {
    if (!a.isLiability) return null;
    final statement = openCreditStatement(a);
    final progress =
        statement == null ? null : CreditStatementProgress.ofBill(statement, a);
    final billed = _bills
        .where((b) => b.billType == BillType.creditCard && b.accountId == a.id)
        .fold(0.0, (sum, b) => sum + creditStatementRemaining(b));
    final since = a.balance - billed;
    return (
      statementAmount: progress?.amount,
      statementPaid: progress?.paid,
      statementRemaining: progress?.remaining,
      statementClose:
          statement == null ? null : cycleForStatement(a, statement)?.close,
      sinceClose: since > 0.005 ? since : 0,
      nextClose: a.cycleContaining(_clock())?.close,
    );
  }

  List<FinancialAccount> get goalAccounts => _accounts
      .where((a) => a.isActive && a.category == AccountCategory.goal)
      .toList();

  List<FinancialAccount> get savingsAccounts => _accounts
      .where((a) => a.isActive && a.category == AccountCategory.savings)
      .toList();

  // --- Goal lifecycle (docs/goal_lifecycle_spec.md) ---

  /// Everything that renders as a progress card: goal accounts, plus savings
  /// accounts the user gave a target. Excludes redeemed goals, which have their
  /// own completed section rather than sitting in the active list at 0%.
  List<FinancialAccount> get activeGoalAccounts => [
        ...goalAccounts,
        ...savingsAccounts.where((a) => (a.goalTarget ?? 0) > 0),
      ].where((a) => a.goalStage != GoalStage.redeemed).toList();

  /// Goals the user has confirmed they spent, most recently completed first.
  /// Kept rather than deleted: the account still owns its funding transfers and
  /// the purchase, and "I saved ₱6,000 in 3 months" is worth keeping.
  List<FinancialAccount> get completedGoalAccounts {
    final done = _accounts
        .where((a) => a.isActive && a.goalStage == GoalStage.redeemed)
        .toList()
      ..sort((a, b) => b.goalRedeemedAt!.compareTo(a.goalRedeemedAt!));
    return done;
  }

  bool get hasCompletedGoals => completedGoalAccounts.isNotEmpty;

  /// Marks a funded goal as spent on what it was for. Explicit user action only
  /// — the app never infers this, because "bought the phone" and "raided the
  /// jar" are a success and a setback that look identical from the balance.
  Future<void> markGoalRedeemed(String accountId, {double? amount}) async {
    final now = DateTime.now();
    _accounts = [
      for (final a in _accounts)
        if (a.id == accountId) redeemGoal(a, now, amount: amount) else a,
    ];
    safeNotify();
    await _storage.saveAccounts(_accounts);
    await _syncAccountsToLedger();
  }

  /// Files a completed goal away into the existing "Archived" inventory group.
  ///
  /// Reuses `isActive`, which the app already treats as archived — "Hidden
  /// everywhere until reactivated", and every account picker already filters on
  /// it. So this needs no new concept: it just offers the existing one at the
  /// moment it becomes useful, instead of leaving finished goals cluttering the
  /// transfer dropdowns forever. Reversible from the accounts inventory, and the
  /// transactions are untouched either way.
  Future<void> archiveGoal(String accountId) async {
    final account = _accounts.where((a) => a.id == accountId).firstOrNull;
    if (account == null) return;
    await updateAccount(
        account.copyWith(isActive: false, updatedAt: DateTime.now()));
  }

  /// Starts a completed goal over against a fresh target, keeping the account
  /// and its whole transaction history.
  Future<void> restartGoalAccount(String accountId,
      {required double newTarget}) async {
    final now = DateTime.now();
    _accounts = [
      for (final a in _accounts)
        if (a.id == accountId)
          stampIfFunded(restartGoal(a, now, newTarget: newTarget), now)
        else
          a,
    ];
    safeNotify();
    await _storage.saveAccounts(_accounts);
    await _syncAccountsToLedger();
  }

  // --- Goals page figures (Plan 071 Phase 9) ---
  //
  // Moved out of the web Goals page (`_GoalsFigures`) so the mobile Goals
  // screen and the web page read one set of numbers and one set of rules.

  /// Only a completed goal can be archived ([archiveGoal]) — one that sits in
  /// [completedGoalAccounts]. The rule behind the Archive action on the mobile
  /// Completed rows, the mobile account form and the web Goals card menu.
  ///
  /// Archiving sets `isActive` to false, which takes a top-level goal's
  /// balance out of total assets and net worth; on a goal still being saved
  /// into that would quietly drop real money from the totals.
  static bool canArchiveAccount(FinancialAccount account) =>
      account.isActive && account.goalStage == GoalStage.redeemed;

  /// Whether Start again ([restartGoalAccount]) is offered. Only goal
  /// accounts have a lifecycle to restart (a savings account with a target
  /// does not), and a goal that reached its target but is not yet marked
  /// spent ([GoalStage.funded]) is held back: restarting it would clear the
  /// funded stamp without writing a completed record, erasing the success.
  /// Such a goal goes through "Mark spent" first, then Start again from the
  /// Completed list.
  static bool canStartAgain(FinancialAccount account) =>
      account.category == AccountCategory.goal &&
      account.goalStage != GoalStage.funded;

  /// A goal with nothing in it yet: no balance and never funded.
  static bool isGoalNotStarted(FinancialAccount account) =>
      account.balance <= 0 && account.goalStage != GoalStage.funded;

  /// Savings accounts without a target — plain balances, not progress cards.
  List<FinancialAccount> get plainSavingsAccounts =>
      savingsAccounts.where((a) => (a.goalTarget ?? 0) <= 0).toList();

  /// Every active investment account, pockets included — the web Goals page's
  /// "Savings & investments" table. [investmentAccounts] is top-level only.
  List<FinancialAccount> get activeInvestmentAccounts => _accounts
      .where((a) => a.isActive && a.category == AccountCategory.investment)
      .toList();

  /// Whether the mobile Goals screen has any row to show. Investments are not
  /// listed there, so they do not count.
  bool get hasGoalsOrSavings =>
      activeGoalAccounts.isNotEmpty ||
      completedGoalAccounts.isNotEmpty ||
      plainSavingsAccounts.isNotEmpty;

  /// Active goals with money in them.
  List<FinancialAccount> get startedGoalAccounts =>
      activeGoalAccounts.where((a) => !isGoalNotStarted(a)).toList();

  /// Active goals still at ₱0.
  List<FinancialAccount> get notStartedGoalAccounts =>
      activeGoalAccounts.where(isGoalNotStarted).toList();

  /// Hero "Active · N funded": how many active goals have money in them.
  int get goalsActiveFunded => startedGoalAccounts.length;

  /// Hero "Active · of N goals".
  int get goalsActiveCount => activeGoalAccounts.length;

  /// Hero "Not started": active goals with nothing set aside yet.
  int get goalsNotStartedCount => notStartedGoalAccounts.length;

  /// Hero "Set-asides this month": everything budgeted to be set aside this
  /// month ([setAsidesThisMonth], allocated).
  double get goalSetAsidesThisMonth =>
      setAsidesThisMonth.fold(0.0, (s, e) => s + e.allocated);

  /// Hero "… funded so far": how much of [goalSetAsidesThisMonth] has been
  /// set aside already.
  double get goalSetAsidesFundedThisMonth =>
      setAsidesThisMonth.fold(0.0, (s, e) => s + e.funded);

  /// Money in active goals, an overdrawn goal counting as ₱0.
  double get goalsSavedTowardTargets => activeGoalAccounts.fold(
      0.0, (s, a) => s + (a.balance > 0 ? a.balance : 0));

  /// Sum of the active goals' targets.
  double get goalsTotalTarget =>
      activeGoalAccounts.fold(0.0, (s, a) => s + (a.goalTarget ?? 0));

  /// [goalsSavedTowardTargets] over [goalsTotalTarget]; null with no targets.
  double? get goalsShareOfTargets {
    final total = goalsTotalTarget;
    return total > 0 ? goalsSavedTowardTargets / total : null;
  }

  /// Goals Start again can offer: completed first, then live goal accounts
  /// that [canStartAgain] allows (a reached goal not yet marked spent is left
  /// out).
  List<FinancialAccount> get restartableGoalAccounts => [
        ...completedGoalAccounts,
        ...activeGoalAccounts.where(canStartAgain),
      ];

  /// Active time-deposit accounts, earliest maturity first — money that unlocks
  /// on a future date. Powers the advisor's forward liquidity view.
  List<FinancialAccount> get timeDepositAccounts => _accounts
      .where((a) => a.isActive && a.category == AccountCategory.timeDeposit)
      .toList()
    ..sort((a, b) {
      final ad = a.maturityDate, bd = b.maturityDate;
      if (ad == null && bd == null) return 0;
      if (ad == null) return 1;
      if (bd == null) return -1;
      return ad.compareTo(bd);
    });

  List<FinancialAccount> subAccountsOf(String parentId) =>
      _accounts.where((a) => a.parentAccountId == parentId).toList();

  /// Top-level investment accounts. Counted in net worth, never in cash.
  List<FinancialAccount> get investmentAccounts => _accounts
      .where((a) =>
          a.isActive &&
          a.parentAccountId == null &&
          a.category == AccountCategory.investment)
      .toList();

  /// Active pockets inside another account, each with its parent's name. The
  /// parent's balance already holds them, so they are never added to a total.
  List<({FinancialAccount account, String parentName})> get subAccounts {
    final nameById = {for (final a in _accounts) a.id: a.name};
    return [
      for (final a in _accounts)
        if (a.isActive && a.parentAccountId != null)
          (
            account: a,
            parentName: nameById[a.parentAccountId] ?? 'another account',
          ),
    ];
  }

  /// Money held for someone else, one row per custodian account, with the
  /// account it physically sits in (null when unlinked).
  List<({String name, double amount, String? insideAccount})>
      get heldForOthersLines {
    final nameById = {for (final a in _accounts) a.id: a.name};
    return [
      for (final c in custodianAccounts)
        if (c.balance.abs() > 0.005)
          (
            name: c.name,
            amount: c.balance,
            insideAccount:
                c.linkedAccountId == null ? null : nameById[c.linkedAccountId],
          ),
    ];
  }

  /// Every account the treasury knows about, bucketed by where the dashboard
  /// surfaces it — the data behind the "All accounts" dialog.
  ///
  /// The Accounts section deliberately shows only top-level liquid and credit
  /// accounts, so savings pockets, goals, investments, sub-accounts, custodian
  /// money and archived accounts are all absent from it by design. There was no
  /// way to tell a *deliberately filtered* account from a *missing* one, which
  /// is exactly the doubt to remove.
  ///
  /// Buckets are assigned in order and each account lands in exactly one, so
  /// the dialog's counts add up to the real total with nothing double-listed.
  /// Empty buckets are dropped.
  List<AccountInventoryGroup> get accountInventory {
    final claimed = <String>{};
    final groups = <AccountInventoryGroup>[];

    void add(
      String title,
      String surfacedIn,
      bool onDashboard,
      Iterable<FinancialAccount> candidates,
    ) {
      final take = [
        for (final a in candidates)
          if (claimed.add(a.id)) a,
      ];
      if (take.isEmpty) return;
      groups.add(AccountInventoryGroup(
        title: title,
        surfacedIn: surfacedIn,
        onDashboard: onDashboard,
        accounts: take,
      ));
    }

    // The two buckets the Accounts section renders, in the order it renders
    // them, so the dialog reads as a superset of what's on screen.
    add('Cash & banks', 'Accounts tiles · Liquid Cash · Total Assets', true,
        liquidAccounts);
    add('Credit & BNPL', 'Accounts tiles · Credit section', true,
        creditAccounts);

    final topLevel =
        _accounts.where((a) => a.isActive && a.parentAccountId == null);
    add(
      'Savings, goals & time deposits',
      'Total Assets · Savings Goals card — no Accounts tile',
      false,
      topLevel.where((a) =>
          a.category == AccountCategory.savings ||
          a.category == AccountCategory.goal ||
          a.category == AccountCategory.timeDeposit),
    );
    add(
      'Investments',
      'Total Assets — no Accounts tile',
      false,
      topLevel.where((a) => a.category == AccountCategory.investment),
    );
    add(
      'Pockets inside another account',
      'Balance already counted inside the parent account',
      false,
      _accounts.where((a) => a.isActive && a.parentAccountId != null),
    );
    add(
      'Held for others',
      'Excluded from net worth — not your money',
      false,
      _accounts.where((a) => a.isActive && a.isCustodian),
    );
    add(
      'Archived',
      'Hidden everywhere until reactivated',
      false,
      _accounts.where((a) => !a.isActive),
    );

    return groups;
  }

  /// Total accounts across [accountInventory] — the figure the "All accounts"
  /// trigger shows. Kept here so the view never counts in `build()`.
  int get accountInventoryCount =>
      accountInventory.fold(0, (n, g) => n + g.accounts.length);

  /// How many of those the Accounts section actually renders as tiles.
  int get accountInventoryShownCount => accountInventory
      .where((g) => g.onDashboard)
      .fold(0, (n, g) => n + g.accounts.length);

  /// Total set aside in savings + goal pockets — powers the Setup
  /// "Savings & Goals" KPI. Matches the set of accounts the Setup page groups
  /// under that heading ([savingsAccounts] + [goalAccounts]).
  double get totalSavingsAndGoals => [
        ...savingsAccounts,
        ...goalAccounts,
      ].fold(0.0, (sum, a) => sum + a.balance);

  /// Count of all active accounts (every role + sub-accounts) — for the Setup
  /// "Accounts" KPI tile.
  int get activeAccountCount => _accounts.where((a) => a.isActive).length;

  // --- Summary values ---

  /// Total cash that is actually yours — full parent balances minus money
  /// held for someone else (custodian accounts). Sub-account balances are
  /// already represented inside their parent, so summing parents alone
  /// covers the whole "yours + held" pool.
  double get totalLiquidCash {
    final parents = liquidAccounts.fold(0.0, (sum, a) => sum + a.balance);
    // Subtract only held money that actually sits INSIDE a liquid parent's
    // balance (a linked custodian). An unlinked custodian is a standalone
    // account never counted in `parents`, so subtracting it understated the
    // total; a custodian linked to a non-liquid account isn't liquid cash
    // either. heldAmountByAccountId keys held amounts by their linked account.
    final held = heldAmountByAccountId;
    final heldInLiquid = liquidAccounts.fold(
      0.0,
      (sum, a) => sum + (held[a.id] ?? 0.0),
    );
    return parents - heldInLiquid;
  }

  /// Full real-world balance across parent accounts, including money held
  /// for others. Useful when an "of X total" subtitle is needed.
  double get totalLiquidCashGross =>
      liquidAccounts.fold(0.0, (sum, a) => sum + a.balance);

  /// Total amount currently held for someone else across all accounts.
  double get totalHeldForOthers =>
      custodianAccounts.fold(0.0, (sum, a) => sum + a.balance);

  double get totalLiabilities => liabilityAccounts.fold(
      0.0, (sum, a) => sum + a.balance + a.unbilledInstallments);

  double get pendingReceivables => _receivables
      .where((r) => r.month == _currentMonth && !r.isReceived)
      .fold(0.0, (sum, r) => sum + r.amount);

  /// Still-outstanding receivables this month, soonest-expected first — lets the
  /// advisor itemise money coming in, not just a total.
  List<Receivable> get outstandingReceivables => _receivables
      .where((r) => r.month == _currentMonth && !r.isReceived)
      .toList()
    ..sort((a, b) {
      final ad = a.expectedDate, bd = b.expectedDate;
      if (ad == null && bd == null) return 0;
      if (ad == null) return 1;
      if (bd == null) return -1;
      return ad.compareTo(bd);
    });

  /// Still owed on this month's unpaid bills. A credit statement paid in
  /// part counts only what is left on it.
  double get monthUnpaidBills => _bills
      .where((b) => b.month == _currentMonth && !b.isPaid)
      .fold(0.0, (sum, b) => sum + _billOwed(b));

  /// What is still owed on unpaid bill [b]: the whole amount, or for a credit
  /// statement paid in part, only what is left on it.
  double _billOwed(Bill b) => b.billType == BillType.creditCard
      ? creditStatementRemaining(b)
      : b.amount;

  double get endingCash =>
      totalLiquidCash + pendingReceivables - monthUnpaidBills;

  // Income/expense exclude internal transfer legs (moving your own money) AND
  // reimbursables/loans (money you'll get back is an asset, not spending; its
  // repayment inflow is your own money returning, not income). See
  // isSpendingOutflow / isIncomeInflow in utils/finance_flows.dart.

  /// Receivable ids spawned by reimbursable/loan outflows — used to exclude
  /// their repayment inflows from income.
  Set<String> get _reimbursementIds =>
      reimbursementReceivableIds(_transactions);

  /// Category ids the user flagged to exclude from cash-flow totals.
  Set<String> get _excludedCategoryIds =>
      excludedCashFlowCategoryIds(_categories);

  double get monthTotalInflow {
    final reimb = _reimbursementIds;
    final excluded = _excludedCategoryIds;
    return _transactions
        .where(
          (t) => t.month == _currentMonth && isIncomeInflow(t, reimb, excluded),
        )
        .fold(0.0, (sum, t) => sum + t.amount);
  }

  double get monthTotalOutflow {
    final excluded = _excludedCategoryIds;
    return _transactions
        .where(
          (t) => t.month == _currentMonth && isSpendingOutflow(t, excluded),
        )
        .fold(0.0, (sum, t) => sum + t.amount);
  }

  /// Sum of top-level, non-liability, non-custodian account balances — the
  /// gross asset base (before deducting money held for others or liabilities).
  /// Only top-level accounts are summed: sub-account balances are already
  /// reflected in their parent via the propagation rule in
  /// [LedgerPresenter._applyBalanceDelta], so summing both would double-count.
  Iterable<FinancialAccount> get _assetAccounts => _accounts.where(
        (a) =>
            a.isActive &&
            !a.isLiability &&
            !a.isCustodian &&
            a.parentAccountId == null,
      );

  double get totalAssets =>
      _assetAccounts.fold(0.0, (sum, a) => sum + a.balance);

  /// Remaining unbilled installment hold on active liability accounts for
  /// plans bought for someone else ([Installment.isPaidForSomeone]).
  ///
  /// These still count against the card's credit limit and [totalLiabilities]
  /// (you owe the bank), but are offset by the other person's monthly
  /// repayments, so [netWorth] does not count them as a drag on your own
  /// wealth.
  double get paidForOthersInstallments {
    final paidForPlans = _installmentPlans
        .where((i) => i.isActive && i.isPaidForSomeone)
        .toList();
    if (paidForPlans.isEmpty) return 0.0;
    final holds = Installment.holdsByAccount(paidForPlans, _transactions);
    return liabilityAccounts.fold(0.0, (sum, a) {
      final hold = holds[a.id] ?? 0.0;
      return sum + math.min(hold, a.unbilledInstallments);
    });
  }

  double get netWorth =>
      // Subtract only held money embedded in the asset base — i.e. linked
      // custodians whose balance sits inside a counted asset account. Unlinked
      // custodians are excluded from totalAssets entirely, so subtracting them
      // (as the old totalHeldForOthers did) double-counted and understated net
      // worth; their cash correctly nets to zero (not an asset, not subtracted).
      //
      // Add back [paidForOthersInstallments]: pass-through installments bought
      // for someone else still use your card limit (and stay in
      // totalLiabilities), but are offset by their repayments so they net to
      // zero on your personal net worth.
      totalAssets -
      _heldInAssets -
      totalLiabilities +
      paidForOthersInstallments;

  /// Held (custodian) money physically embedded in the [totalAssets] base.
  double get _heldInAssets {
    final held = heldAmountByAccountId;
    return _assetAccounts.fold(0.0, (sum, a) => sum + (held[a.id] ?? 0.0));
  }

  // --- Web dashboard parity getters (Plan 042 §6 / Plan 050) ---
  // Pure computation over already-loaded state; the mobile dashboard can
  // surface these too. No new storage keys.

  /// This month's income minus expenses.
  double get monthNetCashFlow => monthTotalInflow - monthTotalOutflow;

  /// Money set aside this month: transfers into savings pockets, less
  /// transfers out of them ([savingsContribution], the one rule the History
  /// grid and Nudgy use too). Negative when you net-withdrew. It used to net
  /// every flow on time deposits and investments as well, so the savings rate
  /// here and the History grid's "set aside" were two different numbers.
  double get monthSavingsContributions => savingsContribution(
        _transactions.where((t) => t.month == _currentMonth),
        savingsPocketIds(_accounts),
      );

  /// Share of this month's income that you moved into savings accounts
  /// ([monthSavingsContributions] / [monthTotalInflow]). [monthTotalInflow]
  /// already excludes internal transfer legs, so it is true income. Null when
  /// there is no income to divide by — the UI shows "—" not a divide-by-zero.
  double? get savingsRate {
    final income = monthTotalInflow;
    if (income <= 0) return null;
    return monthSavingsContributions / income;
  }

  // --- Dashboard cards (Plan 071 Phase 7) ---
  // Labels and decisions the mobile dashboard cards (and web v2 where it
  // shows the same figure) read, so no card computes in `build()`.

  /// The Month-End Outlook statement. Same six figures, same order and same
  /// labels on mobile and web.
  MonthEndOutlook get monthEndOutlook => MonthEndOutlook(
        liquidNow: totalLiquidCash,
        toReceive: pendingReceivables,
        upcomingBills: monthUnpaidBills,
        setAsidesDue: budgetedExpensesRemaining,
        reimbursableCardReserve: reimbursableCardReserve,
        budgetLeft: budgetRemainingNetOfObligations,
        projected: forecastedNetBalance,
      );

  /// "November cash flow" — the cash flow strip's title.
  String get cashflowTitle =>
      '${monthLabel(_currentMonth).split(' ').first} cash flow';

  /// "12 days left", "1 day left", or "Last day".
  String get daysLeftLabel {
    final left = daysLeftInMonth;
    if (left == 0) return 'Last day';
    return '$left ${left == 1 ? 'day' : 'days'} left';
  }

  /// Bar widths for the cash flow strip: each flow against the larger one,
  /// so the dominant flow fills the track.
  double get cashflowIncomeFraction => _flowFraction(monthTotalInflow);
  double get cashflowExpenseFraction => _flowFraction(monthTotalOutflow);

  double _flowFraction(double flow) {
    final peak = monthTotalInflow > monthTotalOutflow
        ? monthTotalInflow
        : monthTotalOutflow;
    return peak > 0 ? (flow / peak).clamp(0.0, 1.0) : 0.0;
  }

  String get monthTotalInflowLabel => formatPeso(monthTotalInflow);
  String get monthTotalOutflowLabel => formatPeso(monthTotalOutflow);

  /// [monthNetCashFlow] with its sign: "+₱3,904.00" / "−₱1,200.00".
  String get monthNetCashFlowLabel => formatPesoSigned(monthNetCashFlow);

  /// True when the net flow is below zero once rounded to cents, so a month
  /// where income equals spending (float residue like −1e-12) reads neutral.
  bool get monthNetCashFlowNegative => monthNetCashFlow < -_centTolerance;

  /// "Spent 72% of income", or "Spent — of income" with no income yet.
  String get spentShareOfIncomeLabel {
    final income = monthTotalInflow;
    if (income <= 0) return 'Spent — of income';
    return 'Spent ${(monthTotalOutflow / income * 100).round()}% of income';
  }

  bool get hasSavingsRate => savingsRate != null;

  /// The savings-rate badge's tone, judged on the rate as displayed (one
  /// decimal place): above zero is [RateTone.positive], below zero (you
  /// net-withdrew from savings) is [RateTone.warning], and zero or no income
  /// yet is [RateTone.neutral].
  RateTone get savingsRateTone {
    final rate = savingsRate;
    if (rate == null) return RateTone.neutral;
    final tenthsOfPercent = (rate * 1000).round();
    if (tenthsOfPercent > 0) return RateTone.positive;
    if (tenthsOfPercent < 0) return RateTone.warning;
    return RateTone.neutral;
  }

  /// "Savings rate 12.5%", or "Savings rate —" with no income yet.
  String get savingsRateLabel {
    final rate = savingsRate;
    if (rate == null) return 'Savings rate —';
    return 'Savings rate ${(rate * 100).toStringAsFixed(1)}%';
  }

  /// Net cash flow for the hero's small cell: "↑ ₱12.5k" / "↓ ₱3k".
  String get monthNetCashFlowCompactLabel =>
      '${monthNetCashFlowNegative ? '↓' : '↑'} '
      '${formatPesoCompact(monthNetCashFlow.abs())}';

  /// [totalAssets] for the hero's small cell: "₱1.2M".
  String get totalAssetsCompactLabel => formatPesoCompact(totalAssets);

  /// The Credit section's summary: "Owe ₱X · ₱Y available".
  String get creditSummaryLabel => 'Owe ${formatPeso(totalCreditOwed)} · '
      '${formatPeso(totalCreditAvailable)} available';

  /// "₱A of ₱L available" under a card's utilization meter.
  String creditAvailableLabel(FinancialAccount a) =>
      '${formatPesoMinus(a.availableCredit ?? 0)} of '
      '${formatPeso(a.creditLimit ?? 0)} available';

  /// True when [a] has used 90% or more of its limit.
  bool creditNearLimit(FinancialAccount a) => (a.utilization ?? 0) >= 0.9;

  /// True when [a] has something to pay. A cleared or overpaid card has
  /// `currentPayable == 0`, so Pay stays visible but disabled.
  bool canPayCredit(FinancialAccount a) => a.currentPayable > 0;

  /// Liquid accounts whose real balance is below zero, past a cent of float
  /// residue (₱1,000.30 − ₱500.10 − ₱500.20 leaves about −5.7e-14, which is
  /// zero, not overdrawn). Money held in an account for others does not make
  /// it overdrawn — the bank still has the money; that case keeps its held
  /// sub-line instead ([dashboardAccountSublines]).
  Set<String> get overdrawnAccountIds => {
        for (final a in liquidAccounts)
          if (a.balance < -_centTolerance) a.id,
      };

  /// The sub-line under each Accounts row: "Overdrawn · check the last
  /// transfer" when the balance is below zero, else the type, plus what is
  /// held in it for others ("Bank · ₱2,000.00 held"), noting when that is
  /// more than the balance ("Bank · ₱4,000.00 held · more than the balance").
  Map<String, String> get dashboardAccountSublines {
    final held = heldAmountByAccountId;
    final overdrawn = overdrawnAccountIds;
    final yours = yoursByAccountId;
    String heldLine(FinancialAccount a) {
      final base = '${a.category.label} · ${formatPeso(held[a.id]!)} held';
      return (yours[a.id] ?? a.balance) < -_centTolerance
          ? '$base · more than the balance'
          : base;
    }

    return {
      for (final a in liquidAccounts)
        a.id: overdrawn.contains(a.id)
            ? 'Overdrawn · check the last transfer'
            : (held[a.id] ?? 0) > 0
                ? heldLine(a)
                : a.category.label,
    };
  }

  /// Half a centavo: anything smaller is float residue, not money.
  static const double _centTolerance = 0.005;

  /// Goal accounts first, then savings — the dashboard's Goals list.
  List<FinancialAccount> get goalAndSavingsAccounts =>
      [...goalAccounts, ...savingsAccounts];

  /// Sum of [upcomingBills] at their full amounts, for the card's footer.
  double get upcomingBillsTotal =>
      upcomingBills.fold(0.0, (sum, b) => sum + b.amount);

  bool get hasOverdueBills => upcomingBills.any(isBillOverdue);

  /// "Overdue" or "Due 15" under a bill row.
  String billDueLabel(Bill bill) =>
      isBillOverdue(bill) ? 'Overdue' : 'Due ${bill.dueDay}';

  /// Total of the slices the Expense breakdown chart draws.
  double get categorySpendThisMonthTotal =>
      categorySpendThisMonth.fold(0.0, (s, e) => s + e.$2);

  /// True when more categories exist than the chart draws ("View all").
  bool get hasMoreCategorySpend =>
      allCategorySpendThisMonth.length > categorySpendThisMonth.length;

  /// Daily spend and its totals for [range], ending today ([now] in tests).
  SpendingRangeSummary spendingSummary(SpendRange range, {DateTime? now}) {
    final clock = now ?? DateTime.now();
    final today = DateTime(clock.year, clock.month, clock.day);
    final (start, end) = switch (range) {
      SpendRange.last7 => (today.subtract(const Duration(days: 6)), today),
      SpendRange.last30 => (today.subtract(const Duration(days: 29)), today),
      SpendRange.thisMonth => (DateTime(today.year, today.month, 1), today),
      SpendRange.lastMonth => (
          DateTime(today.year, today.month - 1, 1),
          DateTime(today.year, today.month, 0),
        ),
    };
    final days = dailySpendForRange(start, end);
    var peak = 0.0;
    DateTime? peakDay;
    var total = 0.0;
    var spendDays = 0;
    for (final d in days) {
      total += d.amount;
      if (d.amount > 0) spendDays++;
      if (d.amount > peak) {
        peak = d.amount;
        peakDay = d.date;
      }
    }
    return SpendingRangeSummary(
      days: days,
      peak: peak,
      peakDay: peakDay,
      avgDaily: spendDays == 0 ? 0.0 : total / spendDays,
      total: total,
    );
  }

  /// Still-to-set-aside portion of this month's budgeted expenses: each
  /// expense's remaining (allocated − already spent, never negative), excluding
  /// ones already settled. Uses `remaining` rather than the full allocation so
  /// money already spent isn't counted as still owed.
  double get budgetedExpensesRemaining => _budgetedExpenses
      .where((e) => e.month == _currentMonth && !e.isPaid)
      .fold(
        0.0,
        (sum, e) =>
            sum +
            (e.allocatedAmount - e.spentAmount).clamp(0.0, double.infinity),
      );

  /// What you owe this month: unpaid bills only. Budgeted-expense set-asides are
  /// surfaced separately as "Budget / Savings Due" ([budgetedExpensesRemaining]),
  /// and liability balances are NOT added — a credit-card statement already
  /// shows up as a bill, so adding the liability too would double-count the same
  /// debt. Total debt still lives in [netWorth]. (Mirrors the reference sheet:
  /// Current Obligations = outstanding bills.)
  double get currentObligations => monthUnpaidBills;

  /// Flattened account-balance rows for the web dashboard accounts table —
  /// liquid accounts (balance / held / yours) followed by credit accounts
  /// (payable / available limit). Assembly lives here, not in `build()`.
  List<DashboardAccountRow> get dashboardAccountRows {
    final held = heldAmountByAccountId;
    return [
      for (final a in liquidAccounts)
        DashboardAccountRow(
          name: a.name,
          balance: a.balance,
          held: held[a.id] ?? 0.0,
          yours: a.balance - (held[a.id] ?? 0.0),
          isCredit: false,
        ),
      for (final a in creditAccounts)
        DashboardAccountRow(
          name: a.name,
          balance: a.totalDebt,
          held: 0.0,
          yours: a.availableCredit ?? 0.0,
          isCredit: true,
        ),
    ];
  }

  List<FinancialAccount> get custodianAccounts =>
      _accounts.where((a) => a.isActive && a.isCustodian).toList();

  /// Returns the total held (custodian) amount linked to each liquid account id.
  Map<String, double> get heldAmountByAccountId {
    final result = <String, double>{};
    for (final c in custodianAccounts) {
      if (c.linkedAccountId != null) {
        result[c.linkedAccountId!] =
            (result[c.linkedAccountId!] ?? 0.0) + c.balance;
      }
    }
    return result;
  }

  /// What the Accounts list shows for each account: the balance less the money
  /// held in it for others ("yours"), or the plain balance when nothing is
  /// held or the account is a liability. Here, not in the row's `build`, so
  /// Nudgy's `getView` reads the figure the row shows.
  Map<String, double> get yoursByAccountId {
    final held = heldAmountByAccountId;
    return {
      for (final a in _accounts)
        a.id: (held[a.id] ?? 0.0) > 0 && !a.isLiability
            ? a.balance - held[a.id]!
            : a.balance,
    };
  }

  // --- Bills ---

  List<Bill> get upcomingBills =>
      _bills.where((b) => b.month == _currentMonth && !b.isPaid).toList()
        ..sort((a, b) => a.dueDay.compareTo(b.dueDay));

  bool get hasBills => upcomingBills.isNotEmpty;

  /// Bills already scheduled for NEXT month (recurring copies, credit-card
  /// statements filed forward). Powers the advisor's forward look — "what's
  /// coming after this month". Unpaid only, and a statement paid in part
  /// counts what is left on it, as in [monthUnpaidBills].
  double get nextMonthUnpaidBills {
    final nm = nextMonth(_currentMonth);
    return _bills
        .where((b) => b.month == nm && !b.isPaid)
        .fold(0.0, (sum, b) => sum + _billOwed(b));
  }

  /// Receivables expected NEXT month (money owed to you), still outstanding.
  double get nextMonthPendingReceivables {
    final nm = nextMonth(_currentMonth);
    return _receivables
        .where((r) => r.month == nm && !r.isReceived)
        .fold(0.0, (sum, r) => sum + r.amount);
  }

  /// Bills already PAID this month — the settled half of the present picture
  /// (the unpaid half is [upcomingBills]). Name + amount actually paid.
  List<({String name, double amount})> get paidBillsThisMonth => _bills
      .where((b) => b.month == _currentMonth && b.isPaid)
      .map((b) => (name: b.name, amount: b.paidAmount ?? b.amount))
      .toList();

  /// Number of bills paid this month (used by the Bills Paid Hub ring).
  int get paidBillsThisMonthCount => paidBillsThisMonth.length;

  /// Total bills for this month — paid plus unpaid (used by the Bills Paid Hub ring).
  int get totalBillsThisMonthCount =>
      paidBillsThisMonth.length + upcomingBills.length;

  /// Total approved credit limit across active credit accounts that have one.
  double get totalCreditLimit => creditAccounts.fold(
        0.0,
        (sum, a) => sum + (a.creditLimit ?? 0.0),
      );

  /// Active goal accounts that have a positive target set.
  List<FinancialAccount> get _activeTargetGoals => goalAndSavingsAccounts
      .where((a) => a.hasGoalTarget && a.goalStage != GoalStage.redeemed)
      .toList();

  /// Number of active goals with targets.
  int get activeGoalTargetsCount => _activeTargetGoals.length;

  /// Sum of current saved balances across active goals with targets.
  double get activeGoalsSavedTotal => _activeTargetGoals.fold(
        0.0,
        (sum, a) => sum + math.max(0.0, a.balance).clamp(0.0, a.goalTarget!),
      );

  /// Sum of target amounts across active goals with targets.
  double get activeGoalsTargetTotal =>
      _activeTargetGoals.fold(0.0, (sum, a) => sum + a.goalTarget!);

  /// Most recent transactions across all accounts, newest first.
  List<TransactionRecord> recentTransactions({int limit = 5}) {
    if (_transactions.isEmpty) return const [];
    final sorted = List<TransactionRecord>.from(_transactions)
      ..sort((a, b) {
        final byDate = b.date.compareTo(a.date);
        if (byDate != 0) return byDate;
        final aCreated = a.createdAt ?? a.updatedAt;
        final bCreated = b.createdAt ?? b.updatedAt;
        return bCreated.compareTo(aCreated);
      });
    return sorted.take(limit).toList(growable: false);
  }

  /// Looks up a category by id from the mirrored category list.
  FinanceCategory? categoryById(String? id) {
    if (id == null) return null;
    for (final c in _categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// Looks up an account by id from the mirrored account list.
  FinancialAccount? accountById(String? id) {
    if (id == null) return null;
    for (final a in _accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Receivables already RECEIVED this month (money that has landed). Name +
  /// amount actually received.
  List<({String name, double amount})> get receivedThisMonth => _receivables
      .where((r) => r.month == _currentMonth && r.isReceived)
      .map((r) => (name: r.name, amount: r.receivedAmount ?? r.amount))
      .toList();

  /// Set-asides / sinking funds for THIS month, itemized: name, allocated,
  /// amount funded so far, remaining to fund, and whether it's fully funded.
  List<({String name, double allocated, double funded, double remaining, bool isPaid})>
      get setAsidesThisMonth => _budgetedExpenses
          .where((e) => e.month == _currentMonth)
          .map((e) => (
                name: e.name,
                allocated: e.allocatedAmount,
                funded: e.spentAmount,
                remaining: (e.allocatedAmount - e.spentAmount)
                    .clamp(0.0, double.infinity),
                isPaid: e.isPaid,
              ))
          .toList();

  /// Per-closed-month bills & receivables + savings, oldest → newest, from the
  /// stored month-end summaries (line items aren't retained per closed month,
  /// so these are the month totals). Excludes the in-progress current month.
  List<
      ({
        String label,
        String month,
        double billed,
        double billsPaid,
        double receivablesExpected,
        double received,
        double netSavings
      })> historicalLedger({int months = 6}) {
    final out = <({
      String label,
      String month,
      double billed,
      double billsPaid,
      double receivablesExpected,
      double received,
      double netSavings
    })>[];
    for (final key in _lastNMonthKeys(months)) {
      if (key == _currentMonth) continue;
      final s = _summaryFor(key);
      if (s == null) continue;
      out.add((
        label: monthShortLabel(key),
        month: key,
        billed: s.totalBills,
        billsPaid: s.totalBillsPaid,
        receivablesExpected: s.totalReceivables,
        received: s.totalReceived,
        netSavings: s.netSavings,
      ));
    }
    return out;
  }

  /// Recurring monthly commitments — one entry per distinct recurring bill /
  /// receivable (deduped by name, preferring the current month's instance).
  /// Amount is the forward-looking one (`nextMonthAmount` when the user staged
  /// one). Lets the advisor plan any future month — e.g. "Internet ₱999 due the
  /// 15th" — even when that month hasn't been materialized in storage yet.
  /// `isInflow` marks money coming in (receivables) vs out (bills).
  /// Only series still running count (see [_seriesStillRunning]).
  List<({String name, double amount, int dueDay, bool isInflow})>
      get recurringCommitments {
    final bills = <String, Bill>{};
    for (final b in _bills.where((b) => b.isRecurring)) {
      final e = bills[b.name];
      if (e == null ||
          b.month == _currentMonth ||
          (e.month != _currentMonth && b.month.compareTo(e.month) > 0)) {
        bills[b.name] = b;
      }
    }
    final recs = <String, Receivable>{};
    for (final r in _receivables.where((r) => r.isRecurring)) {
      final e = recs[r.name];
      if (e == null ||
          r.month == _currentMonth ||
          (e.month != _currentMonth && r.month.compareTo(e.month) > 0)) {
        recs[r.name] = r;
      }
    }
    final out = <({String name, double amount, int dueDay, bool isInflow})>[
      for (final b in bills.values.where((b) => _seriesStillRunning(b.month)))
        (
          name: b.name,
          amount: b.nextMonthAmount ?? b.amount,
          dueDay: b.dueDay,
          isInflow: false,
        ),
      for (final r in recs.values.where((r) => _seriesStillRunning(r.month)))
        (
          name: r.name,
          amount: r.nextMonthAmount ?? r.amount,
          dueDay: r.expectedDate?.day ?? 1,
          isInflow: true,
        ),
    ];
    out.sort((a, b) => a.dueDay.compareTo(b.dueDay));
    return out.take(20).toList();
  }

  /// Whether a recurring series whose latest instance falls in [month] is
  /// still running. The current month's copy may not be generated yet, so a
  /// series counts while it has an instance in the previous month or later.
  /// Without this, a series stopped long ago stayed in [recurringCommitments]
  /// for good: a hand-made June BPI statement marked recurring had Nudgy
  /// planning a ₱10,128.26 bill every month into October.
  bool _seriesStillRunning(String month) =>
      month.compareTo(previousMonth(_currentMonth)) >= 0;

  /// One-off obligations already scheduled for a FUTURE month — non-recurring,
  /// still-open bills and receivables the user planned ahead (recurring ones are
  /// covered by [recurringCommitments]; auto credit-card statements excluded).
  /// Sorted soonest month, then day. `day` is null when a receivable has no
  /// expected date.
  List<({String name, double amount, String month, int? day, bool isInflow})>
      get scheduledFutureObligations {
    final out = <({
      String name,
      double amount,
      String month,
      int? day,
      bool isInflow
    })>[];
    for (final b in _bills.where((b) =>
        !b.isPaid &&
        !b.isRecurring &&
        !b.isAutoStatement &&
        b.month.compareTo(_currentMonth) > 0)) {
      out.add((
        name: b.name,
        amount: b.amount,
        month: b.month,
        day: b.dueDay,
        isInflow: false,
      ));
    }
    for (final r in _receivables.where((r) =>
        !r.isReceived &&
        !r.isRecurring &&
        r.month.compareTo(_currentMonth) > 0)) {
      out.add((
        name: r.name,
        amount: r.amount,
        month: r.month,
        day: r.expectedDate?.day,
        isInflow: true,
      ));
    }
    out.sort((a, b) {
      final m = a.month.compareTo(b.month);
      if (m != 0) return m;
      return (a.day ?? 99).compareTo(b.day ?? 99);
    });
    return out.take(12).toList();
  }

  bool get hasBillImminent => imminentBill != null;

  /// First unpaid current-month bill due today or tomorrow. `tomorrow` is
  /// guarded against the month boundary so `today + 1` can't match a phantom
  /// 31st on a 30-day month.
  Bill? get imminentBill {
    final now = DateTime.now();
    final today = now.day;
    final lastDay = DateTime(now.year, now.month + 1, 0).day;
    final tomorrow = today + 1;
    return upcomingBills
        .where(
          (b) =>
              b.dueDay == today ||
              (b.dueDay == tomorrow && tomorrow <= lastDay),
        )
        .firstOrNull;
  }

  double get todayOutflow {
    final now = DateTime.now();
    final excluded = _excludedCategoryIds;
    return _transactions.where((t) {
      return isSpendingOutflow(t, excluded) &&
          t.date.year == now.year &&
          t.date.month == now.month &&
          t.date.day == now.day;
    }).fold(0.0, (sum, t) => sum + t.amount);
  }

  double get todayInflow {
    final now = DateTime.now();
    final reimb = _reimbursementIds;
    final excluded = _excludedCategoryIds;
    return _transactions.where((t) {
      return isIncomeInflow(t, reimb, excluded) &&
          t.date.year == now.year &&
          t.date.month == now.month &&
          t.date.day == now.day;
    }).fold(0.0, (sum, t) => sum + t.amount);
  }

  /// A bill is overdue when it's unpaid and its due date has passed. The bill's
  /// month is honoured: a future-month bill is never overdue, and a past-month
  /// unpaid bill always is — comparing only `dueDay` would mis-flag both.
  bool isBillOverdue(Bill bill) {
    if (bill.isPaid) return false;
    final now = DateTime.now();
    final nowKey = toMonthKey(now);
    if (bill.month.compareTo(nowKey) < 0) return true; // a past month, unpaid
    if (bill.month.compareTo(nowKey) > 0) return false; // a future month
    return bill.dueDay < now.day; // this month
  }

  // --- Budget ---

  bool get hasBudget =>
      _budgets.any((b) => b.month == _currentMonth) ||
      _budgetedExpenses.any((e) => e.month == _currentMonth);

  double get totalBudgetAllocated => _budgets
      .where((b) => b.month == _currentMonth)
      .fold(0.0, (sum, b) => sum + b.allocatedAmount);

  /// Actual money spent against this month's budgets — real ledger outflows per
  /// expense category (and contributions into the target account for savings
  /// budgets), mirroring the Budget page's `spentFor`. Previously this counted
  /// only set-aside rows' `spentAmount`, so [totalBudgetRemaining] reserved the
  /// full monthly budget even as you spent through it (the forecast never shrank
  /// during the month).
  double get totalBudgetSpent => _budgets
      .where((b) => b.month == _currentMonth)
      .fold(0.0, (sum, b) => sum + _budgetSpentFor(b));

  bool _isSavingsGroup(String groupId) =>
      _budgetGroups.where((g) => g.id == groupId).firstOrNull?.isSavings ??
      false;

  List<BudgetGroupDef> get budgetGroups => List.unmodifiable(_budgetGroups);

  /// Allocated/spent across EXPENSE budgets only (savings groups excluded).
  /// The dashboard Budget Overview lists expense groups and shows savings in a
  /// separate card, so its "Total" row must use these — otherwise the Total
  /// (which [totalBudgetAllocated]/[totalBudgetSpent] compute over *all* budgets
  /// for cash forecasting) never reconciles with the rows beneath it.
  double get totalExpenseBudgetAllocated => _budgets
      .where((b) => b.month == _currentMonth && !_isSavingsGroup(b.group))
      .fold(0.0, (sum, b) => sum + b.allocatedAmount);

  double get totalExpenseBudgetSpent => _budgets
      .where((b) => b.month == _currentMonth && !_isSavingsGroup(b.group))
      .fold(0.0, (sum, b) => sum + _budgetSpentFor(b));

  /// The group lines of a Budget health card, in group order, with the shared
  /// status rule ([budgetStatusFor]) already applied. Groups with nothing
  /// allocated and nothing spent are left out. Mobile passes
  /// `includeSavings: false` (its card lists expense groups only); web v2
  /// passes true. Which totals the card should use is open question Q1 in
  /// Plan 071, so both behaviours stay as they were.
  List<BudgetHealthRow> budgetHealthRows({required bool includeSavings}) {
    final allocated = budgetAllocatedByGroup;
    final spent = budgetSpentByGroup;
    final rows = <BudgetHealthRow>[];
    for (final g in _budgetGroups) {
      if (g.isSavings && !includeSavings) continue;
      final a = allocated[g.id] ?? 0.0;
      final s = spent[g.id] ?? 0.0;
      if (a <= 0 && s <= 0) continue;
      rows.add(BudgetHealthRow.of(
        id: g.id,
        name: g.name,
        allocated: a,
        spent: s,
        isSavings: g.isSavings,
      ));
    }
    return rows;
  }

  /// The Total line of the mobile Budget health card: expense budgets only, so
  /// it reconciles with the expense-group rows under it.
  BudgetHealthRow get budgetHealthExpenseTotal => BudgetHealthRow.of(
        id: 'total',
        name: 'Total',
        allocated: totalExpenseBudgetAllocated,
        spent: totalExpenseBudgetSpent,
        isSavings: false,
      );

  /// True when [leg] is one side of a transfer whose *other* side is also a
  /// savings or goal account — money shuffled between two funds rather than
  /// moved into savings from outside.
  bool _isInternalSavingsTransferLeg(TransactionRecord leg) {
    final groupId = leg.transferGroupId;
    if (groupId == null) return false;
    for (final other in _transactions) {
      if (other.transferGroupId != groupId) continue;
      if (other.id == leg.id) continue;
      final account =
          _accounts.where((a) => a.id == other.accountId).firstOrNull;
      if (account == null) continue;
      return account.category == AccountCategory.savings ||
          account.category == AccountCategory.goal;
    }
    return false;
  }

  double _budgetSpentFor(Budget b) {
    if (_isSavingsGroup(b.group)) {
      // Savings budgets track what was funded INTO the target account (here the
      // "categoryId" is an account id): inflow legs only, minus the legs of a
      // transfer between two savings/goal accounts, which fund neither. Mirrors
      // `BudgetPresenter.fundedInto` so both surfaces report the same number.
      //
      // Withdrawals deliberately do not subtract. They used to, and it made the
      // forecast reserve money already moved: fund ₱3,000 into Braces, pay the
      // dentist ₱1,800 out of it, and the net ₱1,200 left ₱1,800 of the budget
      // reading as "still to set aside" — deducted from projected cash a second
      // time, on top of the withdrawal that had already reduced it.
      // [monthSavingsContributions] still nets, because "how much did savings
      // grow" is a different question from "did I fund the plan".
      var total = 0.0;
      for (final t in _transactions) {
        if (t.month != b.month) continue;
        if (t.accountId != b.categoryId) continue;
        if (t.type != TransactionType.inflow) continue;
        if (_isInternalSavingsTransferLeg(t)) continue;
        total += t.amount;
      }
      return total;
    }
    // Only real spending eats a budget — [isSpendingOutflow] already excludes
    // reimbursables/loans, transfers, and excluded-from-totals categories
    // (consistent with headline Expenses and BudgetPresenter.spentFor).
    final excluded = _excludedCategoryIds;
    return _transactions
        .where(
          (t) =>
              t.month == b.month &&
              t.categoryId == b.categoryId &&
              isSpendingOutflow(t, excluded),
        )
        .fold(0.0, (sum, t) => sum + t.amount);
  }

  double get totalBudgetRemaining =>
      (totalBudgetAllocated - totalBudgetSpent).clamp(0.0, double.infinity);

  /// Named obligations still outstanding this month, totalled per category:
  /// unpaid bills plus unfunded budgeted-expense set-asides. Both are already
  /// subtracted from the forecast in their own right — bills through
  /// [endingCash], set-asides through [budgetedExpensesRemaining] — so this map
  /// is what [_obligationBudgetOverlap] credits back where a category budget
  /// would otherwise reserve the same peso a second time.
  Map<String, double> get _outstandingObligationsByCategory {
    final byCategory = <String, double>{};
    for (final b in _bills) {
      if (b.month != _currentMonth || b.isPaid || b.categoryId.isEmpty) {
        continue;
      }
      byCategory[b.categoryId] = (byCategory[b.categoryId] ?? 0) + b.amount;
    }
    for (final e in _budgetedExpenses) {
      if (e.month != _currentMonth || e.isPaid || e.categoryId.isEmpty) {
        continue;
      }
      final unfunded =
          (e.allocatedAmount - e.spentAmount).clamp(0.0, double.infinity);
      if (unfunded <= 0) continue;
      byCategory[e.categoryId] = (byCategory[e.categoryId] ?? 0) + unfunded;
    }
    return byCategory;
  }

  /// Overlap between this month's named obligations and its category budgets,
  /// so the forecast doesn't deduct the same peso twice.
  ///
  /// An unpaid bill is already subtracted via [endingCash], and an unfunded
  /// set-aside via [budgetedExpensesRemaining]; if either one's category also
  /// carries a monthly budget, [totalBudgetRemaining] would subtract it again.
  /// We credit back the smaller of (obligations in that category) and (that
  /// category's remaining budget).
  ///
  /// Obligations are pooled per category *before* the clamp, which is the whole
  /// reason bills and set-asides can't each own a credit: a category holding a
  /// ₱2,000 bill and a ₱2,000 set-aside against ₱3,000 of remaining budget has
  /// only ₱3,000 of double-counting to undo, not ₱4,000.
  ///
  /// Savings groups are skipped — a savings budget's `categoryId` is an
  /// *account* id (see [_budgetSpentFor]), so it shares no key space with the
  /// category ids bills and set-asides carry.
  /// The slice of [budget] — a savings row — already reserved by an unfunded
  /// set-aside pointing at the same account.
  ///
  /// The general path above matches obligations by `categoryId`, which cannot
  /// see this: a savings budget's `categoryId` is an *account* id, while a
  /// set-aside's `categoryId` is an expense category. The key that does join
  /// them is `destinationAccountId` — where the set-aside's money lands.
  ///
  /// Without this, a ₱3,000 savings budget plus an unfunded ₱3,000 set-aside
  /// into the same goal reserved ₱6,000 against month-end cash: once through
  /// [budgetedExpensesRemaining] and again through [totalBudgetRemaining], with
  /// nothing credited back. The forecast read low for as long as the set-aside
  /// stayed unfunded — which is most of a month — and corrected itself only
  /// once funded, so it looked like the projection drifting rather than a
  /// double count.
  double _savingsSetAsideOverlap(Budget budget) {
    var owed = 0.0;
    for (final e in _budgetedExpenses) {
      if (e.month != _currentMonth || e.isPaid) continue;
      if (e.destinationAccountId != budget.categoryId) continue;
      owed += (e.allocatedAmount - e.spentAmount).clamp(0.0, double.infinity);
    }
    if (owed <= 0) return 0.0;
    final remaining = (budget.allocatedAmount - _budgetSpentFor(budget))
        .clamp(0.0, double.infinity);
    return owed < remaining ? owed : remaining;
  }

  double get _obligationBudgetOverlap {
    final obligations = _outstandingObligationsByCategory;
    if (obligations.isEmpty) return 0.0;
    var overlap = 0.0;
    for (final budget in _budgets.where((b) => b.month == _currentMonth)) {
      if (_isSavingsGroup(budget.group)) {
        overlap += _savingsSetAsideOverlap(budget);
        continue;
      }
      final owed = obligations[budget.categoryId];
      if (owed == null) continue;
      final remaining = (budget.allocatedAmount - _budgetSpentFor(budget))
          .clamp(0.0, double.infinity);
      overlap += owed < remaining ? owed : remaining;
    }
    // Never credit back more than [totalBudgetRemaining] actually deducted.
    // Each budget's remaining is clamped at zero individually here, while the
    // deduction is one clamp over the summed total — so a category overspent
    // elsewhere could otherwise let the credit exceed the charge and inflate
    // the forecast above your real cash.
    final cap = totalBudgetRemaining;
    return overlap < cap ? overlap : cap;
  }

  /// [totalBudgetRemaining] less the slice already reserved by an outstanding
  /// bill or unfunded set-aside in the same category — the budget's own
  /// marginal claim on month-end cash.
  ///
  /// This is what the Month-End Outlook grid shows as "Budget Left", so the
  /// tiles reconcile to [forecastedNetBalance] exactly:
  ///
  ///   liquid + toReceive − bills − setAsides − thisFigure = forecast
  ///
  /// Never negative: [_obligationBudgetOverlap] is capped at
  /// [totalBudgetRemaining].
  double get budgetRemainingNetOfObligations =>
      totalBudgetRemaining - _obligationBudgetOverlap;

  /// Unbilled credit-card reimbursable charges reserved so their incoming
  /// reimbursement receivable (or received cash) does not inflate
  /// [forecastedNetBalance] before the card statement closes.
  ///
  /// Automatically drops to zero once the statement bill covers the charge or
  /// the card balance is paid down — zero manual set-asides required.
  double get reimbursableCardReserve {
    var total = 0.0;
    for (final v in _reimbursableCardReservesByCard().values) {
      total += v;
    }
    return total;
  }

  /// Single-pass O(A + B + T) computation of unbilled reimbursable reserve per
  /// billing credit card account id.
  Map<String, double> _reimbursableCardReservesByCard() {
    final accountById = <String, FinancialAccount>{
      for (final a in _accounts) a.id: a,
    };

    final onStatementsByCard = <String, double>{};
    for (final b in _bills) {
      if (b.billType == BillType.creditCard && b.accountId != null) {
        onStatementsByCard[b.accountId!] =
            (onStatementsByCard[b.accountId!] ?? 0.0) +
                creditStatementRemaining(b);
      }
    }

    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    final unbilledByCard = <String, double>{};
    final openCycleByCard = <String, CreditCycle>{};

    for (final a in _accounts) {
      if (!a.isActive || !a.isLiability || a.isSubLimit) continue;
      final unbilled = a.currentPayable - (onStatementsByCard[a.id] ?? 0.0);
      if (unbilled <= 0) continue;
      unbilledByCard[a.id] = unbilled;
      if (a.hasBillingCycle) {
        for (var k = -1; k <= 1; k++) {
          final c = a.cycleClosingIn(today.year, today.month + k);
          if (c != null && c.contains(today)) {
            openCycleByCard[a.id] = c;
            break;
          }
        }
      }
    }
    if (unbilledByCard.isEmpty) return const {};

    final receivableById = <String, Receivable>{
      for (final r in _receivables) r.id: r,
    };

    final reimbursableByCard = <String, double>{};
    for (final t in _transactions) {
      if (!t.reimbursable ||
          t.type != TransactionType.outflow ||
          t.isInstallment) {
        continue;
      }
      final own = accountById[t.accountId];
      if (own == null) continue;
      final cardId = billingAccountOf(own, _accounts).id;
      if (!unbilledByCard.containsKey(cardId)) continue;

      // Only reserve when the reimbursement actually inflates THIS month's
      // projected cash: either it's already received (sitting in Liquid now)
      // or its linked receivable is pending in `_currentMonth` (sitting in
      // To receive). A receivable landing in a future month (e.g. next month)
      // is NOT in this month's cash or To receive, so reserving it here would
      // understate this month's ending cash; it naturally offsets next month's
      // statement in `nextMonthForecast`.
      final linked = t.reimbursementReceivableId == null
          ? null
          : receivableById[t.reimbursementReceivableId!];
      final inflatesThisMonth = linked != null &&
          (linked.isReceived || linked.month == _currentMonth);
      if (!inflatesThisMonth) continue;

      final effDate = t.postedDate ?? t.date;
      final d = DateTime(effDate.year, effDate.month, effDate.day);
      final openCycle = openCycleByCard[cardId];
      final hasPendingReceivable = !linked.isReceived;
      final inUnbilledWindow = openCycle != null
          ? (!d.isBefore(openCycle.start) || hasPendingReceivable)
          : (t.month == _currentMonth || hasPendingReceivable);
      if (inUnbilledWindow) {
        reimbursableByCard[cardId] =
            (reimbursableByCard[cardId] ?? 0.0) + t.amount;
      }
    }

    final result = <String, double>{};
    for (final entry in reimbursableByCard.entries) {
      final cap = unbilledByCard[entry.key]!;
      if (entry.value > 0) {
        result[entry.key] = entry.value < cap ? entry.value : cap;
      }
    }
    return result;
  }

  /// Projected month-end cash: current liquid + incoming receivables, minus
  /// everything still expected to leave this month —
  ///   • unpaid bills (already netted in [endingCash]),
  ///   • budgeted set-asides not yet funded ([budgetedExpensesRemaining]),
  ///   • unbilled credit-card reimbursable charges ([reimbursableCardReserve]),
  ///   • the remaining monthly category budget you still plan to spend
  ///     ([totalBudgetRemaining]) — which shrinks as actual spending accrues,
  ///   • less [_obligationBudgetOverlap], so a bill or set-aside whose category
  ///     also carries a budget isn't reserved twice.
  ///
  /// Every term is surfaced as its own tile in the Month-End Outlook grid, so
  /// the drop from [totalLiquidCash] to this figure is always accountable.
  double get forecastedNetBalance =>
      endingCash -
      budgetedExpensesRemaining -
      reimbursableCardReserve -
      totalBudgetRemaining +
      _obligationBudgetOverlap;

  // --- Next month forecast ---

  /// Where cash stands at the end of NEXT month, starting from this month's
  /// projected end ([forecastedNetBalance]) and using the same lines as the
  /// Month-End Outlook, so the two cards compare row for row.
  ///
  /// Each line counts what is stored for next month, and otherwise what the
  /// month generators will create — never both, so nothing counts twice:
  ///   • receivables, bills and set-asides: next month's own rows once it has
  ///     any; otherwise this month's recurring rows, copied the way the bills
  ///     presenter's generator copies them (`nextMonthAmount` first; never a
  ///     recurring credit-card bill; never a set-aside into a funded goal);
  ///   • credit statements due next month: the bill when it is filed (a
  ///     statement that closed already), else an estimate for a cycle still
  ///     open — the card's charges not on a statement yet plus the installment
  ///     months that bill at its close;
  ///   • installments on accounts with no billing cycle: the month due next
  ///     month, while it is not paid;
  ///   • budget: next month's own rows, else the recurring rows of the latest
  ///     month that has any (the budget presenter's carry-forward), less the
  ///     overlap with next month's bills and set-asides.
  NextMonthForecast get nextMonthForecast {
    final nm = nextMonth(_currentMonth);
    final bills = _nextMonthBillObligations(nm);
    final setAsides = _nextMonthSetAsideObligations(nm);
    final cards = _nextMonthCardCosts(nm);
    final budget = _nextMonthBudgetLines(nm);
    final budgetTotal = budget.lines
        .fold(0.0, (sum, l) => sum + l.remaining)
        .clamp(0.0, double.infinity);
    final overlap = _nextMonthBudgetOverlap(
      budget.lines,
      bills,
      setAsides,
      cap: budgetTotal,
    );
    return NextMonthForecast(
      month: nm,
      fromMonth: _currentMonth,
      startingCash: forecastedNetBalance,
      toReceive: _nextMonthReceivablesTotal(nm),
      bills:
          bills.fold(0.0, (sum, b) => sum + b.amount) + cards.statementCharges,
      installments: cards.installments,
      setAsides: setAsides.fold(0.0, (sum, e) => sum + e.amount),
      budget: budgetTotal - overlap,
      budgetCarriedForward: budget.carried,
    );
  }

  /// Receivables still expected in [nm]: its own rows once it has any, else
  /// this month's recurring ones, as the generator would copy them.
  double _nextMonthReceivablesTotal(String nm) {
    if (_receivables.any((r) => r.month == nm)) {
      return _receivables
          .where((r) => r.month == nm && !r.isReceived)
          .fold(0.0, (sum, r) => sum + r.amount);
    }
    return _receivables
        .where((r) => r.month == _currentMonth && r.isRecurring)
        .fold(0.0, (sum, r) => sum + (r.nextMonthAmount ?? r.amount));
  }

  /// Bills owed in [nm]: every unpaid bill filed there (credit statements
  /// included), plus this month's recurring bills when [nm] has no bills of
  /// its own yet. The generator seeds a month only while it holds nothing but
  /// auto statements, and never copies a credit-card bill forward — the
  /// statement generator files those — so the two sets cannot overlap.
  List<({double amount, String categoryId})> _nextMonthBillObligations(
    String nm,
  ) {
    final out = <({double amount, String categoryId})>[
      for (final b in _bills)
        if (b.month == nm && !b.isPaid && _billOwed(b) > 0)
          (amount: _billOwed(b), categoryId: b.categoryId),
    ];
    final seeded = _bills.any((b) => b.month == nm && !b.isAutoStatement);
    if (seeded) return out;
    for (final b in _bills) {
      if (b.month != _currentMonth ||
          !b.isRecurring ||
          b.billType == BillType.creditCard) {
        continue;
      }
      out.add(
          (amount: b.nextMonthAmount ?? b.amount, categoryId: b.categoryId));
    }
    return out;
  }

  /// Set-asides still to fund in [nm]: its own rows once it has any, else this
  /// month's recurring ones — except a set-aside into a goal already funded or
  /// redeemed, which the generator stops.
  List<({double amount, String categoryId, String? destinationAccountId})>
      _nextMonthSetAsideObligations(String nm) {
    final own = _budgetedExpenses.where((e) => e.month == nm).toList();
    if (own.isNotEmpty) {
      return [
        for (final e in own)
          if (!e.isPaid && e.allocatedAmount - e.spentAmount > 0)
            (
              amount: e.allocatedAmount - e.spentAmount,
              categoryId: e.categoryId,
              destinationAccountId: e.destinationAccountId,
            ),
      ];
    }
    return [
      for (final e in _budgetedExpenses)
        if (e.month == _currentMonth &&
            e.isRecurring &&
            !_goalIsFunded(e.destinationAccountId))
          (
            amount: e.nextMonthAmount ?? e.allocatedAmount,
            categoryId: e.categoryId,
            destinationAccountId: e.destinationAccountId,
          ),
    ];
  }

  /// Whether [accountId] is a goal already funded or redeemed — the stamp the
  /// set-aside generator reads to stop a recurring contribution.
  bool _goalIsFunded(String? accountId) {
    if (accountId == null) return false;
    final account = _accounts.where((a) => a.id == accountId).firstOrNull;
    if (account == null) return false;
    return account.goalStage == GoalStage.funded ||
        account.goalStage == GoalStage.redeemed;
  }

  /// Card costs due in [nm] that no filed bill carries yet.
  ///
  /// On a card with a billing cycle, a statement due in [nm] that is already
  /// filed is a bill, counted by [_nextMonthBillObligations]. Its installment
  /// months were charged onto the card when it closed, so they are inside its
  /// amount. Only a cycle due in [nm] that has not closed counts here:
  ///   • `statementCharges`: when the cycle is the one open today, what the
  ///     card owes beyond its filed statements — the charges this statement
  ///     carries so far;
  ///   • `installments`: the installment months that bill at its close, less
  ///     the ones already charged or due on an earlier open cycle.
  ///
  /// On an account with no billing cycle, each installment month is paid on
  /// its own, so the month due in [nm] counts while it is not paid.
  ({double statementCharges, double installments}) _nextMonthCardCosts(
    String nm,
  ) {
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    final current = DateTime.parse('$_currentMonth-01');
    var charges = 0.0;
    var installments = 0.0;
    final reservesByCard = _reimbursableCardReservesByCard();

    for (final a in _accounts) {
      if (!a.isActive || !a.isLiability || !a.hasBillingCycle) continue;
      final filed = _bills.any((b) =>
          b.billType == BillType.creditCard &&
          b.accountId == a.id &&
          b.month == nm);
      if (filed) continue;
      // The cycles still open, oldest first. A statement falls due at most 45
      // days after it closes, so a cycle due in [nm] closes no earlier than
      // the month before this one.
      final open = [
        for (var k = -1; k <= 1; k++)
          a.cycleClosingIn(current.year, current.month + k)!,
      ].where((c) => today.isBefore(c.close)).toList();
      // The card's own plans and those of its sub-limits, which bill here.
      final plans = _installmentPlans.where((i) {
        if (!i.isActive) return false;
        if (i.accountId == a.id) return true;
        final own = _accounts.where((x) => x.id == i.accountId).firstOrNull;
        return own != null && billingAccountOf(own, _accounts).id == a.id;
      }).toList();
      CreditCycle? previous;
      for (final cycle in open) {
        if (cycle.dueMonthKey == nm) {
          if (cycle.contains(today)) {
            final onStatements = _bills
                .where((b) =>
                    b.billType == BillType.creditCard && b.accountId == a.id)
                .fold(0.0, (sum, b) => sum + creditStatementRemaining(b));
            final unbilled =
                a.currentPayable - onStatements - (reservesByCard[a.id] ?? 0.0);
            if (unbilled > 0) charges += unbilled;
          }
          for (final plan in plans) {
            final posted = plan.paidCount(_transactions);
            final earlier = previous == null
                ? 0
                : installmentChargesDueAt(a, plan, previous);
            final floor = posted > earlier ? posted : earlier;
            final months = installmentChargesDueAt(a, plan, cycle) - floor;
            if (months > 0) installments += months * plan.monthlyAmount;
          }
        }
        previous = cycle;
      }
    }

    for (final plan in _installmentPlans) {
      if (!plan.isDueIn(nm)) continue;
      final own = _accounts.where((a) => a.id == plan.accountId).firstOrNull;
      final account = own == null ? null : billingAccountOf(own, _accounts);
      if (account != null && account.hasBillingCycle) continue;
      if (plan.paidCount(_transactions) < plan.chargesDueBy(nm)) {
        installments += plan.monthlyAmount;
      }
    }
    return (statementCharges: charges, installments: installments);
  }

  /// Budget rows for [nm] with what is still to spend on each: its own rows
  /// once it has any; else the recurring rows of the latest earlier month
  /// that has budgets — the rows the budget presenter carries forward — at
  /// their full allocation, since nothing is spent against them yet.
  ({List<({Budget budget, double remaining})> lines, bool carried})
      _nextMonthBudgetLines(String nm) {
    final own = _budgets.where((b) => b.month == nm).toList();
    if (own.isNotEmpty) {
      return (
        lines: [
          for (final b in own)
            (
              budget: b,
              remaining: (b.allocatedAmount - _budgetSpentFor(b))
                  .clamp(0.0, double.infinity),
            ),
        ],
        carried: false,
      );
    }
    final earlier =
        _budgets.map((b) => b.month).where((m) => m.compareTo(nm) < 0);
    if (earlier.isEmpty) return (lines: const [], carried: false);
    final source = earlier.reduce((a, b) => a.compareTo(b) > 0 ? a : b);
    return (
      lines: [
        for (final b in _budgets)
          if (b.month == source && b.isRecurring)
            (budget: b, remaining: b.allocatedAmount),
      ],
      carried: true,
    );
  }

  /// Next month's version of [_obligationBudgetOverlap]: the slice of the
  /// budget already reserved by a bill or set-aside in the same category (or,
  /// for a savings row, a set-aside into the same account), capped at what
  /// the budget deducts.
  double _nextMonthBudgetOverlap(
    List<({Budget budget, double remaining})> lines,
    List<({double amount, String categoryId})> bills,
    List<({double amount, String categoryId, String? destinationAccountId})>
        setAsides, {
    required double cap,
  }) {
    final byCategory = <String, double>{};
    for (final b in bills) {
      if (b.categoryId.isEmpty) continue;
      byCategory[b.categoryId] = (byCategory[b.categoryId] ?? 0) + b.amount;
    }
    for (final e in setAsides) {
      if (e.categoryId.isEmpty) continue;
      byCategory[e.categoryId] = (byCategory[e.categoryId] ?? 0) + e.amount;
    }
    var overlap = 0.0;
    for (final line in lines) {
      final owed = _isSavingsGroup(line.budget.group)
          ? setAsides
              .where((e) => e.destinationAccountId == line.budget.categoryId)
              .fold(0.0, (sum, e) => sum + e.amount)
          : byCategory[line.budget.categoryId] ?? 0.0;
      overlap += owed < line.remaining ? owed : line.remaining;
    }
    return overlap < cap ? overlap : cap;
  }

  Map<String, double> get budgetAllocatedByGroup {
    final result = <String, double>{};
    for (final b in _budgets.where((b) => b.month == _currentMonth)) {
      result[b.group] = (result[b.group] ?? 0.0) + b.allocatedAmount;
    }
    return result;
  }

  /// Actual spending per group from real ledger outflows (and savings
  /// contributions), keyed by group ID. Previously read set-aside rows
  /// which returned zero for most users.
  Map<String, double> get budgetSpentByGroup {
    final result = <String, double>{};
    for (final b in _budgets.where((b) => b.month == _currentMonth)) {
      result[b.group] = (result[b.group] ?? 0.0) + _budgetSpentFor(b);
    }
    return result;
  }

  // --- Category spend (pie chart) ---

  /// Returns top expense categories by spend for the current month.
  /// Each entry: (category, amount). Sorted descending. Max 6 slices + "Other".
  List<(FinanceCategory, double)> get categorySpendThisMonth =>
      _categorySpendRanked(limit: 10);

  /// Average monthly spend per category over the [months] complete months
  /// BEFORE the current one, keyed by category id.
  ///
  /// The current month is excluded on purpose: it is the thing being compared,
  /// and folding it in would drag the baseline toward whatever is being judged.
  /// Months with no spend on a category still count in the divisor — a category
  /// bought twice a year averages low, which is the honest reading.
  ///
  /// Divides by however many months of history actually exist, so a two-month-old
  /// ledger reports a two-month average rather than a figure quietly diluted by
  /// four empty months.
  ({Map<String, double> averages, int months}) categoryTrailingAverage({
    int months = 3,
  }) {
    final excluded = _excludedCategoryIds;
    final keys = <String>[];
    var cursor = previousMonth(_currentMonth);
    for (var i = 0; i < months; i++) {
      keys.add(cursor);
      cursor = previousMonth(cursor);
    }
    // Only count months the ledger could actually have covered.
    final firstMonth = _transactions.isEmpty
        ? null
        : _transactions
            .map((t) => t.month)
            .reduce((a, b) => a.compareTo(b) < 0 ? a : b);
    final usable = firstMonth == null
        ? <String>[]
        : keys.where((k) => k.compareTo(firstMonth) >= 0).toList();
    if (usable.isEmpty) {
      return (averages: const <String, double>{}, months: 0);
    }
    final totals = <String, double>{};
    for (final t in _transactions) {
      if (!usable.contains(t.month)) continue;
      if (!isSpendingOutflow(t, excluded)) continue;
      totals[t.categoryId] = (totals[t.categoryId] ?? 0) + t.amount;
    }
    final divisor = usable.length;
    return (
      averages: {
        for (final e in totals.entries) e.key: e.value / divisor,
      },
      months: divisor,
    );
  }

  /// All categories with spend, no limit — used by the full breakdown sheet.
  List<(FinanceCategory, double)> get allCategorySpendThisMonth =>
      _categorySpendRanked(limit: null);

  bool get hasCategorySpend => categorySpendThisMonth.isNotEmpty;

  List<(FinanceCategory, double)> _categorySpendRanked({required int? limit}) {
    final excluded = _excludedCategoryIds;
    final spendMap = <String, double>{};
    for (final t in _transactions) {
      if (t.month == _currentMonth && isSpendingOutflow(t, excluded)) {
        spendMap[t.categoryId] = (spendMap[t.categoryId] ?? 0.0) + t.amount;
      }
    }
    if (spendMap.isEmpty) return [];

    final sorted = spendMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final resolved = <(FinanceCategory, double)>[];
    double otherTotal = 0.0;

    for (int i = 0; i < sorted.length; i++) {
      final cat = _categories.where((c) => c.id == sorted[i].key).firstOrNull;
      if ((limit == null || i < limit) && cat != null) {
        resolved.add((cat, sorted[i].value));
      } else {
        otherTotal += sorted[i].value;
      }
    }

    if (otherTotal > 0 && limit != null) {
      final other = FinanceCategory(
        id: '__other__',
        name: 'Other',
        type: CategoryType.expense,
        icon: 'dots-horizontal',
        colorHex: '#607D8B',
      );
      resolved.add((other, otherTotal));
    }

    return resolved;
  }

  // --- Spending analytics ---

  /// Most recent spending outflows (real expenses — transfers, reimbursables,
  /// and excluded categories filtered out), newest first, capped at [limit].
  /// Display-ready with the category name resolved so a caller (e.g. the AI
  /// advisor) can see where money actually went, not just monthly totals.
  List<
      ({
        DateTime date,
        String description,
        double amount,
        String category,
        String? account
      })> recentSpending({int limit = 8}) {
    final excluded = _excludedCategoryIds;
    final txns = _transactions
        .where((t) => isSpendingOutflow(t, excluded))
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final nameById = {for (final c in _categories) c.id: c.name};
    final accountById = {for (final a in _accounts) a.id: a.name};
    return [
      for (final t in txns.take(limit))
        (
          date: t.date,
          description: t.description,
          amount: t.amount,
          category: nameById[t.categoryId] ?? 'Uncategorized',
          // Which card or account paid — "what is on my BPI card" needs it.
          account: accountById[t.accountId],
        ),
    ];
  }

  List<DailySpend> get last7DaysSpending => _lastNDaysSpending(7);

  /// Flexible — used by the full spending history sheet.
  List<DailySpend> lastNDaysSpending(int n) => _lastNDaysSpending(n);

  /// Daily spend for an inclusive whole-day range [start, end]. Powers the
  /// dashboard spending card's range selector (this month / last month / etc.).
  List<DailySpend> dailySpendForRange(DateTime start, DateTime end) {
    final excluded = _excludedCategoryIds;
    final s = DateTime(start.year, start.month, start.day);
    final e = DateTime(end.year, end.month, end.day);
    final count = e.difference(s).inDays + 1;
    return List.generate(count.clamp(1, 366), (i) {
      final day = DateTime(s.year, s.month, s.day + i);
      final total = _transactions
          .where((t) =>
              isSpendingOutflow(t, excluded) &&
              t.date.year == day.year &&
              t.date.month == day.month &&
              t.date.day == day.day)
          .fold(0.0, (sum, t) => sum + t.amount);
      return DailySpend(day, total);
    });
  }

  List<DailySpend> _lastNDaysSpending(int n) {
    final now = DateTime.now();
    final excluded = _excludedCategoryIds;
    return List.generate(n, (i) {
      final day = DateTime(now.year, now.month, now.day - (n - 1 - i));
      final total = _transactions
          .where(
            (t) =>
                isSpendingOutflow(t, excluded) &&
                t.date.year == day.year &&
                t.date.month == day.month &&
                t.date.day == day.day,
          )
          .fold(0.0, (sum, t) => sum + t.amount);
      return DailySpend(day, total);
    });
  }

  double get avgDailySpend7 {
    final days = last7DaysSpending;
    final nonZero = days.where((d) => d.amount > 0).toList();
    if (nonZero.isEmpty) return 0.0;
    return nonZero.fold(0.0, (s, d) => s + d.amount) / nonZero.length;
  }

  double get peakDaySpend7 =>
      last7DaysSpending.fold(0.0, (max, d) => d.amount > max ? d.amount : max);

  DateTime? get peakSpendDay {
    final days = last7DaysSpending;
    if (days.every((d) => d.amount == 0)) return null;
    return days.reduce((a, b) => a.amount >= b.amount ? a : b).date;
  }

  // --- Monthly trends (net worth / income vs expenses) ---

  /// The last [n] month keys ending at [_currentMonth], oldest → newest.
  List<String> _lastNMonthKeys(int n) {
    final keys = <String>[];
    var k = _currentMonth;
    for (var i = 0; i < n; i++) {
      keys.add(k);
      k = previousMonth(k);
    }
    return keys.reversed.toList();
  }

  MonthlySummary? _summaryFor(String month) =>
      _summaries.where((s) => s.month == month).firstOrNull;

  /// Reconstructs net worth from a stored month-end account snapshot using the
  /// *current* account roles (asset / liability / custodian), which are stable
  /// over time. Mirrors the live [netWorth] formula: top-level assets minus
  /// money held for others minus liabilities. Accounts no longer present are
  /// skipped rather than mis-signed.
  double _netWorthFromSnapshot(Map<String, double> snapshot) {
    double assets = 0, custodian = 0, liabilities = 0;
    snapshot.forEach((id, balance) {
      final acc = _accounts.where((a) => a.id == id).firstOrNull;
      if (acc == null) return;
      if (acc.isLiability) {
        liabilities += balance;
      } else if (acc.isCustodian) {
        custodian += balance;
      } else if (acc.parentAccountId == null) {
        assets += balance;
      }
    });
    return assets - custodian - liabilities;
  }

  /// Net worth at each of the last [months] month-ends, oldest → newest. The
  /// in-progress current month uses the live [netWorth]; closed months are
  /// reconstructed from their stored snapshots. Months without a usable
  /// snapshot are omitted, so an account with little history yields a short
  /// (or single-point) series the UI can choose to render as an empty state.
  List<({String label, String month, double value})> netWorthTrend(
      {int months = 6}) {
    final result = <({String label, String month, double value})>[];
    for (final key in _lastNMonthKeys(months)) {
      final label = monthShortLabel(key);
      if (key == _currentMonth) {
        result.add((label: label, month: key, value: netWorth));
      } else {
        final summary = _summaryFor(key);
        if (summary == null) continue;
        // Prefer the stored net worth (set at close or via the legacy import);
        // fall back to reconstructing from the account snapshot.
        final value = summary.netWorth ??
            (summary.accountSnapshots.isEmpty
                ? null
                : _netWorthFromSnapshot(summary.accountSnapshots));
        if (value == null) continue;
        result.add((label: label, month: key, value: value));
      }
    }
    return result;
  }

  // --- Net-worth momentum (dashboard hero pill) ---
  //
  // Pure derivations over [netWorthTrend] — no stored state. Used by the redesign
  // hero's trend pill and "this month" line. Both return null when there is no
  // usable prior month-end, so the UI omits the pill rather than dividing by zero.

  /// Change in net worth versus the previous month-end. Null when fewer than two
  /// trend points exist.
  double? get netWorthMonthDelta {
    final trend = netWorthTrend(months: 2);
    if (trend.length < 2) return null;
    return trend.last.value - trend.first.value;
  }

  /// Net-worth month-over-month change as a fraction of the previous month-end
  /// (0.027 → +2.7%). Null when there is no prior point or its value is zero.
  double? get netWorthMonthDeltaPct {
    final trend = netWorthTrend(months: 2);
    if (trend.length < 2) return null;
    final base = trend.first.value;
    if (base == 0) return null;
    return (trend.last.value - trend.first.value) / base.abs();
  }

  /// Whole days remaining in the current calendar month (0 on the last day).
  int get daysLeftInMonth {
    final now = DateTime.now();
    final lastDay = DateTime(now.year, now.month + 1, 0).day;
    return (lastDay - now.day).clamp(0, lastDay);
  }

  /// Income vs expenses for the last [months] months, oldest → newest. The
  /// current month uses live totals; closed months come from their summary.
  /// Months with no summary are omitted.
  ///
  /// [month] is the 'YYYY-MM' key, so a caller can line other per-month
  /// figures up against the row.
  List<({String month, String label, double income, double expense})>
      incomeExpenseTrend({
    int months = 6,
  }) {
    final result =
        <({String month, String label, double income, double expense})>[];
    for (final key in _lastNMonthKeys(months)) {
      final label = monthShortLabel(key);
      if (key == _currentMonth) {
        result.add((
          month: key,
          label: label,
          income: monthTotalInflow,
          expense: monthTotalOutflow,
        ));
      } else {
        final summary = _summaryFor(key);
        if (summary == null) continue;
        result.add((
          month: key,
          label: label,
          income: summary.totalInflow,
          expense: summary.totalOutflow,
        ));
      }
    }
    return result;
  }

  /// [netWorthTrend] with the change, labels and point positions the Trends
  /// views show (mobile spending card switch, web Trends card).
  NetWorthTrendSummary netWorthTrendSummary({int months = 6}) =>
      NetWorthTrendSummary(
        points: netWorthTrend(months: months),
        current: netWorth,
      );

  /// [incomeExpenseTrend] with the bar heights and averages the Trends views
  /// show (mobile spending card switch, web Trends card).
  IncomeExpenseTrendSummary incomeExpenseTrendSummary({int months = 6}) =>
      IncomeExpenseTrendSummary(
        months: incomeExpenseTrend(months: months),
        currentMonth: _currentMonth,
      );

  // --- One-time historical backfill (legacy spreadsheet import) ---

  /// Seeds [MonthlySummary] records for the closed months in
  /// [kTreasuryHistoryBackfill2026] (Jan–May 2026) so the trends and History
  /// page show real history. Idempotent and safe:
  ///  • runs only when real account data exists (a fresh/empty install never
  ///    inherits this history),
  ///  • skips any month that already has a summary (never clobbers real data),
  ///  • reconstructs each month-end net worth by walking the live [netWorth]
  ///    back through the monthly net-cash-flows.
  /// Called at the end of [load]; after the first successful run the
  /// already-present guard short-circuits it.
  Future<void> backfillHistoricalSummariesOnce() async {
    if (!hasAccounts) return;
    final existingMonths = _summaries.map((s) => s.month).toSet();
    final missing = kTreasuryHistoryBackfill2026
        .where((m) => !existingMonths.contains(m.month))
        .toList();
    if (missing.isEmpty) return;

    // Net cash flow per month: backfill values for the closed months, plus a
    // fallback to any already-closed summary (e.g. once June auto-closes).
    double flowFor(String month) {
      for (final m in kTreasuryHistoryBackfill2026) {
        if (m.month == month) return m.net;
      }
      return _summaryFor(month)?.netSavings ?? 0.0;
    }

    // Reconstruct month-end net worth by walking back from the live current
    // month: end-of-prev-month = end-of-this-month − this-month's net flow.
    final nwEnd = <String, double>{};
    final earliest = missing
        .map((m) => m.month)
        .reduce((a, b) => a.compareTo(b) < 0 ? a : b);
    var cursor = _currentMonth;
    var nw = netWorth;
    var flow = monthNetCashFlow; // live current-month flow
    var guard = 0;
    while (cursor.compareTo(earliest) > 0 && guard++ < 240) {
      nw -= flow;
      final prev = previousMonth(cursor);
      nwEnd[prev] = nw;
      cursor = prev;
      flow = flowFor(prev);
    }

    // Map category names → ids (normalized: lowercase, spaces stripped).
    String norm(String s) => s.toLowerCase().replaceAll(' ', '');
    final idByName = {for (final c in _categories) norm(c.name): c.id};

    final added = <MonthlySummary>[];
    for (final m in missing) {
      final categorySpend = <String, double>{};
      m.categorySpendByName.forEach((name, amount) {
        final id = idByName[norm(name)];
        if (id != null) categorySpend[id] = amount;
      });
      final monthNetWorth = nwEnd[m.month];
      added.add(
        MonthlySummary(
          month: m.month,
          totalInflow: m.income,
          totalOutflow: m.expenses,
          totalBills: 0,
          totalBillsPaid: 0,
          billCount: 0,
          billsPaidCount: 0,
          totalReceivables: 0,
          totalReceived: 0,
          receivableCount: 0,
          netSavings: m.net,
          // True month-end liquid cash isn't recoverable from the legacy summary,
          // so endingCash mirrors the reconstructed net worth for these months.
          endingCash: monthNetWorth ?? 0,
          netWorth: monthNetWorth,
          accountSnapshots: const {},
          categorySpend: categorySpend,
        ),
      );
    }

    final merged = [..._summaries, ...added];
    await _storage.saveMonthlySummaries(merged);
    _summaries = merged;
    safeNotify();
  }

  // --- Account CRUD ---

  static bool _isCreditCategory(AccountCategory c) =>
      c == AccountCategory.creditCard ||
      c == AccountCategory.creditLine ||
      c == AccountCategory.bnpl;

  /// The live installment hold on [accountId], or zero for a new account.
  double _installmentHoldOf(String? accountId) =>
      _accounts
          .where((a) => a.id == accountId)
          .firstOrNull
          ?.unbilledInstallments ??
      0;

  // A credit account keeps its installments apart from its balance:
  // [FinancialAccount.balance] is what is already billed, and
  // [FinancialAccount.unbilledInstallments] is what the installments still
  // have to bill. The dashboard card's "Owe" adds the two. The account form
  // used to show the balance alone under "Current Balance Owed" — ₱397 on a
  // card that owed ₱5,730 — and anyone who typed the issuer's total into it
  // counted every installment twice. So the form shows and takes the same
  // total as the card, and the installment part comes off when it is saved.

  /// Label for the account form's balance field.
  String accountBalanceLabel(AccountCategory category) =>
      _isCreditCategory(category) ? 'Current Balance Owed' : 'Opening Balance';

  /// What the balance field starts at for [existing]: for a credit account,
  /// everything owed — the dashboard card's "Owe" figure.
  double accountBalanceFieldValue(FinancialAccount existing) {
    final live =
        _accounts.where((a) => a.id == existing.id).firstOrNull ?? existing;
    return live.isLiability
        ? live.balance + live.unbilledInstallments
        : live.balance;
  }

  /// The balance to store for [entered] in the balance field: for a credit
  /// account, the total owed minus the installments not billed yet.
  double balanceFromField(AccountCategory category, double entered,
          {String? accountId}) =>
      _isCreditCategory(category)
          ? entered - _installmentHoldOf(accountId)
          : entered;

  /// Helper under the balance field of a credit account with installments,
  /// saying what the total includes. Null when there are none.
  String? accountBalanceHint(AccountCategory category, {String? accountId}) {
    if (!_isCreditCategory(category)) return null;
    final hold = _installmentHoldOf(accountId);
    if (hold <= 0) return null;
    return 'Includes ${formatPeso(hold)} in installments not billed yet. '
        'Same total as the card.';
  }

  /// Validation for the balance field: a credit account cannot owe less than
  /// its installments still have to bill. Null when [text] is fine.
  String? accountBalanceError(AccountCategory category, String? text,
      {String? accountId}) {
    if (!_isCreditCategory(category)) return null;
    final hold = _installmentHoldOf(accountId);
    final entered = double.tryParse((text ?? '').replaceAll(',', '').trim());
    if (hold <= 0 || entered == null || entered >= hold - 0.005) return null;
    return 'At least ${formatPeso(hold)} — the installments not billed yet';
  }

  Future<void> addAccount(FinancialAccount account) async {
    // A goal created with an opening balance already at its target is funded on
    // day one; nothing else would stamp it until the next transaction.
    _accounts = [..._accounts, stampIfFunded(account, DateTime.now())];
    safeNotify();
    await _storage.saveAccounts(_accounts);
    await _syncAccountsToLedger();
  }

  Future<void> updateAccount(FinancialAccount account) async {
    // The account editor routes through here, so a re-planned goal target has
    // to be reconciled on this path too — not just LedgerPresenter.saveAccount.
    final now = DateTime.now();
    final previous = _accounts.where((a) => a.id == account.id).firstOrNull;
    final incoming =
        stampIfFunded(reconcileGoalStamps(account, previous, now), now);
    _accounts = [for (final a in _accounts) a.id == incoming.id ? incoming : a];
    safeNotify();
    await _storage.saveAccounts(_accounts);
    await _syncAccountsToLedger();
  }

  /// Throws [StateError('has_sub_accounts')] if the account has sub-accounts.
  /// Throws [StateError('has_transactions')] if any transaction, bill,
  /// receivable, or budgeted expense still references this account — refusing
  /// to delete prevents orphaned references in the ledger and bills tabs.
  Future<void> deleteAccount(String id) async {
    final hasSubs = _accounts.any((a) => a.parentAccountId == id);
    if (hasSubs) throw StateError('has_sub_accounts');
    final hasTxns = _transactions.any(
      (t) => t.accountId == id || t.transferToAccountId == id,
    );
    final hasBills = _bills.any((b) => b.accountId == id);
    if (hasTxns || hasBills) throw StateError('has_transactions');
    _accounts = _accounts.where((a) => a.id != id).toList();
    safeNotify();
    await _storage.saveAccounts(_accounts);
    await _syncAccountsToLedger();
  }

  /// Account CRUD persists straight to storage, but LedgerPresenter is the
  /// source of truth and re-mirrors its in-memory accounts onto this dashboard
  /// (and the budget) on every notify via [_syncFromLedger]. Without telling the
  /// ledger to re-read, a later unrelated ledger mutation would clobber the
  /// dashboard back to its stale account list — a just-added account vanishing,
  /// or a deleted one returning. Reloading keeps all three in step.
  Future<void> _syncAccountsToLedger() async {
    await _ledger?.reloadAccounts();
  }

  Future<void> load() async {
    _isLoading = true;
    safeNotify();

    _accounts = await _storage.loadAccounts();
    _transactions = await _storage.loadTransactions();
    _bills = await _storage.loadBills();
    _receivables = await _storage.loadReceivables();
    _budgets = await _storage.loadBudgets();
    _budgetGroups = BudgetGroupDef.merge(await _storage.loadBudgetGroups());
    _budgetedExpenses = await _storage.loadBudgetedExpenses();
    _categories = await _storage.loadFinanceCategories();
    _summaries = await _storage.loadMonthlySummaries();
    // Plans are read from storage only when no owner is wired (tests,
    // single-screen mounts). With an owner, its list is the source — below,
    // or through [_syncFromInstallments] once it finishes loading.
    if (_installmentsOwner == null) {
      _installmentPlans = await _storage.loadInstallments();
    }
    _currentMonth = toMonthKey(_clock());
    // The ledger's slices win over the storage copies read above. Storage has
    // no installment holds (they are derived from the live plans), and this
    // load runs concurrently with the ledger's: had the ledger finished first,
    // the storage copy would overwrite its live accounts until its next
    // notify, so cards would show their limit with no installments held. If
    // the ledger is still loading, its notify on finishing mirrors them in.
    final ledger = _ledger;
    if (ledger != null && !ledger.isLoading) {
      _accounts = ledger.accounts;
      _transactions = ledger.allTransactions;
      _categories = ledger.categories;
    }
    // Same rule for the plans: take the owner's live list when it is ready.
    final plans = _installmentsOwner;
    if (plans != null && !plans.isLoading) {
      _installmentPlans = plans.allInstallments;
    }

    _isLoading = false;
    safeNotify();
    // NOTE: the legacy backfill is NOT run here — load() runs concurrently with
    // TreasuryHistoryPresenter.load() (both persist monthly summaries), so the
    // composition root runs backfillHistoricalSummariesOnce() AFTER all
    // presenters have loaded, to avoid a last-writer-wins race over the key.
  }
}

/// One line of a Budget health card (a group, or the total), display-ready.
class BudgetHealthRow {
  final String id;
  final String name;
  final bool isSavings;
  final double allocated;
  final double spent;
  final BudgetStatus status;

  /// 'On track' · 'Watch · 82%' · 'Over by ₱1,200' · 'Funded'.
  final String statusLabel;

  const BudgetHealthRow({
    required this.id,
    required this.name,
    required this.isSavings,
    required this.allocated,
    required this.spent,
    required this.status,
    required this.statusLabel,
  });

  factory BudgetHealthRow.of({
    required String id,
    required String name,
    required double allocated,
    required double spent,
    required bool isSavings,
  }) {
    final s = budgetStatusFor(
      allocated: allocated,
      spent: spent,
      accountBacked: isSavings,
    );
    return BudgetHealthRow(
      id: id,
      name: name,
      isSavings: isSavings,
      allocated: allocated,
      spent: spent,
      status: s.status,
      statusLabel: s.label,
    );
  }

  /// Clamped 0.0–1.0 bar fill.
  double get progress =>
      allocated > 0 ? (spent / allocated).clamp(0.0, 1.0) : 0.0;

  /// What is left, never below zero.
  double get left => (allocated - spent).clamp(0.0, double.infinity);

  /// '82%', or '—' when nothing is allocated.
  String get percentLabel =>
      allocated > 0 ? '${(spent / allocated * 100).round()}%' : '—';

  /// Whole-number percent used (0 when nothing is allocated).
  int get percentUsed => allocated > 0 ? (spent / allocated * 100).round() : 0;
}
