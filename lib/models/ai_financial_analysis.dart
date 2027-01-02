import 'package:flutter/foundation.dart';

/// Cadences supported by the AI Financial Summary pipeline.
///
/// Ordered lowest → highest scope; [priorityRank] orders highest → lowest so
/// when multiple cadences are generated on the same morning (e.g. Monday on
/// the 1st of a quarter), the highest-scope review headlines the Hub card.
enum SummaryCadence {
  daily,
  weekly,
  monthly,
  quarterly,
  yearly;

  /// Higher value wins Hub headline placement (`yearly > quarterly > ...`).
  int get priorityRank => switch (this) {
        SummaryCadence.daily => 1,
        SummaryCadence.weekly => 2,
        SummaryCadence.monthly => 3,
        SummaryCadence.quarterly => 4,
        SummaryCadence.yearly => 5,
      };

  String get displayLabel => switch (this) {
        SummaryCadence.daily => 'Daily Brief',
        SummaryCadence.weekly => 'Weekly Review',
        SummaryCadence.monthly => 'Monthly Report',
        SummaryCadence.quarterly => 'Quarterly Review',
        SummaryCadence.yearly => 'Yearly Review',
      };

  String get shortLabel => switch (this) {
        SummaryCadence.daily => 'Daily',
        SummaryCadence.weekly => 'Weekly',
        SummaryCadence.monthly => 'Monthly',
        SummaryCadence.quarterly => 'Quarterly',
        SummaryCadence.yearly => 'Yearly',
      };

  static SummaryCadence? tryParse(String? raw) {
    if (raw == null) return null;
    for (final c in SummaryCadence.values) {
      if (c.name == raw) return c;
    }
    return null;
  }
}

/// Which engine generated a given [AiFinancialAnalysis].
enum AnalysisSource {
  onDevice,
  cloud,
  cloudBatch,
  deterministic;

  String get badgeLabel => switch (this) {
        AnalysisSource.onDevice => 'On-device',
        AnalysisSource.cloud => 'Cloud',
        AnalysisSource.cloudBatch => 'Cloud Batch',
        AnalysisSource.deterministic => 'Instant',
      };

  static AnalysisSource fromName(String? raw) {
    for (final s in AnalysisSource.values) {
      if (s.name == raw) return s;
    }
    return AnalysisSource.deterministic;
  }
}

/// Overall health tone of a financial period.
enum AnalysisSentiment {
  positive,
  neutral,
  caution,
  alert;

  String get label => switch (this) {
        AnalysisSentiment.positive => 'Strong',
        AnalysisSentiment.neutral => 'On Track',
        AnalysisSentiment.caution => 'Watch Spend',
        AnalysisSentiment.alert => 'Alert',
      };

  static AnalysisSentiment fromName(String? raw) {
    for (final s in AnalysisSentiment.values) {
      if (s.name == raw) return s;
    }
    return AnalysisSentiment.neutral;
  }
}

/// Risk level for a watch-out item inside an analysis.
enum WatchOutSeverity {
  info,
  warning,
  urgent;

  static WatchOutSeverity fromName(String? raw) {
    for (final s in WatchOutSeverity.values) {
      if (s.name == raw) return s;
    }
    return WatchOutSeverity.info;
  }
}

/// Routing preference for generating financial analyses.
enum SummaryEnginePreference {
  offlineFirst,
  cloudFirst,
  offlineOnly;

  String get label => switch (this) {
        SummaryEnginePreference.offlineFirst => 'Offline first',
        SummaryEnginePreference.cloudFirst => 'Cloud first',
        SummaryEnginePreference.offlineOnly => 'Offline only',
      };

  String get description => switch (this) {
        SummaryEnginePreference.offlineFirst =>
          'Prefer Gemma 4 / Qwen3 on device; fall back to Cloud if needed.',
        SummaryEnginePreference.cloudFirst =>
          'Prefer Cloud Claude when online; use on-device AI offline.',
        SummaryEnginePreference.offlineOnly =>
          'Never send summaries to Cloud; fall back to instant stats.',
      };

