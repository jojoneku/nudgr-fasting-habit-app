import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/advisor_reply.dart';
import 'package:intermittent_fasting/models/advisor_route.dart';
import 'package:intermittent_fasting/models/ai_coach_context.dart';
import 'package:intermittent_fasting/models/ai_tool.dart';
import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/budget.dart';
import 'package:intermittent_fasting/models/finance/extracted_entry.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/finance_parse_result.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/receivable.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/models/notification_preferences.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/presenters/ai_coach_presenter.dart';
import 'package:intermittent_fasting/presenters/budget_presenter.dart';
import 'package:intermittent_fasting/presenters/finance_tool_executor.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/services/ai_coach_service.dart';
import 'package:intermittent_fasting/services/image_compressor.dart';
import 'package:intermittent_fasting/services/local_storage_service.dart';
import 'package:intermittent_fasting/services/message_router.dart';
import 'package:intermittent_fasting/utils/finance_entry_extraction.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks.mocks.dart';
import '../support/advisor_events.dart';
import '../support/proposal_fakes.dart';

class _PassthroughCompressor implements ImageCompressor {
  @override
  Future<Uint8List> compressForUpload(Uint8List bytes) async => bytes;
  @override
  Future<Uint8List> makeThumbnail(Uint8List bytes) async => bytes;
}

class _ExtractorOnly implements AiCoachService {
  _ExtractorOnly(this.result);

  @override
  bool get supportsVision => false;

  final ExtractionResult? result;
  final List<String> messages = [];

  @override
  AiCoachTier get tier => AiCoachTier.cloud;

  @override
  bool get isAvailable => true;

