import 'dart:async';

import 'package:flutter/material.dart';
import '../../utils/app_scroll_behavior.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:intermittent_fasting/views/widgets/system/system.dart';
import '../../models/app_lock/app_lock_policy.dart';
import '../../presenters/ai_coach_presenter.dart';
import '../../presenters/app_lock_presenter.dart';
import '../../presenters/auth_presenter.dart';
import '../../presenters/bills_receivables_presenter.dart';
import '../../presenters/budget_presenter.dart';
import '../../presenters/capture_inbox_presenter.dart';
import '../../presenters/grocery_cart_presenter.dart';
import '../../presenters/installment_presenter.dart';
import '../../presenters/ledger_presenter.dart';
import '../../presenters/stats_presenter.dart';
import '../../presenters/sync_presenter.dart';
import '../../presenters/treasury_dashboard_presenter.dart';
import '../../presenters/treasury_history_presenter.dart';
import '../../presenters/treasury_presenters.dart';
import '../../services/app_lock/app_lock_remote.dart';
import '../../services/app_lock/pin_verifier_cache.dart';
import '../../services/auth_service.dart';
import '../../services/cloud_ai_coach_service.dart';
import '../../services/local_storage_service.dart';
import '../../services/null_ai_coach_service.dart';
import '../../services/realtime_sync_service.dart';
import '../../services/snapshot_service.dart';
import '../../services/sync_queue.dart';
import '../../services/sync_service.dart';
import '../app_lock/app_lock_activity_detector.dart';
import '../app_lock/app_lock_gate.dart';
import '../app_lock/app_lock_settings.dart';
import '../treasury/dashboard/goals_savings_screen.dart';
import '../treasury/grocery/grocery_cart_view.dart';
import '../treasury/treasury_module_view.dart';
import 'design/web_dest.dart';
import 'design/web_theme.dart';
import 'dev/preview_seed.dart';
import 'pages/bills/web_bills_page.dart';
import 'pages/budget/web_budget_page.dart';
import 'pages/capture/web_capture_inbox_page.dart';
import 'pages/dashboard/web_dashboard_page.dart';
import 'pages/dashboard/web_dashboard_page_v2.dart';
import 'pages/budget/web_budget_page_v2.dart';
import 'pages/history/web_history_page_v2.dart';
import 'pages/bills/web_bills_page_v2.dart';
import 'pages/ledger/web_ledger_page_v2.dart';
import 'pages/setup/web_setup_page_v2.dart';
import 'pages/goals/web_goals_page.dart';
import 'pages/history/web_history_page.dart';
import 'pages/ledger/web_ledger_page.dart';
import 'pages/more/web_more_page.dart';
import 'pages/setup/web_setup_page.dart';
import 'web_flags.dart';
import 'web_login_view.dart';
import 'widgets/web_nudgy_dock.dart';
import 'widgets/web_receipt_drop.dart';
import 'widgets/web_shell_v2.dart';
import 'widgets/web_widgets.dart';

/// Root of the Treasury web companion (Plan 042). Reuses the mobile dark/light
/// identity from [buildDarkTheme]/[buildLightTheme]; defaults to the dark
/// Solo-Leveling theme on web, toggleable from the shell topbar.
class TreasuryWebApp extends StatefulWidget {
  const TreasuryWebApp({super.key});

  @override
  State<TreasuryWebApp> createState() => _TreasuryWebAppState();
}

class _TreasuryWebAppState extends State<TreasuryWebApp> {
  /// Gates the whole app, so the root owns it. No biometrics on web: a PIN
  /// only, and no `local_auth` import anywhere in this graph.
  late final AppLockPresenter _appLock;
  late final AppLockBackGuard _appLockBackGuard;
  late final AppLifecycleListener _appLockLifecycle;

  @override
  void initState() {
    super.initState();
    final storage = LocalStorageService();
    _appLock = AppLockPresenter(
      storage: storage,
      cache: StoragePinVerifierCache(storage),
      remote: SupabaseAppLockRemote(),
      policy: AppLockPolicy.web,
    );
    _appLock.init();
    _appLockBackGuard = AppLockBackGuard(_appLock)..attach();
    // On web these map to tab visibility: hidden time counts as idle.
    _appLockLifecycle = AppLifecycleListener(
      onHide: _appLock.onBackgrounded,
      onShow: _appLock.onForegrounded,
    );
  }

