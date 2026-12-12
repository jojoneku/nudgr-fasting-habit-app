import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:intermittent_fasting/models/ai_coach_context.dart';
import 'package:intermittent_fasting/models/fasting_log.dart';
import 'package:intermittent_fasting/models/notification_preferences.dart';
import 'package:intermittent_fasting/models/nutrition_goals.dart';
import 'package:intermittent_fasting/models/quest.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/presenters/ai_coach_presenter.dart';
import 'package:intermittent_fasting/presenters/hub_presenter.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/services/ai_coach_service.dart';
import 'package:intermittent_fasting/views/app_theme.dart';
import 'package:intermittent_fasting/views/hub_screen.dart';
import 'package:intermittent_fasting/views/nutrition/widgets/log_composer_sheet.dart';
import 'package:intermittent_fasting/views/treasury/ledger/ledger_view.dart';
import 'package:intermittent_fasting/views/widgets/ai_chat_sheet.dart';
import 'package:intermittent_fasting/views/widgets/voice_mic_button.dart';

import '../../mocks.mocks.dart';
import '../../presenters/voice_input_presenter_test.dart'
    show FakeSpeechInputService;

void main() {
  late MockStatsPresenter stats;
  late MockAiCoachService cloud;
  late FakeSpeechInputService speech;

  setUp(() {
    stats = MockStatsPresenter();
    cloud = MockAiCoachService();
    speech = FakeSpeechInputService();
    when(stats.stats).thenReturn(UserStats.initial());
    when(cloud.isAvailable).thenReturn(true);
    when(cloud.tier).thenReturn(AiCoachTier.cloud);
    when(cloud.downloadProgress).thenReturn(null);
    when(cloud.respond(
      messages: anyNamed('messages'),
      context: anyNamed('context'),
    )).thenAnswer((_) => Stream.value('Got it!'));
  });

  Future<LedgerPresenter> buildLedger() async {
    final storage = MockStorageService();
    when(storage.loadNotificationPreferences())
        .thenAnswer((_) async => NotificationPreferences.defaults());
    when(storage.loadAccounts()).thenAnswer((_) async => []);
    when(storage.loadFinanceCategories()).thenAnswer((_) async => []);
    when(storage.loadTransactions()).thenAnswer((_) async => []);
    when(storage.loadFinanceDictionary()).thenAnswer((_) async => []);
    final ledger = LedgerPresenter(storage, stats);
    while (ledger.isLoading) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return ledger;
  }

  AiCoachPresenter buildCoach() {
    final presenter = AiCoachPresenter(stats: stats, service: cloud);
    presenter.openSession(AiCoachEntryPoint.general);
    return presenter;
  }

  testWidgets(
      'Nudgy AiChatBody: VoiceMicButton meets 44x44 touch target, populates TextField live, and allows editing before Send',
      (tester) async {
    final presenter = buildCoach();
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: AiChatBody(
          presenter: presenter,
          entryPoint: AiCoachEntryPoint.general,
          speechService: speech,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final micFinder = find.byType(VoiceMicButton);
    expect(micFinder, findsOneWidget);

    final micSize = tester.getSize(micFinder);
    expect(micSize.width, greaterThanOrEqualTo(44));
    expect(micSize.height, greaterThanOrEqualTo(44));

    await tester.tap(micFinder);
    await tester.pump();

    expect(find.text('Listening… speak now'), findsOneWidget);

    speech.emitWords('how is my fast');
    await tester.pump();

    final fieldBeforeSend = tester.widget<TextField>(find.byType(TextField));
    expect(fieldBeforeSend.controller!.text, 'how is my fast');
    expect(presenter.messages, isEmpty);

    speech.emitWords('how is my fast going today', isFinal: true);
    await tester.pump();
    expect(fieldBeforeSend.controller!.text, 'how is my fast going today');
    expect(presenter.messages, isEmpty);
  });

  testWidgets(
      'Nudgy web dock: Input bar with attach + voice mic + send does not overflow at 320px width',
      (tester) async {
    final presenter = AiCoachPresenter(stats: stats, service: cloud);
    presenter.openSession(AiCoachEntryPoint.financeAdvisor);

    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: AiChatBody(
          presenter: presenter,
          entryPoint: AiCoachEntryPoint.financeAdvisor,
          compactHeader: true,
          allowModelDownload: false,
          speechService: speech,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(VoiceMicButton), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Hub quick-log bar: VoiceMicButton dictates prompt live into quick-log TextField',
      (tester) async {
    late LedgerPresenter ledger;
    await tester.runAsync(() async {
      ledger = await buildLedger();
    });
    final nutrition = MockNutritionPresenter();
    final fasting = MockFastingPresenter();
    final quest = MockQuestPresenter();
    final hub = MockHubPresenter();
    final settings = MockSettingsPresenter();

    when(fasting.isFasting).thenReturn(false);
    when(fasting.history).thenReturn(<FastingLog>[]);
    when(quest.todayActiveQuests).thenReturn(<Quest>[]);
    when(quest.todayOverdueQuests).thenReturn(<Quest>[]);
    when(quest.todayCompletedQuests).thenReturn(<Quest>[]);
    when(hub.cardOrder).thenReturn([HubCardType.fasting]);
    when(nutrition.goals).thenReturn(NutritionGoals.initial());
    when(nutrition.isChatParsing).thenReturn(false);

    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: HubScreen(
        hubPresenter: hub,
        settingsPresenter: settings,
        fastingPresenter: fasting,
        statsPresenter: stats,
        questPresenter: quest,
        ledgerPresenter: ledger,
        nutritionPresenter: nutrition,
        speechService: speech,
      ),
    ));
    await tester.pump();

    final micFinder = find.byType(VoiceMicButton);
    expect(micFinder, findsOneWidget);

    await tester.tap(micFinder);
    await tester.pump();

    speech.emitWords('150 coffee cash', isFinal: true);
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '150 coffee cash');
  });

  testWidgets(
      'Nutrition Log a meal composer: VoiceMicButton dictates meal prompt live',
      (tester) async {
    final nutrition = MockNutritionPresenter();
    when(nutrition.goals).thenReturn(NutritionGoals.initial());
    when(nutrition.isSelectedDateToday).thenReturn(true);
    when(nutrition.selectedDate).thenReturn(DateTime(2026, 12, 12));
    when(nutrition.isEatingWindowOpen).thenReturn(true);
    when(nutrition.shouldShowAiPrompt()).thenAnswer((_) async => false);

    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: ElevatedButton(
            onPressed: () =>
                showLogComposerSheet(ctx, nutrition, speechService: speech),
            child: const Text('Open'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final micFinder = find.byType(VoiceMicButton);
    expect(micFinder, findsOneWidget);

    await tester.tap(micFinder);
    await tester.pump();

    speech.emitWords('2 cups rice and chicken adobo', isFinal: true);
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '2 cups rice and chicken adobo');
  });

  testWidgets(
      'LedgerView quick-log bar: VoiceMicButton dictates transaction prompt live',
      (tester) async {
    late LedgerPresenter ledger;
    await tester.runAsync(() async {
      ledger = await buildLedger();
    });

    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: LedgerView(
        presenter: ledger,
        speechService: speech,
      ),
    ));
    await tester.pumpAndSettle();

    final micFinder = find.byType(VoiceMicButton);
    expect(micFinder, findsOneWidget);

    await tester.tap(micFinder);
    await tester.pump();

    speech.emitWords('320 grab to office maya', isFinal: true);
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '320 grab to office maya');
  });
}
