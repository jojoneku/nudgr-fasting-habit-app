import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../models/ai_financial_analysis.dart';
import '../models/finance/bill.dart';
import '../models/finance/budget.dart';
import '../models/finance/finance_category.dart';
import '../models/finance/financial_account.dart';
import '../models/finance/transaction_record.dart';
import 'finance_flows.dart';

/// Inclusive calendar range `[start, end]` (local date-only) for a summary.
class PeriodWindow {
  final String periodKey;
  final String label;
  final DateTime start;
  final DateTime end;

  const PeriodWindow({
    required this.periodKey,
    required this.label,
    required this.start,
    required this.end,
  });

  int get totalDays => end.difference(start).inDays + 1;

  bool contains(DateTime dt) {
    final d = DateTime(dt.year, dt.month, dt.day);
    return !d.isBefore(start) && !d.isAfter(end);
  }
}

/// Pure financial aggregation engine for Daily / Weekly / Monthly / Quarterly
/// / Yearly AI summaries.
///
/// Reuses [finance_flows.dart] exclusively so internal transfers, reimbursable
/// outflows/repayments, initial installment purchases, and `excludeFromTotals`
/// categories are never double-counted or misclassified.
abstract final class FinancialPeriodAggregator {
  static const double _smallTxThreshold = 300.0;

  static final _dayKeyFmt = DateFormat('yyyy-MM-dd');
  static final _monthKeyFmt = DateFormat('yyyy-MM');
  static final _shortDateFmt = DateFormat('MMM d');
  static final _fullDateFmt = DateFormat('EEE, MMM d');
  static final _monthLabelFmt = DateFormat('MMMM yyyy');
  static final _shortMonthFmt = DateFormat('MMM');
  static final _weekdayFmt = DateFormat('EEE');

  /// Which cadences are due to be generated at morning batch time on [localDate].
  ///
  /// - Daily: every day (covers yesterday)
  /// - Weekly: every Monday (covers prior Mon–Sun)
  /// - Monthly: 1st day of month (covers prior calendar month)
  /// - Quarterly: 1st day of Jan / Apr / Jul / Oct (covers prior Q1–Q4)
  /// - Yearly: Jan 1 (covers prior calendar year)
  static List<SummaryCadence> cadencesDueOn(DateTime localDate) {
    final d = DateTime(localDate.year, localDate.month, localDate.day);
    final due = <SummaryCadence>[SummaryCadence.daily];
    if (d.weekday == DateTime.monday) {
      due.add(SummaryCadence.weekly);
    }
    if (d.day == 1) {
      due.add(SummaryCadence.monthly);
      if (d.month == 1 || d.month == 4 || d.month == 7 || d.month == 10) {
        due.add(SummaryCadence.quarterly);
      }
      if (d.month == 1) {
        due.add(SummaryCadence.yearly);
      }
    }
    due.sort((a, b) => b.priorityRank.compareTo(a.priorityRank));
    return due;
  }

  /// The most recently completed period for [cadence] as of [localDate].
  static PeriodWindow completedPeriodFor(
    SummaryCadence cadence,
    DateTime localDate,
  ) {
    final today = DateTime(localDate.year, localDate.month, localDate.day);
    switch (cadence) {
      case SummaryCadence.daily:
        final y = today.subtract(const Duration(days: 1));
        return _dailyWindow(y);
      case SummaryCadence.weekly:
        // Start of current ISO week (Monday), then step back 7 days.
        final thisMonday = today.subtract(Duration(days: today.weekday - 1));
        final lastMonday = thisMonday.subtract(const Duration(days: 7));
        return _weeklyWindow(lastMonday);
      case SummaryCadence.monthly:
        final prevMonth = DateTime(today.year, today.month - 1, 1);
        return _monthlyWindow(prevMonth.year, prevMonth.month);
      case SummaryCadence.quarterly:
        final currentQ = ((today.month - 1) ~/ 3) + 1;
        final prevQ = currentQ == 1 ? 4 : currentQ - 1;
        final prevYear = currentQ == 1 ? today.year - 1 : today.year;
        return _quarterlyWindow(prevYear, prevQ);
      case SummaryCadence.yearly:
        return _yearlyWindow(today.year - 1);
    }
  }

