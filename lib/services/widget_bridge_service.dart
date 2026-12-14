import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/widget/widget_snapshot.dart';
import '../presenters/bills_receivables_presenter.dart';
import '../presenters/budget_presenter.dart';
import '../presenters/capture_inbox_presenter.dart';
import '../presenters/ledger_presenter.dart';
import '../presenters/quest_presenter.dart';
import '../presenters/treasury_dashboard_presenter.dart';
import '../utils/finance_format.dart';
import 'storage_service.dart';

/// Platform channel abstraction for Android home-screen widgets.
///
/// Mirrors [CaptureBridgeService] so the bridge can be tested without platform
/// channels and safely no-ops on web / iOS.
abstract class WidgetPlatformBridge {
  bool get isSupported;

  /// Registers a callback fired when a home-screen widget launches/resumes the
  /// app with a [WidgetLaunchAction].
  void setLaunchHandler(void Function(WidgetLaunchAction action)? handler);

  /// Claims a cold-start widget launch buffered by `MainActivity.onCreate`.
  Future<WidgetLaunchAction?> takeInitialLaunch();

  /// Writes the atomic JSON snapshot to native prefs and refreshes all widgets.
  Future<bool> updateSnapshot(String json);

  /// Wipes the native snapshot and re-renders widgets in their signed-out state.
  Future<bool> clearSnapshot();

  /// True on Android 8+ launchers that support pinning a widget from in-app UI.
  Future<bool> isRequestPinSupported();

  /// Requests the launcher to pin `dashboard`, `logger`, or `ai`.
  Future<bool> requestPinWidget(String widgetType);
}

/// Android implementation over the `com.nudgr.app/widgets` MethodChannel.
class MethodChannelWidgetPlatformBridge implements WidgetPlatformBridge {
  static const MethodChannel _channel = MethodChannel('com.nudgr.app/widgets');

  MethodChannelWidgetPlatformBridge();

  @override
  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void setLaunchHandler(void Function(WidgetLaunchAction action)? handler) {
    if (!isSupported) return;
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onWidgetLaunch') {
        final action = WidgetLaunchAction.fromChannelPayload(call.arguments);
        if (action != null) handler(action);
      }
    });
  }

  Future<T?> _call<T>(String method, [Object? args]) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('WidgetPlatformBridge.$method failed: ${e.code} ${e.message}');
      return null;
    }
  }

  @override
  Future<WidgetLaunchAction?> takeInitialLaunch() async {
    final raw = await _call<Object?>('takeInitialLaunch');
    return WidgetLaunchAction.fromChannelPayload(raw);
  }

  @override
  Future<bool> updateSnapshot(String json) async =>
      await _call<bool>('updateSnapshot', json) ?? false;

  @override
  Future<bool> clearSnapshot() async =>
      await _call<bool>('clearSnapshot') ?? false;

  @override
  Future<bool> isRequestPinSupported() async =>
      await _call<bool>('isRequestPinSupported') ?? false;

  @override
  Future<bool> requestPinWidget(String widgetType) async =>
      await _call<bool>('requestPinWidget', widgetType) ?? false;
}

/// No-op bridge for web, iOS, and unit tests.
class NullWidgetPlatformBridge implements WidgetPlatformBridge {
  const NullWidgetPlatformBridge();

  @override
  bool get isSupported => false;

  @override
  void setLaunchHandler(void Function(WidgetLaunchAction action)? handler) {}

  @override
  Future<WidgetLaunchAction?> takeInitialLaunch() async => null;

  @override
  Future<bool> updateSnapshot(String json) async => false;

  @override
  Future<bool> clearSnapshot() async => false;

  @override
  Future<bool> isRequestPinSupported() async => false;

  @override
  Future<bool> requestPinWidget(String widgetType) async => false;
}

/// Bridges Finance presenters → native Android home-screen widgets.
///
/// The app is the single writer of [FinanceWidgetSnapshot]: this service
/// listens to the Treasury presenters and pushes an atomic JSON snapshot over
/// `com.nudgr.app/widgets` whenever finance state changes. Widgets render from
/// that snapshot and never touch user-scoped app storage.
class WidgetBridgeService {
  WidgetBridgeService({
    required this.storage,
    required this.treasury,
    required this.ledger,
    required this.bills,
    required this.captureInbox,
    this.budget,
    this.quests,
    WidgetPlatformBridge? platform,
    DateTime Function()? clock,
  })  : _platform = platform ?? MethodChannelWidgetPlatformBridge(),
        _clock = clock ?? DateTime.now;

  final StorageService storage;
  final TreasuryDashboardPresenter treasury;
  final LedgerPresenter ledger;
  final BillsReceivablesPresenter bills;
  final CaptureInboxPresenter captureInbox;
  final BudgetPresenter? budget;
  final QuestPresenter? quests;
  final WidgetPlatformBridge _platform;
  final DateTime Function() _clock;

