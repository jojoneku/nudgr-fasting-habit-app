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
import 'package:intermittent_fasting/views/widgets/hub/hub_coach_line.dart';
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
  testWidgets(
      'HubCoachLine renders financial brief card and opens AiAnalysisScreen',
      (tester) async {
    final storage = MockStorageService();
    final ledger = _FakeLedgerPresenter();
    final budget = _FakeBudgetPresenter();
    final bills = MockBillsReceivablesPresenter();

    final weekly = AiFinancialAnalysis(
      cadence: SummaryCadence.weekly,
      periodKey: '2026-W53',
      generatedAt: DateTime(2027, 1, 4, 5, 0),
      source: AnalysisSource.onDevice,
      facts: FinancialPeriodFacts(
        cadence: SummaryCadence.weekly,
        periodKey: '2026-W53',
        periodLabel: 'Dec 28 – Jan 3',
        periodStart: DateTime(2026, 12, 28),
        periodEnd: DateTime(2027, 1, 3),
        comparisonLabel: 'vs prior week',
        transactionCount: 3,
        spendingTxCount: 3,
        incomeTxCount: 0,
        activeDays: 2,
        totalDays: 7,
        hasPriorPeriodData: true,
        isQuietPeriod: false,
        totalSpent: 1200,
        totalIncome: 0,
        netCashFlow: -1200,
        savingsContribution: 0,
        dailyAvgSpend: 171,
        priorSpent: 1500,
        spentDeltaAmount: -300,
        spentDeltaPct: -20,
      ),
      narrative: const AiFinancialNarrative(
        headline: 'Spent ₱1,200 across 3 transactions',
        executiveSummary: 'Down 20% compared to last week — great pacing.',
        sentiment: AnalysisSentiment.positive,
      ),
    );

    when(storage.loadFinancialAnalyses()).thenAnswer((_) async => [weekly]);
    when(storage.saveFinancialAnalyses(any)).thenAnswer((_) async {});
    when(storage.loadSummaryEnginePref()).thenAnswer((_) async => null);
    when(storage.loadSummaryBatchEnabled()).thenAnswer((_) async => true);
    when(storage.loadSummaryBatchHour()).thenAnswer((_) async => 5);
    when(storage.loadSummaryBatchMinute()).thenAnswer((_) async => 0);

    when(bills.allBills).thenReturn(const []);

    final p = FinancialAnalysisPresenter(
      storage: storage,
      ledger: ledger,
      budget: budget,
      bills: bills,
      clock: () => DateTime(2027, 1, 4, 8, 0),
    );
    await p.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: HubCoachLine(financialAnalysis: p),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('WEEKLY REVIEW'), findsOneWidget);
    expect(find.textContaining('Down 20%'), findsOneWidget);
    expect(find.text('↓ 20%'), findsOneWidget);

    await tester.tap(find.text('WEEKLY REVIEW'));
    await tester.pumpAndSettle();

    expect(find.byType(AiAnalysisScreen), findsOneWidget);
    p.dispose();
  });
}
