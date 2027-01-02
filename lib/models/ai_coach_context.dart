import 'dart:typed_data';

import 'nudgy_persona.dart';

enum AiCoachEntryPoint {
  nutrition,
  fasting,
  stats,
  treasury,
  general,
  financeAdvisor
}

/// One category's budget line for the advisor snapshot (burn-rate diagnostic).
class AdvisorCategoryLine {
  final String name;

  /// Target/allocated budget for the month, or null when the category has no
  /// budget set (the advisor must not invent one).
  final double? target;

  /// Actual spend this month (transfers already excluded upstream).
  final double actual;

  /// Average monthly spend on this category over the preceding complete months,
  /// or null when there is no history to average.
  ///
  /// This is what lets the advisor tell a spike from a habit. Without it, every
  /// category over budget reads the same — and "Food is ₱5,240 against a ₱3,900
  /// three-month average" is a different conversation from "Food is ₱5,240,
  /// same as always, the budget is simply wrong".
  final double? trailingAverage;

  /// How many complete months [trailingAverage] covers, so the advisor can say
  /// how much weight it deserves rather than treating one month as a trend.
  final int trailingMonths;

  const AdvisorCategoryLine({
    required this.name,
    this.target,
    required this.actual,
    this.trailingAverage,
    this.trailingMonths = 0,
  });
}

/// One outstanding bill for the advisor snapshot.
class AdvisorBillLine {
  final String name;
  final double amount;

  /// Human-readable due label ("Due in 3 days", "Overdue by 1 day"), or null
  /// when the bill has no meaningful due date to surface.
  final String? dueLabel;

  /// The bill's full amount, set only when part of it is already paid — then
  /// [amount] is what is left. Null when nothing is paid yet.
  final double? fullAmount;

  /// The account the user pays this bill from, or null when none is set.
  final String? payFrom;

  /// The user's payment note ("Gcash 0917…", a reference number), or null.
  final String? paymentNote;

  const AdvisorBillLine({
    required this.name,
    required this.amount,
    this.dueLabel,
    this.fullAmount,
    this.payFrom,
    this.paymentNote,
  });
}

/// One expected receivable (money owed TO the user) for the advisor snapshot.
class AdvisorReceivableLine {
  final String name;
  final double amount;

  /// When it's expected ("Jun 28", "ASAP"), or null when undated.
  final String? expectedLabel;

  const AdvisorReceivableLine({
    required this.name,
    required this.amount,
    this.expectedLabel,
  });
}

/// One credit card / line / BNPL account for the advisor snapshot. Gives the
/// advisor per-card visibility instead of a single owed/available total.
class AdvisorCreditLine {
  final String name;

  /// What's currently owed on this card.
  final double owed;

  /// Remaining spending capacity (limit − owed), or null when no limit is set.
  final double? available;

  /// Payment-due label ("Due in 5 days"), or null when no due day configured.
  final String? dueLabel;

  /// Estimated minimum due this cycle, or null when nothing is owed.
  final double? minimumDue;

  /// Monthly nominal finance-charge rate (0.03 → 3%/mo), or null when unset.
  final double? aprMonthly;

  /// Owed / limit as a 0..1 ratio, or null when no limit is set.
  final double? utilization;

  /// The open statement's full amount, or null when no statement is owed.
  /// Paying this in full by the due date is what avoids interest.
  final double? statementAmount;

  /// Paid toward the open statement so far.
  final double? statementPaid;

  /// Still owed on the open statement.
  final double? statementRemaining;

  /// When the open statement closed ("Oct 20"), or null when unknown.
  final String? statementCloseLabel;

  /// Charged after the open statement closed (or, with no statement owed,
  /// everything charged so far): it is billed on the next statement.
  final double? sinceClose;

  /// When the next statement closes ("Nov 20"), or null with no billing cycle.
  final String? nextCloseLabel;

  /// Installment months not yet billed, already inside [owed].
  final double? installmentsUnbilled;

  /// True when the account must be paid in full each statement (no revolving
  /// minimum) — a credit line or BNPL plan, or a card set up that way.
  final bool payInFull;

  /// Optional last 3–4 digits of the card/account number so Nudgy can match
  /// receipts or notifications that cite masked digits.
  final String? accountLast4;

  const AdvisorCreditLine({
    required this.name,
    required this.owed,
    this.available,
    this.dueLabel,
    this.minimumDue,
    this.aprMonthly,
    this.utilization,
    this.statementAmount,
    this.statementPaid,
    this.statementRemaining,
    this.statementCloseLabel,
    this.sinceClose,
    this.nextCloseLabel,
    this.installmentsUnbilled,
    this.payInFull = false,
    this.accountLast4,
  });
}

/// One recent ledger transaction for the advisor snapshot — lets the coach see
/// where money actually went, not just category totals.
class AdvisorTxnLine {
  final String dateLabel;
  final String description;
  final double amount;
  final String category;

  /// The account or card it was paid from, or null when unknown.
  final String? account;

  const AdvisorTxnLine({
    required this.dateLabel,
    required this.description,
    required this.amount,
    required this.category,
    this.account,
  });
}

/// One month's net-worth point for the historical benchmark (past context).
class AdvisorNetWorthPoint {
  final String label;
  final double value;
  const AdvisorNetWorthPoint({required this.label, required this.value});
}

/// One month's income-vs-expense point for the historical benchmark.
class AdvisorMonthFlow {
  final String label;
  final double income;
  final double expense;

  /// Net moved INTO savings/goal pockets that month, or null when unknown.
  ///
  /// Distinct from `income - expense`: that is the cash-flow surplus, this is
  /// what actually landed in a pocket. A month can post a healthy surplus and
  /// still have set nothing aside, and the advice for that month is different.
  final double? savingsContribution;

  /// Running sum of net cash flow through this month, or null when unknown.
  final double? cumulativeNet;

  const AdvisorMonthFlow({
    required this.label,
    required this.income,
    required this.expense,
    this.savingsContribution,
    this.cumulativeNet,
  });
}

/// One category's spend across the historical window — the row of a
/// category x month grid.
///
/// [amounts] is positionally aligned to [AiCoachContext.historyMonthLabels];
/// null means the category had no spend that month, which reads differently
/// from zero only in that it needs no mention.
class AdvisorCategoryHistoryRow {
  final String name;
  final List<double?> amounts;
  final double total;
  const AdvisorCategoryHistoryRow({
    required this.name,
    required this.amounts,
    required this.total,
  });
}