  @override
  void dispose() {
    _appLockLifecycle.dispose();
    _appLockBackGuard.detach();
    _appLock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: webThemeMode,
      builder: (context, mode, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Treasury',
        scrollBehavior: const AppScrollBehavior(),
        theme: buildWebLightTheme(),
        darkTheme: buildWebDarkTheme(),
        themeMode: mode,
        // Above the Navigator: every route, dialog, and sheet sits under it.
        builder: (context, child) => AppLockActivityDetector(
          presenter: _appLock,
          child: AppLockGate(presenter: _appLock, child: child!),
        ),
        home: TreasuryWebShell(appLockPresenter: _appLock),
      ),
    );
  }
}

/// Composition root for web: builds the auth/storage/sync stack and the seven
/// treasury presenters, then mirrors the mobile [AppShell]'s
/// init/teardown/reload sync lifecycle — minus the widget-bridge, health,
/// food-db, gemma, and nutrition wiring that web doesn't have. Shows the web
/// login when signed out, the treasury module when signed in.
class TreasuryWebShell extends StatefulWidget {
  const TreasuryWebShell({super.key, this.appLockPresenter});

  /// Owned by [TreasuryWebApp]; the shell binds it to auth once the session
  /// is restored and hands it to the Security controls.
  final AppLockPresenter? appLockPresenter;

  @override
  State<TreasuryWebShell> createState() => _TreasuryWebShellState();
}

