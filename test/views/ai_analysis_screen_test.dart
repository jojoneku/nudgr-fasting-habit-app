import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/ai_financial_analysis.dart';
import 'package:intermittent_fasting/models/finance/budget.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/presenters/budget_presenter.dart';
import 'package:intermittent_fasting/presenters/financial_analysis_presenter.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/views/analysis/ai_analysis_screen.dart';
import 'package:intermittent_fasting/views/app_theme.dart';
import 'package:mockito/mockito.dart';

import '../mocks.mocks.dart';

class _FakeLedgerPresenter extends Fake implements LedgerPresenter {
  @override
  List<TransactionRecord> get allTransactions => const [];
  @override
  List<FinanceCategory> get categories => const [];
  @override
  List<FinancialAccount> get accounts => const [];
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

class _FakeBudgetPresenter extends Fake implements BudgetPresenter {
  @override
  List<Budget> get allBudgets => const [];
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

void main() {
  late MockStorageService storage;
  late _FakeLedgerPresenter ledger;
  late _FakeBudgetPresenter budget;
  late MockBillsReceivablesPresenter bills;

  final sampleAnalysis = AiFinancialAnalysis(
    cadence: SummaryCadence.weekly,
    periodKey: '2026-W53',
    generatedAt: DateTime(2027, 1, 4, 5, 0),
    source: AnalysisSource.onDevice,
    modelId: 'gemma4_e2b',
    facts: FinancialPeriodFacts(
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
      totalIncome: 15000,
      netCashFlow: 12550,
      savingsContribution: 3000,
      savingsRatePct: 83.7,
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
          budgetAllocated: 2000,
          budgetUsedPct: 75,
        ),
      ],
      chartSeries: const [
        ChartPoint(label: 'Mon', spent: 500),
        ChartPoint(label: 'Tue', spent: 400),
        ChartPoint(label: 'Wed', spent: 350),
        ChartPoint(label: 'Thu', spent: 300),
        ChartPoint(label: 'Fri', spent: 500),
        ChartPoint(label: 'Sat', spent: 200),
        ChartPoint(label: 'Sun', spent: 200),
      ],
    ),
    narrative: const AiFinancialNarrative(
      headline: 'Spent ₱2,450 across 4 transactions',
      executiveSummary:
          'Spending dropped 18% vs prior week while savings held strong.',
      sentiment: AnalysisSentiment.positive,
      observations: [
        AnalysisObservation(
          title: 'Food led spending',
          detail: 'Food accounted for 61% of your total.',
        ),
      ],
      watchOuts: [],
      behaviorInsight: AnalysisBehaviorInsight(
        title: 'Steady weekdays',
        detail: 'Spending peaked on Monday and Friday.',
      ),
      actionPlan: [
        AnalysisActionItem(
          title: 'Stay under budget',
          detail: 'Food is at 75% of budget — keep packing lunch.',
        ),
      ],
    ),
  );

  setUp(() {
    storage = MockStorageService();
    ledger = _FakeLedgerPresenter();
    budget = _FakeBudgetPresenter();
    bills = MockBillsReceivablesPresenter();

    when(storage.loadFinancialAnalyses())
        .thenAnswer((_) async => [sampleAnalysis]);
    when(storage.saveFinancialAnalyses(any)).thenAnswer((_) async {});
    when(storage.loadSummaryEnginePref()).thenAnswer((_) async => null);
    when(storage.loadSummaryBatchEnabled()).thenAnswer((_) async => true);
    when(storage.loadSummaryBatchHour()).thenAnswer((_) async => 5);
    when(storage.loadSummaryBatchMinute()).thenAnswer((_) async => 0);

    when(bills.allBills).thenReturn(const []);
  });

  for (final (name, themeBuilder) in [
    ('dark', buildDarkTheme),
    ('light', buildLightTheme),
  ]) {
    testWidgets('renders summary, charts, and sections in $name theme',
        (tester) async {
      final theme = themeBuilder();
      final p = FinancialAnalysisPresenter(
        storage: storage,
        ledger: ledger,
        budget: budget,
        bills: bills,
        clock: () => DateTime(2027, 1, 4, 9, 0),
      );
      await p.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: AiAnalysisScreen(presenter: p),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('AI Analysis'), findsOneWidget);
      expect(find.text('Spent ₱2,450 across 4 transactions'), findsOneWidget);

      final listScrollable = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('What We Noticed'),
        250,
        scrollable: listScrollable,
      );
      expect(find.text('What We Noticed'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Spending Behavior'),
        250,
        scrollable: listScrollable,
      );
      expect(find.text('Spending Behavior'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Suggested Next Steps'),
        250,
        scrollable: listScrollable,
      );
      expect(find.text('Suggested Next Steps'), findsOneWidget);
      // Watch-outs hidden cleanly when empty.
      expect(find.text('Careful With'), findsNothing);

      // Switching cadence to Monthly shows empty state with Generate CTA.
      await tester.tap(find.text('Monthly'));
      await tester.pumpAndSettle();
      expect(find.text('No monthly analysis yet'), findsOneWidget);
      expect(find.text('Generate Analysis'), findsOneWidget);

      p.dispose();
    });
  }
}