  Timer? _debounce;
  bool _attached = false;
  FinanceWidgetSnapshot? _lastPushed;

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  void attach() {
    if (_attached) return;
    _attached = true;
    treasury.addListener(_schedulePush);
    ledger.addListener(_schedulePush);
    bills.addListener(_schedulePush);
    budget?.addListener(_schedulePush);
    captureInbox.addListener(_schedulePush);
  }

  void detach() {
    if (!_attached) return;
    _attached = false;
    _debounce?.cancel();
    treasury.removeListener(_schedulePush);
    ledger.removeListener(_schedulePush);
    bills.removeListener(_schedulePush);
    budget?.removeListener(_schedulePush);
    captureInbox.removeListener(_schedulePush);
  }

  void _schedulePush() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), pushSnapshot);
  }

  // ── Snapshot push ──────────────────────────────────────────────────────────

  /// Builds the current [FinanceWidgetSnapshot] and pushes it atomically if
  /// anything changed since the last push (or always when [force] is true).
  Future<void> pushSnapshot({bool force = false}) async {
    final snapshot = buildSnapshot();
    if (!force && _lastPushed == snapshot) return;
    try {
      final ok = await _platform.updateSnapshot(snapshot.toJsonString());
      if (ok) _lastPushed = snapshot;
    } catch (e) {
      _lastPushed = null;
      debugPrint('WidgetBridgeService: push failed: $e');
    }
  }

  /// Wipes the native snapshot on sign-out so a second account on a shared
  /// device never sees the previous user's finance numbers.
  Future<void> clearForSignOut() async {
    _lastPushed = null;
    await storage.saveWidgetLastUserId(null);
    await storage.saveWidgetPendingActions([]);
    try {
      await _platform.clearSnapshot();
    } catch (e) {
      debugPrint('WidgetBridgeService: clearForSignOut failed: $e');
    }
  }

  /// Pure snapshot builder exposed for unit tests and inspection.
  FinanceWidgetSnapshot buildSnapshot() {
    final now = _clock();
    final todayKey = DateFormat('yyyy-MM-dd').format(now);
    final monthLabel = DateFormat('MMM').format(now).toUpperCase();
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final monthEnd = now.day >= daysInMonth - 2;

    // Hero metric mirrors TreasuryHubCard: net worth at month-end, forecasted
    // ending balance otherwise.
    final heroValue =
        monthEnd ? treasury.netWorth : treasury.forecastedNetBalance;
    final heroLabel = monthEnd ? 'NET WORTH' : 'FORECASTED ENDING';
    final sr = treasury.savingsRate;
    final savingsRateLabel = sr != null ? '${formatPercent(sr)} saved' : '';

    // Monthly In / Out cashflow bars.
    final inflow = treasury.monthTotalInflow;
    final outflow = treasury.monthTotalOutflow;
    final maxFlow = math.max(math.max(inflow, outflow), 1.0);
    final inflowPct = ((inflow / maxFlow) * 100).round().clamp(0, 100);
    final outflowPct = ((outflow / maxFlow) * 100).round().clamp(0, 100);

    // Today's spend (hidden when zero).
    final todayOutflow = ledger.dailyOutflowMap[todayKey] ?? 0.0;
    final todaySpendLabel =
        todayOutflow > 0 ? formatPesoCompact(todayOutflow) : '';

    // Liquid balance.
    final liquid = treasury.totalLiquidCash;
    final liquidLabel = liquid != 0 ? formatPesoCompact(liquid) : '';

    // Upcoming / overdue bills (up to 3 for Upcoming Bills widget).
    final upcoming = treasury.upcomingBills;
    String nextBillName = '';
    String nextBillDueLabel = '';
    String nextBillAmountLabel = '';
    bool nextBillUrgent = false;
    final billItems = <WidgetBillSnapshot>[];
    var totalBillsDue = 0.0;
    for (final bill in upcoming) {
      totalBillsDue += bill.amount;
      if (billItems.length < 3) {
        final overdue = treasury.isBillOverdue(bill);
        final diff = bill.dueDay - now.day;
        final dueLabel = overdue
            ? 'Overdue'
            : (diff <= 0
                ? 'Due today'
                : (diff == 1 ? 'Tomorrow' : 'in ${diff}d'));
        final urgent = overdue || diff <= 1;
        billItems.add(WidgetBillSnapshot(
          name: bill.name,
          dueLabel: dueLabel,
          amountLabel: formatPesoCompact(bill.amount),
          urgent: urgent,
        ));
      }
    }
    if (billItems.isNotEmpty) {
      final first = billItems.first;
      nextBillName = first.name;
      nextBillDueLabel = first.dueLabel;
      nextBillAmountLabel = first.amountLabel;
      nextBillUrgent = first.urgent;
    }

    // Budget Pulse snapshot.
    String budgetRemainingLabel = '';
    String budgetAllocatedLabel = '';
    int budgetUsedPct = 0;
    final topBudgetCats = <WidgetBudgetCategorySnapshot>[];
    final b = budget;
    if (b != null && b.totalAllocated > 0) {
      final rem = b.totalRemaining;
      budgetRemainingLabel = rem >= 0
          ? '${formatPesoCompact(rem)} left'
          : '${formatPesoCompact(rem.abs())} over';
      budgetAllocatedLabel = formatPesoCompact(b.totalAllocated);
      budgetUsedPct = (b.percentUsed * 100).round().clamp(0, 100);

      final allocatedRows = b.budgetRows.where((r) => r.allocated > 0).toList()
        ..sort((a, c) => c.progress.compareTo(a.progress));
      for (final row in allocatedRows.take(2)) {
        final leftText = row.remaining >= 0
            ? '${formatPesoCompact(row.remaining)} left'
            : '${formatPesoCompact(row.remaining.abs())} over';
        topBudgetCats.add(WidgetBudgetCategorySnapshot(
          name: row.name,
          leftLabel: leftText,
        ));
      }
    }

    // Accounts & Balances snapshot (top 4 liquid accounts by balance, then credit).
    final liquidSorted = [...treasury.liquidAccounts]
      ..sort((a, c) => c.balance.compareTo(a.balance));
    final creditSorted = [...treasury.creditAccounts]
      ..sort((a, c) => c.balance.compareTo(a.balance));
    final topAccounts = <WidgetAccountSnapshot>[];
    for (final acct in [...liquidSorted, ...creditSorted].take(4)) {
      topAccounts.add(WidgetAccountSnapshot(
        name: acct.name,
        balanceLabel: formatPesoCompact(acct.balance),
      ));
    }

    return FinanceWidgetSnapshot(
      signedIn: true,
      snapshotDate: todayKey,
      monthLabel: monthLabel,
      heroLabel: heroLabel,
      heroValueLabel: formatPeso(heroValue),
      heroIsNegative: heroValue < 0,
      savingsRateLabel: savingsRateLabel,
      inflowLabel: formatPesoCompact(inflow),
      outflowLabel: formatPesoCompact(outflow),
      inflowProgress: inflowPct,
      outflowProgress: outflowPct,
      todaySpendLabel: todaySpendLabel,
      liquidLabel: liquidLabel,
      nextBillName: nextBillName,
      nextBillDueLabel: nextBillDueLabel,
      nextBillAmountLabel: nextBillAmountLabel,
      nextBillUrgent: nextBillUrgent,
      upcomingBillsCount: upcoming.length,
      pendingCapturesCount: captureInbox.pendingCount,
      billsTotalDueLabel:
          totalBillsDue > 0 ? formatPesoCompact(totalBillsDue) : '',
      upcomingBills: billItems,
      budgetRemainingLabel: budgetRemainingLabel,
      budgetAllocatedLabel: budgetAllocatedLabel,
      budgetUsedPct: budgetUsedPct,
      topBudgetCategories: topBudgetCats,
      topAccounts: topAccounts,
    );
  }

  // ── Pending quest notification actions + foreground refresh ────────────────

  /// Applies any queued quest notification actions (e.g. "Mark as Done" from
  /// the notification shade or alarm screen), then refreshes the finance widgets.
  Future<void> drainPendingActions() async {
    final actions = await storage.loadWidgetPendingActions();
    if (actions.isNotEmpty) {
      await storage.saveWidgetPendingActions([]);
      for (final token in actions) {
        final parts = token.split('|');
        final action = parts.isNotEmpty ? parts[0] : '';
        final ts = parts.length > 1 ? int.tryParse(parts[1]) : null;
        try {
          if (action == 'completequest') {
            final id = parts.length > 2 ? int.tryParse(parts[2]) : null;
            if (id != null && quests != null) {
              await quests!.markQuestDone(
                id,
                on: ts != null ? DateTime.fromMillisecondsSinceEpoch(ts) : null,
              );
            }
          }
        } catch (e) {
          debugPrint('WidgetBridgeService: drain "$action" failed: $e');
        }
      }
    }
    await pushSnapshot();
  }

  // ── Pinning helpers ────────────────────────────────────────────────────────

  Future<bool> isRequestPinSupported() => _platform.isRequestPinSupported();

  Future<bool> requestPinWidget(String widgetType) =>
      _platform.requestPinWidget(widgetType);
}
