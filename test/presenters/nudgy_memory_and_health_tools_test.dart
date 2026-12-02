import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/ai_tool.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/notification_preferences.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/presenters/finance_actions_executor.dart';
import 'package:intermittent_fasting/presenters/finance_tool_executor.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:mockito/mockito.dart';

import '../mocks.mocks.dart';

class _FakeMemorySink implements AdvisorMemorySink {
  final List<String> goals = [];
  final List<String> facts = [];
  String? riskTolerance;

  @override
  void saveGoal(String goal) => goals.add(goal);

  @override
  void saveFact(String fact) => facts.add(fact);

  @override
  void saveRiskTolerance(String value) => riskTolerance = value;
}

class _FakeHealthBridge implements HealthCoachBridge {
  _FakeHealthBridge({
    this.summary = 'Fasting: 14h / 16h · Streak: 5d · Weight: 72.0 kg',
    this.fasting = false,
  });

  String summary;
  bool fasting;
  final List<int?> startedGoalHours = [];
  int endFastCalls = 0;
  final List<({double weightKg, DateTime? date, String? note})> loggedWeights =
      [];

  @override
  String readHealthSummary() => summary;

  @override
  bool get isFasting => fasting;

  @override
  Future<String> startFast({int? goalHours}) async {
    startedGoalHours.add(goalHours);
    fasting = true;
    return 'Started ${goalHours ?? 16}h fast.';
  }

  @override
  Future<String> endFast() async {
    endFastCalls++;
    fasting = false;
    return 'Ended fast and logged session.';
  }

  @override
  Future<String> logWeight({
    required double weightKg,
    DateTime? date,
    String? note,
  }) async {
    loggedWeights.add((weightKg: weightKg, date: date, note: note));
    return 'Logged weight ${weightKg.toStringAsFixed(1)} kg.';
  }
}

FinancialAccount _acc(String id, String name) => FinancialAccount(
      id: id,
      name: name,
      category: AccountCategory.bank,
      balance: 5000,
      colorHex: '#FFFFFF',
      icon: 'wallet',
    );

FinanceCategory _cat(String id, String name) => FinanceCategory(
      id: id,
      name: name,
      type: CategoryType.expense,
      icon: 'tag',
      colorHex: '#FFFFFF',
    );

AiToolCall _call(String id, String name,
        [Map<String, Object?> input = const {}]) =>
    AiToolCall(id: id, name: name, input: input);

