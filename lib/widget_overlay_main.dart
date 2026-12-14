import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'models/ai_coach_context.dart';
import 'models/finance/transaction_record.dart';
import 'models/widget/widget_snapshot.dart';
import 'presenters/ai_coach_presenter.dart';
import 'presenters/settings_presenter.dart';
import 'presenters/stats_presenter.dart';
import 'presenters/treasury_presenters.dart';
import 'services/auth_service.dart';
import 'services/cloud_ai_coach_service.dart';
import 'services/local_storage_service.dart';
import 'services/widget_bridge_service.dart';
import 'utils/app_scroll_behavior.dart';
import 'views/app_theme.dart';
import 'views/treasury/ledger/add_transaction_sheet.dart';
import 'views/treasury/shared/photo_log_sheet.dart';
import 'views/widgets/ai_chat_sheet.dart';
import 'views/widgets/system/overlays/app_bottom_sheet.dart';

/// Dedicated lightweight entrypoint for Android's translucent
/// `WidgetOverlayActivity`.
///
/// Opens ONLY the floating Quick Log, Receipt Scanner, or Ask Nudgy AI sheet
/// directly over the user's home screen wallpaper — without booting the full
/// Hub, Health Connect, or Food DB, and without cluttering Recent Apps.
@pragma('vm:entry-point')
Future<void> widgetOverlayMain() async {
  WidgetsFlutterBinding.ensureInitialized();

  final storage = LocalStorageService();
  final settings = SettingsPresenter(storage);

  // Scope storage immediately from the cached userId so local finance data
  // loads without waiting on network / Supabase initialization.
  final lastUserId = await storage.loadWidgetLastUserId();
  if (lastUserId != null && lastUserId.isNotEmpty) {
    await storage.setUserId(lastUserId);
  }
  await settings.init();

  final auth = AuthService();
  final cloudAi = CloudAiCoachService(
    tokenProvider: () => auth.currentAccessToken,
  )..enabled = settings.useCloudAi;

  final stats = StatsPresenter(storage);
  final treasury = TreasuryPresenters(
    storage: storage,
    stats: stats,
    cloudAi: cloudAi,
  );
  final aiCoach = AiCoachPresenter(
    stats: stats,
    service: cloudAi,
    cloudFallback: cloudAi,
    treasury: treasury.dashboard,
    budget: treasury.budget,
    installments: treasury.installments,
    history: treasury.history,
    ledger: treasury.ledger,
    storage: storage,
    toolExecutor: treasury.financeActions,
    telemetry: cloudAi,
  );
  final widgetBridge = WidgetBridgeService(
    storage: storage,
    treasury: treasury.dashboard,
    ledger: treasury.ledger,
    bills: treasury.bills,
    budget: treasury.budget,
    captureInbox: treasury.captureInbox,
  )..attach();

  final authReady = () async {
    try {
      await dotenv.load(fileName: '.env');
    } catch (_) {}
    try {
      await auth.init();
      // Once Supabase restores the session, re-open the advisor session so
      // Cloud Nudgy becomes ready immediately without needing a local model.
      if (auth.currentAccessToken != null) {
        aiCoach.openSession(AiCoachEntryPoint.financeAdvisor);
      }
    } catch (e) {
      debugPrint('widgetOverlayMain: auth init skipped: $e');
    }
  }();

  // Render the floating sheet immediately; load local presenters and restore
  // Supabase auth session in the background so Quick Log feels instant.
  runApp(
    _WidgetOverlayApp(
      settings: settings,
      treasury: treasury,
      aiCoach: aiCoach,
      widgetBridge: widgetBridge,
      authReady: authReady,
    ),
  );

  unawaited(Future.wait([
    stats.loadStats(),
    ...treasury.loadAll(),
  ].map((f) => f.catchError((Object e) {
        debugPrint('widgetOverlayMain: load failed: $e');
      }))));
}

class _WidgetOverlayApp extends StatefulWidget {
  const _WidgetOverlayApp({
    required this.settings,
    required this.treasury,
    required this.aiCoach,
    required this.widgetBridge,
    required this.authReady,
  });

  final SettingsPresenter settings;
  final TreasuryPresenters treasury;
  final AiCoachPresenter aiCoach;
  final WidgetBridgeService widgetBridge;
  final Future<void> authReady;

  @override
  State<_WidgetOverlayApp> createState() => _WidgetOverlayAppState();
}