  /// Parses a stored [periodKey] back into its [PeriodWindow].
  static PeriodWindow windowForKey(SummaryCadence cadence, String periodKey) {
    switch (cadence) {
      case SummaryCadence.daily:
        final d = DateTime.tryParse(periodKey) ?? DateTime.now();
        return _dailyWindow(DateTime(d.year, d.month, d.day));
      case SummaryCadence.weekly:
        final m = RegExp(r'^(\d{4})-W(\d{2})$').firstMatch(periodKey);
        if (m != null) {
          final year = int.parse(m.group(1)!);
          final week = int.parse(m.group(2)!);
          return _weeklyWindow(_isoWeekMonday(year, week));
        }
        return _weeklyWindow(DateTime.now());
      case SummaryCadence.monthly:
        final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(periodKey);
        if (m != null) {
          return _monthlyWindow(
            int.parse(m.group(1)!),
            int.parse(m.group(2)!),
          );
        }
        final now = DateTime.now();
        return _monthlyWindow(now.year, now.month);
      case SummaryCadence.quarterly:
        final m = RegExp(r'^(\d{4})-Q([1-4])$').firstMatch(periodKey);
        if (m != null) {
          return _quarterlyWindow(
            int.parse(m.group(1)!),
            int.parse(m.group(2)!),
          );
        }
        final now = DateTime.now();
        return _quarterlyWindow(now.year, ((now.month - 1) ~/ 3) + 1);
      case SummaryCadence.yearly:
        final year = int.tryParse(periodKey) ?? DateTime.now().year - 1;
        return _yearlyWindow(year);
    }
  }

  /// Steps a [periodKey] backward (`delta = -1`) or forward (`delta = +1`).
  static String stepPeriodKey(
    SummaryCadence cadence,
    String periodKey,
    int delta,
  ) {
    final w = windowForKey(cadence, periodKey);
    switch (cadence) {
      case SummaryCadence.daily:
        return _dailyWindow(w.start.add(Duration(days: delta))).periodKey;
      case SummaryCadence.weekly:
        return _weeklyWindow(w.start.add(Duration(days: delta * 7))).periodKey;
      case SummaryCadence.monthly:
        final shifted = DateTime(w.start.year, w.start.month + delta, 1);
        return _monthlyWindow(shifted.year, shifted.month).periodKey;
      case SummaryCadence.quarterly:
        final qIndex = (w.start.year * 4) + ((w.start.month - 1) ~/ 3) + delta;
        final year = qIndex ~/ 4;
        final q = (qIndex % 4) + 1;
        return _quarterlyWindow(year, q).periodKey;
      case SummaryCadence.yearly:
        return _yearlyWindow(w.start.year + delta).periodKey;
    }
  }