/// One savings pocket's contributions across the historical window, aligned to
/// [AiCoachContext.historyMonthLabels] the same way as
/// [AdvisorCategoryHistoryRow].
class AdvisorSavingsHistoryRow {
  final String name;
  final List<double?> amounts;
  final double total;
  const AdvisorSavingsHistoryRow({
    required this.name,
    required this.amounts,
    required this.total,
  });
}

/// One past month's biggest expenses — the line items behind a month's total.
class AdvisorMonthSpendingDigest {
  final String monthLabel;

  /// Total real spend that month, including items not in [items].
  final double monthTotal;

  /// How many expenses the month held, so a 6-item sample is not mistaken for
  /// the whole month.
  final int itemCount;
  final List<AdvisorTxnLine> items;

  const AdvisorMonthSpendingDigest({
    required this.monthLabel,
    required this.monthTotal,
    required this.itemCount,
    required this.items,
  });
}

/// One savings-goal pocket for the advisor snapshot (progress toward a target).
class AdvisorGoalLine {
  final String name;
  final double saved;

  /// The target to reach, or null when the goal has no target set.
  final double? target;

  /// Planned recurring monthly contribution (its savings budget), or null when
  /// no monthly plan is set — lets the advisor project the future, not just the
  /// present balance.
  final double? monthlyContribution;

  const AdvisorGoalLine({
    required this.name,
    required this.saved,
    this.target,
    this.monthlyContribution,
  });
}

/// One liquid account's balance — lets the advisor answer "which account holds
/// what" instead of only a single cash total.
class AdvisorAccountLine {
  final String name;
  final double balance;

  /// Part of [balance] held for someone else, or null when none.
  final double? held;

  /// Optional last 3–4 digits of the card/account number so Nudgy can match
  /// receipts or notifications that cite masked digits.
  final String? accountLast4;

  const AdvisorAccountLine({
    required this.name,
    required this.balance,
    this.held,
    this.accountLast4,
  });
}

/// One pocket inside another account (a sub-account). Its balance is already
/// part of the parent's, so it must never be added on top.
class AdvisorSubAccountLine {
  final String name;
  final double balance;
  final String parentName;
  const AdvisorSubAccountLine({
    required this.name,
    required this.balance,
    required this.parentName,
  });
}

/// Money held for someone else (one custodian account).
class AdvisorHeldLine {
  final String name;
  final double amount;

  /// The account the money physically sits in, or null when unlinked.
  final String? insideAccount;

  const AdvisorHeldLine({
    required this.name,
    required this.amount,
    this.insideAccount,
  });
}

/// A goal the user reached and confirmed they spent — an achievement, not
/// money still saved.
class AdvisorCompletedGoalLine {
  final String name;
  final double? target;

  /// What left the account when the goal was spent, or null when unrecorded.
  final double? spent;

  /// When it was marked spent ("Aug 2026").
  final String dateLabel;

  const AdvisorCompletedGoalLine({
    required this.name,
    this.target,
    this.spent,
    required this.dateLabel,
  });
}

/// One budget group's allocated-vs-spent line (Needs / Wants / Savings, etc.).
class AdvisorBudgetGroupLine {
  final String name;
  final double allocated;
  final double spent;
  const AdvisorBudgetGroupLine({
    required this.name,
    required this.allocated,
    required this.spent,
  });
}

/// One maturing time deposit for the advisor snapshot (a future liquidity
/// event — money that unlocks on a date).
class AdvisorMaturityLine {
  final String name;
  final double amount;

  /// When it matures ("Sep 1, 2026"), or null when no date is set.
  final String? dateLabel;

  const AdvisorMaturityLine({
    required this.name,
    required this.amount,
    this.dateLabel,
  });
}

/// One set-aside / sinking fund for the current month (present picture).
class AdvisorSetAsideLine {
  final String name;
  final double allocated;
  final double funded;
  final double remaining;
  final bool isFunded;

  const AdvisorSetAsideLine({
    required this.name,
    required this.allocated,
    required this.funded,
    required this.remaining,
    required this.isFunded,
  });
}

/// One closed month's bills/receivables/savings totals (past picture).
class AdvisorMonthLedger {
  final String label;
  final double billed;
  final double billsPaid;
  final double receivablesExpected;
  final double received;
  final double netSavings;

  const AdvisorMonthLedger({
    required this.label,
    required this.billed,
    required this.billsPaid,
    required this.receivablesExpected,
    required this.received,
    required this.netSavings,
  });
}

/// One recurring monthly commitment (a bill or receivable that repeats) for the
/// advisor snapshot — the backbone of future planning.
class AdvisorRecurringLine {
  final String name;
  final double amount;

  /// Day of month it's due/expected (1–31).
  final int dueDay;

  /// True for money coming IN (recurring receivables like salary).
  final bool isInflow;

  const AdvisorRecurringLine({
    required this.name,
    required this.amount,
    required this.dueDay,
    required this.isInflow,
  });
}

/// One non-recurring obligation already scheduled for a future month.
class AdvisorScheduledLine {
  final String name;
  final double amount;

  /// Human month label ("Sep 2026").
  final String monthLabel;

  /// Specific due/expected date ("Sep 3"), or null when undated.
  final String? dateLabel;
  final bool isInflow;

  const AdvisorScheduledLine({
    required this.name,
    required this.amount,
    required this.monthLabel,
    this.dateLabel,
    required this.isInflow,
  });
}

/// One active installment / BNPL plan for the advisor snapshot.
class AdvisorInstallmentLine {
  final String name;
  final double monthlyAmount;
  final int remainingMonths;
  final double remainingAmount;

  /// The card or account it is billed to, or null when unknown.
  final String? account;

  const AdvisorInstallmentLine({
    required this.name,
    required this.monthlyAmount,
    required this.remainingMonths,
    required this.remainingAmount,
    this.account,
  });
}

/// Snapshot of app state passed to the AI model as context.
/// All fields are optional — populate only what's relevant for the entry point.
class AiCoachContext {
  final AiCoachEntryPoint entryPoint;

  /// The user's local date, stated at the top of the finance snapshot.
  ///
  /// Without it the model resolves "Sept 24" against its own training year:
  /// every date in the snapshot is a bare "Sep 24", so nothing it reads names
  /// the year. Null leaves the line out (tests, and the RPG coach).
  final DateTime? today;

