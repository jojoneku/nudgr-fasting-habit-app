package com.nudgr.app.widgets

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import com.nudgr.app.R

/**
 * Budget Pulse home-screen widget (Green single accent).
 *
 * Shows remaining monthly budget, progress meter, top 2 tightest categories,
 * and a 44dp Quick Add button that opens the floating Log Expense overlay.
 */
class FinanceBudgetWidgetProvider : AppWidgetProvider() {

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
        private const val TAG = "FinanceBudgetWidget"

        fun updateAll(
            context: Context,
            manager: AppWidgetManager,
            snapshot: FinanceWidgetSnapshot,
        ) {
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FinanceBudgetWidgetProvider::class.java),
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
                val views = RemoteViews(context.packageName, R.layout.widget_finance_budget)
                views.setOnClickPendingIntent(
                    R.id.budget_root,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_BUDGET,
                        requestCode = 500,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.budget_btn_add,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_LOG_EXPENSE,
                        requestCode = 501,
                    ),
                )

                val title = if (s.monthLabel.isNotBlank()) {
                    "BUDGET · ${s.monthLabel.uppercase()}"
                } else {
                    "BUDGET PULSE"
                }
                views.setTextViewText(R.id.budget_header_title, title)

                if (!s.signedIn) {
                    views.setTextViewText(R.id.budget_remaining_val, "Open Nudgr")
                    views.setTextViewText(R.id.budget_spent_sub, "")
                    views.setTextViewText(R.id.budget_pct_pill, "—")
                    views.setProgressBar(R.id.budget_progress_bar, 100, 0, false)
                    views.setViewVisibility(R.id.budget_cats_row, View.GONE)
                    manager.updateAppWidget(widgetId, views)
                    return
                }

                views.setTextViewText(
                    R.id.budget_remaining_val,
                    if (s.budgetRemainingLabel.isNotBlank()) s.budgetRemainingLabel else "No budget set",
                )
                views.setTextViewText(
                    R.id.budget_spent_sub,
                    if (s.budgetAllocatedLabel.isNotBlank()) "of ${s.budgetAllocatedLabel}" else "",
                )
                views.setTextViewText(R.id.budget_pct_pill, "${s.budgetUsedPct}% used")
                views.setProgressBar(R.id.budget_progress_bar, 100, s.budgetUsedPct, false)

                val cats = s.topBudgetCategories
                if (cats.isEmpty()) {
                    views.setViewVisibility(R.id.budget_cats_row, View.GONE)
                } else {
                    views.setViewVisibility(R.id.budget_cats_row, View.VISIBLE)
                    views.setTextViewText(R.id.budget_cat_name_1, cats[0].name)
                    views.setTextViewText(R.id.budget_cat_left_1, cats[0].leftLabel)
                    if (cats.size > 1) {
                        views.setViewVisibility(R.id.budget_cat_2, View.VISIBLE)
                        views.setTextViewText(R.id.budget_cat_name_2, cats[1].name)
                        views.setTextViewText(R.id.budget_cat_left_2, cats[1].leftLabel)
                    } else {
                        views.setViewVisibility(R.id.budget_cat_2, View.GONE)
                    }
                }

                manager.updateAppWidget(widgetId, views)
            } catch (e: Exception) {
                Log.e(TAG, "render failed for widgetId=$widgetId", e)
            }
        }
    }
}
