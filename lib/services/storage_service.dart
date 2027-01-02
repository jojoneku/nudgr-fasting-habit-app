import '../models/activity_goals.dart';
import '../models/activity_log.dart';
import '../models/advisor_conversation.dart';
import '../models/advisor_profile.dart';
import '../models/ai_chat_message.dart';
import '../models/ai_financial_analysis.dart';
import '../models/daily_nutrition_log.dart';
import '../models/fasting_log.dart';
import '../models/food_template.dart';
import '../models/habit_routine.dart';
import '../models/nutrition_goals.dart';
import '../models/quest.dart';
import '../models/quest_achievement.dart';
import '../models/tdee_profile.dart';
import '../models/user_stats.dart';
import '../models/finance/bill.dart';
import '../models/finance/budget.dart';
import '../models/finance/budget_group_def.dart';
import '../models/finance/installment.dart';
import '../models/finance/budgeted_expense.dart';
import '../models/finance/finance_category.dart';
import '../models/finance/financial_account.dart';
import '../models/finance/monthly_summary.dart';
import '../models/finance/receivable.dart';
import '../models/finance/finance_dict_entry.dart';
import '../models/finance/transaction_record.dart';
import '../models/finance/captured_transaction.dart';
import '../models/finance/capture_settings.dart';
import '../models/grocery/cart_item.dart';
import '../models/grocery/remembered_price.dart';
import '../models/grocery/saved_trip.dart';
import '../models/food_feedback.dart';
import '../models/notification_preferences.dart';
import '../models/personal_food_entry.dart';
import '../models/body_measurement_entry.dart';
import '../models/weight_entry.dart';
import '../models/insight.dart';

