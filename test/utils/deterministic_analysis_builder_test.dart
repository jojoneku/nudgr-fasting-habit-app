import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/ai_financial_analysis.dart';
import 'package:intermittent_fasting/utils/analysis_grounding_validator.dart';
import 'package:intermittent_fasting/utils/deterministic_analysis_builder.dart';

void main() {
  test('quiet period produces neutral summary without invented figures', () {
    final facts = FinancialPeriodFacts(
      cadence: SummaryCadence.daily,
      periodKey: '2027-01-01',
      periodLabel: 'Fri, Jan 1',
      periodStart: DateTime(2027, 1, 1),
      periodEnd: DateTime(2027, 1, 1),
      comparisonLabel: 'vs 7-day avg',
      transactionCount: 0,
      spendingTxCount: 0,
      incomeTxCount: 0,
      activeDays: 0,
      totalDays: 1,
      hasPriorPeriodData: false,
      isQuietPeriod: true,
      totalSpent: 0,
      totalIncome: 0,
      netCashFlow: 0,
      savingsContribution: 0,
      dailyAvgSpend: 0,
    );

    final narrative = DeterministicAnalysisBuilder.build(facts);
    expect(narrative.headline, contains('No transactions'));
    expect(narrative.sentiment, AnalysisSentiment.neutral);
    expect(narrative.observations, isEmpty);
  });

  test('active period output passes AnalysisGroundingValidator', () {
    final facts = FinancialPeriodFacts(
      cadence: SummaryCadence.monthly,
      periodKey: '2026-12',
      periodLabel: 'December 2026',
      periodStart: DateTime(2026, 12, 1),
      periodEnd: DateTime(2026, 12, 31),
      comparisonLabel: 'vs prior month',
      transactionCount: 12,
      spendingTxCount: 10,
      incomeTxCount: 2,
      activeDays: 9,
      totalDays: 31,
      hasPriorPeriodData: true,
      isQuietPeriod: false,
      totalSpent: 15000,
      totalIncome: 45000,
      netCashFlow: 30000,
      savingsContribution: 10000,
      savingsRatePct: 66.7,
      dailyAvgSpend: 484,
      priorSpent: 18000,
      spentDeltaAmount: -3000,
      spentDeltaPct: -16.7,
      categories: const [
        CategoryFact(
          id: 'groceries',
          name: 'Groceries',
          amount: 8000,
          sharePct: 53.3,
          txCount: 4,
          budgetAllocated: 7000,
          budgetUsedPct: 114.3,
        ),
      ],
      largestOutflows: const [
        OutflowFact(
          date: '2026-12-15',
          description: 'Grocery Run',
          categoryName: 'Groceries',
          amount: 3500,
        ),
      ],
      behaviorSignals: const BehaviorSignals(
        overBudgetCategories: ['Groceries'],
        upcomingBillsCount: 2,
        upcomingBillsTotal: 3200,
        smallTxCount: 4,
        smallTxTotal: 800,
        creditUtilizationPct: 35,
      ),
    );

    final narrative = DeterministicAnalysisBuilder.build(facts);
    expect(narrative.sentiment, AnalysisSentiment.alert);
    expect(narrative.watchOuts.length, 3);
    expect(narrative.behaviorInsight, isNotNull);
    expect(narrative.actionPlan, isNotEmpty);

    // Self-check: deterministic output must satisfy the exact validator contract.
    final check = AnalysisGroundingValidator.validate(
      // Round-trip through JSON to mimic model output.
      _encodeNarrative(narrative),
      facts,
    );
    expect(check.isValid, isTrue, reason: check.reason);
  });
}

String _encodeNarrative(AiFinancialNarrative n) {
  final map = n.toJson();
  return _toJson(map);
}

String _toJson(Object? v) {
  if (v == null) return 'null';
  if (v is bool || v is num) return v.toString();
  if (v is String) {
    return '"${v.replaceAll('\\', '\\\\').replaceAll('"', '\\"').replaceAll('\n', '\\n')}"';
  }
  if (v is List) return '[${v.map(_toJson).join(',')}]';
  if (v is Map) {
    return '{${v.entries.map((e) => '"${e.key}":${_toJson(e.value)}').join(',')}}';
  }
  throw UnsupportedError('Unsupported type: ${v.runtimeType}');
}
