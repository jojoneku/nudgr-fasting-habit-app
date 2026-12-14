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
 * Upcoming Bills home-screen widget (Orange single accent).
 *
 * Shows up to 3 upcoming/overdue bills for the current month with due countdown
 * and amount, plus total unpaid bills pill. Tapping opens Treasury → Bills.
 */
class FinanceBillsWidgetProvider : AppWidgetProvider() {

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
        private const val TAG = "FinanceBillsWidget"

        fun updateAll(
            context: Context,
            manager: AppWidgetManager,
            snapshot: FinanceWidgetSnapshot,
        ) {
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FinanceBillsWidgetProvider::class.java),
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
                val views = RemoteViews(context.packageName, R.layout.widget_finance_bills)
                views.setOnClickPendingIntent(
                    R.id.bills_root,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_BILLS,
                        requestCode = 400,
                    ),
                )

                val title = if (s.monthLabel.isNotBlank()) {
                    "BILLS · ${s.monthLabel.uppercase()}"
                } else {
                    "UPCOMING BILLS"
                }
                views.setTextViewText(R.id.bills_header_title, title)

                if (!s.signedIn || s.upcomingBills.isEmpty()) {
                    views.setViewVisibility(R.id.bills_list, View.GONE)
                    views.setViewVisibility(R.id.bills_empty_text, View.VISIBLE)
                    views.setTextViewText(
                        R.id.bills_empty_text,
                        if (!s.signedIn) "Open Nudgr to sync bills" else "No unpaid bills this month",
                    )
                    views.setTextViewText(R.id.bills_total_pill, if (!s.signedIn) "—" else "All clear")
                    manager.updateAppWidget(widgetId, views)
                    return
                }

                views.setViewVisibility(R.id.bills_empty_text, View.GONE)
                views.setViewVisibility(R.id.bills_list, View.VISIBLE)
                views.setTextViewText(
                    R.id.bills_total_pill,
                    if (s.billsTotalDueLabel.isNotBlank()) "${s.billsTotalDueLabel} due" else "${s.upcomingBillsCount} due",
                )

                val rows = listOf(
                    Triple(R.id.bill_row_1, R.id.bill_name_1, Pair(R.id.bill_due_1, R.id.bill_amt_1)),
                    Triple(R.id.bill_row_2, R.id.bill_name_2, Pair(R.id.bill_due_2, R.id.bill_amt_2)),
                    Triple(R.id.bill_row_3, R.id.bill_name_3, Pair(R.id.bill_due_3, R.id.bill_amt_3)),
                )
                for (i in rows.indices) {
                    val (rowId, nameId, dueAmt) = rows[i]
                    val item = s.upcomingBills.getOrNull(i)
                    if (item == null) {
                        views.setViewVisibility(rowId, View.GONE)
                    } else {
                        views.setViewVisibility(rowId, View.VISIBLE)
                        views.setTextViewText(nameId, item.name)
                        views.setTextViewText(dueAmt.first, item.dueLabel)
                        views.setTextViewText(dueAmt.second, item.amountLabel)
                    }
                }

                manager.updateAppWidget(widgetId, views)
            } catch (e: Exception) {
                Log.e(TAG, "render failed for widgetId=$widgetId", e)
            }
        }
    }
}