class _TreasuryWebShellState extends State<TreasuryWebShell>
    with WidgetsBindingObserver {
  late final AuthService _authService;
  late final LocalStorageService _storage;
  late final SyncQueue _syncQueue;
  late final StatsPresenter _statsPresenter;
  late final LedgerPresenter _ledgerPresenter;
  late final TreasuryDashboardPresenter _treasuryPresenter;
  late final BudgetPresenter _budgetPresenter;
  late final BillsReceivablesPresenter _billsPresenter;
  late final TreasuryHistoryPresenter _historyPresenter;
  late final InstallmentPresenter _installmentPresenter;
  late final GroceryCartPresenter _groceryCartPresenter;
  late final CaptureInboxPresenter _captureInboxPresenter;
  late final AuthPresenter _authPresenter;
  late final AiCoachPresenter _advisorPresenter;

  /// Shared open/closed state for Nudgy — the launcher floats over the content
  /// while the panel is a column in the shell's row, so neither can own it.
  late final NudgyController _nudgy;

  /// The Treasury presenter graph. The individual fields above are views onto
  /// it, kept because the widget tree threads them around individually.
  late final TreasuryPresenters _treasury;
  SyncService? _syncService;
  SyncPresenter? _syncPresenter;
  RealtimeSyncService? _realtime;
  SnapshotService? _snapshots;
  String? _currentUserId;
  bool _booting = true;

  /// True once the local preview-seed path has loaded — bypasses the auth gate
  /// so the dashboard renders without a Supabase session. Dev-only; see
  /// [previewSeedEnabled].
  bool _previewMode = false;

  @override
  void initState() {
    super.initState();
    _authService = AuthService();
    _storage = LocalStorageService();
    _syncQueue = SyncQueue();
    _statsPresenter = StatsPresenter(_storage);
    // No on-device model on web. The ledger's natural-language Quick Add uses
    // the rule-based parser first, then Bedrock (Claude Haiku) via the cloud
    // service for anything ambiguous — on by default (no Cloud AI toggle), it
    // just needs the user signed in + AI_COACH_ENDPOINT compiled into the build.
    final cloudAi = CloudAiCoachService(
      tokenProvider: () => _authService.currentAccessToken,
    );
    // Opt the cloud tier in explicitly. `enabled` gates
    // `CloudAiCoachService.isAvailable` and defaults to false, and on mobile it
    // is driven by the Settings "Cloud AI" switch (home_screen.dart) — a screen
    // web does not have. Left unset, a signed-in web user with a working
    // endpoint still saw "Money Mentor is unavailable", because the advisor
    // gates on `isAvailable` while Quick Add gates on transport readiness alone
    // (hence the ledger parser worked and hid the problem). Web has no
    // on-device tier and no toggle to honour, so the cloud tier is the only
    // tier and is on by definition.
    cloudAi.enabled = true;
    // The whole Treasury graph, wired in one place (see TreasuryPresenters) —
    // the same assembly the mobile shell uses, so a dependency added there
    // reaches web automatically instead of having to be remembered twice.
    // No `ai:`: there is no on-device model in a browser, so the cloud tier is
    // the only tier.
    _treasury = TreasuryPresenters(
      storage: _storage,
      stats: _statsPresenter,
      cloudAi: cloudAi,
    );
    _ledgerPresenter = _treasury.ledger;
    _treasuryPresenter = _treasury.dashboard;
    _budgetPresenter = _treasury.budget;
    _billsPresenter = _treasury.bills;
    _historyPresenter = _treasury.history;
    _installmentPresenter = _treasury.installments;
    _groceryCartPresenter = _treasury.groceryCart;
    _captureInboxPresenter = _treasury.captureInbox;
    // Nudgy. `fasting` and `nutrition` are omitted: both are optional,
    // and constructing them here would init NotificationService / the sqflite
    // food DB — neither of which has a web implementation. The advisor entry
    // point reads neither.
    //
    // `service:` is an explicit NullAiCoachService so the presenter does NOT
    // fall into its on-device init path (which would construct the Gemma
    // service); the cloud tier is supplied as the fallback and is the only tier
    // web ever uses.
    _advisorPresenter = AiCoachPresenter(
      stats: _statsPresenter,
      service: NullAiCoachService(),
      cloudFallback: cloudAi,
      treasury: _treasuryPresenter,
      budget: _budgetPresenter,
      installments: _installmentPresenter,
      history: _historyPresenter,
      ledger: _ledgerPresenter,
      storage: _storage,
      toolExecutor: _treasury.financeActions,
      telemetry: cloudAi,
    );
    _nudgy = NudgyController(_advisorPresenter, storage: _storage);
    _authPresenter = AuthPresenter(
      _authService,
      onFirstSignIn: (userId) => _initSync(userId),
      onSignOut: _tearDownSync,
    );

    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Local preview-seed mode (dev only): seed a demo treasury into local
      // storage and render the dashboard directly. No Supabase, no auth, no
      // SyncService is ever constructed — nothing leaves the browser.
      if (previewSeedEnabled) {
        await _storage.setUserId(PreviewSeed.userId);
        await PreviewSeed.seedInto(_storage);
        await _reloadAll();
        if (mounted) {
          setState(() {
            _previewMode = true;
            _booting = false;
          });
        }
        return;
      }
      await _syncQueue.load(); // restore persisted queue before auth
      await _authService.init(); // init Supabase + restore session
      _authPresenter.init();
      widget.appLockPresenter
          ?.bindAuth(AppLockAuth.fromPresenter(_authPresenter));
      if (_authPresenter.isSignedIn && _authPresenter.userId != null) {
        await _initSync(_authPresenter.userId!);
      }
      if (mounted) setState(() => _booting = false);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statsPresenter.dispose();
    _treasury.dispose(); // every Treasury presenter + the shared month scope
    _nudgy.dispose();
    _advisorPresenter.dispose();
    _authPresenter.dispose();
    unawaited(_realtime?.dispose() ?? Future.value());
    _syncService?.dispose();
    _syncPresenter?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // On web this fires on tab visibility changes — mirror the mobile resume
    // path so a tab refocus pulls any edits made on the phone meanwhile and
    // flushes anything queued locally.
    if (state == AppLifecycleState.resumed) {
      // One ordered cycle: pull THEN push. This used to fire both unawaited,
      // push first, so refocusing a tab that had an edit queued uploaded that
      // stale copy over whatever the phone had written since — and every device
      // then pulled the stale value back down.
      //
      // Tighten the staleness window on web (Plan 053 Phase 3.3): the 5-minute
      // default meant refocusing the tab within 5 min of the last pull showed
      // stale data (e.g. an edit just made on the phone). 30s makes a refocus
      // reliably reflect recent cross-device changes without hammering the API.
      unawaited(
          _syncService?.syncCycle(staleness: const Duration(seconds: 30)) ??
              Future.value());
    }
  }

  Future<void> _initSync(String userId) async {
    if (_syncService != null) {
      if (_currentUserId == userId) return; // already running for this user
      await _tearDownSync(); // different user signed in — tear down first
    }
    _currentUserId = userId;
    // Await migration so scoped keys are populated before presenters reload.
    await _storage.setUserId(userId);
    await _reloadAll();
    try {
      await _syncQueue.load(userId: userId);
      _syncService = SyncService(
        supabase: Supabase.instance.client,
        storage: _storage,
        queue: _syncQueue,
        userId: userId,
      );
      _syncPresenter = SyncPresenter(_syncService!, _authPresenter);
      _storage.setSyncQueue(_syncQueue);
      _storage.onRemoteDataApplied = _reloadAll;
      _storage.onDirty = _syncService!.schedulePush;
      await _syncService!.init();
      // Pull cloud data first so a fresh browser never overwrites cloud data.
      await _syncService!.pullAll();
      // Push local → cloud in the BACKGROUND so boot isn't blocked on it. With
      // a large finance backlog this was firing hundreds of serial upserts and
      // stalling the first paint for minutes. The queue is durable — whatever
      // doesn't flush now goes out on the next push. Chained so the two pushes
      // don't race on the _isSyncing guard.
      unawaited(
        _syncService!.pushPending().then((_) => _syncService?.pushAll()),
      );
      // Durable backup on web too (Plan 053 Phase 3.5): write a daily immutable
      // cloud snapshot. Fire-and-forget — 24h-throttled, never throws, inert
      // until the `backups` migration is applied.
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
      debugPrint('TreasuryWebShell: _initSync failed for $userId: $e');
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

    // Sign-out is NON-DESTRUCTIVE (Plan 053): detach the user namespace rather
    // than wiping it, so an empty/stale cloud row can never wipe local data.
    // Data stays under the user's own `u/$id/` scope and restores next sign-in.
    _storage.detachUser();
    _syncQueue.clearAll();

    if (mounted) setState(() {});
  }

  Future<void> _reloadAll() async {
    final loads = <Future<void>>[
      _statsPresenter.loadStats(),
      // One list, owned by the graph — a presenter added there is reloaded here
      // without this call site having to be updated too.
      ..._treasury.loadAll(),
    ];
    await Future.wait(loads.map((f) async {
      try {
        await f;
      } catch (e) {
        debugPrint('TreasuryWebShell._reloadAll: presenter load failed: $e');
      }
    }));

    // Seed the legacy Jan–May history ONCE, strictly after every presenter has
    // finished loading + persisting monthly summaries — running it inside
    // dashboard.load() raced TreasuryHistoryPresenter over the same storage key
    // (last writer wins, dropping the backfill). Then reload history so its
    // page reflects the seeded months immediately.
    try {
      await _treasuryPresenter.backfillHistoricalSummariesOnce();
      await _historyPresenter.load();
    } catch (e) {
      debugPrint('TreasuryWebShell._reloadAll: history backfill failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_booting) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return ListenableBuilder(
      listenable: _authPresenter,
      builder: (context, _) {
        if (!_previewMode && !_authPresenter.isSignedIn) {
          return WebLoginView(presenter: _authPresenter);
        }
        return _TreasuryWebHome(
          syncPresenter: _syncPresenter,
          dashPresenter: _treasuryPresenter,
          ledgerPresenter: _ledgerPresenter,
          billsPresenter: _billsPresenter,
          budgetPresenter: _budgetPresenter,
          historyPresenter: _historyPresenter,
          installmentPresenter: _installmentPresenter,
          groceryCartPresenter: _groceryCartPresenter,
          captureInboxPresenter: _captureInboxPresenter,
          authPresenter: _authPresenter,
          advisorPresenter: _advisorPresenter,
          nudgy: _nudgy,
          appLockPresenter: widget.appLockPresenter,
        );
      },
    );
  }
}

/// Responsive Treasury home: the desktop [WebShell] (sidebar + redesigned web
/// pages) at ≥ 840 dp, falling back to the mobile [TreasuryModuleView] (bottom
/// tabs) below that — free mobile-web parity (Plan 050).
class _TreasuryWebHome extends StatefulWidget {
  final TreasuryDashboardPresenter dashPresenter;
  final LedgerPresenter ledgerPresenter;
  final BillsReceivablesPresenter billsPresenter;
  final BudgetPresenter budgetPresenter;
  final TreasuryHistoryPresenter historyPresenter;
  final InstallmentPresenter installmentPresenter;
  final GroceryCartPresenter groceryCartPresenter;
  final CaptureInboxPresenter captureInboxPresenter;
  final AuthPresenter authPresenter;
  final AiCoachPresenter advisorPresenter;
  final NudgyController nudgy;

  /// Null in preview-seed mode (no auth, so nothing to lock).
  final AppLockPresenter? appLockPresenter;

  /// Null until the sync stack is up (or when it failed) — the dashboard's
  /// status pill reports that instead of claiming everything is synced.
  final SyncPresenter? syncPresenter;

  const _TreasuryWebHome({
    required this.syncPresenter,
    required this.dashPresenter,
    required this.ledgerPresenter,
    required this.billsPresenter,
    required this.budgetPresenter,
    required this.historyPresenter,
    required this.installmentPresenter,
    required this.groceryCartPresenter,
    required this.captureInboxPresenter,
    required this.authPresenter,
    required this.advisorPresenter,
    required this.nudgy,
    this.appLockPresenter,
  });

  @override
  State<_TreasuryWebHome> createState() => _TreasuryWebHomeState();
}

class _TreasuryWebHomeState extends State<_TreasuryWebHome> {
  int _index = 0;

  /// The v2 position (Plan 063). Held as a [WebDest] rather than an index
  /// because the v2 desktop list has no Cart, so a rail position is no longer
  /// a mobile tab position; [WebDest.mobileTabIndex] does the conversion at
  /// the breakpoint.
  WebDest _dest = WebDest.dashboard;

  /// Ledger table filters live here rather than inside the page, so leaving the
  /// Ledger destination and coming back doesn't quietly drop them.
  final WebLedgerFilters _ledgerFilters = WebLedgerFilters();

  @override
  void dispose() {
    _ledgerFilters.dispose();
    super.dispose();
  }

  // Destination order is deliberately IDENTICAL to the mobile module's tab
  // order (Dashboard · Ledger · Bills · Budget · History · Cart · Goals, then
  // the trailing settings-ish destination). That makes the index itself the
  // shared position, so crossing the desktop breakpoint mid-session keeps the
  // user on the page they were reading instead of resetting to Dashboard.
  static const _destinations = [
    WebDestination(icon: Icons.dashboard_outlined, label: 'Dashboard'),
    WebDestination(icon: Icons.list_alt_outlined, label: 'Ledger'),
    WebDestination(icon: Icons.receipt_long_outlined, label: 'Bills'),
    WebDestination(icon: Icons.pie_chart_outline, label: 'Budget'),
    WebDestination(icon: Icons.history_outlined, label: 'History'),
    WebDestination(icon: Icons.shopping_cart_outlined, label: 'Cart'),
    WebDestination(icon: Icons.savings_outlined, label: 'Goals'),
    WebDestination(icon: Icons.settings_outlined, label: 'Setup & Accounts'),
  ];

  static const int _setupIndex = 7;

  /// Security + Lock now for the desktop sidebar footers (v1 and v2).
  Widget? get _appLockActions {
    final lock = widget.appLockPresenter;
    return lock == null ? null : AppLockSidebarActions(presenter: lock);
  }

  /// Reload the focused page's presenter so cross-page mutations show up
  /// without a refresh (mirrors TreasuryModuleView._onTabChanged).
  void _onSelect(int i) {
    setState(() => _index = i);
    _reloadFor(i);
  }

  void _reloadFor(int i) {
    switch (i) {
      case 0:
        widget.dashPresenter.load();
      case 1:
        widget.ledgerPresenter.load();
      case 2:
        widget.billsPresenter.load();
      case 3:
        widget.budgetPresenter.load();
      case 4:
        widget.historyPresenter.load();
      case 5:
        widget.groceryCartPresenter.load();
      case 6:
        // Goals & Savings figures come from the dashboard presenter.
        widget.dashPresenter.load();
      case _setupIndex:
        widget.dashPresenter.load();
        widget.ledgerPresenter
            .load(); // categories live on the ledger presenter
    }
  }

  Widget _page(int i) {
    switch (i) {
      case 1:
        return WebLedgerPage(
          presenter: widget.ledgerPresenter,
          filters: _ledgerFilters,
        );
      case 2:
        return WebBillsPage(
          presenter: widget.billsPresenter,
          installmentPresenter: widget.installmentPresenter,
        );
      case 3:
        return WebBudgetPage(presenter: widget.budgetPresenter);
      case 4:
        return WebHistoryPage(presenter: widget.historyPresenter);
      case 5:
        // The mobile cart view, mounted in the desktop shell. The web spec
        // lists Cart as an in-scope tab; it was reachable only below the
        // breakpoint, so maximizing the window made a whole feature — and the
        // trips behind ledger rows it had already written — disappear.
        return GroceryCartView(presenter: widget.groceryCartPresenter);
      case 6:
        return GoalsSavingsScreen(
          presenter: widget.dashPresenter,
          // The shell topbar already names the destination.
          showAppBar: false,
        );
      case _setupIndex:
        return WebSetupPage(
          presenter: widget.dashPresenter,
          ledgerPresenter: widget.ledgerPresenter,
        );
      case 0:
      default:
        return WebDashboardPage(
          presenter: widget.dashPresenter,
          billsPresenter: widget.billsPresenter,
          onManageAccounts: () => _onSelect(_setupIndex),
        );
    }
  }

  // ── v2 (Plan 063) ──────────────────────────────────────────────────────────

  /// Reload the focused page's presenter — the same calls [_reloadFor] makes
  /// for the old path, keyed by destination instead of index.
  void _onSelectDest(WebDest d) {
    setState(() => _dest = d);
    switch (d) {
      case WebDest.dashboard:
        widget.dashPresenter.load();
      case WebDest.ledger:
        widget.ledgerPresenter.load();
      case WebDest.inbox:
        widget.captureInboxPresenter.load();
      case WebDest.bills:
        widget.billsPresenter.load();
      case WebDest.budget:
        widget.budgetPresenter.load();
      case WebDest.history:
        widget.historyPresenter.load();
      case WebDest.goals:
        // Goals & Savings figures come from the dashboard presenter.
        widget.dashPresenter.load();
      case WebDest.setup:
        widget.dashPresenter.load();
        widget.ledgerPresenter
            .load(); // categories live on the ledger presenter
    }
  }

  /// Unpaid bills in the selected month, for the rail's Bills pill.
  int get _billsDue =>
      widget.billsPresenter.bills.where((b) => !b.isPaid).length;

  /// The v2 page bodies. Still the pre-v2 page widgets: Phases 3–9 swap each
  /// for its `*_v2` page, one PR at a time, so the shell can land first.
  Widget _pageV2(WebDest d, {required bool railShown}) {
    switch (d) {
      case WebDest.ledger:
        return WebLedgerPageV2(
          presenter: widget.ledgerPresenter,
          filters: _ledgerFilters,
          inboxPendingCount: widget.captureInboxPresenter.pendingCount,
          onOpenInbox: () => _onSelectDest(WebDest.inbox),
          onOpenSetup: () => _onSelectDest(WebDest.setup),
          trailing:
              railShown ? null : NudgyHeaderButton(controller: widget.nudgy),
        );
      case WebDest.inbox:
        return WebCaptureInboxPage(
          presenter: widget.captureInboxPresenter,
          trailing:
              railShown ? null : NudgyHeaderButton(controller: widget.nudgy),
        );
      case WebDest.bills:
        return WebBillsPageV2(
          presenter: widget.billsPresenter,
          installmentPresenter: widget.installmentPresenter,
          trailing:
              railShown ? null : NudgyHeaderButton(controller: widget.nudgy),
        );
      case WebDest.budget:
        return WebBudgetPageV2(
          presenter: widget.budgetPresenter,
          trailing:
              railShown ? null : NudgyHeaderButton(controller: widget.nudgy),
        );
      case WebDest.history:
        return WebHistoryPageV2(
          presenter: widget.historyPresenter,
          onOpenLedgerMonth: (month) {
            widget.ledgerPresenter.setMonth(month);
            _onSelectDest(WebDest.ledger);
          },
          trailing:
              railShown ? null : NudgyHeaderButton(controller: widget.nudgy),
        );
      case WebDest.goals:
        return WebGoalsPage(
          presenter: widget.dashPresenter,
          onOpenBudget: () => _onSelectDest(WebDest.budget),
          onOpenSetup: () => _onSelectDest(WebDest.setup),
          // A goal's monthly amount is a Savings row in Budget (set-aside
          // funding model); the Budget page's add row takes it from there.
          onSetMonthlyAmount: (_) => _onSelectDest(WebDest.budget),
          trailing:
              railShown ? null : NudgyHeaderButton(controller: widget.nudgy),
        );
      case WebDest.setup:
        return WebSetupPageV2(
          presenter: widget.dashPresenter,
          ledgerPresenter: widget.ledgerPresenter,
          trailing:
              railShown ? null : NudgyHeaderButton(controller: widget.nudgy),
        );
      case WebDest.dashboard:
        return WebDashboardPageV2(
          presenter: widget.dashPresenter,
          billsPresenter: widget.billsPresenter,
          onOpenSetup: () => _onSelectDest(WebDest.setup),
          onOpenLedger: () => _onSelectDest(WebDest.ledger),
          onOpenBills: () => _onSelectDest(WebDest.bills),
          onOpenBudget: () => _onSelectDest(WebDest.budget),
          onOpenGoals: () => _onSelectDest(WebDest.goals),
          trailing:
              railShown ? null : NudgyHeaderButton(controller: widget.nudgy),
        );
    }
  }

  /// Destinations whose v2 page renders its own [WebPageHeaderV2] (and so
  /// owns the Nudgy header button). Grows as Phases 4–9 land.
  static const _v2OwnsHeader = {
    WebDest.dashboard,
    WebDest.budget,
    WebDest.history,
    WebDest.bills,
    WebDest.ledger,
    WebDest.inbox,
    WebDest.setup,
    WebDest.goals,
  };

  Widget _buildV2(BuildContext context, BoxConstraints constraints) {
    if (constraints.maxWidth < WebBreakpoints.rail) {
      return _narrow(
        // Cross the breakpoint on the page the user was reading: the rail
        // position becomes the matching mobile tab (Setup → More).
        initialTabIndex: _dest.mobileTabIndex,
        onTabChanged: (i) {
          // Cart (5) has no desktop destination; the rail keeps the last
          // destination it had and widening the window returns there.
          final d = WebDest.fromMobileTabIndex(i);
          if (d != null && d != _dest) setState(() => _dest = d);
        },
      );
    }
    // Only the Dashboard has a fixed Nudgy column; the shell folds it into
    // the slide-over below WebBreakpoints.rightRail.
    final isDashboard = _dest == WebDest.dashboard;
    final railShown =
        isDashboard && constraints.maxWidth >= WebBreakpoints.rightRail;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: webThemeMode,
      builder: (context, mode, _) => ListenableBuilder(
        // Nudgy too: dragging the Dashboard rail resizes the shell's column.
        listenable: Listenable.merge([
          widget.billsPresenter,
          widget.captureInboxPresenter,
          widget.nudgy,
        ]),
        builder: (context, _) => WebShellV2(
          selected: _dest,
          rightRailWidth:
              widget.nudgy.hasCustomWidth ? widget.nudgy.width : null,
          onSelect: _onSelectDest,
          billsDueCount: _billsDue,
          inboxPendingCount: widget.captureInboxPresenter.pendingCount,
          sync: widget.syncPresenter,
          email: widget.authPresenter.userEmail,
          displayName: widget.authPresenter.userDisplayName,
          onSignOut: widget.authPresenter.signOut,
          footerExtra: _appLockActions,
          isDark: mode == ThemeMode.dark,
          onToggleTheme: () => webThemeMode.value =
              mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark,
          rightRail: isDashboard
              ? NudgyRail(
                  controller: widget.nudgy,
                  onScanReceipt: () => showWebReceiptDialog(
                    context,
                    ledger: widget.ledgerPresenter,
                  ),
                )
              : null,
          // Persistent across every destination, so a question about a bill
          // can be asked while the Bills table is still on screen.
          dock: NudgyPanel(controller: widget.nudgy, compact: true),
          child: _V2PageFrame(
            // Until a page has its own WebPageHeaderV2 (Phases 3–9), the
            // frame supplies the header button that opens the slide-over.
            // Redundant while the fixed rail is on screen.
            nudgyButton: railShown || _v2OwnsHeader.contains(_dest)
                ? null
                : NudgyHeaderButton(controller: widget.nudgy),
            child: _pageV2(_dest, railShown: railShown),
          ),
        ),
      ),
    );
  }

  /// The narrow (< 840 dp) layout: the mobile module with bottom tabs, Cart
  /// included, plus the "More" tab that carries sign-out, the theme toggle,
  /// Nudgy and Setup. Shared by both paths; only the index hand-over differs.
  Widget _narrow({
    required int initialTabIndex,
    required ValueChanged<int> onTabChanged,
  }) {
    return TreasuryModuleView(
      syncPresenter: widget.syncPresenter,
      initialTabIndex: initialTabIndex,
      onTabChanged: onTabChanged,
      dashPresenter: widget.dashPresenter,
      ledgerPresenter: widget.ledgerPresenter,
      billsPresenter: widget.billsPresenter,
      budgetPresenter: widget.budgetPresenter,
      historyPresenter: widget.historyPresenter,
      installmentPresenter: widget.installmentPresenter,
      groceryCartPresenter: widget.groceryCartPresenter,
      captureInboxPresenter: widget.captureInboxPresenter,
      // Narrow web has no sidebar, so sign-out, the theme toggle and the
      // Nudgy get a tab of their own. Occupies the same index as
      // the rail's trailing destination, keeping the mapping 1:1.
      extraTabs: [
        TreasuryModuleTab(
          icon: Icons.more_horiz,
          label: 'More',
          ownsHeader: true,
          page: ValueListenableBuilder<ThemeMode>(
            valueListenable: webThemeMode,
            builder: (context, mode, _) => WebMorePage(
              authPresenter: widget.authPresenter,
              advisorPresenter: widget.advisorPresenter,
              dashPresenter: widget.dashPresenter,
              ledgerPresenter: widget.ledgerPresenter,
              appLockPresenter: widget.appLockPresenter,
              isDark: mode == ThemeMode.dark,
              onToggleTheme: () => webThemeMode.value =
                  mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (kWebV2) return _buildV2(context, constraints);
        if (constraints.maxWidth < WebBreakpoints.rail) {
          return _narrow(
            // Same index space as the rail — hand over the current position.
            initialTabIndex: _index,
            onTabChanged: (i) {
              if (i != _index) setState(() => _index = i);
            },
          );
        }
        final theme = Theme.of(context);
        return WebShell(
          destinations: _destinations,
          selectedIndex: _index,
          onDestinationSelected: _onSelect,
          header: Row(
            children: [
              Icon(Icons.account_balance_wallet_outlined,
                  color: theme.colorScheme.primary, size: 22),
              const SizedBox(width: WebInsets.sm),
              Text('Treasury',
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          footer: _SignOutFooter(
            authPresenter: widget.authPresenter,
            syncPresenter: widget.syncPresenter,
            appLockActions: _appLockActions,
          ),
          topBar: Row(
            children: [
              Text(_destinations[_index].label,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const Spacer(),
              const _ThemeToggle(),
            ],
          ),
          body: _page(_index),
          // Persistent across every destination, so a question about a bill can
          // be asked while the Bills table is still on screen.
          dock: NudgyPanel(controller: widget.nudgy),
          dockLauncher: NudgyLauncher(controller: widget.nudgy),
        );
      },
    );
  }
}

/// Interim frame for a pre-v2 page inside the v2 shell: a right-aligned row
/// holding the Nudgy header button above the page. Each page loses this when
/// its own `WebPageHeaderV2` lands (Phases 3–9) and carries the button itself.
class _V2PageFrame extends StatelessWidget {
  final Widget child;
  final Widget? nudgyButton;
  const _V2PageFrame({required this.child, this.nudgyButton});

  @override
  Widget build(BuildContext context) {
    if (nudgyButton == null) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(bottom: WebInsets.md),
            child: nudgyButton,
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

/// Sun/moon button in the shell topbar that flips [webThemeMode] — mirrors the
/// theme toggle in the reference design (see `light.png`).
class _ThemeToggle extends StatelessWidget {
  const _ThemeToggle();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: webThemeMode,
      builder: (context, mode, _) {
        final isDark = mode == ThemeMode.dark;
        return IconButton(
          tooltip: isDark ? 'Switch to light mode' : 'Switch to dark mode',
          icon: Icon(
              isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          onPressed: () =>
              webThemeMode.value = isDark ? ThemeMode.light : ThemeMode.dark,
        );
      },
    );
  }
}

class _SignOutFooter extends StatelessWidget {
  final AuthPresenter authPresenter;
  final SyncPresenter? syncPresenter;
  final Widget? appLockActions;

  const _SignOutFooter({
    required this.authPresenter,
    this.syncPresenter,
    this.appLockActions,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final email = authPresenter.userEmail;
    final sync = syncPresenter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Real sync state, in the rail where the shell always shows it.
        if (sync != null)
          ListenableBuilder(
            listenable: sync,
            builder: (context, _) => Padding(
              padding: const EdgeInsets.only(bottom: WebInsets.sm),
              child: Row(
                children: [
                  Icon(
                    sync.syncError != null
                        ? Icons.error_outline
                        : sync.pendingCount > 0
                            ? Icons.cloud_upload_outlined
                            : Icons.cloud_done_outlined,
                    size: 14,
                    color:
                        sync.syncError != null ? cs.error : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: WebInsets.sm),
                  Expanded(
                    child: Text(
                      sync.syncError != null ? 'Sync failed' : sync.statusLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: sync.syncError != null
                            ? cs.error
                            : cs.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (email != null)
          Padding(
            padding: const EdgeInsets.only(bottom: WebInsets.sm),
            child: Text(email,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
                overflow: TextOverflow.ellipsis),
          ),
        if (appLockActions != null)
          Padding(
            padding: const EdgeInsets.only(bottom: WebInsets.sm),
            child: appLockActions,
          ),
        OutlinedButton.icon(
          onPressed: authPresenter.signOut,
          icon: const Icon(Icons.logout, size: 16),
          label: const Text('Sign out'),
        ),
      ],
    );
  }
}
