import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/ai_coach_context.dart';
import '../models/chat_message.dart';
import '../models/finance/finance_parse_result.dart';
import '../models/finance/transaction_record.dart';
import '../models/quest.dart';
import '../models/widget/widget_snapshot.dart';
import '../presenters/app_lock_presenter.dart';
import '../presenters/activity_presenter.dart';
import '../presenters/ai_coach_presenter.dart';
import '../presenters/auth_presenter.dart';
import '../presenters/bills_receivables_presenter.dart';
import '../presenters/budget_presenter.dart';
import '../presenters/fasting_presenter.dart';
import '../presenters/financial_analysis_presenter.dart';
import '../presenters/capture_inbox_presenter.dart';
import '../presenters/grocery_cart_presenter.dart';
import '../presenters/hub_presenter.dart';
import '../presenters/installment_presenter.dart';
import '../presenters/insights_presenter.dart';
import '../presenters/ledger_presenter.dart';
import '../presenters/nutrition_presenter.dart';
import '../presenters/onboarding_presenter.dart';
import '../presenters/quest_presenter.dart';
import '../presenters/settings_presenter.dart';
import '../presenters/stats_presenter.dart';
import '../presenters/sync_presenter.dart';
import '../presenters/treasury_dashboard_presenter.dart';
import '../presenters/treasury_history_presenter.dart';
import '../presenters/update_presenter.dart';
import '../presenters/voice_assistant_presenter.dart';
import '../presenters/voice_input_presenter.dart';
import '../services/local_storage_service.dart';
import '../services/speech_input_service.dart';
import 'activity/activity_permission_screen.dart';
import 'activity/activity_screen.dart';
import 'nutrition/nutrition_screen.dart';
import 'quests/quests_tab.dart';
import 'settings_screen.dart';
import 'stats_view.dart';
import 'tabs/timer_tab.dart';
import 'treasury/capture/capture_inbox_view.dart';
import 'treasury/dashboard/full_category_breakdown_sheet.dart';
import 'treasury/dashboard/full_spending_history_sheet.dart';
import 'treasury/ledger/add_transaction_sheet.dart';
import 'treasury/shared/photo_log_sheet.dart';
import 'treasury/treasury_module_view.dart';
import 'widgets/ai_chat_sheet.dart';
import 'widgets/finance/ledger_chat_panel.dart';
import 'widgets/hub/activity_hub_card.dart';
import 'widgets/hub/daily_brief_sheet.dart';
import 'widgets/hub/fasting_hub_card.dart';
import 'widgets/hub/finance/finance_hub_cards.dart';
import 'widgets/hub/hub_coach_line.dart';
import 'widgets/hub/hub_modules_sheet.dart';
import 'widgets/hub/hub_rings_hero.dart';
import 'widgets/hub/hub_streak_pill.dart';
import 'widgets/hub/nutrition_hub_card.dart';
import 'widgets/hub/quests_hub_card.dart';
import 'widgets/hub/stats_hub_card.dart';
import 'widgets/hub/treasury_hub_card.dart';
import 'widgets/hub/customize_hub_sheet.dart';
import 'widgets/hub/weight_body_hub_card.dart';
import 'nutrition/measurement_log_screen.dart';
import 'nutrition/weight_log_screen.dart';
import 'widgets/system/foundation/app_card.dart';
import 'widgets/system/overlays/app_bottom_sheet.dart';
import 'widgets/system/overlays/app_toast.dart';
import 'widgets/voice_mic_button.dart';
import '../utils/app_spacing.dart';
import '../utils/app_text_styles.dart';
import '../utils/quick_log_router.dart';

class HubScreen extends StatefulWidget {
  const HubScreen({
    super.key,
    required this.hubPresenter,
    required this.fastingPresenter,
    required this.statsPresenter,
    required this.questPresenter,
    this.nutritionPresenter,
    this.activityPresenter,
    this.aiCoachPresenter,
    this.insightsPresenter,
    this.financialAnalysisPresenter,
    this.treasuryPresenter,
    this.ledgerPresenter,
    this.billsPresenter,
    this.budgetPresenter,
    this.historyPresenter,
    this.installmentPresenter,
    this.groceryCartPresenter,
    this.captureInboxPresenter,
    this.authPresenter,
    this.syncPresenter,
    required this.settingsPresenter,
    this.updatePresenter,
    this.deepLinkRoute,
    this.localStorage,
    this.onboardingPresenter,
    this.appLockPresenter,
    this.speechService,
    this.voiceAssistantPresenter,
  });

