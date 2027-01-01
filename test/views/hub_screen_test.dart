import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:intermittent_fasting/views/hub_screen.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/models/fasting_log.dart';
import 'package:intermittent_fasting/models/quest.dart';
import 'package:intermittent_fasting/presenters/hub_presenter.dart';
import '../mocks.mocks.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  late MockFastingPresenter mockFasting;
  late MockStatsPresenter mockStats;
  late MockQuestPresenter mockQuest;
  late MockHubPresenter mockHub;
  late MockSettingsPresenter mockSettings;

  setUp(() {
    mockFasting = MockFastingPresenter();
    mockStats = MockStatsPresenter();
    mockQuest = MockQuestPresenter();
    mockHub = MockHubPresenter();
    mockSettings = MockSettingsPresenter();

    when(mockFasting.isFasting).thenReturn(false);
    when(mockFasting.history).thenReturn(<FastingLog>[]);

    when(mockQuest.todayActiveQuests).thenReturn(<Quest>[]);
    when(mockQuest.todayOverdueQuests).thenReturn(<Quest>[]);
    when(mockQuest.todayCompletedQuests).thenReturn(<Quest>[]);

    when(mockStats.stats).thenReturn(UserStats.initial());

    when(mockHub.cardOrder).thenReturn(
      const [
        HubCardType.quests,
        HubCardType.treasury,
        HubCardType.weightLog,
        HubCardType.fasting,
        HubCardType.nutrition,
        HubCardType.activity,
      ],
    );
  });

  HubScreen buildHub({MockActivityPresenter? activityPresenter}) => HubScreen(
        hubPresenter: mockHub,
        settingsPresenter: mockSettings,
        fastingPresenter: mockFasting,
        statsPresenter: mockStats,
        questPresenter: mockQuest,
        activityPresenter: activityPresenter,
      );

  group('HubScreen — module cards', () {
    testWidgets('renders fasting and quests card titles', (tester) async {
      await tester.pumpWidget(_wrap(buildHub()));
      await tester.pump();

      expect(find.text('Fasting'), findsOneWidget);
      expect(find.text('Quests'), findsOneWidget);
    });

    testWidgets('null optional presenters render no content', (tester) async {
      await tester.pumpWidget(_wrap(buildHub(activityPresenter: null)));
      await tester.pump();

      // Locked cards have been replaced with SizedBox.shrink — no lock icons
      expect(find.byIcon(Icons.lock_outline), findsNothing);
    });

    testWidgets('Fasting card has no inline buttons (tap-to-navigate)',
        (tester) async {
      // Inline "Start fast"/"End fast" footers were removed; the whole card
      // is now tappable to navigate to the fasting screen for the action.
      when(mockFasting.isFasting).thenReturn(true);
      await tester.pumpWidget(_wrap(buildHub()));
      await tester.pump();
      expect(find.text('End fast'), findsNothing);
      expect(find.text('Start fast'), findsNothing);
    });

    testWidgets('Quick-jump All pages button opens launcher sheet',
        (tester) async {
      when(mockHub.cardOrder).thenReturn(const []);
      await tester.pumpWidget(_wrap(buildHub()));
      await tester.pump();

      // Empty hub card shown when all cards removed
      expect(find.text('Your Hub is empty'), findsOneWidget);

      await tester.tap(find.byTooltip('All pages'));
      await tester.pumpAndSettle();

      expect(find.text('FINANCE'), findsOneWidget);
      expect(find.text('HEALTH & RPG'), findsOneWidget);
      expect(find.text('Fasting Timer'), findsOneWidget);
      expect(find.text('Dashboard'), findsOneWidget);
    });

    testWidgets('hideHeroRings hides HubRingsHero', (tester) async {
      when(mockHub.hideHeroRings).thenReturn(true);
      await tester.pumpWidget(_wrap(buildHub()));
      await tester.pump();

      expect(find.text('Macros'), findsNothing);
      expect(find.text('Fast'), findsNothing);
    });
  });
}