  /// Aggregates deterministic facts for [window] across the user's live finance
  /// data.
  static FinancialPeriodFacts aggregate({
    required SummaryCadence cadence,
    required PeriodWindow window,
    required List<TransactionRecord> transactions,
    required List<FinanceCategory> categories,
    required List<FinancialAccount> accounts,
    required List<Budget> budgets,
    required List<Bill> bills,
    required DateTime now,
  }) {
    final catById = {for (final c in categories) c.id: c};
    final excludedIds = excludedCashFlowCategoryIds(categories);
    final reimbIds = reimbursementReceivableIds(transactions);
    final pocketIds = savingsPocketIds(accounts);

    final periodTxns =
        transactions.where((t) => window.contains(t.date)).toList();
    final spending =
        periodTxns.where((t) => isSpendingOutflow(t, excludedIds)).toList();
    final income = periodTxns
        .where((t) => isIncomeInflow(t, reimbIds, excludedIds))
        .toList();

    final totalSpent = spending.fold<double>(0, (s, t) => s + t.amount);
    final totalIncome = income.fold<double>(0, (s, t) => s + t.amount);
    final netCashFlow = totalIncome - totalSpent;
    final saved = savingsContribution(periodTxns, pocketIds);
    final savingsRatePct =
        totalIncome > 0 ? (netCashFlow / totalIncome) * 100 : null;
    final dailyAvgSpend = totalSpent / math.max(1, window.totalDays);

    // Distinct active days with spending or income.
    final activeDateKeys = <String>{
      for (final t in spending) _dayKeyFmt.format(t.date),
      for (final t in income) _dayKeyFmt.format(t.date),
    };

    // Comparison baseline window.
    final (priorSpent, hasPrior, comparisonLabel, priorCatSpend) =
        _computeComparison(
      cadence: cadence,
      window: window,
      transactions: transactions,
      excludedIds: excludedIds,
    );

    final spentDeltaAmount =
        hasPrior && priorSpent != null ? totalSpent - priorSpent : null;
    final spentDeltaPct = hasPrior && priorSpent != null && priorSpent > 0
        ? ((totalSpent - priorSpent) / priorSpent) * 100
        : null;

    // Budgets covering the period (month sum for monthly/quarterly/yearly).
    final periodMonths = _monthsInWindow(window);
    final budgetByCat = <String, double>{};
    for (final b in budgets) {
      if (periodMonths.contains(b.month)) {
        budgetByCat[b.categoryId] =
            (budgetByCat[b.categoryId] ?? 0) + b.allocatedAmount;
      }
    }
    final showBudgetCompare = cadence != SummaryCadence.daily;
    final totalBudgetAllocated = showBudgetCompare && budgetByCat.isNotEmpty
        ? budgetByCat.values.fold<double>(0, (s, v) => s + v)
        : null;
    final budgetUsedPct =
        totalBudgetAllocated != null && totalBudgetAllocated > 0
            ? (totalSpent / totalBudgetAllocated) * 100
            : null;

    // Category aggregation (top 6).
    final catAmounts = <String, double>{};
    final catCounts = <String, int>{};
    for (final t in spending) {
      catAmounts[t.categoryId] = (catAmounts[t.categoryId] ?? 0) + t.amount;
      catCounts[t.categoryId] = (catCounts[t.categoryId] ?? 0) + 1;
    }
    final sortedCatIds = catAmounts.keys.toList()
      ..sort((a, b) => catAmounts[b]!.compareTo(catAmounts[a]!));

    final overBudgetCategories = <String>[];
    if (showBudgetCompare) {
      for (final entry in budgetByCat.entries) {
        final spentInCat = catAmounts[entry.key] ?? 0;
        if (entry.value > 0 && spentInCat > entry.value) {
          overBudgetCategories.add(catById[entry.key]?.name ?? 'Uncategorized');
        }
      }
    }

    final categoryFacts = <CategoryFact>[
      for (final id in sortedCatIds.take(6))
        () {
          final amt = catAmounts[id]!;
          final share = totalSpent > 0 ? (amt / totalSpent) * 100 : 0.0;
          final alloc = showBudgetCompare ? budgetByCat[id] : null;
          final usedPct =
              alloc != null && alloc > 0 ? (amt / alloc) * 100 : null;
          final priorAmt = hasPrior ? priorCatSpend[id] : null;
          final deltaPct = priorAmt != null && priorAmt > 0
              ? ((amt - priorAmt) / priorAmt) * 100
              : null;
          return CategoryFact(
            id: id,
            name: catById[id]?.name ?? 'Uncategorized',
            amount: amt,
            sharePct: share,
            txCount: catCounts[id] ?? 0,
            budgetAllocated: alloc,
            budgetUsedPct: usedPct,
            priorAmount: priorAmt,
            deltaPct: deltaPct,
          );
        }(),
    ];

    // Normalized top merchants / descriptions (top 5).
    final merchantBuckets = <String, ({String label, int count, double sum})>{};
    for (final t in spending) {
      final raw = t.description.trim();
      if (raw.isEmpty) continue;
      final norm = raw.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final existing = merchantBuckets[norm];
      if (existing == null) {
        merchantBuckets[norm] = (label: raw, count: 1, sum: t.amount);
      } else {
        merchantBuckets[norm] = (
          label: existing.label,
          count: existing.count + 1,
          sum: existing.sum + t.amount,
        );
      }
    }
    final topMerchants = merchantBuckets.values.toList()
      ..sort((a, b) {
        final cmp = b.count.compareTo(a.count);
        return cmp != 0 ? cmp : b.sum.compareTo(a.sum);
      });

    // Largest single outflows (top 3).
    final sortedOutflows = [...spending]
      ..sort((a, b) => b.amount.compareTo(a.amount));
    final largestOutflows = [
      for (final t in sortedOutflows.take(3))
        OutflowFact(
          date: _dayKeyFmt.format(t.date),
          description: t.description.trim().isEmpty
              ? (catById[t.categoryId]?.name ?? 'Expense')
              : t.description.trim(),
          categoryName: catById[t.categoryId]?.name ?? 'Uncategorized',
          amount: t.amount,
        ),
    ];

    // Behavior signals.
    final behavior = _buildBehaviorSignals(
      cadence: cadence,
      spending: spending,
      totalSpent: totalSpent,
      overBudgetCategories: overBudgetCategories,
      bills: bills,
      accounts: accounts,
      now: now,
    );

    // Deterministic chart series for fl_chart.
    final chartSeries = _buildChartSeries(
      cadence: cadence,
      window: window,
      spending: spending,
      income: income,
      categories: categoryFacts,
      priorSpent: priorSpent,
    );

    final isQuietPeriod = spending.isEmpty && income.isEmpty;

    return FinancialPeriodFacts(
      cadence: cadence,
      periodKey: window.periodKey,
      periodLabel: window.label,
      periodStart: window.start,
      periodEnd: window.end,
      comparisonLabel: comparisonLabel,
      transactionCount: spending.length + income.length,
      spendingTxCount: spending.length,
      incomeTxCount: income.length,
      activeDays: activeDateKeys.length,
      totalDays: window.totalDays,
      hasPriorPeriodData: hasPrior,
      isQuietPeriod: isQuietPeriod,
      totalSpent: totalSpent,
      totalIncome: totalIncome,
      netCashFlow: netCashFlow,
      savingsContribution: saved,
      savingsRatePct: savingsRatePct,
      dailyAvgSpend: dailyAvgSpend,
      priorSpent: hasPrior ? priorSpent : null,
      spentDeltaAmount: spentDeltaAmount,
      spentDeltaPct: spentDeltaPct,
      totalBudgetAllocated: totalBudgetAllocated,
      budgetUsedPct: budgetUsedPct,
      categories: categoryFacts,
      topMerchants: [
        for (final m in topMerchants.take(5))
          MerchantFact(label: m.label, count: m.count, totalAmount: m.sum),
      ],
      largestOutflows: largestOutflows,
      behaviorSignals: behavior,
      chartSeries: chartSeries,
    );
  }