void main() {
  late MockBillsReceivablesPresenter bills;

  setUp(() {
    bills = MockBillsReceivablesPresenter();
    when(bills.selectedMonth).thenReturn('2026-10');
    when(bills.allBills).thenReturn([]);
    when(bills.allReceivables).thenReturn([]);
    when(bills.allBudgetedExpenses).thenReturn([]);
  });

  Future<LedgerPresenter> buildLedger() async {
    final storage = MockStorageService();
    final stats = MockStatsPresenter();
    when(storage.loadNotificationPreferences())
        .thenAnswer((_) async => NotificationPreferences.defaults());
    when(storage.loadAccounts()).thenAnswer((_) async => [
          _acc('gcash', 'GCash'),
          _acc('bpi', 'BPI Savings'),
        ]);
    when(storage.loadFinanceCategories()).thenAnswer((_) async => [
          _cat('food', 'Food & Dining'),
          _cat('transpo', 'Transport'),
        ]);
    when(storage.loadTransactions()).thenAnswer((_) async => []);
    when(storage.loadInstallments()).thenAnswer((_) async => []);
    when(storage.loadFinanceDictionary()).thenAnswer((_) async => []);
    when(storage.saveTransactions(any)).thenAnswer((_) async {});
    when(storage.saveAccounts(any)).thenAnswer((_) async {});
    when(storage.saveFinanceDictionary(any)).thenAnswer((_) async {});
    when(stats.addXp(any)).thenAnswer((_) async {});
    when(stats.stats).thenReturn(UserStats.initial());

    final ledger = LedgerPresenter(storage, stats);
    while (ledger.isLoading) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return ledger;
  }

  group('logTransactions while viewing a past day or month', () {
    test('stages and logs entries even when ledger is parked on a past day',
        () async {
      final ledger = await buildLedger();
      final pastDay = DateTime.now().subtract(const Duration(days: 3));
      ledger.setSelectedDate(pastDay);
      expect(ledger.isSelectedDateToday, isFalse);

      final executor = FinanceActionsExecutor(bills: bills, ledger: ledger);
      final pending = executor.propose(_call('tu_log', 'logTransactions', {
        'entries': [
          {
            'amount': 185,
            'description': 'Coffee & Pastry',
            'type': 'outflow',
            'account': 'GCash',
            'category': 'Food & Dining',
          },
        ],
      }));
      await Future<void>.delayed(Duration.zero);

      expect(executor.batch, isNotNull);
      expect(ledger.chatState.entries, hasLength(1));
      expect(ledger.allTransactions, isEmpty);
      // Proposing does not disturb the user's filter before approval.
      expect(ledger.selectedDate, pastDay);

      await executor.approveAll();
      final result = await pending;

      expect(result.ok, isTrue);
      expect(result.summary, contains('Logged 1 entry'));
      expect(ledger.allTransactions, hasLength(1));
      expect(ledger.allTransactions.single.description, 'Coffee & Pastry');
      // Stale single-day filter is cleared on commit so the new row is visible.
      expect(ledger.selectedDate, isNull);
    });

    test('declining on a past day leaves transactions empty and filter intact',
        () async {
      final ledger = await buildLedger();
      final pastMonthDay = DateTime(2026, 5, 12);
      ledger.setSelectedDate(pastMonthDay);

      final executor = FinanceActionsExecutor(bills: bills, ledger: ledger);
      final pending = executor.propose(_call('tu_log2', 'logTransactions', {
        'entries': [
          {
            'amount': 250,
            'description': 'Grab Ride',
            'account': 'GCash',
            'category': 'Transport',
          },
        ],
      }));
      await Future<void>.delayed(Duration.zero);

      executor.decline();
      final result = await pending;
      expect(result.ok, isFalse);
      expect(result.summary, contains('declined'));
      expect(ledger.allTransactions, isEmpty);
      expect(ledger.selectedDate, pastMonthDay);
    });
  });

  group('saveAdvisorMemory', () {
    test('fails cleanly when memorySink is null', () async {
      final executor = FinanceActionsExecutor(bills: bills);
      final res = await executor.propose(_call('m1', 'saveAdvisorMemory', {
        'kind': 'goal',
        'value': 'Build ₱100k emergency fund by December',
      }));
      expect(res.ok, isFalse);
      expect(res.summary, contains('not available'));
      expect(executor.pending, isNull);
    });

    test('validates kind, non-empty value, and 160-char ceiling', () async {
      final sink = _FakeMemorySink();
      final executor = FinanceActionsExecutor(bills: bills, memorySink: sink);

      final badKind = await executor.propose(_call('m2', 'saveAdvisorMemory', {
        'kind': 'secret',
        'value': 'Promoted to ₱45k/month',
      }));
      expect(badKind.ok, isFalse);

      final emptyVal = await executor.propose(_call('m3', 'saveAdvisorMemory', {
        'kind': 'fact',
        'value': '   ',
      }));
      expect(emptyVal.ok, isFalse);

      final tooLong = await executor.propose(_call('m4', 'saveAdvisorMemory', {
        'kind': 'fact',
        'value': 'x' * 161,
      }));
      expect(tooLong.ok, isFalse);
      expect(sink.facts, isEmpty);
    });

    test('proposes goal, fact, and riskTolerance on confirm card before saving',
        () async {
      final sink = _FakeMemorySink();
      final executor = FinanceActionsExecutor(bills: bills, memorySink: sink);

      // 1. Goal — confirm
      final goalFuture = executor.propose(_call('m_goal', 'saveAdvisorMemory', {
        'kind': 'goal',
        'value': '₱100k emergency fund by December',
      }));
      await Future<void>.delayed(Duration.zero);

      expect(executor.pending, isNotNull);
      expect(executor.pending!.title,
          'Remember goal: ₱100k emergency fund by December');
      expect(executor.pending!.confirmLabel, 'Save to Memory');
      expect(executor.pending!.tier, ProposalTier.create);
      expect(executor.pending!.isRecurring, isFalse);
      expect(sink.goals, isEmpty);

      await executor.confirm();
      final goalRes = await goalFuture;
      expect(goalRes.ok, isTrue);
      expect(sink.goals, ['₱100k emergency fund by December']);

      // 2. Fact — edit in place then confirm
      final factFuture = executor.propose(_call('m_fact', 'saveAdvisorMemory', {
        'kind': 'fact',
        'value': 'Sends ₱5k to parents every 15th',
      }));
      await Future<void>.delayed(Duration.zero);
      expect(executor.pending!.title,
          'Remember note: Sends ₱5k to parents every 15th');

      final editErr = executor
          .editAction('m_fact', {'value': 'Sends ₱6k to parents every 15th'});
      expect(editErr, isNull);
      expect(executor.pending!.title,
          'Remember note: Sends ₱6k to parents every 15th');

      await executor.confirm();
      expect((await factFuture).ok, isTrue);
      expect(sink.facts, ['Sends ₱6k to parents every 15th']);

      // 3. Risk tolerance — decline saves nothing
      final riskDeclined =
          executor.propose(_call('m_risk_no', 'saveAdvisorMemory', {
        'kind': 'riskTolerance',
        'value': 'Conservative — capital preservation first',
      }));
      await Future<void>.delayed(Duration.zero);
      expect(executor.pending!.title,
          'Set risk tolerance: Conservative — capital preservation first');
      executor.decline();
      expect((await riskDeclined).ok, isFalse);
      expect(sink.riskTolerance, isNull);

      // 4. Risk tolerance — confirm
      final riskFuture =
          executor.propose(_call('m_risk_ok', 'saveAdvisorMemory', {
        'kind': 'riskTolerance',
        'value': 'Moderate growth builder',
      }));
      await Future<void>.delayed(Duration.zero);
      await executor.confirm();
      expect((await riskFuture).ok, isTrue);
      expect(sink.riskTolerance, 'Moderate growth builder');
    });
  });

  group('health coaching tools via HealthCoachBridge', () {
    test('queryHealthStatus handles null bridge and live bridge', () async {
      final webExecutor = FinanceActionsExecutor(bills: bills);
      final webRes =
          await webExecutor.runRead(_call('h1', 'queryHealthStatus'));
      expect(webRes.ok, isFalse);
      expect(
        webRes.summary,
        'Health & fasting data is only available on the mobile app.',
      );

      final bridge = _FakeHealthBridge(
        summary: 'Fasting: active 12h/16h · Calories: 1,450 / 2,000 kcal',
      );
      final mobileExecutor =
          FinanceActionsExecutor(bills: bills, health: bridge);
      final mobileRes =
          await mobileExecutor.runRead(_call('h2', 'queryHealthStatus'));
      expect(mobileRes.ok, isTrue);
      expect(mobileRes.summary, contains('12h/16h'));
      expect(mobileRes.summary, contains('1,450 / 2,000 kcal'));
    });

    test('startFast validates state and goalHours and requires confirmation',
        () async {
      final webExecutor = FinanceActionsExecutor(bills: bills);
      expect(
        (await webExecutor.propose(_call('f0', 'startFast'))).ok,
        isFalse,
      );

      final runningBridge = _FakeHealthBridge(fasting: true);
      final runningExec =
          FinanceActionsExecutor(bills: bills, health: runningBridge);
      final alreadyRunning =
          await runningExec.propose(_call('f1', 'startFast'));
      expect(alreadyRunning.ok, isFalse);
      expect(alreadyRunning.summary, 'A fast is already running.');

      final bridge = _FakeHealthBridge(fasting: false);
      final executor = FinanceActionsExecutor(bills: bills, health: bridge);

      final outOfBounds =
          await executor.propose(_call('f2', 'startFast', {'goalHours': 8}));
      expect(outOfBounds.ok, isFalse);

      // Default 16h fast
      final pending = executor.propose(_call('f3', 'startFast'));
      await Future<void>.delayed(Duration.zero);

      expect(executor.pending, isNotNull);
      expect(executor.pending!.title, 'Start 16h fast');
      expect(executor.pending!.confirmLabel, 'Start Fast');
      expect(executor.pending!.tier, ProposalTier.create);
      expect(bridge.startedGoalHours, isEmpty);

      await executor.confirm();
      final res = await pending;
      expect(res.ok, isTrue);
      expect(bridge.startedGoalHours, [16]);
      expect(bridge.fasting, isTrue);
    });

    test('stopFast requires an active fast and uses ProposalTier.change',
        () async {
      final bridge = _FakeHealthBridge(fasting: false);
      final executor = FinanceActionsExecutor(bills: bills, health: bridge);

      final notRunning = await executor.propose(_call('s1', 'stopFast'));
      expect(notRunning.ok, isFalse);
      expect(notRunning.summary, contains('No fast is currently running'));

      bridge.fasting = true;
      final pending = executor
          .propose(_call('s2', 'stopFast', {'note': 'Post-workout refeed'}));
      await Future<void>.delayed(Duration.zero);

      expect(executor.pending, isNotNull);
      expect(executor.pending!.title, 'End current fast');
      expect(executor.pending!.confirmLabel, 'End Fast');
      expect(executor.pending!.tier, ProposalTier.change);
      expect(bridge.endFastCalls, 0);

      await executor.confirm();
      final res = await pending;
      expect(res.ok, isTrue);
      expect(bridge.endFastCalls, 1);
      expect(bridge.fasting, isFalse);
    });

    test('logWeight validates bounds/date and commits on confirmation',
        () async {
      final bridge = _FakeHealthBridge();
      final executor = FinanceActionsExecutor(bills: bills, health: bridge);

      expect(
        (await executor.propose(_call('w1', 'logWeight', {'weightKg': 10}))).ok,
        isFalse,
      );
      expect(
        (await executor.propose(_call('w2', 'logWeight', {'weightKg': 400})))
            .ok,
        isFalse,
      );
      final tomorrow = DateTime.now().add(const Duration(days: 2));
      final futureIso =
          '${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}';
      expect(
        (await executor.propose(
                _call('w3', 'logWeight', {'weightKg': 70, 'date': futureIso})))
            .ok,
        isFalse,
      );

      final pending = executor.propose(_call('w4', 'logWeight', {
        'weightKg': 72.5,
        'note': 'Morning weigh-in',
      }));
      await Future<void>.delayed(Duration.zero);

      expect(executor.pending, isNotNull);
      expect(executor.pending!.title, 'Log weight: 72.5 kg');
      expect(executor.pending!.confirmLabel, 'Log Weight');
      expect(executor.pending!.tier, ProposalTier.create);
      expect(
        executor.pending!.editable,
        containsPair(ProposalField.amount, 'weightKg'),
      );
      expect(
        executor.pending!.editable,
        containsPair(ProposalField.date, 'date'),
      );
      expect(
        executor.editAction('w4', {'weightKg': 71.8}),
        isNull,
      );
      expect(executor.pending!.title, 'Log weight: 71.8 kg');
      expect(bridge.loggedWeights, isEmpty);

      await executor.confirm();
      final res = await pending;
      expect(res.ok, isTrue);
      expect(bridge.loggedWeights, hasLength(1));
      expect(bridge.loggedWeights.single.weightKg, 71.8);
      expect(bridge.loggedWeights.single.date, isNull);
      expect(bridge.loggedWeights.single.note, 'Morning weigh-in');
    });

    test('proposeBatch combines memory, health, and ledger rows in one batch',
        () async {
      final ledger = await buildLedger();
      ledger.setSelectedDate(DateTime.now().subtract(const Duration(days: 2)));
      final sink = _FakeMemorySink();
      final bridge = _FakeHealthBridge(fasting: false);
      final executor = FinanceActionsExecutor(
        bills: bills,
        ledger: ledger,
        memorySink: sink,
        health: bridge,
      );

      final batchFuture = executor.proposeBatch([
        _call('b1', 'saveAdvisorMemory', {
          'kind': 'goal',
          'value': 'Cut takeout and hit 68 kg by December',
        }),
        _call('b2', 'startFast', {'goalHours': 18}),
        _call('b3', 'logWeight', {'weightKg': 71}),
        _call('b4', 'logTransactions', {
          'entries': [
            {
              'amount': 120,
              'description': 'Black Coffee',
              'account': 'GCash',
              'category': 'Food & Dining',
            },
          ],
        }),
      ]);
      await Future<void>.delayed(Duration.zero);

      expect(executor.openRowCount, 4);
      expect(sink.goals, isEmpty);
      expect(bridge.startedGoalHours, isEmpty);
      expect(bridge.loggedWeights, isEmpty);
      expect(ledger.allTransactions, isEmpty);

      await executor.approveAll();
      final results = await batchFuture;

      expect(results.every((r) => r.ok), isTrue);
      expect(sink.goals, ['Cut takeout and hit 68 kg by December']);
      expect(bridge.startedGoalHours, [18]);
      expect(bridge.loggedWeights.single.weightKg, 71);
      expect(ledger.allTransactions, hasLength(1));
    });
  });
}
