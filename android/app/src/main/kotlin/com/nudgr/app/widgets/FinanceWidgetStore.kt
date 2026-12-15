package com.nudgr.app.widgets

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import com.nudgr.app.MainActivity
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

data class WidgetBillItem(
    val name: String,
    val dueLabel: String,
    val amountLabel: String,
    val urgent: Boolean,
)

data class WidgetBudgetCatItem(
    val name: String,
    val leftLabel: String,
)

data class WidgetAccountItem(
    val name: String,
    val balanceLabel: String,
)

/**
 * Immutable finance snapshot pushed from Dart over `com.nudgr.app/widgets`.
 *
 * Stored as a single atomic JSON string in unscoped SharedPreferences so native
 * widget providers never touch user-scoped app keys and never suffer type-cast
 * crashes across upgrades.
 */
data class FinanceWidgetSnapshot(
    val signedIn: Boolean = false,
    val snapshotDate: String = "",
    val monthLabel: String = "",
    val heroLabel: String = "FORECASTED ENDING",
    val heroValueLabel: String = "₱0",
    val heroIsNegative: Boolean = false,
    val savingsRateLabel: String = "",
    val inflowLabel: String = "₱0",
    val outflowLabel: String = "₱0",
    val inflowProgress: Int = 0,
    val outflowProgress: Int = 0,
    val todaySpendLabel: String = "",
    val liquidLabel: String = "",
    val nextBillName: String = "",
    val nextBillDueLabel: String = "",
    val nextBillAmountLabel: String = "",
    val nextBillUrgent: Boolean = false,
    val upcomingBillsCount: Int = 0,
    val pendingCapturesCount: Int = 0,
    // Upcoming Bills widget
    val billsTotalDueLabel: String = "",
    val upcomingBills: List<WidgetBillItem> = emptyList(),
    // Budget Pulse widget
    val budgetRemainingLabel: String = "",
    val budgetAllocatedLabel: String = "",
    val budgetUsedPct: Int = 0,
    val topBudgetCategories: List<WidgetBudgetCatItem> = emptyList(),
    // Accounts widget
    val topAccounts: List<WidgetAccountItem> = emptyList(),
) {
    /**
     * True when the snapshot was pushed on the current local calendar day.
     * Day-scoped values (today's spend) hide automatically after midnight.
     */
    fun isFromToday(): Boolean {
        if (snapshotDate.isEmpty()) return true
        val today = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
        return snapshotDate == today
    }

    /** Today's spend when still fresh, or empty string once midnight passes. */
    fun freshTodaySpend(): String = if (isFromToday()) todaySpendLabel else ""

    companion object {
        val EMPTY = FinanceWidgetSnapshot(signedIn = false)

        fun fromJson(raw: String?): FinanceWidgetSnapshot {
            if (raw.isNullOrBlank()) return EMPTY
            return try {
                val obj = JSONObject(raw)
                FinanceWidgetSnapshot(
                    signedIn = obj.optBoolean("signedIn", false),
                    snapshotDate = obj.optString("snapshotDate", ""),
                    monthLabel = obj.optString("monthLabel", ""),
                    heroLabel = obj.optString("heroLabel", "FORECASTED ENDING"),
                    heroValueLabel = obj.optString("heroValueLabel", "₱0"),
                    heroIsNegative = obj.optBoolean("heroIsNegative", false),
                    savingsRateLabel = obj.optString("savingsRateLabel", ""),
                    inflowLabel = obj.optString("inflowLabel", "₱0"),
                    outflowLabel = obj.optString("outflowLabel", "₱0"),
                    inflowProgress = obj.optInt("inflowProgress", 0).coerceIn(0, 100),
                    outflowProgress = obj.optInt("outflowProgress", 0).coerceIn(0, 100),
                    todaySpendLabel = obj.optString("todaySpendLabel", ""),
                    liquidLabel = obj.optString("liquidLabel", ""),
                    nextBillName = obj.optString("nextBillName", ""),
                    nextBillDueLabel = obj.optString("nextBillDueLabel", ""),
                    nextBillAmountLabel = obj.optString("nextBillAmountLabel", ""),
                    nextBillUrgent = obj.optBoolean("nextBillUrgent", false),
                    upcomingBillsCount = obj.optInt("upcomingBillsCount", 0).coerceAtLeast(0),
                    pendingCapturesCount = obj.optInt("pendingCapturesCount", 0).coerceAtLeast(0),
                    billsTotalDueLabel = obj.optString("billsTotalDueLabel", ""),
                    upcomingBills = parseBills(obj.optJSONArray("upcomingBills")),
                    budgetRemainingLabel = obj.optString("budgetRemainingLabel", ""),
                    budgetAllocatedLabel = obj.optString("budgetAllocatedLabel", ""),
                    budgetUsedPct = obj.optInt("budgetUsedPct", 0).coerceIn(0, 100),
                    topBudgetCategories = parseBudgetCats(obj.optJSONArray("topBudgetCategories")),
                    topAccounts = parseAccounts(obj.optJSONArray("topAccounts")),
                )
            } catch (e: Exception) {
                Log.e("FinanceWidgetStore", "Failed to parse snapshot JSON", e)
                EMPTY
            }
        }

        private fun parseBills(arr: JSONArray?): List<WidgetBillItem> {
            if (arr == null) return emptyList()
            val out = mutableListOf<WidgetBillItem>()
            for (i in 0 until arr.length().coerceAtMost(3)) {
                val o = arr.optJSONObject(i) ?: continue
                val name = o.optString("name", "")
                if (name.isBlank()) continue
                out.add(
                    WidgetBillItem(
                        name = name,
                        dueLabel = o.optString("dueLabel", ""),
                        amountLabel = o.optString("amountLabel", ""),
                        urgent = o.optBoolean("urgent", false),
                    ),
                )
            }
            return out
        }

        private fun parseBudgetCats(arr: JSONArray?): List<WidgetBudgetCatItem> {
            if (arr == null) return emptyList()
            val out = mutableListOf<WidgetBudgetCatItem>()
            for (i in 0 until arr.length().coerceAtMost(2)) {
                val o = arr.optJSONObject(i) ?: continue
                val name = o.optString("name", "")
                if (name.isBlank()) continue
                out.add(
                    WidgetBudgetCatItem(
                        name = name,
                        leftLabel = o.optString("leftLabel", ""),
                    ),
                )
            }
            return out
        }

        private fun parseAccounts(arr: JSONArray?): List<WidgetAccountItem> {
            if (arr == null) return emptyList()
            val out = mutableListOf<WidgetAccountItem>()
            for (i in 0 until arr.length().coerceAtMost(4)) {
                val o = arr.optJSONObject(i) ?: continue
                val name = o.optString("name", "")
                if (name.isBlank()) continue
                out.add(
                    WidgetAccountItem(
                        name = name,
                        balanceLabel = o.optString("balanceLabel", ""),
                    ),
                )
            }
            return out
        }
    }
}

