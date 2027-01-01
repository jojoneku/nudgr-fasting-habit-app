import 'package:intermittent_fasting/presenters/bills_receivables_presenter.dart';
import 'package:intermittent_fasting/presenters/budget_presenter.dart';
import 'package:intermittent_fasting/presenters/capture_inbox_presenter.dart';
import 'package:intermittent_fasting/presenters/finance_actions_executor.dart';
import 'package:intermittent_fasting/presenters/financial_analysis_presenter.dart';
import 'package:intermittent_fasting/presenters/finance_view_reader.dart';
import 'package:intermittent_fasting/presenters/grocery_cart_presenter.dart';
import 'package:intermittent_fasting/presenters/installment_presenter.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/presenters/stats_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_dashboard_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_history_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_month_scope.dart';
import 'package:intermittent_fasting/services/ai_coach_service.dart';
import 'package:intermittent_fasting/services/capture_bridge_service.dart';
import 'package:intermittent_fasting/services/cloud_ai_coach_service.dart';
import 'package:intermittent_fasting/services/finance_personal_dictionary.dart';
import 'package:intermittent_fasting/services/notification_service.dart';
import 'package:intermittent_fasting/services/on_device_ai_coach_service.dart';
import 'package:intermittent_fasting/services/storage_service.dart';
import 'package:intermittent_fasting/services/summary_batch_service.dart';

/// The Treasury presenter graph, assembled and wired in one place.
///
/// The mobile shell (`home_screen.dart`) and the web shell
/// (`treasury_web_app.dart`) both need the same seven presenters connected the
/// same way. They used to hand-assemble that graph independently, and it drifted
/// — which is how the module accumulated its cross-page staleness bugs: one root
/// would wire a dependency the other didn't, and a newly-added dependency had to
/// be remembered twice.
///
/// The rule this class exists to enforce: **cross-presenter wiring lives here,
/// nowhere else.** A root asks for the graph and gets one that is correct by
/// construction; it cannot forget a hook it never had to write. When a new
/// dependency appears, it is added once, and both platforms get it.
///
/// The presenters themselves stay independently constructible — tests and
/// single-screen mounts build exactly what they need — so this is a convenience
/// for composition roots, not a service locator.
class TreasuryPresenters {
  /// Shared "month being read" across Ledger, Bills, Budget and Installments,
  /// so paging one tab to June doesn't leave the others in the current month.
  final TreasuryMonthScope monthScope;

  /// Owns accounts, transactions and categories — the other presenters mirror
  /// their copies off this one. Its accounts carry each credit account's live
  /// installment hold, derived from [installments]' plans.
  final LedgerPresenter ledger;

  /// Owns budgets and budget groups.
  final BudgetPresenter budget;

  /// Owns bills, receivables and budgeted expenses.
  final BillsReceivablesPresenter bills;

  /// Reports on everything and owns nothing: it mirrors accounts, transactions
  /// and categories from [ledger], budgets and groups from [budget], and bills,
  /// receivables and set-asides from [bills] — subscribing to each owner rather
  /// than keeping copies only its own `load()` refreshes.
  final TreasuryDashboardPresenter dashboard;

  /// Reports on closed months and the month-by-month grids, owning none of it:
  /// it mirrors accounts, transactions and categories from [ledger]. The AI
  /// advisor reads these grids on every message, so a copy refreshed only by
  /// its own `load()` would have Nudgy quoting a ledger the user had already
  /// changed.
  final TreasuryHistoryPresenter history;
  final InstallmentPresenter installments;
  final GroceryCartPresenter groceryCart;

  /// Owns the Capture Inbox rows (Plan 070): notifications the Android
  /// listener queued, parsed into drafts, waiting for approve / decline.
  /// Reads accounts and categories live off [ledger]; approval posts through
  /// [ledger]'s mutators. Web and iOS get a [NullCaptureBridge] and an inbox
  /// that is simply empty.
  final CaptureInboxPresenter captureInbox;

  /// Runs the tools Nudgy calls. Owns nothing: reads come off [bills] and
  /// [budget], `getView` reads every screen's presenter through a
  /// [FinanceViewReader], transactions go to [ledger]'s review card, and every
  /// write goes back through their mutators.
  ///
  /// Assembled here rather than in a shell because it needs two owners at once,
  /// and building it by hand in each shell is how mobile and web drift apart.
  final FinanceActionsExecutor financeActions;

  /// Grounded Daily / Weekly / Monthly / Quarterly / Yearly financial summaries.
  /// Subscribes to [ledger], [budget], and [bills] directly.
  final FinancialAnalysisPresenter financialAnalysis;

  TreasuryPresenters._({
    required this.monthScope,
    required this.ledger,
    required this.budget,
    required this.dashboard,
    required this.bills,
    required this.history,
    required this.installments,
    required this.groceryCart,
    required this.captureInbox,
    required this.financeActions,
    required this.financialAnalysis,
  });

