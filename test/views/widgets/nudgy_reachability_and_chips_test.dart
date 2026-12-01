import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:intermittent_fasting/models/advisor_event.dart';
import 'package:intermittent_fasting/models/advisor_reply.dart';
import 'package:intermittent_fasting/models/ai_coach_context.dart';
import 'package:intermittent_fasting/models/ai_tool.dart';
import 'package:intermittent_fasting/models/insight.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/presenters/ai_coach_presenter.dart';
import 'package:intermittent_fasting/presenters/fasting_presenter.dart';
import 'package:intermittent_fasting/presenters/insights_presenter.dart';
import 'package:intermittent_fasting/presenters/quest_presenter.dart';
import 'package:intermittent_fasting/presenters/stats_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_presenters.dart';
import 'package:intermittent_fasting/services/ai_coach_service.dart';
import 'package:intermittent_fasting/services/image_compressor.dart';
import 'package:intermittent_fasting/services/local_storage_service.dart';
import 'package:intermittent_fasting/views/app_theme.dart';
import 'package:intermittent_fasting/views/treasury/treasury_module_view.dart';
import 'package:intermittent_fasting/views/widgets/ai_chat_sheet.dart';
import 'package:intermittent_fasting/views/widgets/hub/daily_brief_sheet.dart';

import '../../mocks.mocks.dart';

class _NoopImageCompressor extends ImageCompressor {
  const _NoopImageCompressor();
  @override
  Future<Uint8List> compressForUpload(Uint8List bytes) async => bytes;
}