  // ── Attached images (advisor photo upload) ──────────────────────────────────
  /// Compressed JPEG bytes of each image the user attached this turn (a bill,
  /// receipt, credit offer…), in the order attached, sent to the vision model
  /// once. Transient — never serialized. Empty when nothing is attached.
  final List<Uint8List> images;

  /// MIME type of every entry in [images] (e.g. 'image/jpeg').
  final String? imageMimeType;

  /// One id per user message, sent with every advisor hop and retry of it so
  /// the server's cost lines for that message can be grouped (Plan 065,
  /// phase 2). Transient — never serialized. Null outside the advisor.
  final String? traceId;

  /// Customizable tone/persona directive applied to both Cloud and Offline AI.
  final NudgyPersona nudgyPersona;

  // ── Nutrition ──────────────────────────────────────────────────────────────
  final int? todayCalories;
  final int? calorieGoal;
  final double? todayProtein;
  final double? todayCarbs;
  final double? todayFat;
  final double? proteinGoal;
  final double? carbsGoal;
  final double? fatGoal;
  final int? tdeeCalories;
  final double? latestWeightKg;
  final String? todayMealsSummary;

  // ── Fasting ────────────────────────────────────────────────────────────────
  final bool isFasting;
  final int? elapsedFastMinutes;
  final int? fastingGoalHours;
  final int fastingStreak;

  // ── RPG & Activity ─────────────────────────────────────────────────────────
  final int playerLevel;
  final int playerXp;
  final int playerHp;
  final String? questsSummary;
  final int? todaySteps;
  final String? latestInsight;

  // ── Finance (basic — also used by the RPG coach) ────────────────────────────
  final double? monthBudget;
  final double? monthSpent;

  /// Month currently selected in `TreasuryMonthScope` (e.g. `'2026-08'`), or
  /// null when the caller is not scoped to a Treasury month view.
  final String? selectedMonth;

  // ── Finance advisor (rich snapshot; source of numeric truth) ────────────────
  final double? forecastedNetBalance;
  final double? netWorth;
  final double? totalLiquidCash;
  final double? monthNetCashFlow;

  /// Savings rate this month as a percentage (0–100), or null if unknown.
  final double? savingsRatePct;

  /// This calendar month's budgets, split the way the screens split them:
  /// expense rows (the Dashboard's Budget overview) and savings rows (money
  /// set aside into savings budgets). Their sum is every budget row — the
  /// Budget tab's header total. Each is labelled with its definition, because
  /// the three totals answer different questions and must not be mixed.
  final double? expenseBudgetAllocated;
  final double? expenseBudgetSpent;
  final double? allBudgetsAllocated;
  final double? allBudgetsUsed;
  final double? totalCreditAvailable;
  final double? totalCreditOwed;
  final double? outstandingBillsTotal;
  final int? daysLeftInMonth;
  final List<AdvisorCategoryLine> topCategories;
  final List<AdvisorBillLine> outstandingBills;

  // ── Finance advisor (extended: present money-in, savings, credit detail) ────
  /// Income actually received this month (excludes transfers/reimbursements).
  final double? monthIncome;

  /// Money owed TO the user, still outstanding this month.
  final double? pendingReceivablesTotal;

  /// Total set aside across savings + goal pockets.
  final double? totalSavingsAndGoals;

  /// Per-card credit breakdown (owed / available / due / minimum).
  final List<AdvisorCreditLine> creditLines;

  /// Individual receivables expected this month.
  final List<AdvisorReceivableLine> pendingReceivables;

  /// Bills already paid this month (settled present picture).
  final List<AdvisorBillLine> paidBillsThisMonth;

  /// Receivables already received this month.
  final List<AdvisorReceivableLine> receivedThisMonth;

  /// This month's set-asides / sinking funds, itemized.
  final List<AdvisorSetAsideLine> setAsides;

  // ── Finance advisor (future: next month's known obligations) ────────────────
  /// Recurring bills already scheduled for next month, if any.
  final double? nextMonthBillsTotal;

  /// Receivables expected next month, if any.
  final double? nextMonthReceivablesTotal;

  /// Recurring monthly bills & receivables (line items for future planning).
  final List<AdvisorRecurringLine> recurringCommitments;

  /// Non-recurring obligations already scheduled for a future month.
  final List<AdvisorScheduledLine> scheduledFuture;

  // ── Finance advisor (past: historical benchmark, year-over-year context) ────
  final List<AdvisorNetWorthPoint> netWorthTrend;
  final List<AdvisorMonthFlow> incomeExpenseTrend;

  /// Per-closed-month bills/receivables/savings totals (past picture).
  final List<AdvisorMonthLedger> monthlyLedger;

  // ── Finance advisor (past: the month-by-month detail grid) ─────────────────
  /// Month labels for the historical grids, oldest → newest. Every row in
  /// [categoryHistory] and [savingsHistory] is positionally aligned to this.
  final List<String> historyMonthLabels;

  /// Per-category spend for each month in [historyMonthLabels].
  ///
  /// This is what turns "you are over on Food" into "Food has run above target
  /// four of the last five months" — the difference between a reading and a
  /// diagnosis. A single blended trailing average cannot make that distinction:
  /// it collapses a worsening trend and a stable habit into the same number.
  final List<AdvisorCategoryHistoryRow> categoryHistory;

  /// Per-pocket savings contributions for each month in [historyMonthLabels].
  final List<AdvisorSavingsHistoryRow> savingsHistory;

  /// The biggest expenses of each recent month, newest month first.
  final List<AdvisorMonthSpendingDigest> spendingByMonth;

  // ── Finance advisor (breakdowns: goals, accounts, budget, installments) ─────
  /// Per-goal progress (name, saved, target).
  final List<AdvisorGoalLine> goals;

  /// Per-account liquid cash balances.
  final List<AdvisorAccountLine> liquidAccounts;

  /// Money held for someone else (custodian) — excluded from "your" cash.
  final double? heldForOthers;

  /// [heldForOthers] by custodian account.
  final List<AdvisorHeldLine> heldForOthersLines;

  /// Savings accounts with no target (those with one are in [goals]).
  final List<AdvisorAccountLine> savingsAccounts;

  /// Investment accounts — in net worth, never in cash.
  final List<AdvisorAccountLine> investmentAccounts;

  /// Pockets inside another account; already counted in the parent.
  final List<AdvisorSubAccountLine> subAccounts;