  final HubPresenter hubPresenter;
  final FastingPresenter fastingPresenter;
  final StatsPresenter statsPresenter;
  final QuestPresenter questPresenter;
  final NutritionPresenter? nutritionPresenter;
  final ActivityPresenter? activityPresenter;
  final AiCoachPresenter? aiCoachPresenter;
  final InsightsPresenter? insightsPresenter;
  final FinancialAnalysisPresenter? financialAnalysisPresenter;
  final TreasuryDashboardPresenter? treasuryPresenter;
  final LedgerPresenter? ledgerPresenter;
  final BillsReceivablesPresenter? billsPresenter;
  final BudgetPresenter? budgetPresenter;
  final TreasuryHistoryPresenter? historyPresenter;
  final InstallmentPresenter? installmentPresenter;
  final GroceryCartPresenter? groceryCartPresenter;
  final CaptureInboxPresenter? captureInboxPresenter;
  final AuthPresenter? authPresenter;
  final SyncPresenter? syncPresenter;
  final SettingsPresenter settingsPresenter;
  final UpdatePresenter? updatePresenter;
  final OnboardingPresenter? onboardingPresenter;

  /// The app lock, forwarded to Settings for its Security section.
  final AppLockPresenter? appLockPresenter;

  /// Digital Assistant / Quick Settings / App Shortcut voice launch bridge.
  final VoiceAssistantPresenter? voiceAssistantPresenter;

  /// Set by [AppShell] when a home-screen widget is tapped; the hub consumes it
  /// and navigates to the matching screen.
  final ValueNotifier<WidgetLaunchAction?>? deepLinkRoute;

  /// Concrete storage, forwarded to Settings for the cloud-backup restore flow.
  final LocalStorageService? localStorage;

  /// Optional speech recognition service override (for deterministic tests).
  final SpeechInputService? speechService;

  @override
  State<HubScreen> createState() => _HubScreenState();
}

class _HubScreenState extends State<HubScreen> {
  int _lastHandledVoiceLaunchSeq = 0;