class _WidgetOverlayAppState extends State<_WidgetOverlayApp> {
  late final ThemeData _lightTheme =
      buildLightTheme().copyWith(scaffoldBackgroundColor: Colors.transparent);
  late final ThemeData _darkTheme =
      buildDarkTheme().copyWith(scaffoldBackgroundColor: Colors.transparent);

  @override
  void dispose() {
    widget.widgetBridge.detach();
    widget.aiCoach.dispose();
    widget.treasury.dispose();
    widget.settings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Nudgr Overlay',
        color: Colors.transparent,
        scrollBehavior: const AppScrollBehavior(),
        theme: _lightTheme,
        darkTheme: _darkTheme,
        themeMode: widget.settings.themeMode,
        home: _WidgetOverlayHost(
          treasury: widget.treasury,
          aiCoach: widget.aiCoach,
          widgetBridge: widget.widgetBridge,
          authReady: widget.authReady,
        ),
      ),
    );
  }
}

class _WidgetOverlayHost extends StatefulWidget {
  const _WidgetOverlayHost({
    required this.treasury,
    required this.aiCoach,
    required this.widgetBridge,
    required this.authReady,
  });

  final TreasuryPresenters treasury;
  final AiCoachPresenter aiCoach;
  final WidgetBridgeService widgetBridge;
  final Future<void> authReady;

  @override
  State<_WidgetOverlayHost> createState() => _WidgetOverlayHostState();
}

class _WidgetOverlayHostState extends State<_WidgetOverlayHost> {
  static const MethodChannel _channel =
      MethodChannel('com.nudgr.app/widget_overlay');

  bool _sheetOpen = false;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onOverlayLaunch' && mounted) {
        final action = WidgetLaunchAction.fromChannelPayload(call.arguments);
        if (action != null) {
          Navigator.of(context).popUntil((r) => r.isFirst);
          unawaited(_present(action));
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _launchInitial());
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _launchInitial() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('getLaunchPayload');
      final action = WidgetLaunchAction.fromChannelPayload(raw);
      if (action == null || !mounted) {
        await _dismiss();
        return;
      }
      await _present(action);
    } catch (e) {
      debugPrint('WidgetOverlayHost: launch failed: $e');
      await _dismiss();
    }
  }

  Future<void> _present(WidgetLaunchAction action) async {
    if (_sheetOpen || !mounted) return;
    _sheetOpen = true;
    try {
      switch (action.route) {
        case WidgetRoute.financeLogExpense:
          await _showLogSheet(TransactionType.outflow, 'Log Expense');
          break;
        case WidgetRoute.financeLogIncome:
          await _showLogSheet(TransactionType.inflow, 'Log Income');
          break;
        case WidgetRoute.financeLogTransfer:
          await _showLogSheet(TransactionType.transfer, 'Log Transfer');
          break;
        case WidgetRoute.financeScanReceipt:
          await showPhotoLogSheet(context, ledger: widget.treasury.ledger);
          break;
        case WidgetRoute.financeAi:
        case WidgetRoute.financeAiPrompt:
          // Ensure Supabase session restore has finished before opening Nudgy
          // (and before auto-sending any starter prompt chip).
          await widget.authReady;
          if (!mounted) return;
          await AiChatSheet.show(
            context,
            presenter: widget.aiCoach,
            entryPoint: AiCoachEntryPoint.financeAdvisor,
            initialPrompt: action.prompt,
          );
          break;
        default:
          break;
      }
    } finally {
      _sheetOpen = false;
      // Push any newly logged transaction straight to all 3 home-screen widgets
      // before finishing the translucent overlay Activity.
      await widget.widgetBridge.pushSnapshot();
      await _dismiss();
    }
  }

  Future<void> _showLogSheet(TransactionType type, String title) {
    return AppBottomSheet.show<void>(
      context: context,
      title: title,
      body: AddTransactionSheet(
        presenter: widget.treasury.ledger,
        initialType: type,
      ),
    );
  }

  Future<void> _dismiss() async {
    if (_dismissing) return;
    _dismissing = true;
    try {
      await _channel.invokeMethod<void>('dismissOverlay');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    // Transparent canvas so the Android home screen wallpaper remains visible
    // behind the floating bottom sheet; tapping outside dismisses cleanly.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _dismiss,
        child: const SizedBox.expand(),
      ),
    );
  }
}
