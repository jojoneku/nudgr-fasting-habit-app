import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/hub_card_config.dart';
import '../services/storage_service.dart';
import '../utils/hub_hero_slots.dart';
import '../utils/safe_notifier.dart';
import 'activity_presenter.dart';
import 'capture_inbox_presenter.dart';
import 'fasting_presenter.dart';
import 'nutrition_presenter.dart';
import 'quest_presenter.dart';
import 'settings_presenter.dart';
import 'treasury_dashboard_presenter.dart';

enum HubCardType {
  fasting,
  nutrition,
  activity,
  treasury,
  quests,
  stats,
  weightLog,
  bodyMeasurements,
  // Opt-in finance widgets (default hidden until added or Finance First preset)
  financeNetWorth,
  financeSpending,
  financeCategories,
  financeBudget,
  financeBills,
  financeAccounts,
  financeCredit,
  financeOutlook,
  financeGoals,
  financeRecentTxns,
  financeCaptureInbox,
}

enum HubLayoutPreset {
  financeFirst,
  balanced,
  healthFocus,
}

/// The original 7 cards shown by default on a fresh Hub.
const List<HubCardType> kDefaultHubCardOrder = [
  HubCardType.quests,
  HubCardType.treasury,
  HubCardType.weightLog,
  HubCardType.fasting,
  HubCardType.nutrition,
  HubCardType.activity,
  HubCardType.stats,
];

/// Ordered cards enabled by the Finance First preset.
const List<HubCardType> kFinanceFirstPresetOrder = [
  HubCardType.financeNetWorth,
  HubCardType.financeBills,
  HubCardType.financeSpending,
  HubCardType.financeCategories,
  HubCardType.financeBudget,
  HubCardType.financeAccounts,
  HubCardType.financeCredit,
  HubCardType.financeRecentTxns,
];

/// Ordered cards enabled by the Health & Fasting preset.
const List<HubCardType> kHealthFocusPresetOrder = [
  HubCardType.fasting,
  HubCardType.nutrition,
  HubCardType.activity,
  HubCardType.weightLog,
  HubCardType.quests,
  HubCardType.stats,
];

/// Whether [type] is visible by default (before user customization).
bool isDefaultVisibleHubCard(HubCardType type) =>
    kDefaultHubCardOrder.contains(type);

/// Whether [type] belongs to the Finance widget category.
bool isFinanceHubCard(HubCardType type) => switch (type) {
      HubCardType.treasury ||
      HubCardType.financeNetWorth ||
      HubCardType.financeSpending ||
      HubCardType.financeCategories ||
      HubCardType.financeBudget ||
      HubCardType.financeBills ||
      HubCardType.financeAccounts ||
      HubCardType.financeCredit ||
      HubCardType.financeOutlook ||
      HubCardType.financeGoals ||
      HubCardType.financeRecentTxns ||
      HubCardType.financeCaptureInbox =>
        true,
      HubCardType.fasting ||
      HubCardType.nutrition ||
      HubCardType.activity ||
      HubCardType.quests ||
      HubCardType.stats ||
      HubCardType.weightLog ||
      HubCardType.bodyMeasurements =>
        false,
    };

class HubPresenter extends ChangeNotifier with SafeNotifier {
  HubPresenter({
    required StorageService storage,
    required FastingPresenter fasting,
    required QuestPresenter quests,
    required TreasuryDashboardPresenter? treasury,
    NutritionPresenter? nutrition,
    ActivityPresenter? activity,
    CaptureInboxPresenter? captureInbox,
  })  : _storage = storage,
        _fasting = fasting,
        _quests = quests,
        _treasury = treasury,
        _nutrition = nutrition,
        _activity = activity,
        _captureInbox = captureInbox {
    fasting.addListener(_onSourceChanged);
    quests.addListener(_onSourceChanged);
    treasury?.addListener(_onSourceChanged);
    nutrition?.addListener(_onSourceChanged);
    activity?.addListener(_onSourceChanged);
    captureInbox?.addListener(_onSourceChanged);
    _recompute();
    _restored = _restoreSavedState();
  }

  final StorageService _storage;
  final FastingPresenter _fasting;
  final QuestPresenter _quests;
  final TreasuryDashboardPresenter? _treasury;
  final NutritionPresenter? _nutrition;
  final ActivityPresenter? _activity;
  final CaptureInboxPresenter? _captureInbox;

  late final Future<void> _restored;

  /// Completes once the persisted card order (if any) has been applied.
  /// Exposed for tests; the UI just reacts to the notify.
  @visibleForTesting
  Future<void> get restored => _restored;