  /// Builds the graph.
  ///
  /// Construction order is load-bearing and is the reason this lives in one
  /// place: budget and bills need the ledger, and the dashboard subscribes to
  /// all three, so it is built last.
  ///
  /// [ai] and [cloudAi] are the ledger's natural-language tiers — mobile passes
  /// both, web passes the cloud tier only (there is no on-device model in a
  /// browser). Everything else is platform-agnostic.
  factory TreasuryPresenters({
    required StorageService storage,
    required StatsPresenter stats,
    AiCoachService? ai,
    AiCoachService? cloudAi,
    FinancePersonalDictionary? financeDict,
    NotificationService? notifications,
    TreasuryMonthScope? monthScope,
    CaptureBridgeService? captureBridge,
    SummaryBatchBridge? summaryBatchBridge,
  }) {
    final scope = monthScope ?? TreasuryMonthScope();

    final ledger = LedgerPresenter(
      storage,
      stats,
      ai: ai,
      cloudAi: cloudAi,
      financeDict: financeDict,
      monthScope: scope,
    );

    // Owners first, reporters last: the dashboard subscribes to all three, so
    // each has to exist before it does.
    //
    final installments = InstallmentPresenter(
      storage,
      ledger,
      stats,
      monthScope: scope,
    );

    // The ledger hands out each credit account with its installment hold —
    // what the plans will still bill — and that hold is derived from the
    // plans, which [installments] owns. So the ledger subscribes to the owner
    // instead of re-reading plans from storage or persisting the hold, which
    // left a cold start showing the hold from one write ago. Wired here, after
    // the owner exists: the ledger has to be built first, since the plans
    // presenter takes it.
    ledger.watchInstallmentPlans(
      installments,
      () => installments.allInstallments,
    );

    // Bills is built before budget because budget now reads set-asides from it
    // (Plan 060) — a savings row's target is the recurring set-aside that funds
    // it. Safe in this order: bills holds no reference to budget, so there is
    // no cycle to invert.
    final bills = BillsReceivablesPresenter(
      storage,
      ledger,
      stats,
      notifications: notifications,
      monthScope: scope,
      installments: installments,
    );

    final budget = BudgetPresenter(
      storage,
      stats,
      ledger,
      notifications,
      scope,
      bills,
    );

    // The dashboard also reads the installment plans, for the installment
    // months its next-month forecast counts.
    final dashboard = TreasuryDashboardPresenter(
        storage, ledger, budget, bills, null, installments);

    final history = TreasuryHistoryPresenter(storage, ledger);
    final groceryCart = GroceryCartPresenter(storage, ledger: ledger);
    // The inbox needs the ledger's accounts/categories to parse and its
    // mutators to post; it owns only its own rows. Mobile passes the Android
    // bridge; everywhere else the null bridge keeps the inbox inert.
    final captureInbox = CaptureInboxPresenter(
      storage,
      ledger,
      captureBridge ?? const NullCaptureBridge(),
      dict: financeDict,
      aiDecider:
          (cloudAi is CloudAiCoachService || ai is OnDeviceAiCoachService)
              ? (raw, accounts, categories) async {
                  if (cloudAi is CloudAiCoachService) {
                    final cloud = await cloudAi.classifyCapturedNotification(
                      raw: raw,
                      accounts: accounts,
                      categories: categories,
                    );
                    if (cloud != null) return cloud;
                  }
                  if (ai is OnDeviceAiCoachService) {
                    return ai.classifyCapturedNotification(
                      raw: raw,
                      accounts: accounts,
                      categories: categories,
                    );
                  }
                  return null;
                }
              : null,
    );

    final financialAnalysis = FinancialAnalysisPresenter(
      storage: storage,
      ledger: ledger,
      budget: budget,
      bills: bills,
      onDeviceAi: ai,
      cloudAi: cloudAi,
      batchBridge: summaryBatchBridge,
    );

    return TreasuryPresenters._(
      monthScope: scope,
      ledger: ledger,
      budget: budget,
      dashboard: dashboard,
      bills: bills,
      history: history,
      installments: installments,
      groceryCart: groceryCart,
      captureInbox: captureInbox,
      financialAnalysis: financialAnalysis,
      financeActions: FinanceActionsExecutor(
        bills: bills,
        budget: budget,
        // Transactions are the ledger's to own; the executor only hands
        // Nudgy's rows to its review card.
        ledger: ledger,
        installments: installments,
        dashboard: dashboard,
        // getView reads each screen off the presenter that renders it, so
        // Nudgy quotes the figure the user sees.
        views: FinanceViewReader(
          ledger: ledger,
          budget: budget,
          bills: bills,
          dashboard: dashboard,
          history: history,
          installments: installments,
          groceryCart: groceryCart,
        ),
      ),
    );
  }

  /// Loads every presenter concurrently. A failure in one is logged by the
  /// caller's error handling rather than aborting the rest.
  List<Future<void>> loadAll() => [
        ledger.load(),
        dashboard.load(),
        budget.load(),
        bills.load(),
        history.load(),
        installments.load(),
        groceryCart.load(),
        captureInbox.load(),
        financialAnalysis.load(),
      ];

  void dispose() {
    // Dependants first, so nothing notifies into a disposed listener.
    financialAnalysis.dispose();
    captureInbox.dispose();
    groceryCart.dispose();
    installments.dispose();
    history.dispose();
    bills.dispose();
    dashboard.dispose();
    budget.dispose();
    ledger.dispose();
    monthScope.dispose();
  }
}