  /// Goals reached and spent.
  final List<AdvisorCompletedGoalLine> completedGoals;

  /// Budget allocated vs spent per group.
  final List<AdvisorBudgetGroupLine> budgetGroups;

  /// Sinking-fund / set-aside money still to be funded this month.
  final double? setAsidesRemaining;

  /// Active installment / BNPL plans and this month's total load.
  final List<AdvisorInstallmentLine> installments;
  final double? installmentsMonthlyLoad;

  // ── Finance advisor (analytics: spending pace, momentum, maturities) ────────
  /// Average daily spend over the last 7 days.
  final double? avgDailySpend;

  /// Highest single-day spend in the last 7 days, and the day it fell on.
  final double? peakDaySpend;
  final String? peakDayLabel;

  /// Money spent so far today.
  final double? todaySpend;

  /// Net-worth change vs last month-end (absolute and as a fraction, 0.027 →
  /// +2.7%). Null when there's no prior month to compare.
  final double? netWorthMonthDelta;
  final double? netWorthMonthDeltaPct;

  /// Time deposits maturing (future liquidity events).
  final List<AdvisorMaturityLine> maturities;

  /// Most recent spending transactions (where the money actually went).
  final List<AdvisorTxnLine> recentTransactions;

  const AiCoachContext({
    required this.entryPoint,
    this.today,
    this.images = const [],
    this.imageMimeType,
    this.traceId,
    this.nudgyPersona = NudgyPersona.defaultPersona,
    this.todayCalories,
    this.calorieGoal,
    this.todayProtein,
    this.todayCarbs,
    this.todayFat,
    this.proteinGoal,
    this.carbsGoal,
    this.fatGoal,
    this.tdeeCalories,
    this.latestWeightKg,
    this.todayMealsSummary,
    this.isFasting = false,
    this.elapsedFastMinutes,
    this.fastingGoalHours,
    this.fastingStreak = 0,
    this.playerLevel = 1,
    this.playerXp = 0,
    this.playerHp = 100,
    this.questsSummary,
    this.todaySteps,
    this.latestInsight,
    this.monthBudget,
    this.monthSpent,
    this.selectedMonth,
    this.forecastedNetBalance,
    this.netWorth,
    this.totalLiquidCash,
    this.monthNetCashFlow,
    this.savingsRatePct,
    this.expenseBudgetAllocated,
    this.expenseBudgetSpent,
    this.allBudgetsAllocated,
    this.allBudgetsUsed,
    this.totalCreditAvailable,
    this.totalCreditOwed,
    this.outstandingBillsTotal,
    this.daysLeftInMonth,
    this.topCategories = const [],
    this.outstandingBills = const [],
    this.monthIncome,
    this.pendingReceivablesTotal,
    this.totalSavingsAndGoals,
    this.creditLines = const [],
    this.pendingReceivables = const [],
    this.paidBillsThisMonth = const [],
    this.receivedThisMonth = const [],
    this.setAsides = const [],
    this.nextMonthBillsTotal,
    this.nextMonthReceivablesTotal,
    this.recurringCommitments = const [],
    this.scheduledFuture = const [],
    this.netWorthTrend = const [],
    this.incomeExpenseTrend = const [],
    this.monthlyLedger = const [],
    this.historyMonthLabels = const [],
    this.categoryHistory = const [],
    this.savingsHistory = const [],
    this.spendingByMonth = const [],
    this.goals = const [],
    this.liquidAccounts = const [],
    this.heldForOthers,
    this.heldForOthersLines = const [],
    this.savingsAccounts = const [],
    this.investmentAccounts = const [],
    this.subAccounts = const [],
    this.completedGoals = const [],
    this.budgetGroups = const [],
    this.setAsidesRemaining,
    this.installments = const [],
    this.installmentsMonthlyLoad,
    this.avgDailySpend,
    this.peakDaySpend,
    this.peakDayLabel,
    this.todaySpend,
    this.netWorthMonthDelta,
    this.netWorthMonthDeltaPct,
    this.maturities = const [],
    this.recentTransactions = const [],
  });

  /// Human-readable summary injected into the RPG coach system prompt.
  String toPromptSummary() {
    final buf = StringBuffer();

    buf.writeln('=== Player Status ===');
    buf.writeln('Level $playerLevel | XP $playerXp | HP $playerHp');
    buf.writeln('Fasting streak: $fastingStreak days');

    if (isFasting && elapsedFastMinutes != null) {
      final h = elapsedFastMinutes! ~/ 60;
      final m = elapsedFastMinutes! % 60;
      buf.writeln(
          'Currently fasting: ${h}h ${m}m / ${fastingGoalHours ?? 16}h goal');
    } else {
      buf.writeln('Not currently fasting.');
    }

    if (latestWeightKg != null) {
      buf.writeln('Latest weight: ${latestWeightKg!.toStringAsFixed(1)} kg');
    }
    if (todaySteps != null) {
      buf.writeln('Today\'s steps: $todaySteps');
    }
    if (questsSummary != null && questsSummary!.trim().isNotEmpty) {
      buf.writeln('Quests: ${questsSummary!.trim()}');
    }
    if (latestInsight != null && latestInsight!.trim().isNotEmpty) {
      buf.writeln('Latest insight: ${latestInsight!.trim()}');
    }

    final hasMacroGoals =
        proteinGoal != null || carbsGoal != null || fatGoal != null;
    final hasMeals =
        todayMealsSummary != null && todayMealsSummary!.trim().isNotEmpty;
    if (todayCalories != null ||
        hasMacroGoals ||
        tdeeCalories != null ||
        hasMeals) {
      buf.writeln('=== Today\'s Nutrition ===');
      if (todayCalories != null) {
        final pGoal =
            proteinGoal != null ? ' / ${proteinGoal!.toStringAsFixed(0)}g' : '';
        final cGoal =
            carbsGoal != null ? ' / ${carbsGoal!.toStringAsFixed(0)}g' : '';
        final fGoal =
            fatGoal != null ? ' / ${fatGoal!.toStringAsFixed(0)}g' : '';
        buf.writeln('Calories: $todayCalories / ${calorieGoal ?? '?'} kcal\n'
            'Protein: ${todayProtein?.toStringAsFixed(1) ?? '?'}g$pGoal | '
            'Carbs: ${todayCarbs?.toStringAsFixed(1) ?? '?'}g$cGoal | '
            'Fat: ${todayFat?.toStringAsFixed(1) ?? '?'}g$fGoal');
      } else if (hasMacroGoals) {
        buf.writeln(
            'Macro goals — Protein: ${proteinGoal?.toStringAsFixed(0) ?? '?'}g | '
            'Carbs: ${carbsGoal?.toStringAsFixed(0) ?? '?'}g | '
            'Fat: ${fatGoal?.toStringAsFixed(0) ?? '?'}g');
      }
      if (tdeeCalories != null) {
        buf.writeln('Estimated TDEE: $tdeeCalories kcal');
      }
      if (hasMeals) {
        buf.writeln('Meals today: ${todayMealsSummary!.trim()}');
      }
    }

    if (monthBudget != null && monthSpent != null) {
      buf.writeln('=== Finance (current month) ===\n'
          'Budget: ${_peso(monthBudget!)} | '
          'Spent: ${_peso(monthSpent!)}');
    }
    if (selectedMonth != null && selectedMonth!.trim().isNotEmpty) {
      buf.writeln('Viewing month in UI: ${selectedMonth!.trim()}');
    }

    return buf.toString().trim();
  }