  // Body is folded into the Weight slot (rendered as a 2-up tile), so it is not
  // a standalone card in the order. Stats/Character is surfaced (de-prioritised).
  List<HubCardType> _cardOrder = List<HubCardType>.from(kDefaultHubCardOrder);
  List<HubCardType>? _manualOrder;
  bool _pendingRecompute = false;

  bool _isSmartSortEnabled = true;
  bool get isSmartSortEnabled => _isSmartSortEnabled;

  // Stored inverted so unstubbed NiceMocks default to false (rings visible).
  bool _hideHeroRings = false;
  bool get hideHeroRings => _hideHeroRings;
  bool get showHeroRings => !_hideHeroRings;

  final Map<HubCardType, HubCardConfig> _cardConfigs = {};

  Map<HubCardType, bool> _lastCompactStates = {};

  List<HubCardType> get cardOrder => _cardOrder;

  /// Active (non-hidden) cards currently shown on the Hub.
  List<HubCardType> get activeCards => List.unmodifiable(_cardOrder);

  /// All cards available for configuration (excluding body measurements which is nested).
  List<HubCardType> get allCards => HubCardType.values
      .where((t) => t != HubCardType.bodyMeasurements)
      .toList();

  /// Hidden cards available in the widget gallery to add to the Hub.
  List<HubCardType> get availableCards => allCards
      .where((t) => visibilityOf(t) == HubCardVisibility.hidden)
      .toList();

  HubCardVisibility visibilityOf(HubCardType type) =>
      _cardConfigs[type]?.visibility ??
      (isDefaultVisibleHubCard(type)
          ? HubCardVisibility.auto
          : HubCardVisibility.hidden);

  void setCardVisibility(HubCardType type, HubCardVisibility visibility) {
    if (visibilityOf(type) == visibility) return;
    _cardConfigs[type] = HubCardConfig(visibility: visibility);
    _persistConfigs();
    _recompute(forceNotify: true);
  }

  /// Adds a card from the gallery to the end of the user's active Hub stack.
  void addCard(
    HubCardType type, {
    HubCardVisibility visibility = HubCardVisibility.expanded,
  }) {
    final base = List<HubCardType>.from(_manualOrder ?? kDefaultHubCardOrder);
    base.remove(type);
    // Insert right after the last currently visible card so it appears at the bottom.
    final lastVisibleIdx =
        base.lastIndexWhere((t) => visibilityOf(t) != HubCardVisibility.hidden);
    base.insert(lastVisibleIdx + 1, type);
    _manualOrder = base;
    _cardConfigs[type] = HubCardConfig(visibility: visibility);
    _persistConfigs();
    unawaited(_storage.saveHubCardOrder(_serializableOrder(base)));
    _recompute(forceNotify: true);
  }

  /// Hides a card from the Hub (it stays accessible in the gallery and Modules menu).
  void removeCard(HubCardType type) {
    setCardVisibility(type, HubCardVisibility.hidden);
  }

  void setShowHeroRings(bool show) {
    final hide = !show;
    if (_hideHeroRings == hide) return;
    _hideHeroRings = hide;
    unawaited(_storage.saveHubShowHeroRings(show));
    safeNotify();
  }

  void setSmartSortEnabled(bool enabled) {
    if (_isSmartSortEnabled == enabled) return;
    _isSmartSortEnabled = enabled;
    unawaited(_storage.saveHubSmartSort(enabled));
    _recompute(forceNotify: true);
  }

  /// Applies a 1-tap Hub layout preset and optionally updates hero rings.
  void applyPreset(HubLayoutPreset preset, {SettingsPresenter? settings}) {
    switch (preset) {
      case HubLayoutPreset.balanced:
        resetToDefaultLayout();
        settings?.setHeroSlots(null);
        return;
      case HubLayoutPreset.financeFirst:
        _cardConfigs.clear();
        for (final type in allCards) {
          _cardConfigs[type] = HubCardConfig(
            visibility: kFinanceFirstPresetOrder.contains(type)
                ? HubCardVisibility.expanded
                : HubCardVisibility.hidden,
          );
        }
        _manualOrder = List<HubCardType>.from(kFinanceFirstPresetOrder);
        _hideHeroRings = false;
        _isSmartSortEnabled = true;
        unawaited(_storage.saveHubShowHeroRings(true));
        unawaited(_storage.saveHubSmartSort(true));
        unawaited(_storage
            .saveHubCardOrder(_manualOrder!.map((t) => t.name).toList()));
        _persistConfigs();
        settings?.setHeroSlots(kFinanceHeroSlots);
        _recompute(forceNotify: true);
      case HubLayoutPreset.healthFocus:
        _cardConfigs.clear();
        for (final type in allCards) {
          _cardConfigs[type] = HubCardConfig(
            visibility: kHealthFocusPresetOrder.contains(type)
                ? HubCardVisibility.auto
                : HubCardVisibility.hidden,
          );
        }
        _manualOrder = List<HubCardType>.from(kHealthFocusPresetOrder);
        _hideHeroRings = false;
        _isSmartSortEnabled = true;
        unawaited(_storage.saveHubShowHeroRings(true));
        unawaited(_storage.saveHubSmartSort(true));
        unawaited(_storage
            .saveHubCardOrder(_manualOrder!.map((t) => t.name).toList()));
        _persistConfigs();
        settings?.setHeroSlots(kDefaultHeroSlots);
        _recompute(forceNotify: true);
    }
  }