  static SummaryEnginePreference fromName(String? raw) {
    for (final p in SummaryEnginePreference.values) {
      if (p.name == raw) return p;
    }
    return SummaryEnginePreference.offlineFirst;
  }
}

@immutable
class CategoryFact {
  final String id;
  final String name;
  final double amount;
  final double sharePct;
  final int txCount;
  final double? budgetAllocated;
  final double? budgetUsedPct;
  final double? priorAmount;
  final double? deltaPct;

  const CategoryFact({
    required this.id,
    required this.name,
    required this.amount,
    required this.sharePct,
    required this.txCount,
    this.budgetAllocated,
    this.budgetUsedPct,
    this.priorAmount,
    this.deltaPct,
  });

  factory CategoryFact.fromJson(Map<String, dynamic> json) => CategoryFact(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'Uncategorized',
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
        sharePct: (json['sharePct'] as num?)?.toDouble() ?? 0,
        txCount: (json['txCount'] as num?)?.toInt() ?? 0,
        budgetAllocated: (json['budgetAllocated'] as num?)?.toDouble(),
        budgetUsedPct: (json['budgetUsedPct'] as num?)?.toDouble(),
        priorAmount: (json['priorAmount'] as num?)?.toDouble(),
        deltaPct: (json['deltaPct'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'amount': amount,
        'sharePct': sharePct,
        'txCount': txCount,
        if (budgetAllocated != null) 'budgetAllocated': budgetAllocated,
        if (budgetUsedPct != null) 'budgetUsedPct': budgetUsedPct,
        if (priorAmount != null) 'priorAmount': priorAmount,
        if (deltaPct != null) 'deltaPct': deltaPct,
      };

  Map<String, dynamic> toPromptJson() => _dropNulls({
        'name': name,
        'amt': _roundPeso(amount),
        'sharePct': _round1(sharePct),
        'tx': txCount,
        if (budgetAllocated != null) 'budget': _roundPeso(budgetAllocated!),
        if (budgetUsedPct != null) 'budgetPct': _round1(budgetUsedPct!),
        if (deltaPct != null) 'deltaPct': _round1(deltaPct!),
      });
}

@immutable
class MerchantFact {
  final String label;
  final int count;
  final double totalAmount;

  const MerchantFact({
    required this.label,
    required this.count,
    required this.totalAmount,
  });

  factory MerchantFact.fromJson(Map<String, dynamic> json) => MerchantFact(
        label: json['label'] as String? ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        totalAmount: (json['totalAmount'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'label': label,
        'count': count,
        'totalAmount': totalAmount,
      };

  Map<String, dynamic> toPromptJson() => {
        'label': label,
        'tx': count,
        'amt': _roundPeso(totalAmount),
      };
}

@immutable
class OutflowFact {
  final String date; // yyyy-MM-dd
  final String description;
  final String categoryName;
  final double amount;

  const OutflowFact({
    required this.date,
    required this.description,
    required this.categoryName,
    required this.amount,
  });

  factory OutflowFact.fromJson(Map<String, dynamic> json) => OutflowFact(
        date: json['date'] as String? ?? '',
        description: json['description'] as String? ?? '',
        categoryName: json['categoryName'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'date': date,
        'description': description,
        'categoryName': categoryName,
        'amount': amount,
      };

  Map<String, dynamic> toPromptJson() => {
        'date': date,
        'desc': description,
        'cat': categoryName,
        'amt': _roundPeso(amount),
      };
}

@immutable
class BehaviorSignals {
  final double? weekendSpendPct;
  final int smallTxCount;
  final double smallTxTotal;
  final String? peakSpendDayLabel;
  final double? peakSpendDayAmount;
  final List<String> overBudgetCategories;
  final int upcomingBillsCount;
  final double upcomingBillsTotal;
  final double? creditUtilizationPct;

  const BehaviorSignals({
    this.weekendSpendPct,
    this.smallTxCount = 0,
    this.smallTxTotal = 0,
    this.peakSpendDayLabel,
    this.peakSpendDayAmount,
    this.overBudgetCategories = const [],
    this.upcomingBillsCount = 0,
    this.upcomingBillsTotal = 0,
    this.creditUtilizationPct,
  });

  factory BehaviorSignals.fromJson(Map<String, dynamic> json) =>
      BehaviorSignals(
        weekendSpendPct: (json['weekendSpendPct'] as num?)?.toDouble(),
        smallTxCount: (json['smallTxCount'] as num?)?.toInt() ?? 0,
        smallTxTotal: (json['smallTxTotal'] as num?)?.toDouble() ?? 0,
        peakSpendDayLabel: json['peakSpendDayLabel'] as String?,
        peakSpendDayAmount: (json['peakSpendDayAmount'] as num?)?.toDouble(),
        overBudgetCategories: (json['overBudgetCategories'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        upcomingBillsCount: (json['upcomingBillsCount'] as num?)?.toInt() ?? 0,
        upcomingBillsTotal:
            (json['upcomingBillsTotal'] as num?)?.toDouble() ?? 0,
        creditUtilizationPct:
            (json['creditUtilizationPct'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        if (weekendSpendPct != null) 'weekendSpendPct': weekendSpendPct,
        'smallTxCount': smallTxCount,
        'smallTxTotal': smallTxTotal,
        if (peakSpendDayLabel != null) 'peakSpendDayLabel': peakSpendDayLabel,
        if (peakSpendDayAmount != null)
          'peakSpendDayAmount': peakSpendDayAmount,
        'overBudgetCategories': overBudgetCategories,
        'upcomingBillsCount': upcomingBillsCount,
        'upcomingBillsTotal': upcomingBillsTotal,
        if (creditUtilizationPct != null)
          'creditUtilizationPct': creditUtilizationPct,
      };

  Map<String, dynamic> toPromptJson() => _dropNulls({
        if (weekendSpendPct != null) 'weekendPct': _round1(weekendSpendPct!),
        if (smallTxCount > 0) 'smallTxCount': smallTxCount,
        if (smallTxCount > 0) 'smallTxTotal': _roundPeso(smallTxTotal),
        if (peakSpendDayLabel != null) 'peakDay': peakSpendDayLabel,
        if (peakSpendDayAmount != null && peakSpendDayAmount! > 0)
          'peakAmt': _roundPeso(peakSpendDayAmount!),
        if (overBudgetCategories.isNotEmpty) 'overBudget': overBudgetCategories,
        if (upcomingBillsCount > 0) 'billsDueCount': upcomingBillsCount,
        if (upcomingBillsCount > 0)
          'billsDueTotal': _roundPeso(upcomingBillsTotal),
        if (creditUtilizationPct != null)
          'creditUtilPct': _round1(creditUtilizationPct!),
      });
}

@immutable
class ChartPoint {
  final String label;
  final double spent;
  final double income;
  final double? baseline;

  const ChartPoint({
    required this.label,
    required this.spent,
    this.income = 0,
    this.baseline,
  });

  factory ChartPoint.fromJson(Map<String, dynamic> json) => ChartPoint(
        label: json['label'] as String? ?? '',
        spent: (json['spent'] as num?)?.toDouble() ?? 0,
        income: (json['income'] as num?)?.toDouble() ?? 0,
        baseline: (json['baseline'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'label': label,
        'spent': spent,
        'income': income,
        if (baseline != null) 'baseline': baseline,
      };
}

/// Deterministic, code-computed financial facts for one completed period.
///
/// The LLM only ever sees [toCompactPromptJson] — it never computes totals,
/// percentages, or comparisons itself.
@immutable
class FinancialPeriodFacts {
  final SummaryCadence cadence;
  final String periodKey;
  final String periodLabel;
  final DateTime periodStart;
  final DateTime periodEnd;
  final String comparisonLabel;

  final int transactionCount;
  final int spendingTxCount;
  final int incomeTxCount;
  final int activeDays;
  final int totalDays;
  final bool hasPriorPeriodData;
  final bool isQuietPeriod;

  final double totalSpent;
  final double totalIncome;
  final double netCashFlow;
  final double savingsContribution;
  final double? savingsRatePct;
  final double dailyAvgSpend;
  final double? priorSpent;
  final double? spentDeltaAmount;
  final double? spentDeltaPct;
  final double? totalBudgetAllocated;
  final double? budgetUsedPct;

  final List<CategoryFact> categories;
  final List<MerchantFact> topMerchants;
  final List<OutflowFact> largestOutflows;
  final BehaviorSignals behaviorSignals;
  final List<ChartPoint> chartSeries;

  const FinancialPeriodFacts({
    required this.cadence,
    required this.periodKey,
    required this.periodLabel,
    required this.periodStart,
    required this.periodEnd,
    required this.comparisonLabel,
    required this.transactionCount,
    required this.spendingTxCount,
    required this.incomeTxCount,
    required this.activeDays,
    required this.totalDays,
    required this.hasPriorPeriodData,
    required this.isQuietPeriod,
    required this.totalSpent,
    required this.totalIncome,
    required this.netCashFlow,
    required this.savingsContribution,
    this.savingsRatePct,
    required this.dailyAvgSpend,
    this.priorSpent,
    this.spentDeltaAmount,
    this.spentDeltaPct,
    this.totalBudgetAllocated,
    this.budgetUsedPct,
    this.categories = const [],
    this.topMerchants = const [],
    this.largestOutflows = const [],
    this.behaviorSignals = const BehaviorSignals(),
    this.chartSeries = const [],
  });

  factory FinancialPeriodFacts.fromJson(Map<String, dynamic> json) =>
      FinancialPeriodFacts(
        cadence: SummaryCadence.tryParse(json['cadence'] as String?) ??
            SummaryCadence.daily,
        periodKey: json['periodKey'] as String? ?? '',
        periodLabel: json['periodLabel'] as String? ?? '',
        periodStart: DateTime.parse(json['periodStart'] as String),
        periodEnd: DateTime.parse(json['periodEnd'] as String),
        comparisonLabel: json['comparisonLabel'] as String? ?? '',
        transactionCount: (json['transactionCount'] as num?)?.toInt() ?? 0,
        spendingTxCount: (json['spendingTxCount'] as num?)?.toInt() ?? 0,
        incomeTxCount: (json['incomeTxCount'] as num?)?.toInt() ?? 0,
        activeDays: (json['activeDays'] as num?)?.toInt() ?? 0,
        totalDays: (json['totalDays'] as num?)?.toInt() ?? 1,
        hasPriorPeriodData: json['hasPriorPeriodData'] as bool? ?? false,
        isQuietPeriod: json['isQuietPeriod'] as bool? ?? true,
        totalSpent: (json['totalSpent'] as num?)?.toDouble() ?? 0,
        totalIncome: (json['totalIncome'] as num?)?.toDouble() ?? 0,
        netCashFlow: (json['netCashFlow'] as num?)?.toDouble() ?? 0,
        savingsContribution:
            (json['savingsContribution'] as num?)?.toDouble() ?? 0,
        savingsRatePct: (json['savingsRatePct'] as num?)?.toDouble(),
        dailyAvgSpend: (json['dailyAvgSpend'] as num?)?.toDouble() ?? 0,
        priorSpent: (json['priorSpent'] as num?)?.toDouble(),
        spentDeltaAmount: (json['spentDeltaAmount'] as num?)?.toDouble(),
        spentDeltaPct: (json['spentDeltaPct'] as num?)?.toDouble(),
        totalBudgetAllocated:
            (json['totalBudgetAllocated'] as num?)?.toDouble(),
        budgetUsedPct: (json['budgetUsedPct'] as num?)?.toDouble(),
        categories: (json['categories'] as List<dynamic>?)
                ?.map((e) => CategoryFact.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        topMerchants: (json['topMerchants'] as List<dynamic>?)
                ?.map((e) => MerchantFact.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        largestOutflows: (json['largestOutflows'] as List<dynamic>?)
                ?.map((e) => OutflowFact.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
        behaviorSignals: json['behaviorSignals'] is Map<String, dynamic>
            ? BehaviorSignals.fromJson(
                json['behaviorSignals'] as Map<String, dynamic>)
            : const BehaviorSignals(),
        chartSeries: (json['chartSeries'] as List<dynamic>?)
                ?.map((e) => ChartPoint.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
      );

  Map<String, dynamic> toJson() => {
        'cadence': cadence.name,
        'periodKey': periodKey,
        'periodLabel': periodLabel,
        'periodStart': periodStart.toIso8601String(),
        'periodEnd': periodEnd.toIso8601String(),
        'comparisonLabel': comparisonLabel,
        'transactionCount': transactionCount,
        'spendingTxCount': spendingTxCount,
        'incomeTxCount': incomeTxCount,
        'activeDays': activeDays,
        'totalDays': totalDays,
        'hasPriorPeriodData': hasPriorPeriodData,
        'isQuietPeriod': isQuietPeriod,
        'totalSpent': totalSpent,
        'totalIncome': totalIncome,
        'netCashFlow': netCashFlow,
        'savingsContribution': savingsContribution,
        if (savingsRatePct != null) 'savingsRatePct': savingsRatePct,
        'dailyAvgSpend': dailyAvgSpend,
        if (priorSpent != null) 'priorSpent': priorSpent,
        if (spentDeltaAmount != null) 'spentDeltaAmount': spentDeltaAmount,
        if (spentDeltaPct != null) 'spentDeltaPct': spentDeltaPct,
        if (totalBudgetAllocated != null)
          'totalBudgetAllocated': totalBudgetAllocated,
        if (budgetUsedPct != null) 'budgetUsedPct': budgetUsedPct,
        'categories': [for (final c in categories) c.toJson()],
        'topMerchants': [for (final m in topMerchants) m.toJson()],
        'largestOutflows': [for (final o in largestOutflows) o.toJson()],
        'behaviorSignals': behaviorSignals.toJson(),
        'chartSeries': [for (final p in chartSeries) p.toJson()],
      };

  /// Compact prompt JSON tailored to stay strictly inside Gemma 4's 2,048-token
  /// FP16 GPU ceiling. Omits [chartSeries], rounds currency to whole pesos, and
  /// drops null/empty fields.
  Map<String, dynamic> toCompactPromptJson() {
    final behavior = behaviorSignals.toPromptJson();
    return _dropNulls({
      'period': {
        'cadence': cadence.name,
        'key': periodKey,
        'label': periodLabel,
        'cmp': hasPriorPeriodData ? comparisonLabel : null,
      },
      'quality': {
        'tx': transactionCount,
        'spendTx': spendingTxCount,
        'incomeTx': incomeTxCount,
        'activeDays': activeDays,
        'totalDays': totalDays,
        'hasPrior': hasPriorPeriodData,
      },
      'totals': _dropNulls({
        'spent': _roundPeso(totalSpent),
        'income': _roundPeso(totalIncome),
        'net': _roundPeso(netCashFlow),
        if (savingsContribution != 0) 'saved': _roundPeso(savingsContribution),
        if (savingsRatePct != null) 'savingsRatePct': _round1(savingsRatePct!),
        'dailyAvg': _roundPeso(dailyAvgSpend),
        if (hasPriorPeriodData && priorSpent != null)
          'priorSpent': _roundPeso(priorSpent!),
        if (hasPriorPeriodData && spentDeltaAmount != null)
          'deltaAmt': _roundPeso(spentDeltaAmount!),
        if (hasPriorPeriodData && spentDeltaPct != null)
          'deltaPct': _round1(spentDeltaPct!),
        if (totalBudgetAllocated != null && totalBudgetAllocated! > 0)
          'budget': _roundPeso(totalBudgetAllocated!),
        if (budgetUsedPct != null) 'budgetPct': _round1(budgetUsedPct!),
      }),
      if (categories.isNotEmpty)
        'categories': [for (final c in categories.take(6)) c.toPromptJson()],
      if (topMerchants.isNotEmpty)
        'merchants': [for (final m in topMerchants.take(5)) m.toPromptJson()],
      if (largestOutflows.isNotEmpty)
        'topOutflows': [
          for (final o in largestOutflows.take(3)) o.toPromptJson()
        ],
      if (behavior.isNotEmpty) 'behavior': behavior,
    });
  }
}

@immutable
class AnalysisObservation {
  final String title;
  final String detail;
  final String? metricRef;

  const AnalysisObservation({
    required this.title,
    required this.detail,
    this.metricRef,
  });

  factory AnalysisObservation.fromJson(Map<String, dynamic> json) =>
      AnalysisObservation(
        title: (json['title'] as String?)?.trim() ?? '',
        detail: (json['detail'] as String?)?.trim() ?? '',
        metricRef: (json['metricRef'] as String?)?.trim(),
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'detail': detail,
        if (metricRef != null && metricRef!.isNotEmpty) 'metricRef': metricRef,
      };
}

@immutable
class AnalysisWatchOut {
  final String title;
  final String detail;
  final WatchOutSeverity severity;
  final String? categoryId;

  const AnalysisWatchOut({
    required this.title,
    required this.detail,
    this.severity = WatchOutSeverity.info,
    this.categoryId,
  });

  factory AnalysisWatchOut.fromJson(Map<String, dynamic> json) =>
      AnalysisWatchOut(
        title: (json['title'] as String?)?.trim() ?? '',
        detail: (json['detail'] as String?)?.trim() ?? '',
        severity: WatchOutSeverity.fromName(json['severity'] as String?),
        categoryId: (json['categoryId'] as String?)?.trim(),
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'detail': detail,
        'severity': severity.name,
        if (categoryId != null && categoryId!.isNotEmpty)
          'categoryId': categoryId,
      };
}

@immutable
class AnalysisBehaviorInsight {
  final String title;
  final String detail;

  const AnalysisBehaviorInsight({
    required this.title,
    required this.detail,
  });

  factory AnalysisBehaviorInsight.fromJson(Map<String, dynamic> json) =>
      AnalysisBehaviorInsight(
        title: (json['title'] as String?)?.trim() ?? '',
        detail: (json['detail'] as String?)?.trim() ?? '',
      );

  Map<String, dynamic> toJson() => {'title': title, 'detail': detail};
}

@immutable
class AnalysisActionItem {
  final String title;
  final String detail;
  final String? targetMetric;

  const AnalysisActionItem({
    required this.title,
    required this.detail,
    this.targetMetric,
  });

  factory AnalysisActionItem.fromJson(Map<String, dynamic> json) =>
      AnalysisActionItem(
        title: (json['title'] as String?)?.trim() ?? '',
        detail: (json['detail'] as String?)?.trim() ?? '',
        targetMetric: (json['targetMetric'] as String?)?.trim(),
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'detail': detail,
        if (targetMetric != null && targetMetric!.isNotEmpty)
          'targetMetric': targetMetric,
      };
}

@immutable
class AiFinancialNarrative {
  final String headline;
  final String executiveSummary;
  final AnalysisSentiment sentiment;
  final List<AnalysisObservation> observations;
  final List<AnalysisWatchOut> watchOuts;
  final AnalysisBehaviorInsight? behaviorInsight;
  final List<AnalysisActionItem> actionPlan;

  const AiFinancialNarrative({
    required this.headline,
    required this.executiveSummary,
    required this.sentiment,
    this.observations = const [],
    this.watchOuts = const [],
    this.behaviorInsight,
    this.actionPlan = const [],
  });

  factory AiFinancialNarrative.fromJson(Map<String, dynamic> json) =>
      AiFinancialNarrative(
        headline: (json['headline'] as String?)?.trim() ?? '',
        executiveSummary: (json['executiveSummary'] as String?)?.trim() ?? '',
        sentiment: AnalysisSentiment.fromName(json['sentiment'] as String?),
        observations: (json['observations'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(AnalysisObservation.fromJson)
                .where((o) => o.title.isNotEmpty || o.detail.isNotEmpty)
                .toList() ??
            const [],
        watchOuts: (json['watchOuts'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(AnalysisWatchOut.fromJson)
                .where((w) => w.title.isNotEmpty || w.detail.isNotEmpty)
                .toList() ??
            const [],
        behaviorInsight: json['behaviorInsight'] is Map<String, dynamic>
            ? AnalysisBehaviorInsight.fromJson(
                json['behaviorInsight'] as Map<String, dynamic>)
            : null,
        actionPlan: (json['actionPlan'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(AnalysisActionItem.fromJson)
                .where((a) => a.title.isNotEmpty || a.detail.isNotEmpty)
                .toList() ??
            const [],
      );

  Map<String, dynamic> toJson() => {
        'headline': headline,
        'executiveSummary': executiveSummary,
        'sentiment': sentiment.name,
        'observations': [for (final o in observations) o.toJson()],
        'watchOuts': [for (final w in watchOuts) w.toJson()],
        if (behaviorInsight != null)
          'behaviorInsight': behaviorInsight!.toJson(),
        'actionPlan': [for (final a in actionPlan) a.toJson()],
      };
}

@immutable
class AiFinancialAnalysis {
  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final SummaryCadence cadence;
  final String periodKey;
  final DateTime generatedAt;
  final DateTime? readAt;
  final AnalysisSource source;
  final String? modelId;
  final FinancialPeriodFacts facts;
  final AiFinancialNarrative narrative;

  const AiFinancialAnalysis({
    this.schemaVersion = currentSchemaVersion,
    required this.cadence,
    required this.periodKey,
    required this.generatedAt,
    this.readAt,
    required this.source,
    this.modelId,
    required this.facts,
    required this.narrative,
  });

  String get storageKey => '${cadence.name}:$periodKey';

  bool get isUnread => readAt == null;

  AiFinancialAnalysis copyWith({
    DateTime? readAt,
    bool clearReadAt = false,
  }) =>
      AiFinancialAnalysis(
        schemaVersion: schemaVersion,
        cadence: cadence,
        periodKey: periodKey,
        generatedAt: generatedAt,
        readAt: clearReadAt ? null : (readAt ?? this.readAt),
        source: source,
        modelId: modelId,
        facts: facts,
        narrative: narrative,
      );

  factory AiFinancialAnalysis.fromJson(Map<String, dynamic> json) =>
      AiFinancialAnalysis(
        schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
        cadence: SummaryCadence.tryParse(json['cadence'] as String?) ??
            SummaryCadence.daily,
        periodKey: json['periodKey'] as String? ?? '',
        generatedAt: DateTime.tryParse(json['generatedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        readAt: json['readAt'] is String
            ? DateTime.tryParse(json['readAt'] as String)
            : null,
        source: AnalysisSource.fromName(json['source'] as String?),
        modelId: json['modelId'] as String?,
        facts: FinancialPeriodFacts.fromJson(
            json['facts'] as Map<String, dynamic>),
        narrative: AiFinancialNarrative.fromJson(
            json['narrative'] as Map<String, dynamic>),
      );

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'cadence': cadence.name,
        'periodKey': periodKey,
        'generatedAt': generatedAt.toIso8601String(),
        if (readAt != null) 'readAt': readAt!.toIso8601String(),
        'source': source.name,
        if (modelId != null) 'modelId': modelId,
        'facts': facts.toJson(),
        'narrative': narrative.toJson(),
      };
}

int _roundPeso(double value) => value.round();

double _round1(double value) => (value * 10).round() / 10;

Map<String, dynamic> _dropNulls(Map<String, dynamic> map) => {
      for (final entry in map.entries)
        if (entry.value != null) entry.key: entry.value,
    };
