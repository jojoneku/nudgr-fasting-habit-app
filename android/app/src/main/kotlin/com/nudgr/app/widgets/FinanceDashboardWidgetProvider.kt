package com.nudgr.app.widgets

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import com.nudgr.app.R

/**
 * Finance Mini Dashboard home-screen widget.
 *
 * Surfaces the forecasted ending balance (or net worth at month-end),
 * savings rate, monthly In/Out cashflow bars, and the next upcoming bill
 * (or liquid + today spend when clear), plus one-tap buttons for Quick Add,
 * Ask Nudgy AI, and pending Capture Inbox items.
 */
class FinanceDashboardWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val snapshot = FinanceWidgetStore.read(context)
        for (id in appWidgetIds) {
            renderSafely(context, appWidgetManager, id, snapshot)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        renderSafely(context, appWidgetManager, appWidgetId, FinanceWidgetStore.read(context))
    }

    companion object {
        private const val TAG = "FinanceDashWidget"

        fun updateAll(
            context: Context,
            manager: AppWidgetManager,
            snapshot: FinanceWidgetSnapshot,
        ) {
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FinanceDashboardWidgetProvider::class.java),
            )
            for (id in ids) {
                renderSafely(context, manager, id, snapshot)
            }
        }

        private fun renderSafely(
            context: Context,
            manager: AppWidgetManager,
            widgetId: Int,
            s: FinanceWidgetSnapshot,
        ) {
            try {
                val views = RemoteViews(context.packageName, R.layout.widget_finance_dashboard)

                // Card body → Treasury Dashboard
                views.setOnClickPendingIntent(
                    R.id.dash_root,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_DASHBOARD,
                        requestCode = 100,
                    ),
                )
                // Header buttons → Ask Nudgy AI & Quick Add Expense
                views.setOnClickPendingIntent(
                    R.id.dash_btn_ai,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_AI,
                        requestCode = 101,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.dash_btn_add,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_LOG_EXPENSE,
                        requestCode = 102,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.dash_capture_badge,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_CAPTURE_INBOX,
                        requestCode = 103,
                    ),
                )

                val headerTitle = if (s.monthLabel.isNotBlank()) {
                    "FINANCE · ${s.monthLabel.uppercase()}"
                } else {
                    "FINANCE"
                }
                views.setTextViewText(R.id.dash_header_title, headerTitle)

                if (!s.signedIn) {
                    views.setViewVisibility(R.id.dash_signed_out, View.VISIBLE)
                    views.setViewVisibility(R.id.dash_content, View.GONE)
                    views.setViewVisibility(R.id.dash_capture_badge, View.GONE)
                    manager.updateAppWidget(widgetId, views)
                    return
                }

                views.setViewVisibility(R.id.dash_signed_out, View.GONE)
                views.setViewVisibility(R.id.dash_content, View.VISIBLE)

                // Pending bank captures pill
                if (s.pendingCapturesCount > 0) {
                    views.setViewVisibility(R.id.dash_capture_badge, View.VISIBLE)
                    views.setTextViewText(
                        R.id.dash_capture_badge,
                        "${s.pendingCapturesCount} pending",
                    )
                } else {
                    views.setViewVisibility(R.id.dash_capture_badge, View.GONE)
                }

                // Hero metric (single blue accent family for Dashboard)
                views.setTextViewText(R.id.dash_hero_label, s.heroLabel)
                views.setTextViewText(R.id.dash_hero_value, s.heroValueLabel)
                val heroColor = ContextCompat.getColor(
                    context,
                    if (s.heroIsNegative) R.color.widget_accent_muted else R.color.widget_accent,
                )
                views.setTextColor(R.id.dash_hero_value, heroColor)

                // Savings rate pill
                if (s.savingsRateLabel.isNotBlank()) {
                    views.setViewVisibility(R.id.dash_savings_pill, View.VISIBLE)
                    views.setTextViewText(R.id.dash_savings_pill, s.savingsRateLabel)
                } else {
                    views.setViewVisibility(R.id.dash_savings_pill, View.GONE)
                }

                // Cashflow bars
                views.setTextViewText(R.id.dash_inflow_val, s.inflowLabel)
                views.setTextViewText(R.id.dash_outflow_val, s.outflowLabel)
                views.setProgressBar(R.id.dash_inflow_bar, 100, s.inflowProgress, false)
                views.setProgressBar(R.id.dash_outflow_bar, 100, s.outflowProgress, false)

                // Footer: next upcoming bill (deep-links to Bills) or liquid/today summary
                if (s.nextBillName.isNotBlank()) {
                    val prefix = if (s.nextBillUrgent) "● " else "○ "
                    val due = if (s.nextBillDueLabel.isNotBlank()) " · ${s.nextBillDueLabel}" else ""
                    views.setTextViewText(R.id.dash_footer_left, "$prefix${s.nextBillName}$due")
                    views.setTextViewText(R.id.dash_footer_right, s.nextBillAmountLabel)
                    val leftColor = ContextCompat.getColor(
                        context,
                        if (s.nextBillUrgent) R.color.widget_accent else R.color.widget_on_surface_variant,
                    )
                    views.setTextColor(R.id.dash_footer_left, leftColor)
                    views.setOnClickPendingIntent(
                        R.id.dash_footer_row,
                        FinanceWidgetStore.launchPendingIntent(
                            context,
                            FinanceWidgetStore.ROUTE_FINANCE_BILLS,
                            requestCode = 104,
                        ),
                    )
                } else {
                    val today = s.freshTodaySpend()
                    val leftText = when {
                        today.isNotBlank() -> "Today $today"
                        s.liquidLabel.isNotBlank() -> "Liquid ${s.liquidLabel}"
                        else -> "All bills clear"
                    }
                    val rightText = if (today.isNotBlank() && s.liquidLabel.isNotBlank()) {
                        "Liquid ${s.liquidLabel}"
                    } else {
                        ""
                    }
                    views.setTextViewText(R.id.dash_footer_left, leftText)
                    views.setTextViewText(R.id.dash_footer_right, rightText)
                    views.setTextColor(
                        R.id.dash_footer_left,
                        ContextCompat.getColor(context, R.color.widget_on_surface_variant),
                    )
                    views.setOnClickPendingIntent(
                        R.id.dash_footer_row,
                        FinanceWidgetStore.launchPendingIntent(
                            context,
                            FinanceWidgetStore.ROUTE_FINANCE_DASHBOARD,
                            requestCode = 105,
                        ),
                    )
                }

                manager.updateAppWidget(widgetId, views)
            } catch (e: Exception) {
                Log.e(TAG, "render failed for widgetId=$widgetId", e)
            }
        }
    }
}