  /// PHP-formatted financial snapshot for the financial-advisor op. This is the
  /// model's ONLY source of numeric truth — figures are pre-computed by the
  /// Treasury presenters so the model reproduces rather than derives them.
  ///
  /// [readHints] ends each section that names records with a line saying the
  /// record has more fields and which read tool returns them (Plan 066). A
  /// line that only summarises reads as complete otherwise, and the model
  /// answers "I can't see that" instead of looking. Only for a caller that
  /// sends the read tools: a hint to a tool the model lacks is a dead end.
  String financeSnapshotSummary({bool readHints = false}) {
    final buf = StringBuffer();
    final dateLine = _todayLine();
    void hint(String text) {
      if (readHints) buf.writeln('  (Summary only. $text)');
    }

    if (totalLiquidCash != null) {
      buf.writeln('Total liquid cash: ${_peso(totalLiquidCash!)}');
    }
    if (liquidAccounts.isNotEmpty) {
      buf.writeln('  Cash by account:');
      for (final a in liquidAccounts) {
        final held = a.held != null && a.held! > 0
            ? ' (${_peso(a.held!)} of it held for someone else)'
            : '';
        final last4 =
            a.accountLast4 != null ? ' [ending ${a.accountLast4}]' : '';
        buf.writeln('    - ${a.name}$last4: ${_peso(a.balance)}$held');
      }
    }
    if (heldForOthers != null && heldForOthers! > 0) {
      buf.writeln('  Of which held for someone else (not yours to spend): '
          '${_peso(heldForOthers!)}');
      for (final h in heldForOthersLines) {
        final inside =
            h.insideAccount != null ? ' (inside ${h.insideAccount})' : '';
        buf.writeln('    - ${h.name}: ${_peso(h.amount)}$inside');
      }
    }
    if (savingsAccounts.isNotEmpty) {
      buf.writeln('Savings accounts (no target set):');
      for (final a in savingsAccounts) {
        final last4 =
            a.accountLast4 != null ? ' [ending ${a.accountLast4}]' : '';
        buf.writeln('  - ${a.name}$last4: ${_peso(a.balance)}');
      }
    }
    if (investmentAccounts.isNotEmpty) {
      buf.writeln('Investments (counted in net worth, not spendable cash):');
      for (final a in investmentAccounts) {
        buf.writeln('  - ${a.name}: ${_peso(a.balance)}');
      }
    }
    if (subAccounts.isNotEmpty) {
      buf.writeln('Pockets inside another account (already part of that '
          'account\'s balance, so never add them on top):');
      for (final p in subAccounts) {
        buf.writeln(
            '  - ${p.name}: ${_peso(p.balance)} (inside ${p.parentName})');
      }
    }
    if (liquidAccounts.isNotEmpty ||
        savingsAccounts.isNotEmpty ||
        investmentAccounts.isNotEmpty ||
        subAccounts.isNotEmpty) {
      hint('Every field of an account, such as its type, goal target and '
          'maturity date: find (entity account).');
    }
    if (forecastedNetBalance != null) {
      buf.writeln('Forecasted ending cash this month (after bills & budgets): '
          '${_peso(forecastedNetBalance!)}');
    }
    if (netWorth != null) buf.writeln('Net worth: ${_peso(netWorth!)}');
    if (netWorthMonthDelta != null) {
      final sign = netWorthMonthDelta! >= 0 ? '+' : '-';
      final pct = netWorthMonthDeltaPct == null
          ? ''
          : ' ($sign${(netWorthMonthDeltaPct!.abs() * 100).toStringAsFixed(1)}%)';
      buf.writeln('Net worth change vs last month: $sign'
          '${_peso(netWorthMonthDelta!.abs())}$pct');
    }
    if (monthNetCashFlow != null) {
      buf.writeln('Net cash flow this month: ${_peso(monthNetCashFlow!)}');
    }
    if (savingsRatePct != null) {
      buf.writeln('Savings rate this month: '
          '${savingsRatePct!.toStringAsFixed(0)}% of income set aside into '
          'savings pockets (transfers in, less transfers out)');
    }
    final expAlloc = expenseBudgetAllocated;
    final expSpent = expenseBudgetSpent;
    final allAlloc = allBudgetsAllocated;
    final allUsed = allBudgetsUsed;
    if (expAlloc != null && expSpent != null && allAlloc != null) {
      final savAlloc = allAlloc - expAlloc;
      final savFunded = (allUsed ?? expSpent) - expSpent;
      buf.writeln('Budgets this month — three totals, each with its own '
          'meaning; name the one you quote:');
      buf.writeln('  - Expense budgets: ${_peso(expSpent)} spent of '
          '${_peso(expAlloc)} (${_peso(expAlloc - expSpent)} left). This is '
          'the Dashboard\'s Budget overview total. It is not the Month-End '
          'Outlook\'s "Budget Left", which also takes out what bills and '
          'set-asides already reserve: read that with getView.');
      if (savAlloc > 0) {
        buf.writeln('  - Savings budgets: ${_peso(savFunded)} funded of '
            '${_peso(savAlloc)} — money to set aside, not spending.');
      }
      buf.writeln('  - All budget rows: ${_peso(allAlloc)}. This is the '
          'Budget tab\'s header total for this month.');
    }
    if (budgetGroups.isNotEmpty) {
      buf.writeln('Budget by group this month (spent or funded vs '
          'allocated):');
      for (final g in budgetGroups) {
        buf.writeln(
            '  - ${g.name}: ${_peso(g.spent)} of ${_peso(g.allocated)}');
      }
      hint('The budget rows in a group: find (entity budgetGroup).');
    }
    if (setAsidesRemaining != null && setAsidesRemaining! > 0) {
      buf.writeln('Set-asides still to fund this month (sinking funds): '
          '${_peso(setAsidesRemaining!)}');
    }
    if (setAsides.isNotEmpty) {
      buf.writeln('Set-asides this month — money earmarked for a purpose '
          '(spoken for, not free-to-spend cash; funded vs allocated):');
      for (final s in setAsides) {
        final status = s.isFunded
            ? 'funded'
            : '${_peso(s.funded)} of ${_peso(s.allocated)}, '
                '${_peso(s.remaining)} to go';
        buf.writeln('  - ${s.name}: $status');
      }
      hint('Every field of a set-aside, such as the account it comes from '
          'and goes into, its note and whether it repeats: find (entity '
          'setAside).');
    }
    if (monthIncome != null) {
      buf.writeln('Income received this month: ${_peso(monthIncome!)}');
    }
    if (totalSavingsAndGoals != null) {
      buf.writeln('Savings & goals set aside: ${_peso(totalSavingsAndGoals!)}');
    }
    if (goals.isNotEmpty) {
      buf.writeln('Savings goals (progress, and monthly plan for projecting):');
      for (final g in goals) {
        final line = StringBuffer('  - ${g.name}: ');
        if (g.target != null && g.target! > 0) {
          final pct = (g.saved / g.target! * 100).clamp(0, 999).round();
          line.write('${_peso(g.saved)} of ${_peso(g.target!)} ($pct%)');
        } else {
          line.write('${_peso(g.saved)} saved (no target set)');
        }
        final mc = g.monthlyContribution;
        if (mc != null && mc > 0) {
          line.write(', +${_peso(mc)}/mo planned');
          if (g.target != null && g.target! > g.saved) {
            final monthsToGo = ((g.target! - g.saved) / mc).ceil();
            line.write(' (~$monthsToGo mo to target at this pace)');
          }
        }
        buf.writeln(line.toString());
      }
      hint('A goal is an account; every field of it: find (entity '
          'account).');
    }
    if (completedGoals.isNotEmpty) {
      buf.writeln('Goals already reached and spent (achievements — this money '
          'is no longer saved):');
      for (final g in completedGoals) {
        final parts = <String>[
          if (g.target != null) '${_peso(g.target!)} target',
          if (g.spent != null) '${_peso(g.spent!)} spent on it',
        ];
        final detail = parts.isEmpty ? '' : '${parts.join(', ')}, ';
        buf.writeln('  - ${g.name}: ${detail}completed ${g.dateLabel}');
      }
    }
    // Credit: prefer the per-card breakdown; fall back to totals when the
    // caller only supplied aggregates.
    if (creditLines.isNotEmpty) {
      buf.writeln('Credit cards / lines. "Owed" is the whole debt: the open '
          'statement, charges made after it closed, and installment months '
          'not yet billed. To avoid interest, pay the STATEMENT balance in '
          'full by its due date; the minimum only avoids a late fee:');
      for (final c in creditLines) {
        final parts = <String>['${_peso(c.owed)} owed'];
        if (c.available != null) {
          parts.add('${_peso(c.available!)} available');
        }
        if (c.minimumDue != null) {
          parts.add('min due ${_peso(c.minimumDue!)}');
        }
        if (c.utilization != null) {
          parts.add('${(c.utilization! * 100).round()}% utilized');
        }
        if (c.aprMonthly != null && c.aprMonthly! > 0) {
          parts.add('${(c.aprMonthly! * 100).toStringAsFixed(1)}%/mo interest');
        }
        if (c.dueLabel != null) parts.add(c.dueLabel!);
        final last4 =
            c.accountLast4 != null ? ' [ending ${c.accountLast4}]' : '';
        buf.writeln('  - ${c.name}$last4: ${parts.join(', ')}');
        _writeCreditStatement(buf, c);
      }
      if (totalCreditOwed != null) {
        buf.writeln('  Total owed: ${_peso(totalCreditOwed!)}'
            '${totalCreditAvailable != null ? ', ${_peso(totalCreditAvailable!)} available (unused capacity)' : ''}');
      }
      hint('Every field of a card, such as its credit limit: find (entity '
          'account). The charges on a statement: find (entity bill).');
    } else if (totalCreditOwed != null || totalCreditAvailable != null) {
      buf.writeln('Credit cards: ${_peso(totalCreditOwed ?? 0)} owed, '
          '${_peso(totalCreditAvailable ?? 0)} available (unused capacity)');
    }
    if (installments.isNotEmpty) {
      buf.writeln('Installment / BNPL plans (fixed monthly commitments):');
      for (final i in installments) {
        final on = i.account != null ? ' on ${i.account}' : '';
        buf.writeln('  - ${i.name}$on: ${_peso(i.monthlyAmount)}/mo, '
            '${i.remainingMonths} mo left (${_peso(i.remainingAmount)} remaining)');
      }
      if (installmentsMonthlyLoad != null) {
        buf.writeln('  Total installment load this month: '
            '${_peso(installmentsMonthlyLoad!)}');
      }
      hint('Every field of a plan, such as its purchase date, first payment '
          'month, deferral and interest: find (entity installment).');
    }
    if (daysLeftInMonth != null) {
      buf.writeln('Days left in month: $daysLeftInMonth');
    }
    if (outstandingBills.isNotEmpty) {
      buf.writeln('Outstanding bills this month (money going OUT):');
      for (final b in outstandingBills) {
        final amount = b.fullAmount != null
            ? '${_peso(b.amount)} left of ${_peso(b.fullAmount!)}'
            : _peso(b.amount);
        final due = b.dueLabel != null ? ' (${b.dueLabel})' : '';
        final how = [
          if (b.payFrom != null) 'pay from ${b.payFrom}',
          if (b.paymentNote != null) 'note: ${b.paymentNote}',
        ];
        final howText = how.isEmpty ? '' : '; ${how.join('; ')}';
        buf.writeln('  - ${b.name}: $amount$due$howText');
      }
      if (outstandingBillsTotal != null) {
        buf.writeln('  Total outstanding: ${_peso(outstandingBillsTotal!)}');
      }
    }
    if (paidBillsThisMonth.isNotEmpty) {
      buf.writeln('Bills already paid this month:');
      for (final b in paidBillsThisMonth) {
        buf.writeln('  - ${b.name}: ${_peso(b.amount)}');
      }
    }
    if (outstandingBills.isNotEmpty || paidBillsThisMonth.isNotEmpty) {
      hint('Every field of a bill, such as its category, paid date and '
          'amount and whether it repeats, and the bills of other months: '
          'find (entity bill).');
    }
    if (pendingReceivables.isNotEmpty || pendingReceivablesTotal != null) {
      buf.writeln('Receivables this month (money coming IN, owed to you):');
      for (final r in pendingReceivables) {
        final when = r.expectedLabel != null ? ' (${r.expectedLabel})' : '';
        buf.writeln('  - ${r.name}: ${_peso(r.amount)}$when');
      }
      if (pendingReceivablesTotal != null) {
        buf.writeln('  Total incoming: ${_peso(pendingReceivablesTotal!)}');
      }
    }
    if (receivedThisMonth.isNotEmpty) {
      buf.writeln('Receivables already received this month:');
      for (final r in receivedThisMonth) {
        buf.writeln('  - ${r.name}: ${_peso(r.amount)}');
      }
    }
    if (pendingReceivables.isNotEmpty || receivedThisMonth.isNotEmpty) {
      hint('Every field of a receivable, such as the account it goes into, '
          'its received date and amount, and the receivables of other '
          'months: find (entity receivable).');
    }
    if (nextMonthBillsTotal != null || nextMonthReceivablesTotal != null) {
      final parts = <String>[];
      if (nextMonthBillsTotal != null) {
        parts.add('${_peso(nextMonthBillsTotal!)} in scheduled bills');
      }
      if (nextMonthReceivablesTotal != null) {
        parts.add('${_peso(nextMonthReceivablesTotal!)} expected receivables');
      }
      buf.writeln('Next month so far: ${parts.join('; ')}');
    }
    if (recurringCommitments.isNotEmpty) {
      buf.writeln('Recurring monthly commitments (repeat every month — use '
          'these to plan any upcoming month):');
      for (final c in recurringCommitments) {
        final dir = c.isInflow ? 'in' : 'out';
        buf.writeln('  - ${c.name}: ${_peso(c.amount)} $dir, '
            'around day ${c.dueDay} each month');
      }
    }
    if (scheduledFuture.isNotEmpty) {
      buf.writeln('Other obligations already scheduled ahead (one-off):');
      for (final s in scheduledFuture) {
        final dir = s.isInflow ? 'in' : 'out';
        final when = s.dateLabel ?? s.monthLabel;
        buf.writeln('  - ${s.name}: ${_peso(s.amount)} $dir ($when)');
      }
    }
    if (maturities.isNotEmpty) {
      buf.writeln('Time deposits maturing (cash that unlocks later):');
      for (final m in maturities) {
        final on = m.dateLabel != null ? ' on ${m.dateLabel}' : '';
        buf.writeln('  - ${m.name}: ${_peso(m.amount)}$on');
      }
    }
    if (topCategories.isNotEmpty) {
      buf.writeln('Spending by category this month (actual vs target, and vs '
          'the recent average for that same category — use the average to tell '
          'a one-off spike from a standing habit):');
      for (final c in topCategories) {
        final line = StringBuffer(c.target == null
            ? '${_peso(c.actual)} spent (no budget set)'
            : '${_peso(c.actual)} of ${_peso(c.target!)} target');
        final avg = c.trailingAverage;
        if (avg != null && avg > 0) {
          line.write('; ${_peso(avg)}/mo average over the previous '
              '${c.trailingMonths} month${c.trailingMonths == 1 ? '' : 's'}');
          // The comparison, stated rather than left to be derived — the model
          // is told not to compute figures that are not in the snapshot.
          final delta = c.actual - avg;
          final pct = (delta.abs() / avg * 100).round();
          if (pct >= 15) {
            line.write(delta > 0
                ? ' (running $pct% ABOVE its usual)'
                : ' (running $pct% below its usual)');
          } else {
            line.write(' (in line with its usual)');
          }
        }
        buf.writeln('  - ${c.name}: $line');
      }
      hint('Every field of a budget, such as its kind and type: find '
          '(entity budget).');
    }
    // Spending pace — helps the advisor project the rest of the month.
    if (avgDailySpend != null || todaySpend != null) {
      final parts = <String>[];
      if (avgDailySpend != null) {
        parts.add('${_peso(avgDailySpend!)}/day average (last 7 days)');
      }
      if (peakDaySpend != null && peakDaySpend! > 0) {
        final on = peakDayLabel != null ? ' on $peakDayLabel' : '';
        parts.add('peak ${_peso(peakDaySpend!)}$on');
      }
      if (todaySpend != null) {
        parts.add('${_peso(todaySpend!)} spent today');
      }
      if (parts.isNotEmpty) {
        buf.writeln('Spending pace: ${parts.join('; ')}');
      }
    }
    if (recentTransactions.isNotEmpty) {
      buf.writeln('Recent spending (most recent first):');
      for (final tx in recentTransactions) {
        final desc =
            tx.description.trim().isEmpty ? tx.category : tx.description;
        final via = tx.account != null ? ', ${tx.account}' : '';
        buf.writeln('  - ${tx.dateLabel}: $desc — ${_peso(tx.amount)} '
            '(${tx.category}$via)');
      }
      hint('Only the latest few; any other transaction: findTransactions.');
    }

    final s = buf.toString().trim();
    final body = s.isEmpty ? '(no financial data available)' : s;
    return dateLine == null ? body : '$dateLine\n$body';
  }