abstract class StorageService {
  static const String keyIsFasting = 'isFasting';
  static const String keyStartTime = 'startTime';
  static const String keyEatingStartTime = 'eatingStartTime';
  static const String keyElapsedSeconds = 'elapsedSeconds';
  static const String keyFastingGoalHours = 'fastingGoalHours';
  static const String keyHistory = 'history';
  static const String keyQuests = 'quests';
  static const String keyUserStats = 'userStats';
  static const String keyLastPenaltyCheckDate = 'lastPenaltyCheckDate';
  static const String keyQuestRoutines = 'quest_routines';
  static const String keyQuestAchievements = 'quest_achievements';
  static const String keyQuestPenaltyCheckDate = 'questPenaltyCheckDate';
  static const String keyNutritionLogs = 'nutritionLogs';
  static const String keyNutritionGoals = 'nutritionGoals';
  static const String keyNutritionStreak = 'nutritionStreak';
  static const String keyNutritionGoalMetDate = 'nutritionGoalMetDate';
  static const String keyTdeeProfile = 'tdeeProfile';
  static const String keyFoodLibrary = 'foodLibrary';
  static const String keyLogStreak = 'nutritionLogStreak';
  static const String keyLogStreakDate = 'nutritionLogStreakDate';
  // Per-day credit ledgers — idempotency for retroactive (backdated) XP.
  static const String keyCalorieGoalCreditedDates =
      'nutrition.calorieGoalCreditedDates';
  static const String keyProteinGoalCreditedDates =
      'nutrition.proteinGoalCreditedDates';
  static const String keyStreakMilestonePaid = 'nutrition.streakMilestonePaid';
  // Budget-over-threshold warnings already shown, keyed "YYYY-MM/budgetId" so a
  // warning fires once per month-crossing and survives app restarts (otherwise
  // it re-fired on every cold reopen). Local-only — device UX state.
  static const String keyWarnedBudgetKeys = 'finance.warnedBudgetKeys';
  // One-time XP awards already granted, keyed by a namespaced string (e.g.
  // "bills.allPaid/YYYY-MM", "installment.complete/<id>"). Prevents re-awarding
  // XP via unpay/re-pay cycles. Local-only — device bookkeeping, like
  // [keyWarnedBudgetKeys]; the stats XP total itself is what syncs.
  static const String keyAwardedXpKeys = 'rpg.awardedXpKeys';
  // Dismissed auto-statement keys, keyed "accountId|YYYY-MM" so a deleted
  // statement is not auto-regenerated every time the page loads.
  static const String keyDismissedStatementKeys =
      'finance.dismissedStatementKeys';
  static const String keyActivityLogs = 'activityLogs';
  static const String keyActivityGoals = 'activityGoals';
  static const String keyActivityGoalMetDate = 'activityGoalMetDate';
  static const String keyActivityStreak = 'activityStreak';
  static const String keyPreferredStepsSource = 'preferredStepsSourceId';
  static const String keyChatMessages = 'nutritionChatMessages';
  static const String keyAdvisorHistory = 'advisorChatHistory';
  static const String keyAdvisorConversations = 'advisorConversations';
  static const String keyAdvisorProfile = 'advisorProfile';
  static const String keyAdvisorOpenBatch = 'advisorOpenBatch';
  static const String keyFinancialAccounts = 'finance_accounts';
  static const String keyTransactions = 'finance_transactions';
  static const String keyFinanceCategories = 'finance_categories';
  static const String keyBudgets = 'finance_budgets';
  static const String keyBudgetGroups = 'finance_budget_groups';
  static const String keyBudgetedExpenses = 'finance_budgeted_expenses';
  static const String keyBills = 'finance_bills';
  static const String keyReceivables = 'finance_receivables';
  static const String keyMonthlySummaries = 'finance_monthly_summaries';
  static const String keyInstallments = 'finance_installments';
  // Capture Inbox (Plan 070). The rows sync as finance records
  // (table `finance_capture_inbox`); the settings are per device — notification
  // access is granted per device — so they are scoped but never synced.
  static const String keyCaptureInbox = 'finance_capture_inbox';
  static const String keyCaptureSettings = 'finance.captureSettings';
  static const String keyPersonalFoodDict = 'personalFoodDict';
  static const String keyFinanceDictionary = 'finance.personalDict';
  static const String keyFoodFeedback = 'nutrition.foodFeedback';
  static const String kThemeMode = 'themeMode';
  static const String kUseCloudAi = 'useCloudAi';
  static const String kOnDeviceModelId = 'onDeviceModelId';
  // Voice input auto-send preference — DEVICE-LEVEL / UNSCOPED.
  static const String kVoiceAutoSend = 'voice.autoSend';
  // Nudgy persona preference (preset + optional tone-only custom style) —
  // DEVICE-LEVEL / UNSCOPED, applies to both Cloud and On-device AI.
  static const String kNudgyPersonaPreset = 'ai.nudgyPersonaPreset';
  static const String kNudgyCustomPersona = 'ai.nudgyCustomPersona';
  // Hub hero-ring slot config — DEVICE-LEVEL / UNSCOPED, like [kThemeMode]
  // (it's a UI layout preference). Empty/absent ⇒ auto-resolved default.
  static const String kHeroSlots = 'hub.heroSlots';
  // Hub card (module) order — DEVICE-LEVEL / UNSCOPED, like [kHeroSlots].
  // Stored as HubCardType enum names. Empty/absent ⇒ default priority order.
  static const String kHubCardOrder = 'hub.cardOrder';
  static const String kHubSmartSort = 'hub.smartSort';
  static const String kHubCardConfigs = 'hub.cardConfigs';
  static const String kHubShowHeroRings = 'hub.showHeroRings';
  static const String kAiPromptSkippedAt = 'aiPromptSkippedAt';
  // First-run onboarding gate — DEVICE-LEVEL / UNSCOPED, like [kThemeMode]. Must
  // be evaluable before sign-in and must survive sign-out/account switch, so it
  // is excluded from user-data scoping and from every SyncDomain. See
  // openspec/changes/redesign-onboarding-awakening.
  static const String kOnboardingComplete = 'onboardingComplete';
  // App lock — DEVICE-LEVEL / UNSCOPED, like [kThemeMode]. The per-device lock
  // state (timeout, biometrics, wrong-PIN throttle) and, on web, the local copy
  // of the account's PIN verifier. Never synced; must be readable before the
  // user namespace attaches so a cold start can lock first.
  // See openspec/changes/add-app-lock.
  static const String kAppLockDevice = 'appLock.device';
  static const String kAppLockVerifier = 'appLock.verifier';
  // Home-screen widget bridge — DEVICE-LEVEL / UNSCOPED keys. They must survive
  // without a userId so the headless isolate (which has no auth session) can
  // re-scope storage and queue inline actions. See docs/android_widgets_spec.md.
  static const String kWidgetLastUserId = 'widget.lastUserId';
  static const String kWidgetPendingActions = 'widget.pendingActions';
  static const String keyWeightLog = 'weightLog';
  static const String keyBodyMeasurements = 'bodyMeasurements';
  static const String keyMeasurementUnit = 'measurementUnit';
  static const String keyLastRecompXpDate = 'bodyMeasurements.lastRecompXpDate';
  static const String keyNotificationPreferences = 'notification_preferences';
  // Grocery cart (Plan 038) — active shopping cart + learned price memory.
  static const String keyGroceryCart = 'grocery_cart';
  static const String keyGroceryPriceMemory = 'grocery_price_memory';
  static const String keyGroceryBudget = 'grocery_budget';
  static const String keyNudgyPanelWidth = 'nudgy_panel_width';
  static const String keyGroceryTripHistory = 'grocery_trip_history';
  // Insight Engine (Plan 057) — per-domain snapshot hash baseline, the ring
  // buffer of generated insights/nudges, per-trigger cooldown timestamps, and
  // the last local calendar date a daily brief was generated.
  static const String keyInsightBaselineHashes = 'insight_baseline_hashes';
  static const String keyInsights = 'insights';
  static const String keyInsightCooldowns = 'insight_cooldowns';
  static const String keyLastDailyBriefDate = 'last_daily_brief_date';