/**
 * Persistence, refresh fan-out, and deep-link PendingIntent builder for all
 * Android Finance home-screen widgets.
 */
object FinanceWidgetStore {
    private const val PREFS_NAME = "nudgr_finance_widgets"
    private const val KEY_SNAPSHOT_JSON = "snapshot_json"

    const val EXTRA_WIDGET_ROUTE = "com.nudgr.app.EXTRA_WIDGET_ROUTE"
    const val EXTRA_WIDGET_PROMPT = "com.nudgr.app.EXTRA_WIDGET_PROMPT"

    // Route keys mirrored verbatim in Dart (WidgetBridgeService).
    const val ROUTE_FINANCE_DASHBOARD = "finance_dashboard"
    const val ROUTE_FINANCE_BILLS = "finance_bills"
    const val ROUTE_FINANCE_BUDGET = "finance_budget"
    const val ROUTE_FINANCE_LOG_EXPENSE = "finance_log_expense"
    const val ROUTE_FINANCE_LOG_INCOME = "finance_log_income"
    const val ROUTE_FINANCE_LOG_TRANSFER = "finance_log_transfer"
    const val ROUTE_FINANCE_SCAN_RECEIPT = "finance_scan_receipt"
    const val ROUTE_FINANCE_CAPTURE_INBOX = "finance_capture_inbox"
    const val ROUTE_FINANCE_AI = "finance_ai"
    const val ROUTE_FINANCE_AI_PROMPT = "finance_ai_prompt"