  // ── Private helpers ────────────────────────────────────────────────────────

  static (double?, bool, String, Map<String, double>) _computeComparison({
    required SummaryCadence cadence,
    required PeriodWindow window,
    required List<TransactionRecord> transactions,
    required Set<String> excludedIds,
  }) {
    if (cadence == SummaryCadence.daily) {
      // Compare yesterday against the rolling 7-day daily average right before.
      final avgStart = window.start.subtract(const Duration(days: 7));
      final avgEnd = window.start.subtract(const Duration(days: 1));
      final prevWindow = PeriodWindow(
        periodKey: '7d-avg',
        label: '7-day avg',
        start: avgStart,
        end: avgEnd,
      );
      final prevSpend = transactions
          .where((t) =>
              prevWindow.contains(t.date) && isSpendingOutflow(t, excludedIds))
          .toList();
      if (prevSpend.isEmpty) {
        return (null, false, 'vs 7-day avg', const {});
      }
      final prevTotal = prevSpend.fold<double>(0, (s, t) => s + t.amount);
      final catAvg = <String, double>{};
      for (final t in prevSpend) {
        catAvg[t.categoryId] = (catAvg[t.categoryId] ?? 0) + t.amount / 7.0;
      }
      return (prevTotal / 7.0, true, 'vs 7-day avg', catAvg);
    }

    final prevKey = stepPeriodKey(cadence, window.periodKey, -1);
    final prevWindow = windowForKey(cadence, prevKey);
    final prevSpend = transactions
        .where((t) =>
            prevWindow.contains(t.date) && isSpendingOutflow(t, excludedIds))
        .toList();
    if (prevSpend.isEmpty) {
      return (null, false, 'vs ${prevWindow.label}', const {});
    }
    final prevTotal = prevSpend.fold<double>(0, (s, t) => s + t.amount);
    final catTotals = <String, double>{};
    for (final t in prevSpend) {
      catTotals[t.categoryId] = (catTotals[t.categoryId] ?? 0) + t.amount;
    }
    final label = switch (cadence) {
      SummaryCadence.weekly => 'vs prior week',
      SummaryCadence.monthly => 'vs prior month',
      SummaryCadence.quarterly => 'vs prior quarter',
      SummaryCadence.yearly => 'vs prior year',
      SummaryCadence.daily => 'vs 7-day avg',
    };
    return (prevTotal, true, label, catTotals);
  }

