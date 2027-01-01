import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/ai_financial_analysis.dart';
import 'package:intermittent_fasting/utils/analysis_grounding_validator.dart';

void main() {
  final sampleFacts = FinancialPeriodFacts(
    cadence: SummaryCadence.weekly,
    periodKey: '2026-W53',
    periodLabel: 'Dec 28 – Jan 3',
    periodStart: DateTime(2026, 12, 28),
    periodEnd: DateTime(2027, 1, 3),
    comparisonLabel: 'vs prior week',
    transactionCount: 5,
    spendingTxCount: 4,
    incomeTxCount: 1,
    activeDays: 3,
    totalDays: 7,
    hasPriorPeriodData: true,
    isQuietPeriod: false,
    totalSpent: 2450,
    totalIncome: 20000,
    netCashFlow: 17550,
    savingsContribution: 5000,
    savingsRatePct: 87.8,
    dailyAvgSpend: 350,
    priorSpent: 3000,
    spentDeltaAmount: -550,
    spentDeltaPct: -18.3,
    categories: const [
      CategoryFact(
        id: 'food',
        name: 'Food',
        amount: 1500,
        sharePct: 61.2,
        txCount: 3,
      ),
    ],
  );

  test('accepts valid JSON whose currency and percentage figures match facts',
      () {
    const raw = '''
<think>internal reasoning</think>
```json
{
  "headline": "Spent ₱2,450 across 4 transactions, down 18% vs prior week",
  "executiveSummary": "Nice discipline — you spent ₱2,450 (down 18.3% vs prior week) and kept ₱17,550 net cash flow.",
  "sentiment": "positive",
  "observations": [
    {"title": "Food led spending", "detail": "Food totaled ₱1,500 (61% of total spend)."}
  ],
  "watchOuts": [],
  "behaviorInsight": {"title": "Steady pace", "detail": "Your daily average was ₱350."},
  "actionPlan": [
    {"title": "Keep it up", "detail": "Consider moving part of your ₱17,550 surplus to savings."}
  ]
}
```
''';
    final res = AnalysisGroundingValidator.validate(raw, sampleFacts);
    expect(res.isValid, isTrue, reason: res.reason);
    expect(res.narrative, isNotNull);
    expect(res.narrative!.sentiment, AnalysisSentiment.positive);
  });

  test('rejects hallucinated currency amount not present in facts', () {
    const raw = '''
{
  "headline": "You spent ₱9,999 this week",
  "executiveSummary": "Your total spending reached ₱9,999 across Food.",
  "sentiment": "caution",
  "observations": [],
  "watchOuts": [],
  "actionPlan": []
}
''';
    final res = AnalysisGroundingValidator.validate(raw, sampleFacts);
    expect(res.isValid, isFalse);
    expect(res.rejectedTokens, contains('₱9,999'));
  });

  test('rejects hallucinated percentage not present in facts', () {
    const raw = '''
{
  "headline": "Spending jumped 42%",
  "executiveSummary": "You spent ₱2,450, which is 42% higher than before.",
  "sentiment": "alert",
  "observations": [],
  "watchOuts": [],
  "actionPlan": []
}
''';
    final res = AnalysisGroundingValidator.validate(raw, sampleFacts);
    expect(res.isValid, isFalse);
    expect(res.rejectedTokens, contains('42%'));
  });

  test('rejects malformed JSON or missing required fields', () {
    expect(AnalysisGroundingValidator.validate('not json', sampleFacts).isValid,
        isFalse);
    expect(
      AnalysisGroundingValidator.validate(
              '{"headline": "", "executiveSummary": "ok"}', sampleFacts)
          .isValid,
      isFalse,
    );
  });
}