  void resetToDefaultLayout() {
    _cardConfigs.clear();
    _isSmartSortEnabled = true;
    _hideHeroRings = false;
    _manualOrder = null;
    unawaited(_storage.saveHubCardOrder(const []));
    unawaited(_storage.saveHubSmartSort(true));
    unawaited(_storage.saveHubShowHeroRings(true));
    unawaited(_storage.saveHubCardConfigs(const {}));
    _recompute(forceNotify: true);
  }

  /// Whether a card should render in its compact (1-row glance) form.
  bool isCompact(HubCardType type) {
    final vis = visibilityOf(type);
    if (vis == HubCardVisibility.compact) return true;
    if (vis == HubCardVisibility.expanded) return false;

    // Auto adaptation based on live activity state:
    switch (type) {
      case HubCardType.fasting:
        return !_fasting.isFasting;
      case HubCardType.nutrition:
        final cals = _nutrition?.todayCalories ?? 0;
        return cals == 0;
      case HubCardType.treasury:
        final t = _treasury;
        if (t == null) return false;
        if (t.hasBillImminent) return false;
        return t.accounts.isEmpty || t.upcomingBills.isEmpty;
      case HubCardType.quests:
        return !_quests.hasUrgentQuest;
      case HubCardType.activity:
        final steps = _activity?.todaySteps ?? 0;
        return steps == 0;
      case HubCardType.stats:
        return true;
      case HubCardType.weightLog:
      case HubCardType.bodyMeasurements:
        return false;
      case HubCardType.financeBills:
        return _treasury?.upcomingBills.isEmpty ?? false;
      case HubCardType.financeCredit:
        return _treasury?.creditAccounts.isEmpty ?? false;
      case HubCardType.financeGoals:
        return _treasury?.goalAndSavingsAccounts.isEmpty ?? false;
      case HubCardType.financeCategories:
        return !(_treasury?.hasCategorySpend ?? true);
      case HubCardType.financeBudget:
        return !(_treasury?.hasBudget ?? true);
      case HubCardType.financeCaptureInbox:
        return !(_captureInbox?.hasPending ?? false);
      case HubCardType.financeNetWorth:
      case HubCardType.financeSpending:
      case HubCardType.financeAccounts:
      case HubCardType.financeOutlook:
      case HubCardType.financeRecentTxns:
        return false;
    }
  }

  /// Called by the drag-to-reorder list. Persists the user's preferred order
  /// and uses it as the base for future auto-recomputes.
  void reorderCards(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    final list = List<HubCardType>.from(_cardOrder);
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    _cardOrder = list;

    final manual = List<HubCardType>.from(list);
    // Preserve relative order of hidden cards that were already tracked
    // (default-visible or explicitly configured), without polluting savedOrder
    // with untouched gallery widgets.
    final prior = _manualOrder ?? kDefaultHubCardOrder;
    for (final t in prior) {
      if (!manual.contains(t) && t != HubCardType.bodyMeasurements) {
        manual.add(t);
      }
    }
    for (final t in allCards) {
      if (!manual.contains(t) &&
          (isDefaultVisibleHubCard(t) || _cardConfigs.containsKey(t))) {
        manual.add(t);
      }
    }
    _manualOrder = manual;
    unawaited(_storage.saveHubCardOrder(_serializableOrder(manual)));
    safeNotify();
  }

  List<String> _serializableOrder(List<HubCardType> order) => order
      .where((t) =>
          t != HubCardType.bodyMeasurements &&
          (isDefaultVisibleHubCard(t) ||
              _cardConfigs.containsKey(t) ||
              order.contains(t)))
      .map((t) => t.name)
      .toList();

  void _persistConfigs() {
    final serialized = <String, String>{};
    for (final entry in _cardConfigs.entries) {
      serialized[entry.key.name] = entry.value.visibility.name;
    }
    unawaited(_storage.saveHubCardConfigs(serialized));
  }

