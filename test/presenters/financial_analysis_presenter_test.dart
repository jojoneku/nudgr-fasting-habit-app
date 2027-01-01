import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/ai_financial_analysis.dart';
import 'package:intermittent_fasting/models/finance/budget.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/presenters/budget_presenter.dart';
import 'package:intermittent_fasting/presenters/financial_analysis_presenter.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:mockito/mockito.dart';

import '../mocks.mocks.dart';

class _FakeLedgerPresenter extends Fake implements LedgerPresenter {
  _FakeLedgerPresenter();

  List<TransactionRecord> transactions = const [];
  List<FinanceCategory> cats = const [];
  List<FinancialAccount> accts = const [];

  @override
  List<TransactionRecord> get allTransactions => transactions;

  @override
  List<FinanceCategory> get categories => cats;

  @override
  List<FinancialAccount> get accounts => accts;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class _FakeBudgetPresenter extends Fake implements BudgetPresenter {
  List<Budget> budgets = const [];

  @override
  List<Budget> get allBudgets => budgets;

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
  late MockAiCoachService onDevice;
  late MockAiCoachService cloud;

  List<AiFinancialAnalysis> persisted = [];
  DateTime now = DateTime(2027, 1, 4, 7, 0); // Monday — weekly + daily due

  final foodCat = FinanceCategory(
    id: 'food',
    name: 'Food',
    type: CategoryType.expense,
    icon: 'food',
    colorHex: '#FF9800',
  );
  final yesterdayTx = TransactionRecord(
    id: 't1',
    date: DateTime(2027, 1, 3),
    accountId: 'bank',
    categoryId: 'food',
    amount: 500,
    type: TransactionType.outflow,
    description: 'Dinner',
    month: '2027-01',
  );

  setUp(() {
    persisted = [];
    now = DateTime(2027, 1, 4, 7, 0);

    storage = MockStorageService();
    ledger = _FakeLedgerPresenter();
    budget = _FakeBudgetPresenter();
    bills = MockBillsReceivablesPresenter();
    onDevice = MockAiCoachService();
    cloud = MockAiCoachService();

    when(storage.loadFinancialAnalyses())
        .thenAnswer((_) async => List.of(persisted));
    when(storage.saveFinancialAnalyses(any)).thenAnswer((inv) async {
      persisted =
          List.of(inv.positionalArguments[0] as List<AiFinancialAnalysis>);
    });
    when(storage.loadSummaryEnginePref()).thenAnswer((_) async => null);
    when(storage.loadSummaryBatchEnabled()).thenAnswer((_) async => true);
    when(storage.loadSummaryBatchHour()).thenAnswer((_) async => 5);
    when(storage.loadSummaryBatchMinute()).thenAnswer((_) async => 0);

    ledger.transactions = [yesterdayTx];
    ledger.cats = [foodCat];
    ledger.accts = const [];
    budget.budgets = const [];
    when(bills.allBills).thenReturn(const []);

    when(onDevice.isAvailable).thenReturn(false);
    when(cloud.isAvailable).thenReturn(false);
  });

  FinancialAnalysisPresenter build() => FinancialAnalysisPresenter(
        storage: storage,
        ledger: ledger,
        budget: budget,
        bills: bills,
        onDeviceAi: onDevice,
        cloudAi: cloud,
        clock: () => now,
      );

  test('Monday generates weekly + daily; weekly headlines Hub card', () async {
    final p = build();
    await p.load();
    await p.generateDueSummariesIfNeeded();

    expect(p.allAnalyses.length, 2);
    expect(p.hubHeadlineAnalysis?.cadence, SummaryCadence.weekly);
    expect(p.alsoReadyToday.map((a) => a.cadence), [SummaryCadence.daily]);
    expect(p.hasUnread, isTrue);

    await p.markRead(p.hubHeadlineAnalysis!.storageKey);
    expect(
      p.hubHeadlineAnalysis!.isUnread,
      isFalse,
    );
    p.dispose();
  });

  test('offline-first prefers on-device AI when grounded', () async {
    when(onDevice.isAvailable).thenReturn(true);
    when(cloud.isAvailable).thenReturn(true);
    when(onDevice.generateFinancialAnalysis(facts: anyNamed('facts')))
        .thenAnswer(
      (_) async =>
          '{"headline":"Spent ₱500 on Food","executiveSummary":"You spent ₱500 on Dinner.","sentiment":"neutral","observations":[],"watchOuts":[],"actionPlan":[]}',
    );

    final p = build();
    await p.load();
    final res = await p.generateForPeriod(SummaryCadence.daily, '2027-01-03');

    expect(res?.source, AnalysisSource.onDevice);
    verifyNever(cloud.generateFinancialAnalysis(facts: anyNamed('facts')));
    p.dispose();
  });

  test('ungrounded on-device output falls back to cloud AI', () async {
    when(onDevice.isAvailable).thenReturn(true);
    when(cloud.isAvailable).thenReturn(true);
    when(onDevice.generateFinancialAnalysis(facts: anyNamed('facts')))
        .thenAnswer(
      (_) async =>
          '{"headline":"Spent ₱99,999","executiveSummary":"Hallucinated ₱99,999.","sentiment":"alert"}',
    );
    when(cloud.generateFinancialAnalysis(facts: anyNamed('facts'))).thenAnswer(
      (_) async =>
          '{"headline":"Spent ₱500 on Food","executiveSummary":"Grounded cloud summary of ₱500.","sentiment":"neutral"}',
    );

    final p = build();
    await p.load();
    final res = await p.generateForPeriod(SummaryCadence.daily, '2027-01-03');

    expect(res?.source, AnalysisSource.cloud);
    p.dispose();
  });

  test('quiet period skips both AI tiers and returns deterministic summary',
      () async {
    ledger.transactions = const [];
    when(onDevice.isAvailable).thenReturn(true);
    when(cloud.isAvailable).thenReturn(true);

    final p = build();
    await p.load();
    final res = await p.generateForPeriod(SummaryCadence.daily, '2027-01-03');

    expect(res?.source, AnalysisSource.deterministic);
    expect(res?.facts.isQuietPeriod, isTrue);
    verifyNever(onDevice.generateFinancialAnalysis(facts: anyNamed('facts')));
    verifyNever(cloud.generateFinancialAnalysis(facts: anyNamed('facts')));
    p.dispose();
  });
}