  static BehaviorSignals _buildBehaviorSignals({
    required SummaryCadence cadence,
    required List<TransactionRecord> spending,
    required double totalSpent,
    required List<String> overBudgetCategories,
    required List<Bill> bills,
    required List<FinancialAccount> accounts,
    required DateTime now,
  }) {
    double? weekendSpendPct;
    String? peakDayLabel;
    double? peakDayAmt;
    int smallTxCount = 0;
    double smallTxTotal = 0;

    if (spending.isNotEmpty) {
      double weekendSpend = 0;
      final byDay = <String, double>{};
      for (final t in spending) {
        if (t.date.weekday == DateTime.saturday ||
            t.date.weekday == DateTime.sunday) {
          weekendSpend += t.amount;
        }
        if (t.amount < _smallTxThreshold) {
          smallTxCount++;
          smallTxTotal += t.amount;
        }
        final key = _dayKeyFmt.format(t.date);
        byDay[key] = (byDay[key] ?? 0) + t.amount;
      }
      if (cadence != SummaryCadence.daily && totalSpent > 0) {
        weekendSpendPct = (weekendSpend / totalSpent) * 100;
      }
      if (cadence != SummaryCadence.daily && byDay.isNotEmpty) {
        final peak = byDay.entries.reduce((a, b) => a.value >= b.value ? a : b);
        final dt = DateTime.tryParse(peak.key);
        peakDayLabel = dt != null ? _shortDateFmt.format(dt) : peak.key;
        peakDayAmt = peak.value;
      }
    }

    // Upcoming unpaid bills due in the next 7 days.
    final today = DateTime(now.year, now.month, now.day);
    final sevenOut = today.add(const Duration(days: 7));
    int upcomingCount = 0;
    double upcomingTotal = 0;
    for (final b in bills) {
      if (b.isPaid) continue;
      final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(b.month);
      if (m == null) continue;
      final y = int.parse(m.group(1)!);
      final mo = int.parse(m.group(2)!);
      final maxDay = DateTime(y, mo + 1, 0).day;
      final due = DateTime(y, mo, b.dueDay.clamp(1, maxDay));
      if (!due.isBefore(today) && !due.isAfter(sevenOut)) {
        upcomingCount++;
        upcomingTotal += b.amount;
      }
    }

    // Aggregate credit utilization across active liability accounts with limits.
    double totalCreditLimit = 0;
    double totalCreditBalance = 0;
    for (final a in accounts) {
      if (!a.isActive) continue;
      final isCredit = a.category == AccountCategory.creditCard ||
          a.category == AccountCategory.creditLine ||
          a.category == AccountCategory.bnpl;
      if (!isCredit) continue;
      final limit = a.creditLimit ?? 0;
      if (limit <= 0) continue;
      totalCreditLimit += limit;
      totalCreditBalance += a.balance.abs() + a.unbilledInstallments;
    }
    final creditUtilPct = totalCreditLimit > 0
        ? (totalCreditBalance / totalCreditLimit) * 100
        : null;

    return BehaviorSignals(
      weekendSpendPct: weekendSpendPct,
      smallTxCount: smallTxCount,
      smallTxTotal: smallTxTotal,
      peakSpendDayLabel: peakDayLabel,
      peakSpendDayAmount: peakDayAmt,
      overBudgetCategories: overBudgetCategories,
      upcomingBillsCount: upcomingCount,
      upcomingBillsTotal: upcomingTotal,
      creditUtilizationPct: creditUtilPct,
    );
  }

