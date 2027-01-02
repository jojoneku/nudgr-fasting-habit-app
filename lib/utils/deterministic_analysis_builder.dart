import '../models/ai_financial_analysis.dart';
import 'finance_format.dart';

/// Pure, zero-hallucination fallback narrative builder.
///
/// Used when (1) a period has zero transactions (`isQuietPeriod`), (2) no AI
/// model is available, or (3) model output fails [AnalysisGroundingValidator].
abstract final class DeterministicAnalysisBuilder {
  static AiFinancialNarrative build(FinancialPeriodFacts facts) {
    if (facts.isQuietPeriod) {
      return _buildQuietPeriod(facts);
    }

    final spentStr = formatPesoCompact(facts.totalSpent);
    final txWord = facts.spendingTxCount == 1 ? 'transaction' : 'transactions';
    final deltaClause = _deltaClause(facts);
    final sentiment = _resolveSentiment(facts);

    final headline = facts.spendingTxCount == 0
        ? 'Received ${formatPesoCompact(facts.totalIncome)} with ₱0 spent in ${facts.periodLabel}'
        : 'Spent $spentStr across ${facts.spendingTxCount} $txWord$deltaClause';

    final summaryBuf = StringBuffer();
    if (facts.spendingTxCount > 0) {
      summaryBuf.write(
        'In ${facts.periodLabel}, you spent $spentStr across '
        '${facts.spendingTxCount} $txWord$deltaClause.',
      );
    } else {
      summaryBuf.write(
        'No expenses were recorded in ${facts.periodLabel}, and you logged '
        '${formatPesoCompact(facts.totalIncome)} in income.',
      );
    }
    if (facts.totalIncome > 0) {
      summaryBuf.write(
        ' Net cash flow was ${formatPesoCompact(facts.netCashFlow)}.',
      );
    } else if (facts.categories.isNotEmpty) {
      final top = facts.categories.first;
      summaryBuf.write(
        ' ${top.name} led spending at ${formatPesoCompact(top.amount)} '
        '(${top.sharePct.round()}%).',
      );
    }

    final observations = <AnalysisObservation>[];
    if (facts.categories.isNotEmpty) {
      final top = facts.categories.first;
      observations.add(AnalysisObservation(
        title: 'Top category: ${top.name}',
        detail: '${formatPesoCompact(top.amount)} across ${top.txCount} '
            '${top.txCount == 1 ? 'entry' : 'entries'} '
            '(${top.sharePct.round()}% of spending).',
        metricRef: 'categories[0]',
      ));
    }
    if (facts.totalIncome > 0 && facts.savingsRatePct != null) {
      observations.add(AnalysisObservation(
        title: 'Cash flow & savings',
        detail: 'Income of ${formatPesoCompact(facts.totalIncome)} left '
            '${formatPesoCompact(facts.netCashFlow)} net '
            '(${facts.savingsRatePct!.round()}% savings rate).',
        metricRef: 'totals.netCashFlow',
      ));
    }
    if (facts.largestOutflows.isNotEmpty) {
      final big = facts.largestOutflows.first;
      observations.add(AnalysisObservation(
        title: 'Largest single expense',
        detail: '${big.description} (${big.categoryName}) at '
            '${formatPesoCompact(big.amount)}.',
        metricRef: 'largestOutflows[0]',
      ));
    }

    final watchOuts = <AnalysisWatchOut>[];
    final b = facts.behaviorSignals;
    if (b.overBudgetCategories.isNotEmpty) {
      watchOuts.add(AnalysisWatchOut(
        title: 'Over budget',
        detail: 'Exceeded budget in: ${b.overBudgetCategories.join(', ')}.',
        severity: WatchOutSeverity.urgent,
      ));
    }
    if (b.upcomingBillsCount > 0) {
      watchOuts.add(AnalysisWatchOut(
        title: 'Bills due within 7 days',
        detail: '${b.upcomingBillsCount} unpaid '
            '${b.upcomingBillsCount == 1 ? 'bill' : 'bills'} totaling '
            '${formatPesoCompact(b.upcomingBillsTotal)}.',
        severity: WatchOutSeverity.warning,
      ));
    }
    if (b.creditUtilizationPct != null && b.creditUtilizationPct! >= 30) {
      watchOuts.add(AnalysisWatchOut(
        title: 'Credit utilization at ${b.creditUtilizationPct!.round()}%',
        detail:
            'Keeping utilization below 30% helps protect your credit buffer.',
        severity: b.creditUtilizationPct! >= 70
            ? WatchOutSeverity.urgent
            : WatchOutSeverity.warning,
      ));
    }

    AnalysisBehaviorInsight? behavior;
    if (b.smallTxCount >= 3) {
      behavior = AnalysisBehaviorInsight(
        title: 'Frequent small purchases',
        detail: '${b.smallTxCount} purchases under ₱300 added up to '
            '${formatPesoCompact(b.smallTxTotal)} in ${facts.periodLabel}.',
      );
    } else if (b.weekendSpendPct != null && b.weekendSpendPct! >= 40) {
      behavior = AnalysisBehaviorInsight(
        title: 'Weekend-heavy spending',
        detail: '${b.weekendSpendPct!.round()}% of your spending happened on '
            'Saturday and Sunday.',
      );
    } else if (b.peakSpendDayLabel != null && b.peakSpendDayAmount != null) {
      behavior = AnalysisBehaviorInsight(
        title: 'Peak spend day: ${b.peakSpendDayLabel}',
        detail: 'Your heaviest day reached '
            '${formatPesoCompact(b.peakSpendDayAmount!)}.',
      );
    }

    final actions = <AnalysisActionItem>[];
    if (b.overBudgetCategories.isNotEmpty) {
      actions.add(AnalysisActionItem(
        title: 'Trim ${b.overBudgetCategories.first}',
        detail: 'Pause non-essential spends in ${b.overBudgetCategories.first} '
            'until next cycle resets.',
      ));
    } else if (facts.categories.isNotEmpty) {
      final top = facts.categories.first;
      actions.add(AnalysisActionItem(
        title: 'Review ${top.name} receipts',
        detail: 'Your biggest category was ${formatPesoCompact(top.amount)} — '
            'check if any repeat costs can be trimmed next period.',
      ));
    }
    if (b.upcomingBillsCount > 0) {
      actions.add(AnalysisActionItem(
        title: 'Set aside ${formatPesoCompact(b.upcomingBillsTotal)}',
        detail: 'Cover the ${b.upcomingBillsCount} upcoming '
            '${b.upcomingBillsCount == 1 ? 'bill' : 'bills'} due this week.',
      ));
    }
    if (facts.savingsContribution == 0 && facts.netCashFlow > 0) {
      actions.add(const AnalysisActionItem(
        title: 'Pay yourself first',
        detail: 'Consider moving part of your positive net cash flow into a '
            'savings pocket.',
      ));
    }

    return AiFinancialNarrative(
      headline: _clip(headline, 110),
      executiveSummary: summaryBuf.toString().trim(),
      sentiment: sentiment,
      observations: observations,
      watchOuts: watchOuts,
      behaviorInsight: behavior,
      actionPlan: actions.take(3).toList(),
    );
  }