  //  User Stats
  Future<void> saveUserStats(UserStats stats);
  Future<UserStats> loadUserStats();

  //  Fasting State ─
  Future<void> saveState({
    required bool isFasting,
    DateTime? startTime,
    DateTime? eatingStartTime,
    required int elapsedSeconds,
    required int fastingGoalHours,
    required List<FastingLog> history,
    DateTime? lastPenaltyCheckDate,
  });
  Future<Map<String, dynamic>> loadState();

  //  Quests ─
  Future<void> saveQuests(List<Quest> quests);
  Future<List<Quest>> loadQuests();
  Future<void> saveRoutines(List<HabitRoutine> routines);
  Future<List<HabitRoutine>> loadRoutines();
  Future<void> saveAchievements(List<QuestAchievement> achievements);
  Future<List<QuestAchievement>> loadAchievements();
  Future<void> saveQuestPenaltyCheckDate(DateTime date);
  Future<DateTime?> loadQuestPenaltyCheckDate();

  //  Nutrition
  Future<void> saveNutritionLog(DailyNutritionLog log);
  Future<DailyNutritionLog> loadTodayNutritionLog();
  Future<DailyNutritionLog> loadNutritionLogForDate(String dateKey);
  Future<List<DailyNutritionLog>> loadNutritionHistory();
  Future<void> saveNutritionGoals(NutritionGoals goals);
  Future<NutritionGoals> loadNutritionGoals();
  Future<void> saveNutritionStreak(int streak);
  Future<int> loadNutritionStreak();
  Future<void> saveNutritionGoalMetDate(String date);
  Future<String?> loadNutritionGoalMetDate();
  Future<void> saveTdeeProfile(TdeeProfile profile);
  Future<TdeeProfile?> loadTdeeProfile();
  Future<void> saveFoodLibrary(List<FoodTemplate> templates);
  Future<List<FoodTemplate>> loadFoodLibrary();
  Future<void> saveLogStreak(int streak);
  Future<int> loadLogStreak();
  Future<void> saveLogStreakDate(String date);
  Future<String?> loadLogStreakDate();
  Future<Set<String>> loadCalorieGoalCreditedDates();
  Future<void> saveCalorieGoalCreditedDates(Set<String> dates);
  Future<Set<String>> loadProteinGoalCreditedDates();
  Future<void> saveProteinGoalCreditedDates(Set<String> dates);
  Future<Set<String>> loadWarnedBudgetKeys();
  Future<void> saveWarnedBudgetKeys(Set<String> keys);