void main() {
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  AiCoachPresenter buildAdvisorPresenter({
    required MockAiCoachService cloud,
    TreasuryPresenters? treasury,
    FastingPresenter? fasting,
    LocalStorageService? storage,
  }) {
    final stats = MockStatsPresenter();
    when(stats.stats).thenReturn(UserStats.initial());
    when(cloud.isAvailable).thenReturn(true);
    when(cloud.tier).thenReturn(AiCoachTier.cloud);
    when(
      cloud.adviseFinance(
        messages: anyNamed('messages'),
        context: anyNamed('context'),
        profile: anyNamed('profile'),
        historical: anyNamed('historical'),
        tools: anyNamed('tools'),
        route: anyNamed('route'),
      ),
    ).thenAnswer(
      (_) => Stream.fromIterable([
        const AdvisorEvent.start(),
        const AdvisorEvent.delta('All set!'),
        const AdvisorEvent.end(
          AdvisorReply(
            text: 'All set!',
            truncated: false,
            toolCalls: [],
            assistantContent: [],
          ),
        ),
      ]),
    );

    return AiCoachPresenter(
      stats: stats,
      fasting: fasting,
      service: cloud,
      treasury: treasury?.dashboard,
      budget: treasury?.budget,
      installments: treasury?.installments,
      history: treasury?.history,
      ledger: treasury?.ledger,
      storage: storage,
      toolExecutor: treasury?.financeActions,
      imageCompressor: const _NoopImageCompressor(),
    )..openSession(AiCoachEntryPoint.financeAdvisor);
  }

  group('AiChatBody empty state & staged image chips', () {
    for (final mode in [
      ('dark', buildDarkTheme),
      ('light', buildLightTheme),
    ]) {
      testWidgets('renders starter chips >=44px and sends prompt (${mode.$1})',
          (tester) async {
        final cloud = MockAiCoachService();
        final presenter = buildAdvisorPresenter(cloud: cloud);
        addTearDown(presenter.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: mode.$2(),
            home: Scaffold(
              body: SizedBox(
                height: 640,
                child: AiChatBody(
                  presenter: presenter,
                  entryPoint: AiCoachEntryPoint.financeAdvisor,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('What can I safely spend today?'), findsOneWidget);
        final chipFinder = find.ancestor(
          of: find.text('What can I safely spend today?'),
          matching: find.byType(ActionChip),
        );
        expect(tester.getSize(chipFinder).height, greaterThanOrEqualTo(44));

        await tester.tap(chipFinder);
        await tester.pumpAndSettle();

        expect(presenter.messages.first.text, 'What can I safely spend today?');
        expect(presenter.messages.last.text, 'All set!');
      });
    }

    testWidgets('shows staged-image quick intent chips and sends rich caption',
        (tester) async {
      final storage = LocalStorageService();
      final stats = StatsPresenter(storage);
      final treasury = TreasuryPresenters(storage: storage, stats: stats);
      await Future.wait(treasury.loadAll());
      addTearDown(() {
        treasury.dispose();
        stats.dispose();
      });

      final cloud = MockAiCoachService();
      final presenter = buildAdvisorPresenter(cloud: cloud, treasury: treasury);
      addTearDown(presenter.dispose);

      presenter.addAttachments([Uint8List.fromList(png)]);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: Scaffold(
            body: SizedBox(
              height: 640,
              child: AiChatBody(
                presenter: presenter,
                entryPoint: AiCoachEntryPoint.financeAdvisor,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Log receipt'), findsOneWidget);
      expect(find.text('Add as bill'), findsOneWidget);
      expect(find.text('Explain this'), findsOneWidget);

      final logReceiptChip = find.ancestor(
        of: find.text('Log receipt'),
        matching: find.byType(ActionChip),
      );
      expect(tester.getSize(logReceiptChip).height, greaterThanOrEqualTo(44));

      await tester.tap(logReceiptChip);
      await tester.pumpAndSettle();

      expect(presenter.pendingImages, isEmpty);
      expect(
        presenter.messages.first.text,
        'Read this receipt and propose logging the expense.',
      );
    });
  });

  group('DailyBriefSheet Ask Nudgy CTA', () {
    testWidgets('shows Ask Nudgy CTA and invokes callback on tap',
        (tester) async {
      final storage = LocalStorageService();
      await storage.saveInsights([
        Insight(
          id: 'b1',
          kind: InsightKind.dailyBrief,
          mood: InsightMood.positive,
          text: 'Great streak momentum this week.',
          createdAt: DateTime(2026, 11, 30, 8),
          source: InsightSource.rules,
        ),
      ]);

      final stats = StatsPresenter(storage);
      final notifications = MockNotificationService();
      final fasting = FastingPresenter(
        statsPresenter: stats,
        storage: storage,
        notifications: notifications,
      );
      final quests = QuestPresenter(storage: storage, stats: stats);
      final insights = InsightsPresenter(
        storage: storage,
        fasting: fasting,
        stats: stats,
        quests: quests,
        clock: () => DateTime(2026, 11, 30, 9),
      );
      await insights.init();
      addTearDown(() {
        insights.dispose();
        quests.dispose();
        fasting.dispose();
        stats.dispose();
      });

      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: Scaffold(
            body: DailyBriefSheet(
              insights: insights,
              onAskNudgy: () => tapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cta = find.text("Ask Nudgy about today's check-in");
      expect(cta, findsOneWidget);
      await tester.tap(cta);
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });
  });

  group('TreasuryModuleView Ask Nudgy sparkle reachability', () {
    testWidgets('renders Ask Nudgy >=44x44 across Treasury tabs',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final storage = LocalStorageService();
      final stats = StatsPresenter(storage);
      final treasury = TreasuryPresenters(storage: storage, stats: stats);
      await Future.wait(treasury.loadAll());
      final cloud = MockAiCoachService();
      final coach = buildAdvisorPresenter(cloud: cloud, treasury: treasury);
      addTearDown(() {
        coach.dispose();
        treasury.dispose();
        stats.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: TreasuryModuleView(
            dashPresenter: treasury.dashboard,
            ledgerPresenter: treasury.ledger,
            billsPresenter: treasury.bills,
            budgetPresenter: treasury.budget,
            historyPresenter: treasury.history,
            installmentPresenter: treasury.installments,
            groceryCartPresenter: treasury.groceryCart,
            aiCoachPresenter: coach,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Dashboard tab (shared AppBar)
      expect(find.byTooltip('Ask Nudgy'), findsOneWidget);
      expect(
        tester.getSize(find.byTooltip('Ask Nudgy')).width,
        greaterThanOrEqualTo(44),
      );

      for (final tabLabel in ['Bills', 'Budget', 'History', 'Cart', 'Goals']) {
        await tester.tap(find.text(tabLabel));
        await tester.pumpAndSettle();
        expect(
          find.byTooltip('Ask Nudgy'),
          findsWidgets,
          reason: '$tabLabel tab should expose Ask Nudgy button',
        );
      }
    });
  });

  group('End-to-end presenter bridge wiring', () {
    test('AiCoachPresenter auto-wires memory sink and health bridge', () async {
      final storage = LocalStorageService();
      final stats = StatsPresenter(storage);
      final notifications = MockNotificationService();
      final fasting = FastingPresenter(
        statsPresenter: stats,
        storage: storage,
        notifications: notifications,
      );
      final treasury = TreasuryPresenters(storage: storage, stats: stats);
      await Future.wait(treasury.loadAll());
      final cloud = MockAiCoachService();
      final coach = buildAdvisorPresenter(
        cloud: cloud,
        treasury: treasury,
        fasting: fasting,
        storage: storage,
      );
      addTearDown(() {
        coach.dispose();
        treasury.dispose();
        fasting.dispose();
        stats.dispose();
      });

      // Read health status via FinanceActionsExecutor
      final healthRead = await treasury.financeActions.runRead(
        const AiToolCall(id: 't1', name: 'queryHealthStatus', input: {}),
      );
      expect(healthRead.ok, isTrue);
      expect(healthRead.summary, contains('Fasting: not currently fasting'));

      // Propose & confirm saving a goal to AdvisorProfile
      final batchFuture = treasury.financeActions.proposeBatch([
        const AiToolCall(
          id: 't2',
          name: 'saveAdvisorMemory',
          input: {'kind': 'goal', 'value': 'Build ₱100k emergency fund'},
        ),
      ]);
      expect(treasury.financeActions.pending?.title,
          contains('Build ₱100k emergency fund'));
      await treasury.financeActions.confirm();
      final results = await batchFuture;
      expect(results.single.ok, isTrue);
      expect(
          coach.advisorProfile.goals, contains('Build ₱100k emergency fund'));
    });
  });
}