  static List<ChartPoint> _buildChartSeries({
    required SummaryCadence cadence,
    required PeriodWindow window,
    required List<TransactionRecord> spending,
    required List<TransactionRecord> income,
    required List<CategoryFact> categories,
    required double? priorSpent,
  }) {
    switch (cadence) {
      case SummaryCadence.daily:
        // Compare yesterday vs 7-day avg, plus top categories.
        final totalSpent = spending.fold<double>(0, (s, t) => s + t.amount);
        return [
          ChartPoint(
            label: 'Yesterday',
            spent: totalSpent,
            income: income.fold<double>(0, (s, t) => s + t.amount),
            baseline: priorSpent,
          ),
          if (priorSpent != null && priorSpent > 0)
            ChartPoint(label: '7d Avg', spent: priorSpent),
        ];

      case SummaryCadence.weekly:
        final avg = spending.fold<double>(0, (s, t) => s + t.amount) / 7.0;
        return List.generate(7, (i) {
          final d = window.start.add(Duration(days: i));
          final daySpend = spending
              .where((t) => _isSameDay(t.date, d))
              .fold<double>(0, (s, t) => s + t.amount);
          final dayIncome = income
              .where((t) => _isSameDay(t.date, d))
              .fold<double>(0, (s, t) => s + t.amount);
          return ChartPoint(
            label: _weekdayFmt.format(d),
            spent: daySpend,
            income: dayIncome,
            baseline: avg > 0 ? avg : null,
          );
        });

      case SummaryCadence.monthly:
        // Split the month into 4–5 weekly buckets (1-7, 8-14, 15-21, 22-end).
        final totalDays = window.totalDays;
        final ranges = <(int, int, String)>[
          (1, math.min(7, totalDays), 'Wk 1'),
          if (totalDays >= 8) (8, math.min(14, totalDays), 'Wk 2'),
          if (totalDays >= 15) (15, math.min(21, totalDays), 'Wk 3'),
          if (totalDays >= 22) (22, math.min(28, totalDays), 'Wk 4'),
          if (totalDays >= 29) (29, totalDays, 'End'),
        ];
        return [
          for (final (sDay, eDay, label) in ranges)
            ChartPoint(
              label: label,
              spent: spending
                  .where((t) => t.date.day >= sDay && t.date.day <= eDay)
                  .fold<double>(0, (s, t) => s + t.amount),
              income: income
                  .where((t) => t.date.day >= sDay && t.date.day <= eDay)
                  .fold<double>(0, (s, t) => s + t.amount),
            ),
        ];

      case SummaryCadence.quarterly:
        return List.generate(3, (i) {
          final m = DateTime(window.start.year, window.start.month + i, 1);
          return ChartPoint(
            label: _shortMonthFmt.format(m),
            spent: spending
                .where((t) => t.date.year == m.year && t.date.month == m.month)
                .fold<double>(0, (s, t) => s + t.amount),
            income: income
                .where((t) => t.date.year == m.year && t.date.month == m.month)
                .fold<double>(0, (s, t) => s + t.amount),
          );
        });

      case SummaryCadence.yearly:
        return List.generate(12, (i) {
          final monthNum = i + 1;
          final m = DateTime(window.start.year, monthNum, 1);
          return ChartPoint(
            label: _shortMonthFmt.format(m).substring(0, 1),
            spent: spending
                .where((t) =>
                    t.date.year == window.start.year &&
                    t.date.month == monthNum)
                .fold<double>(0, (s, t) => s + t.amount),
            income: income
                .where((t) =>
                    t.date.year == window.start.year &&
                    t.date.month == monthNum)
                .fold<double>(0, (s, t) => s + t.amount),
          );
        });
    }
  }