  Future<Set<String>> loadAwardedXpKeys();
  Future<void> saveAwardedXpKeys(Set<String> keys);
  Future<Set<String>> loadDismissedStatementKeys() async => {};
  Future<void> saveDismissedStatementKeys(Set<String> keys) async {}
  Future<int> loadStreakMilestonePaid();
  Future<void> saveStreakMilestonePaid(int milestone);

  // ─ Activity
  Future<void> saveActivityLog(ActivityLog log);
  Future<ActivityLog> loadTodayActivityLog();
  Future<List<ActivityLog>> loadActivityHistory();
  Future<Set<String>> loadActivityLogKeys();
  Future<void> clearActivityHistory();
  Future<void> saveActivityLogs(List<ActivityLog> logs);
  Future<void> saveActivityGoals(ActivityGoals goals);
  Future<ActivityGoals> loadActivityGoals();
  Future<String?> loadPreferredStepsSource();
  Future<void> savePreferredStepsSource(String? sourceId);
  Future<void> saveActivityGoalMetDate(String date);
  Future<String?> loadActivityGoalMetDate();
  Future<void> saveActivityStreak(int streak);
  Future<int> loadActivityStreak();

  //  Chat ─
  Future<void> saveChatMessages(String date, List<dynamic> messages);
  Future<List<Map<String, dynamic>>> loadChatMessagesRaw(String date);

  //  Financial advisor (local-only for now; cloud sync is a follow-up) ─
  Future<void> saveAdvisorHistory(List<AiChatMessage> messages);
  Future<List<AiChatMessage>> loadAdvisorHistory();
  Future<void> saveAdvisorProfile(AdvisorProfile profile);
  Future<AdvisorProfile?> loadAdvisorProfile();

  /// Nudgy's batch of changes still waiting for the user, so an app restart
  /// can show it again (Plan 065 phase 4). Null clears it. Device-only: it is
  /// a moment of one chat, never synced.
  Future<void> saveAdvisorOpenBatch(Map<String, dynamic>? batch);
  Future<Map<String, dynamic>?> loadAdvisorOpenBatch();
  Future<void> clearAdvisorHistory();

  /// Saved Nudgy conversations (ChatGPT-style history browser). Stored
  /// alongside — and synced with — the advisor state. Default no-op/empty so
  /// alternative [StorageService] impls need not implement them.
  Future<void> saveAdvisorConversations(
      List<AdvisorConversation> conversations) async {}
  Future<List<AdvisorConversation>> loadAdvisorConversations() async =>
      const [];

  //  Finance ─
  Future<void> saveAccounts(List<FinancialAccount> accounts);
  Future<List<FinancialAccount>> loadAccounts();
  Future<void> saveTransactions(List<TransactionRecord> transactions);
  Future<List<TransactionRecord>> loadTransactions();
  Future<void> saveFinanceCategories(List<FinanceCategory> categories);
  Future<List<FinanceCategory>> loadFinanceCategories();
  Future<void> saveBudgets(List<Budget> budgets);
  Future<List<Budget>> loadBudgets();
  Future<void> saveBudgetGroups(List<BudgetGroupDef> groups);
  Future<List<BudgetGroupDef>> loadBudgetGroups();
  Future<void> saveBudgetedExpenses(List<BudgetedExpense> expenses);
  Future<List<BudgetedExpense>> loadBudgetedExpenses();
  Future<void> saveBills(List<Bill> bills);
  Future<List<Bill>> loadBills();
  Future<void> saveReceivables(List<Receivable> receivables);
  Future<List<Receivable>> loadReceivables();
  Future<void> saveInstallments(List<Installment> installments);
  Future<List<Installment>> loadInstallments();
  Future<void> saveMonthlySummaries(List<MonthlySummary> summaries);
  Future<List<MonthlySummary>> loadMonthlySummaries();