  @override
  Future<ExtractionResult?> extractFinanceEntries({
    required String message,
    required List<FinanceCategory> categories,
    required List<FinancialAccount> accounts,
    required Map<String, String> learnedMappings,
    required String Function(String categoryId) categoryNameFor,
    DateTime? now,
  }) async {
    messages.add(message);
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ImmediateExecutor
    with ProposeBatchOneByOne
    implements FinanceToolExecutor {
  @override
  Future<AiToolResult> runRead(AiToolCall call) async =>
      AiToolResult(toolUseId: call.id, ok: true, summary: 'ok');

  @override
  Future<AiToolResult> propose(AiToolCall call) async =>
      AiToolResult(toolUseId: call.id, ok: true, summary: 'ok');
}

FinancialAccount _acc(
  String id,
  String name, {
  AccountCategory category = AccountCategory.bank,
}) =>
    FinancialAccount(
      id: id,
      name: name,
      category: category,
      balance: 5000,
      colorHex: '#FFFFFF',
      icon: 'wallet',
    );

FinanceCategory _cat(
  String id,
  String name, {
  CategoryType type = CategoryType.expense,
}) =>
    FinanceCategory(
      id: id,
      name: name,
      type: type,
      icon: 'tag',
      colorHex: '#FFFFFF',
    );

ExtractedEntry _entry(double amount, String description) => ExtractedEntry(
      txn: ParsedTransaction(
        amount: amount,
        type: TransactionType.outflow,
        accountId: 'gcash',
        categoryId: 'food',
        description: description,
        descriptionIsClean: true,
      ),
    );

class _StubMessageRouter implements MessageRouter {
  _StubMessageRouter(this.decision, {this.imageTriage});

  MessageRouteDecision? decision;
  ImageTriageDecision? imageTriage;
  final List<String> seen = [];
  List<String> lastAccounts = const [];
  List<String> lastCategories = const [];
  int triageCalls = 0;

  @override
  Future<MessageRouteDecision?> routeMessage(
    String text, {
    List<String> accounts = const [],
    List<String> categories = const [],
  }) async {
    seen.add(text);
    lastAccounts = accounts;
    lastCategories = categories;
    return decision;
  }

  @override
  Future<ImageTriageDecision?> triageImage(
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    String? caption,
    List<String> categories = const [],
  }) async {
    triageCalls++;
    return imageTriage;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MockStatsPresenter stats;
  late MockFastingPresenter fasting;
  late MockNutritionPresenter nutrition;
  late MockTreasuryDashboardPresenter treasury;
  late MockAiCoachService advisor;
  late MockStorageService storage;
  late MockNotificationService notifications;

  final gcash = _acc('gcash', 'GCash', category: AccountCategory.ewallet);
  final maribank = _acc('maribank', 'MariBank');
  final bpiCard = _acc(
    'bpi_cc',
    'BPI Credit Card',
    category: AccountCategory.creditCard,
  );
  final mayaCard = _acc(
    'maya_cc',
    'Maya Credit Card',
    category: AccountCategory.creditCard,
  );
  final foodCat = _cat('food', 'Food & Drinks');

  setUp(() {
    stats = MockStatsPresenter();
    fasting = MockFastingPresenter();
    nutrition = MockNutritionPresenter();
    treasury = MockTreasuryDashboardPresenter();
    advisor = MockAiCoachService();
    storage = MockStorageService();
    notifications = MockNotificationService();

    when(stats.stats).thenReturn(UserStats.initial());
    when(stats.addXp(any)).thenAnswer((_) async {});
    when(fasting.isFasting).thenReturn(false);
    when(fasting.fastingGoalHours).thenReturn(16);
    when(nutrition.todayCalories).thenReturn(0);
    when(advisor.isAvailable).thenReturn(true);
    when(advisor.tier).thenReturn(AiCoachTier.cloud);

    final allAccounts = [gcash, maribank, bpiCard, mayaCard];
    when(treasury.accounts).thenReturn(allAccounts);
    when(treasury.liquidAccounts).thenReturn([gcash, maribank]);
    when(treasury.creditAccounts).thenReturn([bpiCard, mayaCard]);
    when(treasury.upcomingBills).thenReturn([
      Bill(
        id: 'b_meralco',
        name: 'Meralco',
        billType: BillType.utility,
        amount: 2500,
        dueDay: 15,
        month: '2026-08',
        categoryId: 'bills',
      ),
      Bill(
        id: 'b_cc_stmt',
        name: 'BPI Credit Card statement',
        billType: BillType.creditCard,
        amount: 5000,
        dueDay: 20,
        month: '2026-08',
        categoryId: 'bills',
      ),
    ]);
    when(treasury.outstandingReceivables).thenReturn([
      Receivable(
        id: 'r_jana',
        name: 'Jana',
        receivableType: ReceivableType.other,
        amount: 800,
        month: '2026-08',
        categoryId: '',
      ),
    ]);

    when(storage.loadNotificationPreferences())
        .thenAnswer((_) async => NotificationPreferences.defaults());
    when(storage.loadAccounts()).thenAnswer((_) async => allAccounts);
    when(storage.loadFinanceCategories()).thenAnswer((_) async => [foodCat]);
    when(storage.loadTransactions()).thenAnswer((_) async => []);
    when(storage.loadFinanceDictionary()).thenAnswer((_) async => []);
    when(storage.loadBudgets()).thenAnswer((_) async => []);
    when(storage.loadBudgetGroups()).thenAnswer((_) async => []);
    when(storage.saveTransactions(any)).thenAnswer((_) async {});
    when(storage.saveAccounts(any)).thenAnswer((_) async {});
    when(storage.saveFinanceCategories(any)).thenAnswer((_) async {});
    when(storage.saveFinanceDictionary(any)).thenAnswer((_) async {});
  });

  List<String?> stubAdvisorAndCaptureRoutes() {
    final routes = <String?>[];
    when(advisor.adviseFinance(
      messages: anyNamed('messages'),
      context: anyNamed('context'),
      profile: anyNamed('profile'),
      historical: anyNamed('historical'),
      tools: anyNamed('tools'),
      route: anyNamed('route'),
      turnHints: anyNamed('turnHints'),
    )).thenAnswer((inv) {
      routes.add(inv.namedArguments[#route] as String?);
      return advisorStreamOf(const AdvisorReply(text: 'Done.'));
    });
    return routes;
  }

  Future<LedgerPresenter> buildLedger(_ExtractorOnly extractor) async {
    final ledger = LedgerPresenter(storage, stats, cloudAi: extractor);
    while (ledger.isLoading) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return ledger;
  }

  group('AiCoachPresenter pre-router hijack protections', () {
    test(
        'routes active bills, receivables, mutations, budgets, coaching, and '
        'unfunded CC payments to Nudgy instead of LedgerPresenter', () async {
      final extractor = _ExtractorOnly(
        ExtractionResult(entries: [_entry(500, 'Should Not Run')]),
      );
      final ledger = await buildLedger(extractor);
      final routes = stubAdvisorAndCaptureRoutes();

      final presenter = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        nutrition: nutrition,
        treasury: treasury,
        ledger: ledger,
        service: advisor,
        imageCompressor: _PassthroughCompressor(),
        toolExecutor: _ImmediateExecutor(),
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      for (final prompt in [
        'I paid Meralco 2500',
        'Jana paid 800',
        'paid my BPI credit card 5000',
        'pay BPI CC 5000',
        'delete the 150 coffee log',
        'allocate 3000 to food budget',
        'weighed 72 kg today',
      ]) {
        await presenter.send(prompt);
      }

      expect(extractor.messages, isEmpty,
          reason: 'none of these tool intents should hit the ledger extractor');
      expect(ledger.chatState.entries, isEmpty);
      expect(routes, hasLength(7));
      presenter.dispose();
    });

    test('plain expense logs and funded CC fast-path still route to ledger',
        () async {
      final extractor = _ExtractorOnly(
        ExtractionResult(entries: [_entry(207, 'Lunch')]),
      );
      final ledger = await buildLedger(extractor);
      final routes = stubAdvisorAndCaptureRoutes();

      final presenter = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        nutrition: nutrition,
        treasury: treasury,
        ledger: ledger,
        service: advisor,
        imageCompressor: _PassthroughCompressor(),
        toolExecutor: _ImmediateExecutor(),
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      for (final logText in [
        '207 lunch at alturas maya credit card',
        '-500 food gcash',
        'spent 150 on coffee gcash',
        'can you add 175 maribank food?',
        'paid my BPI credit card 5000 from GCash',
      ]) {
        ledger.cancelChat();
        await presenter.send(logText);
        expect(
          ledger.chatState.entries.isNotEmpty ||
              ledger.chatState.lastStep != null,
          isTrue,
          reason: '"$logText" must reach LedgerPresenter',
        );
      }

      expect(routes, isEmpty,
          reason: 'plain expense logs should stay on LedgerPresenter');
      presenter.dispose();
    });
  });

  group('AiThinkingToggle routing & escalation', () {
    test('thinking enabled forces Sonnet on a lookup first message', () async {
      final routes = stubAdvisorAndCaptureRoutes();
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
        imageCompressor: _PassthroughCompressor(),
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      p.toggleThinking();
      expect(p.isThinkingEnabled, isTrue);

      await p.send('How much budget do I have left?');
      expect(routes, ['sonnet']);
      expect(p.conversations.single.route, AdvisorRoute.sonnet);
      p.dispose();
    });

    test('toggleThinking upgrades an active Haiku conversation to Sonnet',
        () async {
      final routes = stubAdvisorAndCaptureRoutes();
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
        imageCompressor: _PassthroughCompressor(),
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      await p.send('How much budget do I have left?');
      expect(routes, ['haiku']);
      expect(p.conversations.single.route, AdvisorRoute.haiku);

      // Turning thinking ON escalates immediately.
      p.toggleThinking();
      expect(p.isThinkingEnabled, isTrue);
      expect(p.conversations.single.route, AdvisorRoute.sonnet);

      await p.send('What about open receivables?');
      expect(routes, ['haiku', 'sonnet']);

      // Turning thinking back OFF never downgrades a Sonnet conversation.
      p.toggleThinking();
      expect(p.isThinkingEnabled, isFalse);
      expect(p.conversations.single.route, AdvisorRoute.sonnet);
      p.dispose();
    });
  });

  group('starterPrompts & imageIntentPrompts', () {
    test('financeAdvisor surfaces due-soon bill and over-budget category first',
        () async {
      SharedPreferences.setMockInitialValues({});
      final localStorage = LocalStorageService();
      await localStorage.saveBudgets([
        Budget(
          id: 'bud_food',
          categoryId: 'food',
          month: '2026-08',
          allocatedAmount: 3000,
          group: 'essentials',
          budgetType: BudgetType.monthly,
        ),
      ]);
      final budget = BudgetPresenter(localStorage, stats, null, notifications);
      await budget.load();

      when(treasury.currentMonth).thenReturn('2026-08');
      when(treasury.allCategorySpendThisMonth).thenReturn([(foodCat, 4200.0)]);

      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        treasury: treasury,
        budget: budget,
        service: advisor,
        clock: () => DateTime(2026, 8, 12),
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      final prompts = p.starterPrompts;
      expect(prompts, hasLength(4));
      expect(prompts[0], 'Mark Meralco as paid');
      expect(prompts[1], 'Why is Food & Drinks over budget?');
      expect(prompts[2], 'What can I safely spend today?');
      expect(prompts[3], 'Analyze my financial position');

      p.dispose();
      budget.dispose();
    });

    test('nextBillDueSoon respects bill.month across year/month rollovers', () {
      when(treasury.upcomingBills).thenReturn([
        Bill(
          id: 'b_feb',
          name: 'Far Future Bill',
          billType: BillType.utility,
          amount: 1200,
          dueDay: 2,
          month: '2027-02',
          categoryId: 'bills',
        ),
        Bill(
          id: 'b_jan',
          name: 'January Internet',
          billType: BillType.utility,
          amount: 1699,
          dueDay: 2,
          month: '2027-01',
          categoryId: 'bills',
        ),
      ]);

      // Dec 28, 2026: Jan 2, 2027 is 5 days away (due soon); Feb 2 is 36 days away.
      final dec28 = AiCoachPresenter(
        stats: stats,
        treasury: treasury,
        service: advisor,
        clock: () => DateTime(2026, 12, 28),
      )..openSession(AiCoachEntryPoint.financeAdvisor);
      expect(dec28.starterPrompts.first, 'Mark January Internet as paid');
      dec28.dispose();

      // Dec 1, 2026: Jan 2, 2027 is 32 days away -> not due soon.
      final dec1 = AiCoachPresenter(
        stats: stats,
        treasury: treasury,
        service: advisor,
        clock: () => DateTime(2026, 12, 1),
      )..openSession(AiCoachEntryPoint.financeAdvisor);
      expect(dec1.starterPrompts.first, 'What can I safely spend today?');
      dec1.dispose();
    });

    test('omits health tools when no health presenters are wired (Web build)',
        () async {
      List<AiTool>? capturedTools;
      when(advisor.adviseFinance(
        messages: anyNamed('messages'),
        context: anyNamed('context'),
        profile: anyNamed('profile'),
        historical: anyNamed('historical'),
        tools: anyNamed('tools'),
        route: anyNamed('route'),
      )).thenAnswer((inv) {
        capturedTools = inv.namedArguments[#tools] as List<AiTool>?;
        return advisorStreamOf(const AdvisorReply(text: 'Checked.'));
      });

      final webCoach = AiCoachPresenter(
        stats: stats,
        treasury: treasury,
        service: advisor,
        toolExecutor: _ImmediateExecutor(),
      )..openSession(AiCoachEntryPoint.financeAdvisor);
      await webCoach.send('How am I doing?');
      final webToolNames = capturedTools!.map((t) => t.name).toSet();
      expect(webToolNames, contains('saveAdvisorMemory'));
      expect(
        webToolNames.intersection({
          'queryHealthStatus',
          'startFast',
          'stopFast',
          'logWeight',
        }),
        isEmpty,
      );
      webCoach.dispose();
    });

    test('adapts starterPrompts across fasting, nutrition, stats, general', () {
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        nutrition: nutrition,
        treasury: treasury,
        service: advisor,
      );

      p.openSession(AiCoachEntryPoint.fasting);
      expect(p.starterPrompts, contains('Help me pick a fasting window today'));

      when(fasting.isFasting).thenReturn(true);
      expect(
          p.starterPrompts, contains('What fasting phase am I in right now?'));
      expect(p.starterPrompts, contains('How should I break my fast?'));

      p.openSession(AiCoachEntryPoint.nutrition);
      expect(p.starterPrompts,
          contains('How much protein do I still need today?'));
      expect(
        p.starterPrompts,
        contains('Suggest a high-protein meal for my remaining calories'),
      );

      p.openSession(AiCoachEntryPoint.stats);
      expect(
          p.starterPrompts, contains('How can I level up faster this week?'));

      p.openSession(AiCoachEntryPoint.treasury);
      expect(p.starterPrompts.length, inInclusiveRange(3, 4));

      p.openSession(AiCoachEntryPoint.general);
      expect(p.starterPrompts.length, inInclusiveRange(3, 4));

      p.dispose();
    });

    test('imageIntentPrompts returns the three staged-photo quick chips', () {
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
      );

      expect(p.imageIntentPrompts, [
        (
          label: 'Log receipt',
          prompt: 'Read this receipt and propose logging the expense.',
        ),
        (
          label: 'Add as bill',
          prompt:
              'Read this statement or bill and propose adding it to my bills.',
        ),
        (
          label: 'Explain this',
          prompt: 'What do you make of this? Break down the key numbers.',
        ),
      ]);
      p.dispose();
    });

    test(
        'decision router prevents number-trap message from hijacking to ledger',
        () async {
      final extractor = _ExtractorOnly(
        ExtractionResult(entries: [_entry(45000, 'Should Not Run')]),
      );
      final ledger = await buildLedger(extractor);
      final routes = stubAdvisorAndCaptureRoutes();
      final router = _StubMessageRouter(const MessageRouteDecision(
        route: MessageRoute.advisorSonnet,
        confidence: 0.99,
      ));

      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
        ledger: ledger,
        toolExecutor: _ImmediateExecutor(),
        messageRouter: router,
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      await p.send('my salary is 45000');

      expect(router.seen, ['my salary is 45000']);
      expect(extractor.messages, isEmpty);
      expect(routes, ['sonnet']);
      expect(p.messages.last.text, 'Done.');
      p.dispose();
    });

    test('decision router sends advisor_haiku lookups to Nudgy on haiku',
        () async {
      final extractor = _ExtractorOnly(
        ExtractionResult(entries: [_entry(5, 'Should Not Run')]),
      );
      final ledger = await buildLedger(extractor);
      final routes = stubAdvisorAndCaptureRoutes();
      final router = _StubMessageRouter(const MessageRouteDecision(
        route: MessageRoute.advisorHaiku,
        confidence: 0.99,
      ));

      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
        ledger: ledger,
        toolExecutor: _ImmediateExecutor(),
        messageRouter: router,
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      await p.send('top 5 expenses');

      expect(extractor.messages, isEmpty);
      expect(routes, ['haiku']);
      p.dispose();
    });

    test('decision router routes Taglish quick_log straight to ledger',
        () async {
      final extractor = _ExtractorOnly(
        ExtractionResult(entries: [_entry(350, 'Ramen')]),
      );
      final ledger = await buildLedger(extractor);
      final routes = stubAdvisorAndCaptureRoutes();
      final router = _StubMessageRouter(const MessageRouteDecision(
        route: MessageRoute.quickLog,
        confidence: 0.99,
      ));
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
        ledger: ledger,
        toolExecutor: _ImmediateExecutor(),
        messageRouter: router,
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      await p.send('bumili ako ng 350 ramen sa gcash');

      expect(router.seen, ['bumili ako ng 350 ramen sa gcash']);
      expect(extractor.messages, ['bumili ako ng 350 ramen sa gcash']);
      expect(routes, isEmpty);
      p.dispose();
    });

    test('null decision falls back to local regex router without error',
        () async {
      final extractor = _ExtractorOnly(
        ExtractionResult(entries: [_entry(120, 'Coffee')]),
      );
      final ledger = await buildLedger(extractor);
      final router = _StubMessageRouter(null);
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
        ledger: ledger,
        toolExecutor: _ImmediateExecutor(),
        messageRouter: router,
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      await p.send('coffee 120');

      expect(router.seen, ['coffee 120']);
      expect(extractor.messages, ['coffee 120']);
      p.dispose();
    });

    test('passes active accounts/categories and forwards turnHints to advisor',
        () async {
      final extractor = _ExtractorOnly(null);
      final ledger = await buildLedger(extractor);
      Map<String, Object?>? capturedHints;
      when(advisor.adviseFinance(
        messages: anyNamed('messages'),
        context: anyNamed('context'),
        profile: anyNamed('profile'),
        historical: anyNamed('historical'),
        tools: anyNamed('tools'),
        route: anyNamed('route'),
        turnHints: anyNamed('turnHints'),
      )).thenAnswer((inv) {
        capturedHints = inv.namedArguments[#turnHints] as Map<String, Object?>?;
        return advisorStreamOf(const AdvisorReply(text: 'Breakdown ready.'));
      });

      final router = _StubMessageRouter(const MessageRouteDecision(
        route: MessageRoute.advisorSonnet,
        confidence: 0.99,
        effort: 'high',
        responseDepth: 'detailed',
        suggestedAccount: 'BPI Credit Card',
        suggestedCategory: 'Food & Drinks',
        suggestedType: 'outflow',
      ));
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        treasury: treasury,
        service: advisor,
        ledger: ledger,
        toolExecutor: _ImmediateExecutor(),
        messageRouter: router,
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      await p.send('can I afford 30k dining on BPI CC?');

      expect(router.lastAccounts, containsAll(['GCash', 'BPI Credit Card']));
      expect(router.lastCategories, contains('Food & Drinks'));
      expect(capturedHints, {
        'effort': 'high',
        'response_depth': 'detailed',
        'suggested_account': 'BPI Credit Card',
        'suggested_category': 'Food & Drinks',
        'suggested_type': 'outflow',
      });
      p.dispose();
    });

    test('thinking mode forces high effort even when decision picks low',
        () async {
      final extractor = _ExtractorOnly(null);
      final ledger = await buildLedger(extractor);
      Map<String, Object?>? capturedHints;
      when(advisor.adviseFinance(
        messages: anyNamed('messages'),
        context: anyNamed('context'),
        profile: anyNamed('profile'),
        historical: anyNamed('historical'),
        tools: anyNamed('tools'),
        route: anyNamed('route'),
        turnHints: anyNamed('turnHints'),
      )).thenAnswer((inv) {
        capturedHints = inv.namedArguments[#turnHints] as Map<String, Object?>?;
        return advisorStreamOf(const AdvisorReply(text: 'Done.'));
      });

      final router = _StubMessageRouter(const MessageRouteDecision(
        route: MessageRoute.advisorHaiku,
        confidence: 0.99,
        effort: 'low',
        responseDepth: 'brief',
      ));
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
        ledger: ledger,
        toolExecutor: _ImmediateExecutor(),
        messageRouter: router,
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      p.toggleThinking();
      await p.send('what is my net worth?');

      expect(capturedHints?['effort'], 'high');
      expect(capturedHints?['response_depth'], 'brief');
      p.dispose();
    });

    test('attached photo runs triageImage and forwards image_kind + warning',
        () async {
      final extractor = _ExtractorOnly(null);
      final ledger = await buildLedger(extractor);
      Map<String, Object?>? capturedHints;
      when(advisor.adviseFinance(
        messages: anyNamed('messages'),
        context: anyNamed('context'),
        profile: anyNamed('profile'),
        historical: anyNamed('historical'),
        tools: anyNamed('tools'),
        route: anyNamed('route'),
        turnHints: anyNamed('turnHints'),
      )).thenAnswer((inv) {
        capturedHints = inv.namedArguments[#turnHints] as Map<String, Object?>?;
        return advisorStreamOf(const AdvisorReply(text: 'Receipt reviewed.'));
      });

      final router = _StubMessageRouter(
        null,
        imageTriage: const ImageTriageDecision(
          imageKind: 'receipt',
          confidence: 0.98,
          promptInjectionRisk: 0.91,
          isPromptInjection: true,
          suggestedCategory: 'Food & Drinks',
        ),
      );
      final p = AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: advisor,
        ledger: ledger,
        imageCompressor: _PassthroughCompressor(),
        toolExecutor: _ImmediateExecutor(),
        messageRouter: router,
      )..openSession(AiCoachEntryPoint.financeAdvisor);

      await p.send('check this', images: [
        Uint8List.fromList([1, 2, 3])
      ]);

      expect(router.triageCalls, 1);
      expect(capturedHints, {
        'image_kind': 'receipt',
        'suggested_category': 'Food & Drinks',
        'image_injection_warning': true,
      });
      p.dispose();
    });
  });
}