  static Set<String> _monthsInWindow(PeriodWindow window) {
    final months = <String>{};
    var cursor = DateTime(window.start.year, window.start.month, 1);
    final endMonth = DateTime(window.end.year, window.end.month, 1);
    while (!cursor.isAfter(endMonth)) {
      months.add(_monthKeyFmt.format(cursor));
      cursor = DateTime(cursor.year, cursor.month + 1, 1);
    }
    return months;
  }

  static PeriodWindow _dailyWindow(DateTime d) => PeriodWindow(
        periodKey: _dayKeyFmt.format(d),
        label: _fullDateFmt.format(d),
        start: d,
        end: d,
      );

  static PeriodWindow _weeklyWindow(DateTime monday) {
    final sunday = monday.add(const Duration(days: 6));
    final (isoYear, isoWeek) = _isoWeekNumber(monday);
    final key = '$isoYear-W${isoWeek.toString().padLeft(2, '0')}';
    final label = monday.month == sunday.month
        ? '${_shortDateFmt.format(monday)}–${sunday.day}'
        : '${_shortDateFmt.format(monday)} – ${_shortDateFmt.format(sunday)}';
    return PeriodWindow(
      periodKey: key,
      label: label,
      start: monday,
      end: sunday,
    );
  }

  static PeriodWindow _monthlyWindow(int year, int month) {
    final start = DateTime(year, month, 1);
    final end = DateTime(year, month + 1, 0);
    return PeriodWindow(
      periodKey: _monthKeyFmt.format(start),
      label: _monthLabelFmt.format(start),
      start: start,
      end: end,
    );
  }

  static PeriodWindow _quarterlyWindow(int year, int quarter) {
    final startMonth = (quarter - 1) * 3 + 1;
    final start = DateTime(year, startMonth, 1);
    final end = DateTime(year, startMonth + 3, 0);
    return PeriodWindow(
      periodKey: '$year-Q$quarter',
      label: 'Q$quarter $year',
      start: start,
      end: end,
    );
  }

  static PeriodWindow _yearlyWindow(int year) => PeriodWindow(
        periodKey: '$year',
        label: '$year',
        start: DateTime(year, 1, 1),
        end: DateTime(year, 12, 31),
      );

  static (int, int) _isoWeekNumber(DateTime date) {
    final thursday = date.add(Duration(days: DateTime.thursday - date.weekday));
    final firstJan = DateTime(thursday.year, 1, 1);
    final week = ((thursday.difference(firstJan).inDays) ~/ 7) + 1;
    return (thursday.year, week);
  }

  static DateTime _isoWeekMonday(int isoYear, int isoWeek) {
    final jan4 = DateTime(isoYear, 1, 4);
    final week1Monday = jan4.subtract(Duration(days: jan4.weekday - 1));
    return week1Monday.add(Duration(days: (isoWeek - 1) * 7));
  }

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}
