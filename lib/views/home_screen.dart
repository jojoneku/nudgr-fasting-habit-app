import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/ai_financial_analysis.dart';
import '../models/widget/widget_snapshot.dart';
import '../presenters/app_lock_presenter.dart';
import '../presenters/activity_presenter.dart';
import '../presenters/ai_coach_presenter.dart';
import '../presenters/bills_receivables_presenter.dart';
import '../presenters/budget_presenter.dart';
import '../presenters/fasting_presenter.dart';
import '../presenters/capture_inbox_presenter.dart';
import '../presenters/grocery_cart_presenter.dart';
import '../presenters/insights_presenter.dart';
import '../presenters/installment_presenter.dart';
import '../presenters/ledger_presenter.dart';
import '../presenters/nutrition_presenter.dart';
import '../presenters/quest_presenter.dart';
import '../presenters/stats_presenter.dart';
import '../presenters/treasury_dashboard_presenter.dart';
import '../presenters/treasury_history_presenter.dart';
import '../presenters/treasury_presenters.dart';
import '../services/auth_service.dart';
import '../services/backup_service.dart';
import '../services/capture_bridge_service.dart';
import '../services/food_db_service.dart';
import '../services/health_service.dart';
import '../services/ai_coach_service.dart';
import '../services/cloud_ai_coach_service.dart';
import '../services/on_device_ai_coach_service.dart';
import '../services/local_storage_service.dart';
import '../services/notification_service.dart';
import '../services/realtime_sync_service.dart';
import '../services/snapshot_service.dart';
import '../services/remote_secrets_service.dart';
import '../services/sync_service.dart';
import '../services/sync_queue.dart';
import '../services/summary_batch_service.dart';
import '../services/widget_bridge_service.dart';
import '../presenters/auth_presenter.dart';
import '../presenters/onboarding_presenter.dart';
import '../presenters/settings_presenter.dart';
import '../presenters/sync_presenter.dart';
import '../presenters/hub_presenter.dart';
import '../presenters/update_presenter.dart';
import '../presenters/voice_assistant_presenter.dart';
import '../services/voice_assistant_service.dart';
import 'auth/login_view.dart';
import 'analysis/ai_analysis_screen.dart';
import 'hub_screen.dart';
import 'onboarding/onboarding_flow.dart';
import 'widgets/system/system.dart';
import 'widgets/update_prompt.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.settingsPresenter,
    this.updatePresenter,
    this.appLockPresenter,
  });

  final SettingsPresenter settingsPresenter;
  final UpdatePresenter? updatePresenter;

  /// Owned by [FastingApp] (it gates the whole app); the shell binds it to
  /// auth once the session is restored, and forwards it to Settings.
  final AppLockPresenter? appLockPresenter;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  late final AuthService _authService;
  late final LocalStorageService _storage;
  late final BackupService _backup;
  late final StatsPresenter _statsPresenter;
  late final FastingPresenter _fastingPresenter;
  late final QuestPresenter _questPresenter;
  late final FoodDbService _foodDb;
  late final OnDeviceAiCoachService _onDeviceAi;
  late final CloudAiCoachService _cloudAi;
  late final HealthService _healthService;
  late final ActivityPresenter _activityPresenter;

  /// The Treasury presenter graph. The individual fields below are views onto
  /// it, kept because the widget tree threads them around individually.
  late final TreasuryPresenters _treasury;

  late final TreasuryDashboardPresenter _treasuryPresenter;
  late final LedgerPresenter _ledgerPresenter;
  late final BillsReceivablesPresenter _billsPresenter;
  late final BudgetPresenter _budgetPresenter;
  late final TreasuryHistoryPresenter _historyPresenter;
  late final InstallmentPresenter _installmentPresenter;
  late final GroceryCartPresenter _groceryCartPresenter;
  late final CaptureInboxPresenter _captureInboxPresenter;
  late final AiCoachPresenter _aiCoachPresenter;
  late final InsightsPresenter _insightsPresenter;
  late final AuthPresenter _authPresenter;
  late final OnboardingPresenter _onboardingPresenter;
  late final VoiceAssistantPresenter _voiceAssistantPresenter;
  late HubPresenter _hubPresenter;
  SyncService? _syncService;
  SyncPresenter? _syncPresenter;
  SyncQueue? _syncQueue;
  RealtimeSyncService? _realtime;
  SnapshotService? _snapshots;
  NutritionPresenter? _nutritionPresenter;
  String? _currentUserId;
  late final WidgetPlatformBridge _widgetPlatform;
  WidgetBridgeService? _widgetBridge;
  final ValueNotifier<WidgetLaunchAction?> _deepLinkRoute = ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    _authService = AuthService();
    _storage = LocalStorageService();
    _backup = BackupService();
    _syncQueue = SyncQueue();
    _statsPresenter = StatsPresenter(_storage);
    _fastingPresenter = FastingPresenter(
      statsPresenter: _statsPresenter,
      storage: _storage,
    );
    _questPresenter = QuestPresenter(
      storage: _storage,
      stats: _statsPresenter,
    );
    _foodDb = FoodDbService();
    final remoteSecrets = RemoteSecretsService();
    _onDeviceAi = OnDeviceAiCoachService(
      tokenProvider: remoteSecrets.getHuggingFaceToken,
      loadSavedModelKey: _storage.loadOnDeviceModelId,
      saveModelKey: _storage.saveOnDeviceModelId,
    );
    _cloudAi = CloudAiCoachService(
      tokenProvider: () => _authService.currentAccessToken,
    );
    _cloudAi.enabled = widget.settingsPresenter.useCloudAi;
    widget.settingsPresenter.addListener(_onSettingsChanged);
    _healthService = HealthService();
    _activityPresenter = ActivityPresenter(
      statsPresenter: _statsPresenter,
      healthService: _healthService,
      storage: _storage,
    );
    // The whole Treasury graph, wired in one place (see TreasuryPresenters).
    // Assembling it by hand here and again in the web shell is what let the two
    // platforms drift and cross-page updates go missing.
    _treasury = TreasuryPresenters(
      storage: _storage,
      stats: _statsPresenter,
      ai: _onDeviceAi,
      cloudAi: _cloudAi,
      // Android notification capture (Plan 070). The bridge reports itself
      // unsupported off Android, so the inbox is inert there.
      captureBridge: const MethodChannelCaptureBridge(),
      summaryBatchBridge: const MethodChannelSummaryBatchBridge(),
    );
    _ledgerPresenter = _treasury.ledger;
    _treasuryPresenter = _treasury.dashboard;
    _budgetPresenter = _treasury.budget;
    _billsPresenter = _treasury.bills;
    _historyPresenter = _treasury.history;
    _installmentPresenter = _treasury.installments;
    _groceryCartPresenter = _treasury.groceryCart;
    _captureInboxPresenter = _treasury.captureInbox;
    _nutritionPresenter = NutritionPresenter(
      statsPresenter: _statsPresenter,
      fastingPresenter: _fastingPresenter,
      storage: _storage,
      foodDb: _foodDb,
      aiCoach: _onDeviceAi,
      cloudAi: _cloudAi,
    );
    _insightsPresenter = InsightsPresenter(
      storage: _storage,
      fasting: _fastingPresenter,
      stats: _statsPresenter,
      quests: _questPresenter,
      nutrition: _nutritionPresenter,
      treasury: _treasuryPresenter,
      budget: _budgetPresenter,
      activity: _activityPresenter,
      onDeviceAi: _onDeviceAi,
      cloudAi: _cloudAi,
    );
    _aiCoachPresenter = AiCoachPresenter(
      stats: _statsPresenter,
      fasting: _fastingPresenter,
      nutrition: _nutritionPresenter,
      quests: _questPresenter,
      activity: _activityPresenter,
      insights: _insightsPresenter,
      service: _onDeviceAi,
      treasury: _treasuryPresenter,
      budget: _budgetPresenter,
      installments: _installmentPresenter,
      history: _historyPresenter,
      ledger: _ledgerPresenter,
      storage: _storage,
      cloudFallback: _cloudAi,
      toolExecutor: _treasury.financeActions,
      telemetry: _cloudAi,
      settings: widget.settingsPresenter,
    );
    _aiCoachPresenter.setTier(
      widget.settingsPresenter.useCloudAi
          ? AiCoachTier.cloud
          : AiCoachTier.onDevice,
    );
    _authPresenter = AuthPresenter(
      _authService,
      onFirstSignIn: (userId) => _initSync(userId),
      onSignOut: _tearDownSync,
    );
    _hubPresenter = HubPresenter(
      storage: _storage,
      fasting: _fastingPresenter,
      quests: _questPresenter,
      treasury: _treasuryPresenter,
      nutrition: _nutritionPresenter,
      activity: _activityPresenter,
      captureInbox: _captureInboxPresenter,
    );
    _onboardingPresenter = OnboardingPresenter(
      storage: _storage,
      nutrition: _nutritionPresenter!,
      fasting: _fastingPresenter,
      quests: _questPresenter,
      notifications: NotificationService(),
      auth: _authPresenter,
    );
    _voiceAssistantPresenter = VoiceAssistantPresenter(
      service: MethodChannelVoiceAssistantService(),
      settings: widget.settingsPresenter,
    );
    WidgetsBinding.instance.addObserver(this);

    // Register the native widget deep-link listener IMMEDIATELY so warm-resume
    // taps arriving during startup are never dropped. Cold-start launches are
    // buffered in MainActivity and claimed right below.
    _widgetPlatform = MethodChannelWidgetPlatformBridge();
    _widgetPlatform.setLaunchHandler((action) {
      if (mounted) _deepLinkRoute.value = action;
    });

    NotificationService.onAnalysisNotification = (payload) {
      if (mounted) _openAnalysisFromPayload(payload);
    };
    const MethodChannel('com.nudgr.app/summary_batch')
        .setMethodCallHandler((call) async {
      if (call.method == 'onAnalysisLaunch' && call.arguments is String) {
        if (mounted) _openAnalysisFromPayload(call.arguments as String);
      }
    });

    // Run heavy I/O after the first frame so the widget tree renders first.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initialLaunch = await _widgetPlatform.takeInitialLaunch();
      if (initialLaunch != null && mounted) {
        _deepLinkRoute.value = initialLaunch;
      }
      await _foodDb.init(); // copy asset → documents dir if needed
      await _onDeviceAi.init(); // reads device specs & loads installed model
      _nutritionPresenter?.initAi(); // notifies UI when AI state changes
      _aiCoachPresenter.notifyOnDeviceReady();
      await _insightsPresenter.init(); // load persisted insights/baseline
      unawaited(_insightsPresenter
          .generateDailyBriefIfDue()); // once-per-day, off the build path

      await _syncQueue!.load(); // restore persisted queue before auth
      await _authService.init(); // init Supabase + restore session
      _authPresenter.init();
      widget.appLockPresenter
          ?.bindAuth(AppLockAuth.fromPresenter(_authPresenter));
      final onboarded = await _storage.loadOnboardingComplete();
      if (_authPresenter.isSignedIn && _authPresenter.userId != null) {
        await _initSync(_authPresenter.userId!);
        // Users already signed in predate the onboarding gate — mark them
        // complete so the Awakening flow never appears for them.
        if (!onboarded) await _storage.saveOnboardingComplete(true);
      } else if (mounted) {
        // Guest / signed-out. Awaken only genuine new users: the gate is unset
        // AND there is no pre-existing local profile (an upgrading guest already
        // has one and must not be forced through onboarding). The flow owns the
        // sign-in step; onFirstSignIn handles sync init if the user signs in.
        final hasLocalProfile = (await _storage.loadTdeeProfile()) != null;
        if (!mounted) return;
        if (!onboarded && !hasLocalProfile) {
          await OnboardingFlow.show(context, _onboardingPresenter);
        } else {
          if (!onboarded) await _storage.saveOnboardingComplete(true);
          if (mounted) await LoginView.show(context, _authPresenter);
        }
        // Guest finish (skip / complete / "log in later"): still wire the
        // home-screen widgets so they reflect local data — sign-in only adds
        // cloud sync. If the user signed in during the flow, onFirstSignIn
        // already ran _initSync (which reloads + wires), so skip it here.
        if (mounted && !_authPresenter.isSignedIn) {
          await _reloadAll();
          await _setupWidgetBridge();
        }
      }

      // Check Digital Assistant status and any cold-start voice launch
      // (Power/Home assistant button, Quick Settings tile, or app shortcut).
      await _voiceAssistantPresenter.init();
      // Route cold-start taps from the 05:00 AM financial brief notification.
      final pendingNotif = NotificationService.takePendingAnalysisPayload();
      if (pendingNotif != null && mounted) {
        _openAnalysisFromPayload(pendingNotif);
      } else {
        try {
          final nativePending =
              await const MethodChannel('com.nudgr.app/summary_batch')
                  .invokeMethod<String>('takePendingPayload');
          if (nativePending != null && mounted) {
            _openAnalysisFromPayload(nativePending);
          }
        } catch (_) {}
      }
    });
  }

  @override
  void dispose() {
    widget.settingsPresenter.removeListener(_onSettingsChanged);
    WidgetsBinding.instance.removeObserver(this);
    _fastingPresenter.dispose();
    _statsPresenter.dispose();
    _questPresenter.dispose();
    _nutritionPresenter?.dispose();
    _activityPresenter.dispose();
    _treasury.dispose(); // every Treasury presenter + the shared month scope
    _aiCoachPresenter.dispose();
    _insightsPresenter.dispose();
    _authPresenter.dispose();
    _onboardingPresenter.dispose();
    _voiceAssistantPresenter.dispose();
    _hubPresenter.dispose();
    unawaited(_realtime?.dispose() ?? Future.value());
    _syncService?.dispose();
    _syncPresenter?.dispose();
    _widgetBridge?.detach();
    _widgetPlatform.setLaunchHandler(null);
    NotificationService.onAnalysisNotification = null;
    const MethodChannel('com.nudgr.app/summary_batch')
        .setMethodCallHandler(null);
    _deepLinkRoute.dispose();
    super.dispose();
  }

  void _openAnalysisFromPayload(String payload) {
    if (!payload.startsWith(NotificationService.analysisPayloadPrefix)) return;
    final rest =
        payload.substring(NotificationService.analysisPayloadPrefix.length);
    final parts = rest.split(':');
    final cadence = parts.isNotEmpty ? SummaryCadence.tryParse(parts[0]) : null;
    final periodKey = parts.length >= 2 ? parts.sublist(1).join(':') : null;
    unawaited(_treasury.financialAnalysis.reloadFromDisk());
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiAnalysisScreen(
          presenter: _treasury.financialAnalysis,
          aiCoachPresenter: _aiCoachPresenter,
          initialCadence: cadence,
          initialPeriodKey: periodKey,
        ),
      ),
    );
  }

  void _onSettingsChanged() {
    final useCloud = widget.settingsPresenter.useCloudAi;
    _cloudAi.enabled = useCloud;
    _aiCoachPresenter.setTier(
      useCloud ? AiCoachTier.cloud : AiCoachTier.onDevice,
    );
  }

  Future<void> _initSync(String userId) async {
    if (_syncService != null) {
      if (_currentUserId == userId) return; // already running for this user
      await _tearDownSync(); // different user signed in — tear down first
    }
    _currentUserId = userId;
    // Await migration so scoped keys are populated before presenters reload.
    await _storage.setUserId(userId);

    // Restore-on-empty (Plan 053 Phase 0.5): if this device has no local data
    // for the user but an on-device backup.json exists, seed local from it
    // BEFORE reloading/syncing. The restore writes raw prefs (no dirty mark, no
    // sync-timestamp bump), so a newer cloud row still wins on the pull below.
    if (!await _storage.hasUserData()) {
      final backup = await _backup.readBackup(userId);
      if (backup != null && backup.isNotEmpty) {
        await _storage.importUserData(backup);
        debugPrint(
            'AppShell: restored ${backup.length} keys from local backup');
      }
    }

    // Reload all presenters from the now-correct scoped namespace.
    // This covers the startup race where constructors read bare keys before
    // the user namespace was known, as well as user-switch scenarios.
    // Awaited so the widget-bridge push below sees loaded data, not defaults.
    await _reloadAll();

    // Wire the home-screen widget bridge to the now-scoped presenters. Persist
    // the user id so the inline-action background isolate can re-scope storage.
    await _storage.saveWidgetLastUserId(userId);
    await _setupWidgetBridge();
    try {
      await _syncQueue!.load(userId: userId);
      _syncService = SyncService(
        supabase: Supabase.instance.client,
        storage: _storage,
        queue: _syncQueue!,
        userId: userId,
      );
      _syncPresenter = SyncPresenter(_syncService!, _authPresenter);
      _storage.setSyncQueue(_syncQueue!);
      _storage.onRemoteDataApplied = _reloadAll;
      _storage.onDirty = _syncService!.schedulePush;
      await _syncService!.init();
      // Pull cloud data first so a fresh install never overwrites cloud data.
      await _syncService!.pullAll();
      // Force-push the freshly synced finance numbers to all home-screen widgets.
      await _widgetBridge?.pushSnapshot(force: true);
      // Flush queued offline changes, then do the once-per-device initial push.
      await _syncService!.pushPending();
      await _syncService!.pushAll();
      // Durable backup: write a daily immutable cloud snapshot (Plan 053 Phase
      // 3.5). Fire-and-forget — it's 24h-throttled and never throws. Inert until
      // the `backups` migration is applied.
      _snapshots = SnapshotService(
        supabase: Supabase.instance.client,
        storage: _storage,
        userId: userId,
      );
      unawaited(_snapshots!.writeSnapshotIfDue());
      // Realtime: sync within seconds of another device writing, instead of
      // waiting for the next resume. Best-effort — if the publication migration
      // isn't applied or the socket can't open, no events arrive and the
      // existing boot/resume/manual triggers carry on unchanged.
      _realtime = RealtimeSyncService(
        supabase: Supabase.instance.client,
        userId: userId,
        onRemoteChange: () => _syncService?.syncCycle() ?? Future.value(),
      )..connect();
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('AppShell: _initSync failed for $userId: $e');
      // Null out so a retry attempt can re-enter (skip the early-return guard).
      _storage.onDirty = null;
      _storage.onRemoteDataApplied = null;
      unawaited(_realtime?.dispose() ?? Future.value());
      _realtime = null;
      _syncService?.dispose();
      _syncPresenter?.dispose();
      _syncService = null;
      _syncPresenter = null;
      _currentUserId = null;
      if (mounted) {
        setState(() {});
        AppToast.action(
          context,
          message: 'Sync failed: $e',
          actionLabel: 'Retry',
          onAction: () => _initSync(userId),
          icon: Icons.error_outline,
          color: Theme.of(context).colorScheme.error,
          duration: const Duration(seconds: 8),
        );
      }
    }
  }

  Future<void> _tearDownSync() async {
    final userId = _currentUserId;
    _currentUserId = null;

    // Best-effort flush of unsynced changes to the cloud before detaching.
    final svc = _syncService;
    if (userId != null && svc != null) {
      try {
        await svc.pushPending();
      } catch (_) {}
    }

    _storage.onDirty = null;
    _storage.onRemoteDataApplied = null;
    // Close the channel before the namespace detaches, so no realtime event can
    // fire a cycle for the user who just signed out.
    await _realtime?.dispose();
    _realtime = null;
    svc?.dispose();
    _syncPresenter?.dispose();
    _syncService = null;
    _syncPresenter = null;

    // Sign-out is NON-DESTRUCTIVE (Plan 053): we DETACH the user namespace
    // instead of wiping it. The data stays under the user's own `u/$id/` scope
    // (invisible to any other account via key-scoping) and is restored on the
    // next sign-in, so a stale or empty cloud row can never wipe local
    // progress — the failure mode behind three rounds of data loss.
    _storage.detachUser();
    _syncQueue?.clearAll();

    // Cancel scheduled OS notifications so a signed-out user never receives
    // ghost quest/weight/bills/fasting reminders. These live in the OS alarm
    // manager, not app storage, so detaching/wiping data never cleared them.
    await NotificationService().cancelAll();

    // Clear the home-screen widgets so a second account on a shared device never
    // sees the signed-out user's data.
    _widgetBridge?.detach();
    await _widgetBridge?.clearForSignOut();

    if (mounted) setState(() {});
  }

  /// Creates (once), attaches, and does the authoritative initial push of the
  /// home-screen widget bridge. Safe to call from both the signed-in and guest
  /// ("Log in later") paths — [WidgetBridgeService.attach] is idempotent.
  Future<void> _setupWidgetBridge() async {
    _widgetBridge ??= WidgetBridgeService(
      storage: _storage,
      treasury: _treasuryPresenter,
      ledger: _ledgerPresenter,
      bills: _billsPresenter,
      budget: _budgetPresenter,
      captureInbox: _captureInboxPresenter,
      quests: _questPresenter,
      platform: _widgetPlatform,
    );
    _widgetBridge!.attach();
    // A quest notification "Mark as Done" tap enqueues onto the same pending-
    // actions queue; when the tap lands while the app is alive, apply it right
    // away instead of waiting for the next resume.
    NotificationService.onQuestActionDrain =
        () => _widgetBridge?.drainPendingActions();
    await _widgetBridge!.drainPendingActions();
  }

  Future<void> _reloadAll() async {
    // Await the loads so callers (and the home-screen widget push below) see
    // loaded data, not the presenters' empty construction-time defaults. Each
    // load is isolated so one failure can't abort the others or sync setup.
    final loads = <Future<void>>[
      _statsPresenter.loadStats(),
      _fastingPresenter.loadState(),
      _questPresenter.reload(),
      _activityPresenter.loadState(),
      if (_nutritionPresenter != null) _nutritionPresenter!.loadState(),
      // One list, owned by the graph (CLAUDE.md rule 9) — the web shell already
      // reloads this way. Listing the Treasury presenters by hand here is how
      // the Capture Inbox was left out: its settings and rows were never read
      // back from storage on mobile, so a process kill (swipe from recents,
      // battery saver) always brought capture back switched off.
      ..._treasury.loadAll(),
    ];
    await Future.wait(loads.map((f) async {
      try {
        await f;
      } catch (e) {
        debugPrint('AppShell._reloadAll: presenter load failed: $e');
      }
    }));
    unawaited(_treasury.financialAnalysis.generateDueSummariesIfNeeded());
    // Steps/distance: loadState above only rehydrates the cached log, which is
    // why the Hub's Activity card sat at stale/zero steps until the Activity
    // screen was opened. Now that availability/permission are resolved, pull
    // today's live figures from Health Connect (no-op when unavailable/denied)
    // so the Hub — and the home-screen widget snapshot below — are current.
    try {
      await _activityPresenter.syncFromHealthConnect();
    } catch (e) {
      debugPrint('AppShell._reloadAll: activity sync failed: $e');
    }
    // Refresh the home-screen widgets after a (re)load — e.g. once cloud data
    // has been pulled in.
    _widgetBridge?.pushSnapshot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _ledgerPresenter.notifyAppPaused();
      _writeLocalBackup();
      // Push latest finance snapshot right as the user leaves to their home screen.
      unawaited(_widgetBridge?.pushSnapshot(force: true) ?? Future.value());
    }
    if (state == AppLifecycleState.resumed) {
      _ledgerPresenter.notifyAppResumed();
      _fastingPresenter.loadState();
      // Pull today's steps/distance from Health Connect on every resume so the
      // Hub's Activity card stays current after the user walks — previously it
      // only refreshed when the Activity screen itself was opened. recheck-
      // Permissions re-verifies the grant, then syncs today (no-op if denied).
      _activityPresenter.recheckPermissions();
      unawaited(_voiceAssistantPresenter.refreshAssistantStatus());
      // One ordered cycle: pull THEN push, so a stale queued edit can never
      // overwrite a newer record written on another device (see
      // docs/sync_conflict_resolution_spec.md).
      unawaited(
          _syncService?.syncCycle(staleness: const Duration(minutes: 5)) ??
              Future.value());
      // Re-scan the Insight Engine on resume: refresh is hash-gated (near-zero
      // cost when nothing changed) and the brief is once-per-day. Both fire and
      // forget — neither throws.
      _insightsPresenter.refresh();
      _insightsPresenter.generateDailyBriefIfDue();
      unawaited(_treasury.financialAnalysis.reloadFromDisk().then((_) {
        if (mounted) {
          return _treasury.financialAnalysis.generateDueSummariesIfNeeded();
        }
      }));
      // Apply any widget-tap actions queued while the app was backgrounded,
      // then force-refresh all widgets (also hydrates newly-pinned widgets on
      // launchers like POCO/HyperOS that throttle background APPWIDGET_UPDATE).
      _widgetBridge?.drainPendingActions();
      unawaited(_widgetBridge?.pushSnapshot(force: true) ?? Future.value());
      // Capture Inbox: the user may be returning from the system notification
      // access page, and a rebind on resume may backfill active shade
      // notifications before draining.
      unawaited(_captureInboxPresenter.refreshAndDrain());
    }
  }

  /// Writes an on-device backup of all local user data (Plan 053 Phase 0.5).
  /// Fire-and-forget on app pause — [BackupService] never throws and no-ops on
  /// web. The backup survives sign-out/detach and is the source for the
  /// restore-on-empty path in [_initSync].
  Future<void> _writeLocalBackup() async {
    final userId = _currentUserId;
    if (userId == null) return;
    final data = await _storage.exportUserData();
    await _backup.writeBackup(userId, data);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        HubScreen(
          hubPresenter: _hubPresenter,
          fastingPresenter: _fastingPresenter,
          statsPresenter: _statsPresenter,
          questPresenter: _questPresenter,
          nutritionPresenter: _nutritionPresenter,
          activityPresenter: _activityPresenter,
          aiCoachPresenter: _aiCoachPresenter,
          insightsPresenter: _insightsPresenter,
          financialAnalysisPresenter: _treasury.financialAnalysis,
          treasuryPresenter: _treasuryPresenter,
          ledgerPresenter: _ledgerPresenter,
          billsPresenter: _billsPresenter,
          budgetPresenter: _budgetPresenter,
          historyPresenter: _historyPresenter,
          installmentPresenter: _installmentPresenter,
          groceryCartPresenter: _groceryCartPresenter,
          captureInboxPresenter: _captureInboxPresenter,
          authPresenter: _authPresenter,
          syncPresenter: _syncPresenter,
          settingsPresenter: widget.settingsPresenter,
          updatePresenter: widget.updatePresenter,
          deepLinkRoute: _deepLinkRoute,
          localStorage: _storage,
          onboardingPresenter: _onboardingPresenter,
          appLockPresenter: widget.appLockPresenter,
          voiceAssistantPresenter: _voiceAssistantPresenter,
        ),
        if (widget.updatePresenter != null)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: UpdatePrompt(presenter: widget.updatePresenter!),
          ),
      ],
    );
  }
}

// Keep HomeScreen as an alias so fasting_app.dart compiles until updated.
typedef HomeScreen = AppShell;