  /// The statement detail under a credit line: what the open statement asks
  /// for, and what is owed but not on it. Writes nothing when the caller gave
  /// no statement data.
  static void _writeCreditStatement(StringBuffer buf, AdvisorCreditLine c) {
    final amount = c.statementAmount;
    if (amount != null) {
      final closed = c.statementCloseLabel != null
          ? ' (closed ${c.statementCloseLabel})'
          : '';
      final paid = c.statementPaid ?? 0;
      final left = c.statementRemaining ?? amount;
      final rule = c.payInFull
          ? 'this account must be paid in full'
          : 'pay this in full by the due date to avoid interest';
      buf.writeln('      Statement balance: ${_peso(amount)}$closed — '
          '${_peso(paid)} paid, ${_peso(left)} left; $rule');
    }
    final notOnIt = <String>[];
    final next = c.nextCloseLabel != null
        ? 'the statement that closes ${c.nextCloseLabel}'
        : 'the next statement';
    final since = c.sinceClose;
    if (since != null && since > 0) {
      notOnIt.add(amount != null
          ? '${_peso(since)} charged after it closed, billed on $next'
          : '${_peso(since)} charged so far, billed on $next');
    }
    final inst = c.installmentsUnbilled;
    if (inst != null && inst > 0) {
      notOnIt.add('${_peso(inst)} in installment months not yet billed');
    }
    if (amount == null && (since != null || inst != null)) {
      final rest = notOnIt.isEmpty ? '' : '; ${notOnIt.join('; ')}';
      buf.writeln('      No statement owed right now$rest');
    } else if (notOnIt.isNotEmpty) {
      buf.writeln('      Not on that statement: ${notOnIt.join('; ')}');
    }
  }