  //  Capture Inbox (Plan 070)
  Future<void> saveCaptureInbox(List<CapturedTransaction> items) async {}
  Future<List<CapturedTransaction>> loadCaptureInbox() async => const [];
  Future<void> saveCaptureSettings(CaptureSettings settings) async {}
  Future<CaptureSettings> loadCaptureSettings() async =>
      const CaptureSettings();

  //  Personal Food Dictionary
  Future<void> savePersonalDict(List<PersonalFoodEntry> entries);
  Future<List<PersonalFoodEntry>> loadPersonalDict();

  //  Finance Personal Dictionary (chat-logging learned tokens) ─
  Future<void> saveFinanceDictionary(List<FinanceDictEntry> entries);
  Future<List<FinanceDictEntry>> loadFinanceDictionary();

  //  Food Matcher Feedback (telemetry — local-only) ─
  Future<void> saveFoodFeedback(List<FoodFeedback> entries);
  Future<List<FoodFeedback>> loadFoodFeedback();

  //  Weight Log
  Future<void> saveWeightLog(List<WeightEntry> entries);
  Future<List<WeightEntry>> loadWeightLog();

  //  Body Measurements
  Future<void> saveBodyMeasurements(List<BodyMeasurementEntry> entries);
  Future<List<BodyMeasurementEntry>> loadBodyMeasurements();
  Future<void> saveMeasurementUnit(MeasurementUnit unit);
  Future<MeasurementUnit> loadMeasurementUnit();
  Future<void> saveLastRecompXpDate(DateTime date);
  Future<DateTime?> loadLastRecompXpDate();

  //  Notification Preferences
  Future<void> saveNotificationPreferences(NotificationPreferences prefs);
  Future<NotificationPreferences> loadNotificationPreferences();

  //  Grocery Cart (Plan 038)
  Future<void> saveGroceryCart(List<CartItem> items);
  Future<List<CartItem>> loadGroceryCart();
  Future<void> saveGroceryPriceMemory(List<RememberedPrice> prices);
  Future<List<RememberedPrice>> loadGroceryPriceMemory();
  Future<void> saveGroceryBudget(double? budget);
  Future<double?> loadGroceryBudget();
  Future<void> saveGroceryTripHistory(List<SavedTrip> trips);
  Future<List<SavedTrip>> loadGroceryTripHistory();

  //  Nudgy dock
  /// Width the user dragged Nudgy's column to, in logical pixels. Null when
  /// they have never resized it, which is different from having chosen the
  /// default — a stored value is honoured even if the default later changes.
  Future<void> saveNudgyPanelWidth(double? width);
  Future<double?> loadNudgyPanelWidth();

  //  Insight Engine (Plan 057)
  Future<Map<String, String>?> loadInsightBaselineHashes();
  Future<void> saveInsightBaselineHashes(Map<String, String> hashes);
  Future<List<Insight>> loadInsights();
  Future<void> saveInsights(List<Insight> insights);
  Future<Map<String, DateTime>?> loadInsightCooldowns();
  Future<void> saveInsightCooldowns(Map<String, DateTime> cooldowns);
  Future<DateTime?> loadLastDailyBriefDate();
  Future<void> saveLastDailyBriefDate(DateTime date);

  //  Theme
  Future<void> saveThemeMode(String mode);
  Future<String?> loadThemeMode();

  //  Hub hero-ring slot config (device-level / unscoped). Stored as enum names;
  //  an empty list means "not configured" (auto-resolve the default).
  Future<void> saveHeroSlots(List<String> slots);
  Future<List<String>> loadHeroSlots();