  @override
  void initState() {
    super.initState();
    widget.deepLinkRoute?.addListener(_handleDeepLink);
    widget.voiceAssistantPresenter?.addListener(_handleVoiceLaunch);
    // A deep-link or cold-start voice launch may already be pending.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleDeepLink();
      _handleVoiceLaunch();
    });
  }

  @override
  void dispose() {
    widget.deepLinkRoute?.removeListener(_handleDeepLink);
    widget.voiceAssistantPresenter?.removeListener(_handleVoiceLaunch);
    super.dispose();
  }

  void _handleVoiceLaunch() {
    final assistant = widget.voiceAssistantPresenter;
    final coach = widget.aiCoachPresenter;
    if (assistant == null || coach == null || !mounted) return;
    if (assistant.voiceLaunchSeq <= _lastHandledVoiceLaunchSeq) return;
    _lastHandledVoiceLaunchSeq = assistant.voiceLaunchSeq;
    AiChatSheet.show(
      context,
      presenter: coach,
      entryPoint: AiCoachEntryPoint.financeAdvisor,
      speechService: widget.speechService,
      autoStartVoice: true,
      voiceAutoSend: widget.settingsPresenter.voiceAutoSend,
    );
  }

  /// Navigates to the screen or modal a tapped home-screen widget points to.
  void _handleDeepLink() {
    final notifier = widget.deepLinkRoute;
    final action = notifier?.value;
    if (action == null || !mounted) return;
    notifier!.value = null; // consume so it fires once

    // Return to the Hub root before pushing a new destination so repeated
    // widget taps while the app is warm don't stack duplicate sheets/screens.
    Navigator.of(context).popUntil((route) => route.isFirst);

    switch (action.route) {
      case WidgetRoute.financeDashboard:
        _pushTreasuryScreen(context, initialTabIndex: 0);
        break;
      case WidgetRoute.financeBills:
        _pushTreasuryScreen(context, initialTabIndex: 2);
        break;
      case WidgetRoute.financeBudget:
        _pushTreasuryScreen(context, initialTabIndex: 3);
        break;
      case WidgetRoute.financeLogExpense:
        _openQuickLogSheet(context, TransactionType.outflow);
        break;
      case WidgetRoute.financeLogIncome:
        _openQuickLogSheet(context, TransactionType.inflow);
        break;
      case WidgetRoute.financeLogTransfer:
        _openQuickLogSheet(context, TransactionType.transfer);
        break;
      case WidgetRoute.financeScanReceipt:
        final ledger = widget.ledgerPresenter;
        if (ledger != null) {
          showPhotoLogSheet(context, ledger: ledger);
        }
        break;
      case WidgetRoute.financeCaptureInbox:
        final inbox = widget.captureInboxPresenter;
        if (inbox != null) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => CaptureInboxView(presenter: inbox),
            ),
          );
        }
        break;
      case WidgetRoute.financeAi:
      case WidgetRoute.financeAiPrompt:
        final coach = widget.aiCoachPresenter;
        if (coach != null) {
          AiChatSheet.show(
            context,
            presenter: coach,
            entryPoint: AiCoachEntryPoint.financeAdvisor,
            initialPrompt: action.prompt,
          );
        }
        break;
    }
  }

  void _openQuickLogSheet(BuildContext context, TransactionType initialType) {
    final ledger = widget.ledgerPresenter;
    if (ledger == null) return;
    final title = switch (initialType) {
      TransactionType.outflow => 'Log Expense',
      TransactionType.inflow => 'Log Income',
      TransactionType.transfer => 'Log Transfer',
    };
    AppBottomSheet.show(
      context: context,
      title: title,
      body: AddTransactionSheet(
        presenter: ledger,
        initialType: initialType,
      ),
    );
  }

  String _firstName() {
    // userDisplayName / userEmail reach into Supabase.instance, which throws
    // an assertion if accessed before AppShell's post-frame init runs (e.g.
    // on the very first build after a hot restart). Treat any failure here
    // as "not yet known" — the ListenableBuilder will rebuild once auth is
    // ready and resolve the real name.
    try {
      final name = widget.authPresenter?.userDisplayName;
      if (name != null && name.isNotEmpty) return name.split(' ').first;
      final email = widget.authPresenter?.userEmail ?? '';
      if (email.contains('@')) {
        final part = email.split('@').first.split('.').first;
        return part[0].toUpperCase() + part.substring(1).toLowerCase();
      }
    } catch (_) {
      // Supabase not yet initialized — fall through.
    }
    return 'Champion';
  }

  String _getGreeting() {
    final greetings = [
      'Hi',
      'Hello',
      'Hey',
      'Good day',
      'Welcome',
      'Greetings'
    ];
    final dayOfYear =
        DateTime.now().difference(DateTime(DateTime.now().year)).inDays;
    return greetings[dayOfYear % greetings.length];
  }

  String _getTitleText() {
    return '${_getGreeting()}, ${_firstName()}';
  }

  String _todayLabel() {
    return DateFormat('EEEE, MMMM d').format(DateTime.now());
  }

  Future<void> _refresh() async {
    await Future.wait([
      widget.fastingPresenter.loadState(),
      widget.questPresenter.reload(),
      if (widget.activityPresenter != null)
        widget.activityPresenter!.loadState(),
      if (widget.nutritionPresenter != null)
        widget.nutritionPresenter!.loadState(),
    ]);
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(_getTitleText(), style: AppTextStyles.headlineMedium),
          ),
          const SizedBox(height: 2),
          Text(
            _todayLabel(),
            style: AppTextStyles.bodySmall.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Widget header = _buildHeader(context);
    // Re-render whenever auth resolves so "Champion" updates to the real name.
    if (widget.authPresenter != null) {
      header = ListenableBuilder(
        listenable: widget.authPresenter!,
        builder: (ctx, _) => _buildHeader(ctx),
      );
    }

    // The docked quick-log bar needs both the ledger and nutrition pipelines;
    // omit it when either is unavailable (e.g. in widget tests).
    final ledger = widget.ledgerPresenter;
    final nutrition = widget.nutritionPresenter;
    final quickLogBar = (ledger != null && nutrition != null)
        ? _QuickLogBar(
            ledger: ledger,
            nutrition: nutrition,
            aiCoach: widget.aiCoachPresenter,
            speechService: widget.speechService,
            voiceAutoSend: widget.settingsPresenter.voiceAutoSend,
          )
        : null;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      bottomNavigationBar: quickLogBar,
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              pinned: true,
              toolbarHeight: 76,
              collapsedHeight: 76,
              titleSpacing: 0,
              surfaceTintColor: Colors.transparent,
              backgroundColor: theme.scaffoldBackgroundColor,
              title: header,
              actions: [
                HubStreakPill(nutrition: widget.nutritionPresenter),
                const SizedBox(width: AppSpacing.xs),
                _ModulesButton(
                  captureInbox: widget.captureInboxPresenter,
                  onPressed: () => _showModulesSheet(context),
                ),
                IconButton(
                  tooltip: 'Customize Hub',
                  icon: const Icon(Icons.tune_rounded),
                  onPressed: () => _showCustomizeSheet(context),
                ),
                IconButton(
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: () => _pushSettings(context),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
            ),
            // Fixed leading content above the reorderable card stack: the
            // three-ring hero (toggleable) + the adaptive coaching line. Not
            // reorderable. Top inset must exceed the hero rings' glow reach
            // (~2× glow sigma): the pinned app bar above is opaque and shears
            // off any halo that bleeds under it.
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.md,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    ListenableBuilder(
                      listenable: widget.hubPresenter,
                      builder: (ctx, _) => widget.hubPresenter.hideHeroRings
                          ? const SizedBox.shrink()
                          : Padding(
                              padding:
                                  const EdgeInsets.only(bottom: AppSpacing.md),
                              child: HubRingsHero(
                                fasting: widget.fastingPresenter,
                                nutrition: widget.nutritionPresenter,
                                activity: widget.activityPresenter,
                                treasury: widget.treasuryPresenter,
                                settings: widget.settingsPresenter,
                              ),
                            ),
                    ),
                    DailyBriefNudgyScope(
                      onAskNudgy: widget.aiCoachPresenter == null
                          ? null
                          : _openNudgyFromBrief,
                      child: HubCoachLine(
                        insights: widget.insightsPresenter,
                        nutrition: widget.nutritionPresenter,
                        treasury: widget.treasuryPresenter,
                        financialAnalysis: widget.financialAnalysisPresenter,
                        aiCoach: widget.aiCoachPresenter,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.xl,
              ),
              sliver: ListenableBuilder(
                listenable: widget.hubPresenter,
                builder: (ctx, _) {
                  if (widget.hubPresenter.cardOrder.isEmpty) {
                    return SliverToBoxAdapter(
                      child: AppCard(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.dashboard_customize_outlined,
                              size: 36,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Text(
                              'Your Hub is empty',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Add finance or health widgets, or use the Apps button above to jump to any page.',
                              textAlign: TextAlign.center,
                              style: AppTextStyles.bodySmall.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.md),
                            FilledButton.icon(
                              onPressed: () => _showCustomizeSheet(ctx),
                              icon: const Icon(Icons.tune_rounded, size: 18),
                              label: const Text('Customize Hub'),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return SliverReorderableList(
                    itemCount: widget.hubPresenter.cardOrder.length,
                    onReorderItem: (old, neo) {
                      HapticFeedback.mediumImpact();
                      final target = neo > old ? neo + 1 : neo;
                      widget.hubPresenter.reorderCards(old, target);
                    },
                    proxyDecorator: (child, index, animation) => Stack(
                      children: [
                        child,
                        // Border only over the card — stops before the 8px spacing.
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          bottom: AppSpacing.sm,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: theme.colorScheme.primary
                                    .withValues(alpha: 0.5),
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    itemBuilder: (ctx, i) {
                      final type = widget.hubPresenter.cardOrder[i];
                      return ReorderableDelayedDragStartListener(
                        key: ValueKey(type),
                        index: i,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                          child: _buildCard(type, ctx),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(HubCardType type, BuildContext context) {
    final isCompact = widget.hubPresenter.isCompact(type);
    return switch (type) {
      HubCardType.fasting => FastingHubCard(
          fasting: widget.fastingPresenter,
          onNavigate: () => _pushTimerTab(context),
          onStartFast: widget.fastingPresenter.startFast,
          onEndFast: () => _endFast(context),
          isCompact: isCompact,
        ),
      HubCardType.nutrition => widget.nutritionPresenter != null
          ? NutritionHubCard(
              nutrition: widget.nutritionPresenter!,
              onNavigate: () => _pushNutritionScreen(context),
              onLogMeal: () => _pushNutritionScreen(context),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.quests => QuestsHubCard(
          quests: widget.questPresenter,
          onNavigate: () => _pushQuestsTab(context),
          onCompleteQuest: (quest) => _markQuestDone(context, quest),
          isCompact: isCompact,
        ),
      HubCardType.activity => widget.activityPresenter != null
          ? ActivityHubCard(
              activity: widget.activityPresenter!,
              onNavigate: () => _pushActivityScreen(context),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.treasury => widget.treasuryPresenter != null
          ? TreasuryHubCard(
              treasury: widget.treasuryPresenter!,
              bills: widget.billsPresenter,
              onNavigate: () => _pushTreasuryScreen(context),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.stats => widget.authPresenter != null
          ? StatsHubCard(
              stats: widget.statsPresenter,
              onNavigate: () => _pushStatsScreen(context),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.weightLog => widget.nutritionPresenter != null
          ? WeightBodyHubCard(
              nutrition: widget.nutritionPresenter!,
              onOpenBody: () => _pushBodyMeasurementScreen(context),
              onOpenWeight: () => _pushWeightLogScreen(context),
            )
          : const SizedBox.shrink(),
      // Body is folded into the Weight slot (2-up tile); not a standalone card.
      HubCardType.bodyMeasurements => const SizedBox.shrink(),
      // Finance Hub Widget Suite
      HubCardType.financeNetWorth => widget.treasuryPresenter != null
          ? NetWorthHubCard(
              treasury: widget.treasuryPresenter!,
              onNavigate: () =>
                  _pushTreasuryScreen(context, initialTabIndex: 0),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeSpending => widget.treasuryPresenter != null
          ? SpendingPulseHubCard(
              treasury: widget.treasuryPresenter!,
              onNavigate: () => FullSpendingHistorySheet.show(
                context,
                widget.treasuryPresenter!,
              ),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeCategories => widget.treasuryPresenter != null
          ? CategoryBreakdownHubCard(
              treasury: widget.treasuryPresenter!,
              onNavigate: () => FullCategoryBreakdownSheet.show(
                context,
                widget.treasuryPresenter!,
              ),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeBudget => widget.treasuryPresenter != null
          ? BudgetHealthHubCard(
              treasury: widget.treasuryPresenter!,
              onNavigate: () =>
                  _pushTreasuryScreen(context, initialTabIndex: 3),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeBills => widget.treasuryPresenter != null
          ? UpcomingBillsHubCard(
              treasury: widget.treasuryPresenter!,
              bills: widget.billsPresenter,
              onNavigate: () =>
                  _pushTreasuryScreen(context, initialTabIndex: 2),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeAccounts => widget.treasuryPresenter != null
          ? AccountsHubCard(
              treasury: widget.treasuryPresenter!,
              onNavigate: () =>
                  _pushTreasuryScreen(context, initialTabIndex: 0),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeCredit => widget.treasuryPresenter != null
          ? CreditCardsHubCard(
              treasury: widget.treasuryPresenter!,
              bills: widget.billsPresenter,
              onNavigate: () =>
                  _pushTreasuryScreen(context, initialTabIndex: 0),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeOutlook => widget.treasuryPresenter != null
          ? CashOutlookHubCard(
              treasury: widget.treasuryPresenter!,
              onNavigate: () =>
                  _pushTreasuryScreen(context, initialTabIndex: 0),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeGoals => widget.treasuryPresenter != null
          ? GoalsSavingsHubCard(
              treasury: widget.treasuryPresenter!,
              onNavigate: () =>
                  _pushTreasuryScreen(context, initialTabIndex: 6),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeRecentTxns => widget.treasuryPresenter != null
          ? RecentActivityHubCard(
              treasury: widget.treasuryPresenter!,
              onNavigate: () =>
                  _pushTreasuryScreen(context, initialTabIndex: 1),
              onAddTransaction: widget.ledgerPresenter == null
                  ? null
                  : () => _openAddTransactionSheet(context),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
      HubCardType.financeCaptureInbox => widget.captureInboxPresenter != null
          ? CaptureInboxHubCard(
              inbox: widget.captureInboxPresenter!,
              onNavigate: () => _pushCaptureInboxScreen(context),
              isCompact: isCompact,
            )
          : const SizedBox.shrink(),
    };
  }

  void _showModulesSheet(BuildContext context) {
    AppBottomSheet.show(
      context: context,
      title: 'Go to',
      body: HubModulesSheet(
        onOpenTreasuryTab: (tab) =>
            _pushTreasuryScreen(context, initialTabIndex: tab),
        captureInbox: widget.captureInboxPresenter,
        onOpenCaptureInbox: widget.captureInboxPresenter == null
            ? null
            : () => _pushCaptureInboxScreen(context),
        onOpenNutrition: widget.nutritionPresenter == null
            ? null
            : () => _pushNutritionScreen(context),
        onOpenFasting: () => _pushTimerTab(context),
        onOpenActivity: widget.activityPresenter == null
            ? null
            : () => _pushActivityScreen(context),
        onOpenWeight: widget.nutritionPresenter == null
            ? null
            : () => _pushWeightLogScreen(context),
        onOpenBody: widget.nutritionPresenter == null
            ? null
            : () => _pushBodyMeasurementScreen(context),
        onOpenQuests: () => _pushQuestsTab(context),
        onOpenStats: widget.authPresenter == null
            ? null
            : () => _pushStatsScreen(context),
      ),
    );
  }

  void _showCustomizeSheet(BuildContext context) {
    AppBottomSheet.show(
      context: context,
      title: 'Customize Hub',
      useDraggableScrollableSheet: true,
      initialChildSize: 0.78,
      body: CustomizeHubSheet(
        presenter: widget.hubPresenter,
        settings: widget.settingsPresenter,
        fasting: widget.fastingPresenter,
        nutrition: widget.nutritionPresenter,
        treasury: widget.treasuryPresenter,
      ),
    );
  }

  // ── Navigation ──────────────────────────────────────────────────────────────

  void _openNudgyFromBrief() {
    final coach = widget.aiCoachPresenter;
    if (coach == null || !mounted) return;
    AiChatSheet.show(
      context,
      presenter: coach,
      entryPoint: AiCoachEntryPoint.financeAdvisor,
    );
  }

  void _pushTimerTab(BuildContext context) {
    final coach = widget.aiCoachPresenter;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (routeContext) => Scaffold(
          appBar: AppBar(
            title: const Text('Fasting'),
            actions: [
              if (coach != null)
                IconButton(
                  icon: Icon(
                    Icons.auto_awesome,
                    color: Theme.of(routeContext).colorScheme.primary,
                  ),
                  tooltip: 'Ask Nudgy',
                  constraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  onPressed: () => AiChatSheet.show(
                    routeContext,
                    presenter: coach,
                    entryPoint: AiCoachEntryPoint.fasting,
                  ),
                ),
            ],
          ),
          body: TimerTab(presenter: widget.fastingPresenter),
        ),
      ),
    );
  }

  void _pushNutritionScreen(BuildContext context) {
    final n = widget.nutritionPresenter;
    if (n == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NutritionScreen(
            presenter: n, aiCoachPresenter: widget.aiCoachPresenter),
      ),
    );
  }

  void _pushWeightLogScreen(BuildContext context) {
    final n = widget.nutritionPresenter;
    if (n == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => WeightLogScreen(presenter: n)),
    );
  }

  void _pushBodyMeasurementScreen(BuildContext context) {
    final n = widget.nutritionPresenter;
    if (n == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MeasurementLogScreen(presenter: n)),
    );
  }

  void _pushQuestsTab(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => QuestsTab(presenter: widget.questPresenter)),
    );
  }

  void _pushActivityScreen(BuildContext context) {
    final ap = widget.activityPresenter;
    if (ap == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ap.isHealthConnectAvailable && !ap.hasHealthPermission
            ? ActivityPermissionScreen(presenter: ap)
            : ActivityScreen(presenter: ap),
      ),
    );
  }

  void _pushCaptureInboxScreen(BuildContext context) {
    final inbox = widget.captureInboxPresenter;
    if (inbox == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CaptureInboxView(presenter: inbox)),
    );
  }

  void _openAddTransactionSheet(BuildContext context) {
    final ledger = widget.ledgerPresenter;
    if (ledger == null) return;
    AppBottomSheet.show(
      context: context,
      title: 'Log Transaction',
      body: AddTransactionSheet(
        presenter: ledger,
        initialDate: ledger.selectedDate,
      ),
    );
  }

  void _pushTreasuryScreen(BuildContext context, {int initialTabIndex = 0}) {
    final dash = widget.treasuryPresenter;
    final ledger = widget.ledgerPresenter;
    final bills = widget.billsPresenter;
    final budget = widget.budgetPresenter;
    final history = widget.historyPresenter;
    final installments = widget.installmentPresenter;
    final groceryCart = widget.groceryCartPresenter;
    if (dash == null ||
        ledger == null ||
        bills == null ||
        budget == null ||
        history == null ||
        installments == null ||
        groceryCart == null) {
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TreasuryModuleView(
          dashPresenter: dash,
          ledgerPresenter: ledger,
          billsPresenter: bills,
          budgetPresenter: budget,
          historyPresenter: history,
          installmentPresenter: installments,
          groceryCartPresenter: groceryCart,
          captureInboxPresenter: widget.captureInboxPresenter,
          nutritionPresenter: widget.nutritionPresenter,
          syncPresenter: widget.syncPresenter,
          aiCoachPresenter: widget.aiCoachPresenter,
          financialAnalysisPresenter: widget.financialAnalysisPresenter,
          initialTabIndex: initialTabIndex,
        ),
      ),
    );
  }

  void _pushStatsScreen(BuildContext context) {
    final auth = widget.authPresenter;
    if (auth == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          body: StatsView(
            presenter: widget.statsPresenter,
            fastingPresenter: widget.fastingPresenter,
            authPresenter: auth,
            settingsPresenter: widget.settingsPresenter,
            syncPresenter: widget.syncPresenter,
            aiCoachPresenter: widget.aiCoachPresenter,
          ),
        ),
      ),
    );
  }

  void _pushSettings(BuildContext context) {
    final auth = widget.authPresenter;
    if (auth == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          fastingPresenter: widget.fastingPresenter,
          authPresenter: auth,
          settingsPresenter: widget.settingsPresenter,
          syncPresenter: widget.syncPresenter,
          nutritionPresenter: widget.nutritionPresenter,
          statsPresenter: widget.statsPresenter,
          aiCoachPresenter: widget.aiCoachPresenter,
          updatePresenter: widget.updatePresenter,
          localStorage: widget.localStorage,
          onboardingPresenter: widget.onboardingPresenter,
          appLockPresenter: widget.appLockPresenter,
          captureInboxPresenter: widget.captureInboxPresenter,
          voiceAssistantPresenter: widget.voiceAssistantPresenter,
          financialAnalysisPresenter: widget.financialAnalysisPresenter,
        ),
      ),
    );
  }

  // ── Quick actions ────────────────────────────────────────────────────────────

  Future<void> _endFast(BuildContext context) async {
    final (xp, _) = await widget.fastingPresenter.stopFast();
    if (context.mounted) {
      AppToast.success(
          context, xp > 0 ? 'Fast complete! +$xp XP' : 'Fast ended');
    }
  }

  Future<void> _markQuestDone(BuildContext context, Quest quest) async {
    final (xp, isCrit) = await widget.questPresenter.completeQuest(quest.id);
    if (context.mounted) {
      final label = isCrit ? 'Critical! +$xp XP' : '+$xp XP';
      AppToast.success(context, '${quest.title} done · $label');
    }
  }
}

// ── Modules launcher button ───────────────────────────────────────────────────
class _ModulesButton extends StatelessWidget {
  const _ModulesButton({
    required this.onPressed,
    this.captureInbox,
  });

  final VoidCallback onPressed;
  final CaptureInboxPresenter? captureInbox;

  @override
  Widget build(BuildContext context) {
    final inbox = captureInbox;
    final button = IconButton(
      tooltip: 'All pages',
      icon: const Icon(Icons.apps_rounded),
      onPressed: onPressed,
    );
    if (inbox == null) return button;
    return ListenableBuilder(
      listenable: inbox,
      builder: (context, _) {
        final hasPending = inbox.hasPending;
        return Stack(
          alignment: Alignment.center,
          children: [
            button,
            if (hasPending)
              Positioned(
                top: 10,
                right: 10,
                child: IgnorePointer(
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.error,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ── Quick-log bar ─────────────────────────────────────────────────────────────
//
// Persistent docked logger that replaces the old expandable feature FAB. One
// input feeds two existing pipelines: a [QuickLogRouter] heuristic sends money
// entries to [LedgerPresenter]'s chat (cloud→on-device→form) and food/exercise
// to [NutritionPresenter.parseChat] (cloud→on-device→rules). Finance shows the
// same inline confirm/clarify panel as the Finance hub card; nutrition commits
// directly and toasts. Feature navigation now lives on the hub cards.

class _QuickLogBar extends StatefulWidget {
  const _QuickLogBar({
    required this.ledger,
    required this.nutrition,
    this.aiCoach,
    this.speechService,
    this.voiceAutoSend = true,
  });

  final LedgerPresenter ledger;
  final NutritionPresenter nutrition;

  /// When present, the bar becomes dual-mode: the ✨ button opens the
  /// conversational financial advisor over the Hub; the text field keeps
  /// quick-logging inline as before.
  final AiCoachPresenter? aiCoach;
  final SpeechInputService? speechService;
  final bool voiceAutoSend;

  @override
  State<_QuickLogBar> createState() => _QuickLogBarState();
}

class _QuickLogBarState extends State<_QuickLogBar> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  late final VoiceInputPresenter _voice =
      VoiceInputPresenter(service: widget.speechService);
  bool _sending = false;
  String? _lastToastSummary;

  LedgerPresenter get _ledger => widget.ledger;
  NutritionPresenter get _nutrition => widget.nutrition;
  AiCoachPresenter? get _aiCoach => widget.aiCoach;

  /// Snap a photo to log — a receipt (→ ledger expense) or a meal (→ nutrition).
  void _openPhotoLog() {
    unawaited(_voice.cancel());
    _focus.unfocus();
    showPhotoLogSheet(context, ledger: _ledger, nutrition: _nutrition);
  }

  /// Expand the bar into the conversational financial advisor (opens over the
  /// Hub as a draggable sheet; dismissing it returns to the pinned bar).
  void _openAdvisor({bool autoStartVoice = false}) {
    final coach = _aiCoach;
    if (coach == null) return;
    unawaited(_voice.cancel());
    _focus.unfocus();
    AiChatSheet.show(
      context,
      presenter: coach,
      entryPoint: AiCoachEntryPoint.financeAdvisor,
      speechService: widget.speechService,
      autoStartVoice: autoStartVoice,
      voiceAutoSend: widget.voiceAutoSend,
    );
  }

  @override
  void initState() {
    super.initState();
    _ledger.addListener(_onLedgerChange);
  }

  @override
  void dispose() {
    _ledger.removeListener(_onLedgerChange);
    _voice.dispose();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Mirrors the Finance hub card: surface the post-commit toast and, when the
  /// AI hands back to the form, open the prefilled sheet. Guarded on route
  /// currency so it doesn't fire while a module is pushed on top of the hub.
  void _onLedgerChange() {
    if (!mounted) return;
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (!isCurrent) return;

    final summary = _ledger.lastCommittedSummary;
    if (summary != null && summary != _lastToastSummary) {
      _lastToastSummary = summary;
      AppToast.success(context, summary);
      _ledger.clearLastCommittedSummary();
    }

    if (_ledger.pendingFormPrefill != null && !_drainingToForm) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _drainToForm();
      });
    }
  }

  /// True while [_drainToForm] is walking the queue, so a notify raised by the
  /// form's own commit doesn't start a second, overlapping walk.
  bool _drainingToForm = false;

  /// Opens the prefilled sheet for the pending leftover, then for each one
  /// still queued behind it. One message can describe several transactions and
  /// leave more than one unresolved; opening only the first dropped the rest.
  Future<void> _drainToForm() async {
    if (_drainingToForm) return;
    _drainingToForm = true;
    try {
      var prefill = _ledger.pendingFormPrefill;
      _ledger.consumeFormPrefill();
      while (prefill != null && mounted) {
        final remaining = _ledger.queuedFormPrefillCount;
        if (remaining > 0) {
          AppToast.show(
            context,
            '$remaining more from that message after this one',
          );
        }
        await _openFormSheet(prefill);
        if (!mounted) return;
        prefill = _ledger.takeNextFormPrefill();
      }
    } finally {
      _drainingToForm = false;
    }
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    unawaited(_voice.cancel());
    setState(() => _sending = true);
    try {
      _ctrl.clear();
      final target = _routeFor(text);
      if (target == QuickLogTarget.finance) {
        // Mobile clarify flow — the inline panel drives confirm/clarify.
        await _ledger.sendChatInput(text);
      } else {
        // Count before/after so a silent no-op (e.g. the IF-sync eating-window
        // gate) doesn't toast a stale earlier entry.
        final before = _nutrition.chatMessages.length;
        await _nutrition.parseChat(text);
        _toastNutritionResult(before);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  QuickLogTarget _routeFor(String text) {
    // A reply mid-finance-clarify stays with the ledger — don't re-route a
    // bare answer like "BPI" or "yes" back through the heuristic.
    if (_ledger.chatState.phase == ChatPhase.clarifying) {
      return QuickLogTarget.finance;
    }
    final accountNames = {for (final a in _ledger.accounts) a.name};
    return QuickLogRouter.route(text, accountNames: accountNames);
  }

  /// Nutrition commits synchronously to the feed, so after [parseChat] resolves
  /// we either toast the just-logged entry or leave the error chip showing.
  void _toastNutritionResult(int beforeCount) {
    if (!mounted || _nutrition.chatParseError != null) return;
    final messages = _nutrition.chatMessages;
    if (messages.length <= beforeCount) return; // nothing was committed
    final summary = _nutritionSummary(messages.last);
    if (summary != null) AppToast.success(context, summary);
  }

  String? _nutritionSummary(ChatMessage m) {
    if (m.kind == ChatMessageKind.exercise) {
      final e = m.exerciseEntry;
      if (e == null) return null;
      return 'Logged ${e.name} · ${e.caloriesBurned} kcal burned';
    }
    if (m.foodItems.isEmpty) return null;
    final names = m.foodItems.map((f) => f.name).join(', ');
    final kcal = m.foodItems.fold<int>(0, (sum, f) => sum + f.calories);
    return 'Logged $names · $kcal kcal';
  }

  /// Awaited by [_drainToForm], so each leftover gets its own form in turn
  /// rather than all of them racing into one.
  Future<void> _openFormSheet(ParsedTransaction prefill) {
    return AppBottomSheet.show(
      context: context,
      title: 'Log Transaction',
      body: AddTransactionSheet(
        presenter: _ledger,
        prefill: prefill,
        initialDate: _ledger.selectedDate,
      ),
    );
  }

  String _hint() {
    if (_ledger.chatState.phase == ChatPhase.clarifying) return 'Reply…';
    if (_aiCoach != null) return 'Log food or money — or tap ✨ to ask…';
    return 'Log food or an expense…';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      // As a Scaffold bottomNavigationBar, this isn't lifted above the keyboard
      // automatically — the body shrinks but the bar stays put and gets covered.
      // Pad by the keyboard inset so the input rides up with the keyboard and
      // stays visible. Zero when the keyboard is dismissed.
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.sm,
              AppSpacing.sm,
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([_ledger, _nutrition, _voice]),
              builder: (context, _) {
                final busy = _sending ||
                    _nutrition.isChatParsing ||
                    _ledger.chatState.phase == ChatPhase.classifying;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildResponseArea(cs),
                    Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: IconButton(
                            icon: const Icon(Icons.photo_camera_outlined),
                            color: cs.primary,
                            tooltip: 'Log from photo',
                            onPressed: busy ? null : _openPhotoLog,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        if (_aiCoach != null) ...[
                          GestureDetector(
                            onLongPress: busy
                                ? null
                                : () {
                                    HapticFeedback.mediumImpact();
                                    _openAdvisor(autoStartVoice: true);
                                  },
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: IconButton(
                                icon: const Icon(Icons.auto_awesome_outlined),
                                color: cs.primary,
                                tooltip: 'Ask Nudgy (long-press for voice)',
                                onPressed: busy ? null : _openAdvisor,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                        ],
                        Expanded(
                          child: TextField(
                            controller: _ctrl,
                            focusNode: _focus,
                            enabled: !busy,
                            style: AppTextStyles.bodyMedium,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                            decoration: InputDecoration(
                              hintText: _voice.hintOr(_hint()),
                              hintStyle: AppTextStyles.bodyMedium.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                              filled: true,
                              fillColor: cs.surfaceContainerHigh,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        VoiceMicButton(
                          presenter: _voice,
                          controller: _ctrl,
                          enabled: !busy,
                          idleColor: cs.primary,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: IconButton(
                            icon: busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Icon(Icons.send_rounded),
                            color: cs.primary,
                            tooltip: 'Log',
                            onPressed: busy ? null : _send,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Finance chat state takes the panel when active (it needs confirm/clarify);
  /// otherwise a nutrition parse error gets a dismissible chip.
  Widget _buildResponseArea(ColorScheme cs) {
    final financeActive = _ledger.chatHardError != null ||
        _ledger.chatState.phase != ChatPhase.idle ||
        _ledger.chatState.lastStep != null;
    if (financeActive) return LedgerChatPanel(ledger: _ledger);

    final error = _nutrition.chatParseError;
    if (error != null) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: AppSpacing.sm),
        padding: const EdgeInsets.all(AppSpacing.sm),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 16, color: cs.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                error,
                style: AppTextStyles.bodySmall.copyWith(color: cs.error),
              ),
            ),
            IconButton(
              icon: Icon(Icons.close, color: cs.onSurfaceVariant, size: 18),
              onPressed: _nutrition.clearChatParseError,
              tooltip: 'Dismiss',
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      );
    }
    return const SizedBox(width: double.infinity);
  }
}