  /// "TODAY: Sunday, 4 Oct 2026 (2026-10-04)", plus the rule that comes with
  /// it. First in the snapshot so it is read before any bare "Sep 24" below.
  String? _todayLine() {
    final d = today;
    if (d == null) return null;
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final iso = '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    final todayLine =
        'TODAY: ${weekdays[d.weekday - 1]}, ${d.day} ${months[d.month - 1]} '
        '${d.year} ($iso). This is the real current date; trust it over your '
        'own sense of the year. A date or month the user gives without a year '
        'is the most recent one on or before today (or the coming one for a '
        'bill or receivable due ahead), so "Sept 24" means ${d.year} unless '
        'that would be in the future. Every date and month you pass to a tool '
        'uses this year unless the user names another.';
    final sm = selectedMonth?.trim();
    final todayMonth = '${d.year}-${d.month.toString().padLeft(2, '0')}';
    if (sm != null && sm.isNotEmpty && sm != todayMonth) {
      return '$todayLine\n'
          'VIEWING MONTH IN UI: $sm. Note: the user is currently browsing '
          '$sm in Treasury, while real today is $iso. Clarify which month '
          'they mean if "this month" is ambiguous.';
    }
    return todayLine;
  }

  /// Prior-period benchmark for year-over-year / trend context. Kept separate
  /// from the live snapshot so the model uses it for perspective, never for
  /// current-liquidity math. Empty string when there's no usable history.
  String financeHistoricalSummary() {
    final buf = StringBuffer();
    if (netWorthTrend.isNotEmpty) {
      final pts =
          netWorthTrend.map((p) => '${p.label} ${_peso(p.value)}').join(', ');
      buf.writeln('Net worth by month (oldest → newest): $pts');
    }
    if (incomeExpenseTrend.isNotEmpty) {
      buf.writeln('Income vs expenses by month:');
      for (final m in incomeExpenseTrend) {
        final line = StringBuffer('  - ${m.label}: ${_peso(m.income)} in / '
            '${_peso(m.expense)} out (net ${_peso(m.income - m.expense)})');
        final sc = m.savingsContribution;
        if (sc != null && sc != 0) {
          line.write(', ${_peso(sc)} set aside into pockets');
        }
        if (m.cumulativeNet != null) {
          line.write(', cumulative net ${_peso(m.cumulativeNet!)}');
        }
        buf.writeln(line.toString());
      }
    }
    if (monthlyLedger.isNotEmpty) {
      buf.writeln('Bills & receivables by closed month (totals only here; '
          'each past bill is still kept — call find (entity bill) with that month '
          'for its line items):');
      for (final m in monthlyLedger) {
        buf.writeln('  - ${m.label}: bills ${_peso(m.billed)} '
            '(paid ${_peso(m.billsPaid)}), receivables '
            '${_peso(m.receivablesExpected)} (received ${_peso(m.received)}), '
            'net (income − expenses) ${_peso(m.netSavings)}');
      }
    }
    if (historyMonthLabels.isNotEmpty && categoryHistory.isNotEmpty) {
      final months = historyMonthLabels.join(' | ');
      buf.writeln('Category spend month by month. Each row lists that '
          'the spend for one category in this exact month order — $months — with "-" '
          'for a month it had no spend. Read across a row to see whether a '
          'category is trending up, trending down, or steady; that is the '
          'difference between a one-off and a habit:');
      for (final r in categoryHistory) {
        final cells =
            r.amounts.map((a) => a == null ? '-' : _peso(a)).join(' | ');
        buf.writeln('  - ${r.name}: $cells (total ${_peso(r.total)})');
      }
    }
    if (historyMonthLabels.isNotEmpty && savingsHistory.isNotEmpty) {
      final months = historyMonthLabels.join(' | ');
      buf.writeln('Savings set aside month by month, per pocket, in this exact '
          'month order — $months — with "-" for no movement. A NEGATIVE figure '
          'is a net withdrawal from that pocket that month:');
      for (final r in savingsHistory) {
        final cells =
            r.amounts.map((a) => a == null ? '-' : _peso(a)).join(' | ');
        buf.writeln('  - ${r.name}: $cells (net ${_peso(r.total)})');
      }
    }
    if (spendingByMonth.isNotEmpty) {
      buf.writeln('Biggest individual expenses per month (newest month first). '
          'These are the largest few of each month, NOT the whole month — the '
          'month total and item count are given so you can see what is not '
          'listed:');
      for (final d in spendingByMonth) {
        buf.writeln('  ${d.monthLabel} — ${_peso(d.monthTotal)} across '
            '${d.itemCount} expense${d.itemCount == 1 ? '' : 's'}; largest:');
        for (final tx in d.items) {
          final desc =
              tx.description.trim().isEmpty ? tx.category : tx.description;
          final via = tx.account != null ? ', ${tx.account}' : '';
          buf.writeln('    - ${tx.dateLabel}: $desc — ${_peso(tx.amount)} '
              '(${tx.category}$via)');
        }
      }
    }
    return buf.toString().trim();
  }
}

/// Format a peso amount with a thousands separator and no decimals:
/// 1234.5 → '₱1,235', -800 → '-₱800'.
String _peso(double v) {
  final neg = v < 0;
  final digits = v.abs().round().toString();
  final b = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) b.write(',');
    b.write(digits[i]);
  }
  return '${neg ? '-' : ''}₱$b';
}