  /// Load the order and configuration saved from storage.
  Future<void> _restoreSavedState() async {
    try {
      _isSmartSortEnabled = await _storage.loadHubSmartSort();
    } catch (_) {}

    try {
      _hideHeroRings = !(await _storage.loadHubShowHeroRings());
    } catch (_) {}

    try {
      final configs = await _storage.loadHubCardConfigs();
      for (final entry in configs.entries) {
        final type =
            HubCardType.values.where((t) => t.name == entry.key).firstOrNull;
        if (type != null) {
          _cardConfigs[type] = HubCardConfig(
            visibility: HubCardVisibility.fromString(entry.value),
          );
        }
      }
    } catch (_) {}

    final List<String> names;
    try {
      names = await _storage.loadHubCardOrder();
    } catch (_) {
      _recompute(forceNotify: true);
      return; // storage hiccup — keep the default order
    }
    if (names.isNotEmpty) {
      final byName = {for (final t in HubCardType.values) t.name: t};
      final restored = <HubCardType>[];
      for (final name in names) {
        final type = byName[name];
        if (type == null ||
            type == HubCardType.bodyMeasurements ||
            restored.contains(type)) {
          continue;
        }
        restored.add(type);
      }
      if (restored.isNotEmpty) {
        for (final type in kDefaultHubCardOrder) {
          if (!restored.contains(type)) restored.add(type);
        }
        for (final type in _cardConfigs.keys) {
          if (type != HubCardType.bodyMeasurements &&
              !restored.contains(type)) {
            restored.add(type);
          }
        }
        _manualOrder = restored;
      }
    }

    _recompute(forceNotify: true);
  }

  void _onSourceChanged() {
    if (_pendingRecompute || isDisposed) return;
    _pendingRecompute = true;
    Future.microtask(() {
      _pendingRecompute = false;
      if (!isDisposed) _recompute();
    });
  }

  void _recompute({bool forceNotify = false}) {
    final base = <HubCardType>[
      ...(_manualOrder ?? kDefaultHubCardOrder),
    ];
    for (final t in allCards) {
      if (!base.contains(t) && visibilityOf(t) != HubCardVisibility.hidden) {
        base.add(t);
      }
    }

    List<HubCardType> ordered;
    if (_isSmartSortEnabled) {
      final active = <HubCardType>[];
      if (_fasting.isFasting &&
          visibilityOf(HubCardType.fasting) != HubCardVisibility.hidden) {
        active.add(HubCardType.fasting);
      }
      if (_quests.hasUrgentQuest &&
          visibilityOf(HubCardType.quests) != HubCardVisibility.hidden) {
        active.add(HubCardType.quests);
      }
      if (_treasury?.hasBillImminent == true) {
        if (visibilityOf(HubCardType.financeBills) !=
            HubCardVisibility.hidden) {
          active.add(HubCardType.financeBills);
        } else if (visibilityOf(HubCardType.treasury) !=
            HubCardVisibility.hidden) {
          active.add(HubCardType.treasury);
        }
      }
      if (_captureInbox?.hasPending == true &&
          visibilityOf(HubCardType.financeCaptureInbox) !=
              HubCardVisibility.hidden) {
        active.add(HubCardType.financeCaptureInbox);
      }
      ordered = [
        ...active,
        ...base.where((t) => !active.contains(t)),
      ];
    } else {
      ordered = List<HubCardType>.from(base);
    }

    // Filter out hidden cards
    final newOrder = ordered
        .where((t) => visibilityOf(t) != HubCardVisibility.hidden)
        .toList();

    final currentCompactStates = {
      for (final type in HubCardType.values) type: isCompact(type),
    };

    final orderChanged = !_listEquals(newOrder, _cardOrder);
    final compactChanged =
        !_mapEquals(_lastCompactStates, currentCompactStates);

    if (forceNotify || orderChanged || compactChanged) {
      _cardOrder = newOrder;
      _lastCompactStates = currentCompactStates;
      safeNotify();
    }
  }

  bool _mapEquals(Map<HubCardType, bool> a, Map<HubCardType, bool> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  bool _listEquals(List<HubCardType> a, List<HubCardType> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _fasting.removeListener(_onSourceChanged);
    _quests.removeListener(_onSourceChanged);
    _treasury?.removeListener(_onSourceChanged);
    _nutrition?.removeListener(_onSourceChanged);
    _activity?.removeListener(_onSourceChanged);
    _captureInbox?.removeListener(_onSourceChanged);
    super.dispose();
  }
}
