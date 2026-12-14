import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/widget/widget_snapshot.dart';
import 'package:intermittent_fasting/presenters/stats_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_presenters.dart';
import 'package:intermittent_fasting/services/local_storage_service.dart';
import 'package:intermittent_fasting/services/widget_bridge_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeWidgetPlatformBridge implements WidgetPlatformBridge {
  final List<String> pushedJson = [];
  int clearCount = 0;
  WidgetLaunchAction? initialLaunch;
  void Function(WidgetLaunchAction)? handler;

  @override
  bool get isSupported => true;

  @override
  void setLaunchHandler(void Function(WidgetLaunchAction action)? handler) {
    this.handler = handler;
  }

  @override
  Future<WidgetLaunchAction?> takeInitialLaunch() async {
    final l = initialLaunch;
    initialLaunch = null;
    return l;
  }

  @override
  Future<bool> updateSnapshot(String json) async {
    pushedJson.add(json);
    return true;
  }

  @override
  Future<bool> clearSnapshot() async {
    clearCount++;
    return true;
  }

  @override
  Future<bool> isRequestPinSupported() async => true;

  @override
  Future<bool> requestPinWidget(String widgetType) async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FinanceWidgetSnapshot', () {
    test('empty() is signed-out with safe defaults', () {
      final map = FinanceWidgetSnapshot.empty().toJson();
      expect(map['signedIn'], false);
      expect(map['snapshotDate'], '');
      expect(map['pendingCapturesCount'], 0);
      expect(map['upcomingBillsCount'], 0);
    });

    test('toJsonString round-trips every key read by FinanceWidgetStore.kt',
        () {
      const snap = FinanceWidgetSnapshot(
        signedIn: true,
        snapshotDate: '2026-12-14',
        monthLabel: 'DEC',
        heroLabel: 'FORECASTED ENDING',
        heroValueLabel: '₱42,500.00',
        heroIsNegative: false,
        savingsRateLabel: '32% saved',
        inflowLabel: '₱65k',
        outflowLabel: '₱22.5k',
        inflowProgress: 100,
        outflowProgress: 35,
        todaySpendLabel: '₱320',
        liquidLabel: '₱85.2k',
        nextBillName: 'Meralco',
        nextBillDueLabel: 'in 2d',
        nextBillAmountLabel: '₱3.2k',
        nextBillUrgent: false,
        upcomingBillsCount: 2,
        pendingCapturesCount: 3,
      );

      final decoded = jsonDecode(snap.toJsonString()) as Map<String, dynamic>;
      expect(decoded['signedIn'], true);
      expect(decoded['snapshotDate'], '2026-12-14');
      expect(decoded['monthLabel'], 'DEC');
      expect(decoded['heroLabel'], 'FORECASTED ENDING');
      expect(decoded['heroValueLabel'], '₱42,500.00');
      expect(decoded['heroIsNegative'], false);
      expect(decoded['savingsRateLabel'], '32% saved');
      expect(decoded['inflowLabel'], '₱65k');
      expect(decoded['outflowLabel'], '₱22.5k');
      expect(decoded['inflowProgress'], 100);
      expect(decoded['outflowProgress'], 35);
      expect(decoded['todaySpendLabel'], '₱320');
      expect(decoded['liquidLabel'], '₱85.2k');
      expect(decoded['nextBillName'], 'Meralco');
      expect(decoded['nextBillDueLabel'], 'in 2d');
      expect(decoded['nextBillAmountLabel'], '₱3.2k');
      expect(decoded['nextBillUrgent'], false);
      expect(decoded['upcomingBillsCount'], 2);
      expect(decoded['pendingCapturesCount'], 3);
    });
  });

  group('WidgetLaunchAction.fromChannelPayload', () {
    test('maps every finance route constant from FinanceWidgetStore.kt', () {
      final cases = <String, WidgetRoute>{
        'finance_dashboard': WidgetRoute.financeDashboard,
        'finance_bills': WidgetRoute.financeBills,
        'finance_budget': WidgetRoute.financeBudget,
        'finance_log_expense': WidgetRoute.financeLogExpense,
        'finance_log_income': WidgetRoute.financeLogIncome,
        'finance_log_transfer': WidgetRoute.financeLogTransfer,
        'finance_scan_receipt': WidgetRoute.financeScanReceipt,
        'finance_capture_inbox': WidgetRoute.financeCaptureInbox,
        'finance_ai': WidgetRoute.financeAi,
        'finance_ai_prompt': WidgetRoute.financeAiPrompt,
      };
      for (final entry in cases.entries) {
        final action =
            WidgetLaunchAction.fromChannelPayload({'route': entry.key});
        expect(action?.route, entry.value, reason: 'Failed for ${entry.key}');
        expect(action?.prompt, isNull);
      }
    });

    test('preserves trimmed prompt for finance_ai_prompt', () {
      final action = WidgetLaunchAction.fromChannelPayload({
        'route': 'finance_ai_prompt',
        'prompt': '  How am I tracking this month?  ',
      });
      expect(action, isNotNull);
      expect(action!.route, WidgetRoute.financeAiPrompt);
      expect(action.prompt, 'How am I tracking this month?');
    });

    test('returns null for unknown route or malformed payload', () {
      expect(WidgetLaunchAction.fromChannelPayload(null), isNull);
      expect(WidgetLaunchAction.fromChannelPayload('finance_ai'), isNull);
      expect(
        WidgetLaunchAction.fromChannelPayload({'route': 'unknown_route'}),
        isNull,
      );
    });
  });

  group('WidgetBridgeService', () {
    late LocalStorageService storage;
    late StatsPresenter stats;
    late TreasuryPresenters treasury;
    late _FakeWidgetPlatformBridge platform;
    late WidgetBridgeService bridge;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      storage = LocalStorageService();
      stats = StatsPresenter(storage);
      treasury = TreasuryPresenters(storage: storage, stats: stats);
      platform = _FakeWidgetPlatformBridge();
      bridge = WidgetBridgeService(
        storage: storage,
        treasury: treasury.dashboard,
        ledger: treasury.ledger,
        bills: treasury.bills,
        captureInbox: treasury.captureInbox,
        platform: platform,
        clock: () => DateTime(2026, 12, 14, 10, 0),
      );
    });

    tearDown(() {
      bridge.detach();
      treasury.dispose();
      stats.dispose();
    });

    test('pushSnapshot writes once and deduplicates identical pushes',
        () async {
      await bridge.pushSnapshot();
      await bridge.pushSnapshot();
      expect(platform.pushedJson.length, 1);

      final decoded =
          jsonDecode(platform.pushedJson.first) as Map<String, dynamic>;
      expect(decoded['signedIn'], true);
      expect(decoded['snapshotDate'], '2026-12-14');
      expect(decoded['monthLabel'], 'DEC');
      expect(decoded['heroLabel'], 'FORECASTED ENDING');
    });

    test('uses NET WORTH hero label in the last 3 days of the month', () {
      final endOfMonthBridge = WidgetBridgeService(
        storage: storage,
        treasury: treasury.dashboard,
        ledger: treasury.ledger,
        bills: treasury.bills,
        captureInbox: treasury.captureInbox,
        platform: platform,
        clock: () => DateTime(2026, 12, 30, 10, 0),
      );
      final snap = endOfMonthBridge.buildSnapshot();
      expect(snap.heroLabel, 'NET WORTH');
    });

    test('clearForSignOut wipes native snapshot and resets dedupe cache',
        () async {
      await bridge.pushSnapshot();
      expect(platform.pushedJson.length, 1);

      await bridge.clearForSignOut();
      expect(platform.clearCount, 1);

      // Next push after sign-in must not be deduplicated away.
      await bridge.pushSnapshot();
      expect(platform.pushedJson.length, 2);
    });
  });
}