    fun saveJson(context: Context, json: String) {
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_SNAPSHOT_JSON, json)
            .commit()
        updateAllWidgets(context.applicationContext)
    }

    fun clear(context: Context) {
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_SNAPSHOT_JSON)
            .commit()
        updateAllWidgets(context.applicationContext)
    }

    fun read(context: Context): FinanceWidgetSnapshot {
        val raw = context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_SNAPSHOT_JSON, null)
        return FinanceWidgetSnapshot.fromJson(raw)
    }

    fun updateAllWidgets(context: Context) {
        val appContext = context.applicationContext
        val manager = AppWidgetManager.getInstance(appContext)
        val snapshot = read(appContext)
        FinanceDashboardWidgetProvider.updateAll(appContext, manager, snapshot)
        FinanceLoggerWidgetProvider.updateAll(appContext, manager, snapshot)
        FinanceAiWidgetProvider.updateAll(appContext, manager, snapshot)
        FinanceBillsWidgetProvider.updateAll(appContext, manager, snapshot)
        FinanceBudgetWidgetProvider.updateAll(appContext, manager, snapshot)
        FinanceAccountsWidgetProvider.updateAll(appContext, manager, snapshot)
    }

    /**
     * Routes that open in the translucent floating overlay ([WidgetOverlayActivity])
     * directly over the user's home screen without launching the full Nudgr Hub.
     */
    private val overlayRoutes = setOf(
        ROUTE_FINANCE_LOG_EXPENSE,
        ROUTE_FINANCE_LOG_INCOME,
        ROUTE_FINANCE_LOG_TRANSFER,
        ROUTE_FINANCE_SCAN_RECEIPT,
        ROUTE_FINANCE_AI,
        ROUTE_FINANCE_AI_PROMPT,
    )

    fun launchPendingIntent(
        context: Context,
        route: String,
        requestCode: Int,
        prompt: String? = null,
    ): PendingIntent {
        val targetClass: Class<*> = if (route in overlayRoutes) {
            WidgetOverlayActivity::class.java
        } else {
            MainActivity::class.java
        }
        val intent = Intent(context, targetClass).apply {
            action = "com.nudgr.app.ACTION_WIDGET_LAUNCH.$route"
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_WIDGET_ROUTE, route)
            if (!prompt.isNullOrBlank()) {
                putExtra(EXTRA_WIDGET_PROMPT, prompt)
            }
        }

        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        // Do NOT pass ActivityOptions.pendingIntentBackgroundActivityStartMode
        // to PendingIntent.getActivity(): Android 16 (API 36) throws
        // IllegalArgumentException ("must not be set when creating a
        // PendingIntent"). Home-screen widget taps are foreground launcher
        // interactions, so standard PendingIntent.getActivity() works across
        // all API levels (26–36+).
        return PendingIntent.getActivity(context, requestCode, intent, flags)
    }

    /** Requests the launcher to pin one of the finance widgets (Android 8+). */
    fun requestPinWidget(context: Context, widgetType: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = AppWidgetManager.getInstance(context.applicationContext)
        if (!manager.isRequestPinAppWidgetSupported) return false

        val providerClass = when (widgetType) {
            "dashboard" -> FinanceDashboardWidgetProvider::class.java
            "logger" -> FinanceLoggerWidgetProvider::class.java
            "ai" -> FinanceAiWidgetProvider::class.java
            "bills" -> FinanceBillsWidgetProvider::class.java
            "budget" -> FinanceBudgetWidgetProvider::class.java
            "accounts" -> FinanceAccountsWidgetProvider::class.java
            else -> return false
        }
        return manager.requestPinAppWidget(ComponentName(context, providerClass), null, null)
    }

    fun isRequestPinSupported(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return AppWidgetManager.getInstance(context.applicationContext)
            .isRequestPinAppWidgetSupported
    }
}