  //  Hub card (module) order (device-level / unscoped). Stored as enum names;
  //  an empty list means "not configured" (use the default priority order).
  Future<void> saveHubCardOrder(List<String> order);
  Future<List<String>> loadHubCardOrder();
  Future<void> saveHubSmartSort(bool enabled) async {}
  Future<bool> loadHubSmartSort() async => true;
  Future<void> saveHubCardConfigs(Map<String, String> configs) async {}
  Future<Map<String, String>> loadHubCardConfigs() async => {};
  Future<void> saveHubShowHeroRings(bool show) async {}
  Future<bool> loadHubShowHeroRings() async => true;

  //  First-run onboarding gate (device-level / unscoped)
  Future<void> saveOnboardingComplete(bool value);
  Future<bool> loadOnboardingComplete();

  //  App lock (device-level / unscoped). Raw JSON — the models own the shape.
  Future<String?> loadAppLockDevice() async => null;
  Future<void> saveAppLockDevice(String json) async {}

  //  Local copy of the account PIN verifier. Web only — mobile keeps it in the
  //  keystore (SecurePinVerifierCache). Null clears it.
  Future<String?> loadAppLockVerifier() async => null;
  Future<void> saveAppLockVerifier(String? json) async {}

  //  Settings flags
  Future<void> saveUseCloudAi(bool value);
  Future<bool> loadUseCloudAi();
  Future<void> saveVoiceAutoSend(bool value) async {}
  Future<bool> loadVoiceAutoSend() async => true;

  //  Nudgy persona (device-level / unscoped; applies to Cloud and Offline AI).
  Future<void> saveNudgyPersonaPreset(String preset) async {}
  Future<String?> loadNudgyPersonaPreset() async => null;
  Future<void> saveNudgyCustomPersona(String? customStyle) async {}
  Future<String?> loadNudgyCustomPersona() async => null;

  //  On-device LLM selection (device-level / unscoped). Null clears it.
  Future<void> saveOnDeviceModelId(String? modelId) async {}
  Future<String?> loadOnDeviceModelId() async => null;

  //  First-run AI prompt cool-down (Plan 027 §3.2). Stores the ms-since-epoch
  //  timestamp when the user last skipped; null when they've never skipped.
  Future<void> saveAiPromptSkippedAt(int? msSinceEpoch);
  Future<int?> loadAiPromptSkippedAt();

  //  Home-screen widget bridge (device-level / unscoped) ─
  //  Last signed-in user id, so the headless inline-action isolate can re-scope.
  Future<void> saveWidgetLastUserId(String? userId);
  Future<String?> loadWidgetLastUserId();
  //  Inline-action queue: tokens recorded by the widget tap (background isolate),
  //  drained and applied through the real presenters on next app foreground.
  Future<void> saveWidgetPendingActions(List<String> actions);
  Future<List<String>> loadWidgetPendingActions();

  //  Export / Import ─
  Future<String> exportAllData();
  Future<void> importAllData(String jsonString);

  //  AI Financial Summaries (appended here to avoid conflicts with Hub edits) ─
  static const String keyFinancialAnalyses = 'ai_financial_analyses';
  static const String keySummaryEnginePref = 'ai_summary_engine_pref';
  static const String keySummaryBatchEnabled = 'ai_summary_batch_enabled';
  static const String keySummaryBatchHour = 'ai_summary_batch_hour';
  static const String keySummaryBatchMinute = 'ai_summary_batch_minute';

  Future<List<AiFinancialAnalysis>> loadFinancialAnalyses() async => const [];
  Future<void> saveFinancialAnalyses(
      List<AiFinancialAnalysis> analyses) async {}
  Future<String?> loadSummaryEnginePref() async => null;
  Future<void> saveSummaryEnginePref(String pref) async {}
  Future<bool> loadSummaryBatchEnabled() async => true;
  Future<void> saveSummaryBatchEnabled(bool enabled) async {}
  Future<int> loadSummaryBatchHour() async => 5;
  Future<void> saveSummaryBatchHour(int hour) async {}
  Future<int> loadSummaryBatchMinute() async => 0;
  Future<void> saveSummaryBatchMinute(int minute) async {}
  Future<void> reloadSharedPreferences() async {}
}
