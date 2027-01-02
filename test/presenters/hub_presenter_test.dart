import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/hub_card_config.dart';
import 'package:intermittent_fasting/presenters/hub_presenter.dart';
import 'package:mockito/mockito.dart';

import '../mocks.mocks.dart';

void main() {
  late MockStorageService storage;
  late MockFastingPresenter fasting;
  late MockQuestPresenter quests;

  // Closure-backed in-memory persistence for the saved card order.
  List<String> savedOrder = [];

  setUp(() {
    savedOrder = [];
    storage = MockStorageService();
    fasting = MockFastingPresenter();
    quests = MockQuestPresenter();

    when(fasting.isFasting).thenReturn(false);
    when(quests.hasUrgentQuest).thenReturn(false);
    when(storage.loadHubCardOrder())
        .thenAnswer((_) async => List.of(savedOrder));
    when(storage.saveHubCardOrder(any)).thenAnswer((inv) async {
      savedOrder = List.of(inv.positionalArguments[0] as List<String>);
    });
    when(storage.loadHubCardConfigs()).thenAnswer((_) async => {});
    when(storage.loadHubSmartSort()).thenAnswer((_) async => true);
  });

  HubPresenter build() => HubPresenter(
        storage: storage,
        fasting: fasting,
        quests: quests,
        treasury: null,
      );

  const defaultOrder = [
    HubCardType.quests,
    HubCardType.treasury,
    HubCardType.weightLog,
    HubCardType.fasting,
    HubCardType.nutrition,
    HubCardType.activity,
    HubCardType.stats,
  ];

  test('no saved order → default priority order', () async {
    final p = build();
    await p.restored;
    expect(p.cardOrder, defaultOrder);
    p.dispose();
  });

  test('reorderCards persists the new order to storage', () async {
    final p = build();
    await p.restored;

    // Move Quests (index 0) below Treasury (to index 2 pre-adjustment).
    p.reorderCards(0, 2);
    await pumpEventQueue();

    expect(p.cardOrder.first, HubCardType.treasury);
    expect(savedOrder, p.cardOrder.map((t) => t.name).toList());
    p.dispose();
  });

  test('saved order is restored on construction (survives restart)', () async {
    final first = build();
    await first.restored;
    first.reorderCards(0, 3); // quests → after weightLog
    await pumpEventQueue();
    final reordered = first.cardOrder;
    first.dispose();

    final second = build();
    await second.restored;
    expect(second.cardOrder, reordered);
    second.dispose();
  });

  test('unknown names are dropped and missing card types appended', () async {
    savedOrder = ['stats', 'ghostCard', 'nutrition', 'bodyMeasurements'];
    final p = build();
    await p.restored;

    expect(p.cardOrder.take(2), [HubCardType.stats, HubCardType.nutrition]);
    // Every non-body card still present exactly once.
    expect(p.cardOrder.toSet(), defaultOrder.toSet());
    expect(p.cardOrder.length, defaultOrder.length);
    p.dispose();
  });

  test('active cards are still promoted above the restored manual order',
      () async {
    savedOrder = defaultOrder.map((t) => t.name).toList();
    when(fasting.isFasting).thenReturn(true);
    final p = build();
    await p.restored;

    expect(p.cardOrder.first, HubCardType.fasting);
    // Remaining cards keep the saved relative order.
    expect(
      p.cardOrder.skip(1).toList(),
      defaultOrder.where((t) => t != HubCardType.fasting).toList(),
    );
    p.dispose();
  });

  test('storage load failure keeps the default order', () async {
    when(storage.loadHubCardOrder()).thenAnswer((_) async {
      throw Exception('disk on fire');
    });
    final p = build();
    await p.restored;
    expect(p.cardOrder, defaultOrder);
    p.dispose();
  });

  test('hidden card is excluded from cardOrder', () async {
    final p = build();
    await p.restored;
    expect(p.cardOrder.contains(HubCardType.stats), isTrue);

    p.setCardVisibility(HubCardType.stats, HubCardVisibility.hidden);
    expect(p.cardOrder.contains(HubCardType.stats), isFalse);
    expect(p.cardOrder.length, defaultOrder.length - 1);
    p.dispose();
  });

  test('smart sort disabled preserves manual order even when active', () async {
    savedOrder = defaultOrder.map((t) => t.name).toList();
    when(fasting.isFasting).thenReturn(true);
    final p = build();
    await p.restored;

    p.setSmartSortEnabled(false);
    expect(p.cardOrder.first, HubCardType.quests);
    expect(p.cardOrder, defaultOrder);
    p.dispose();
  });

  test('isCompact respects explicit compact and expanded settings', () async {
    final p = build();
    await p.restored;

    p.setCardVisibility(HubCardType.quests, HubCardVisibility.compact);
    expect(p.isCompact(HubCardType.quests), isTrue);

    p.setCardVisibility(HubCardType.quests, HubCardVisibility.expanded);
    expect(p.isCompact(HubCardType.quests), isFalse);
    p.dispose();
  });

  test('setCardVisibility notifies listeners even when card order is unchanged',
      () async {
    final p = build();
    await p.restored;

    var notifiedCount = 0;
    p.addListener(() => notifiedCount++);

    // Setting to compact keeps the same card order but changes density
    p.setCardVisibility(HubCardType.fasting, HubCardVisibility.compact);
    expect(notifiedCount, 1);
    expect(p.visibilityOf(HubCardType.fasting), HubCardVisibility.compact);

    // Setting to expanded keeps the same card order but changes density
    p.setCardVisibility(HubCardType.fasting, HubCardVisibility.expanded);
    expect(notifiedCount, 2);
    expect(p.visibilityOf(HubCardType.fasting), HubCardVisibility.expanded);

    // Setting to the same visibility does not trigger unnecessary notification
    p.setCardVisibility(HubCardType.fasting, HubCardVisibility.expanded);
    expect(notifiedCount, 2);

    // Setting back to auto notifies
    p.setCardVisibility(HubCardType.fasting, HubCardVisibility.auto);
    expect(notifiedCount, 3);
    expect(p.visibilityOf(HubCardType.fasting), HubCardVisibility.auto);

    p.dispose();
  });

  test('setSmartSortEnabled and resetToDefaultLayout notify listeners',
      () async {
    final p = build();
    await p.restored;

    var notifiedCount = 0;
    p.addListener(() => notifiedCount++);

    p.setSmartSortEnabled(false);
    expect(notifiedCount, 1);
    expect(p.isSmartSortEnabled, isFalse);

    // Same value is no-op
    p.setSmartSortEnabled(false);
    expect(notifiedCount, 1);

    p.resetToDefaultLayout();
    expect(notifiedCount, 2);
    expect(p.isSmartSortEnabled, isTrue);

    p.dispose();
  });

  test('new finance widgets default to hidden in gallery', () async {
    final p = build();
    await p.restored;

    expect(p.cardOrder.contains(HubCardType.financeNetWorth), isFalse);
    expect(p.availableCards.contains(HubCardType.financeNetWorth), isTrue);
    expect(
        p.visibilityOf(HubCardType.financeNetWorth), HubCardVisibility.hidden);
    p.dispose();
  });

  test('addCard and removeCard move cards between active Hub and gallery',
      () async {
    final p = build();
    await p.restored;

    p.addCard(HubCardType.financeSpending);
    expect(p.activeCards.contains(HubCardType.financeSpending), isTrue);
    expect(p.availableCards.contains(HubCardType.financeSpending), isFalse);

    p.removeCard(HubCardType.financeSpending);
    expect(p.activeCards.contains(HubCardType.financeSpending), isFalse);
    expect(p.availableCards.contains(HubCardType.financeSpending), isTrue);
    p.dispose();
  });

  test('applyPreset financeFirst activates finance suite and hides health',
      () async {
    final p = build();
    await p.restored;

    p.applyPreset(HubLayoutPreset.financeFirst);
    expect(p.cardOrder, kFinanceFirstPresetOrder);
    expect(p.cardOrder.contains(HubCardType.fasting), isFalse);
    expect(p.cardOrder.contains(HubCardType.nutrition), isFalse);
    expect(p.cardOrder.contains(HubCardType.treasury), isFalse);

    p.applyPreset(HubLayoutPreset.healthFocus);
    expect(p.cardOrder, kHealthFocusPresetOrder);
    expect(p.cardOrder.contains(HubCardType.financeNetWorth), isFalse);

    p.applyPreset(HubLayoutPreset.balanced);
    expect(p.cardOrder, defaultOrder);
    p.dispose();
  });

  test('setShowHeroRings toggles hideHeroRings and notifies listeners',
      () async {
    when(storage.loadHubShowHeroRings()).thenAnswer((_) async => true);
    final p = build();
    await p.restored;

    var count = 0;
    p.addListener(() => count++);

    expect(p.showHeroRings, isTrue);
    expect(p.hideHeroRings, isFalse);

    p.setShowHeroRings(false);
    expect(p.showHeroRings, isFalse);
    expect(p.hideHeroRings, isTrue);
    expect(count, 1);

    // No-op when unchanged
    p.setShowHeroRings(false);
    expect(count, 1);

    p.setShowHeroRings(true);
    expect(p.showHeroRings, isTrue);
    expect(count, 2);
    p.dispose();
  });
}