  static AiFinancialNarrative _buildQuietPeriod(FinancialPeriodFacts facts) {
    final b = facts.behaviorSignals;
    final watchOuts = <AnalysisWatchOut>[
      if (b.upcomingBillsCount > 0)
        AnalysisWatchOut(
          title: 'Bills due within 7 days',
          detail: '${b.upcomingBillsCount} unpaid '
              '${b.upcomingBillsCount == 1 ? 'bill' : 'bills'} totaling '
              '${formatPesoCompact(b.upcomingBillsTotal)}.',
          severity: WatchOutSeverity.warning,
        ),
    ];

    final summary = b.upcomingBillsCount > 0
        ? 'No transactions were logged in ${facts.periodLabel}. You have '
            '${b.upcomingBillsCount} upcoming '
            '${b.upcomingBillsCount == 1 ? 'bill' : 'bills'} totaling '
            '${formatPesoCompact(b.upcomingBillsTotal)} due soon.'
        : 'No spending or income was logged in ${facts.periodLabel}. Keep your '
            'ledger updated as transactions happen.';

    return AiFinancialNarrative(
      headline: 'No transactions logged for ${facts.periodLabel}',
      executiveSummary: summary,
      sentiment: b.upcomingBillsCount > 0
          ? AnalysisSentiment.caution
          : AnalysisSentiment.neutral,
      observations: const [],
      watchOuts: watchOuts,
      actionPlan: const [
        AnalysisActionItem(
          title: 'Log any missed entries',
          detail:
              'Add cash or e-wallet spends so your next summary stays accurate.',
        ),
      ],
    );
  }

  static String _deltaClause(FinancialPeriodFacts facts) {
    final pct = facts.spentDeltaPct;
    if (!facts.hasPriorPeriodData || pct == null) return '';
    final rounded = pct.abs().round();
    if (rounded < 2) return ' (in line ${facts.comparisonLabel})';
    final dir = pct > 0 ? 'up' : 'down';
    return ' ($dir $rounded% ${facts.comparisonLabel})';
  }

  static AnalysisSentiment _resolveSentiment(FinancialPeriodFacts facts) {
    if (facts.behaviorSignals.overBudgetCategories.isNotEmpty) {
      return AnalysisSentiment.alert;
    }
    final delta = facts.spentDeltaPct;
    if (facts.hasPriorPeriodData && delta != null && delta >= 20) {
      return AnalysisSentiment.caution;
    }
    if ((facts.budgetUsedPct != null && facts.budgetUsedPct! >= 95) ||
        (facts.totalIncome > 0 && facts.netCashFlow < 0)) {
      return AnalysisSentiment.caution;
    }
    if ((facts.hasPriorPeriodData && delta != null && delta <= -10) ||
        (facts.savingsRatePct != null && facts.savingsRatePct! >= 20)) {
      return AnalysisSentiment.positive;
    }
    return AnalysisSentiment.neutral;
  }

  static String _clip(String s, int maxLen) =>
      s.length <= maxLen ? s : '${s.substring(0, maxLen - 1).trimRight()}…';
}
