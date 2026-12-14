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
 * Finance Quick Logger home-screen widget.
 *
 * Gives one-tap access to Expense, Income, Transfer, and Receipt Scanner,
 * shows today's spend in the top pill, and surfaces a Capture Inbox review
 * banner whenever banking notifications are waiting.
 */
class FinanceLoggerWidgetProvider : AppWidgetProvider() {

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
        private const val TAG = "FinanceLoggerWidget"

        fun updateAll(
            context: Context,
            manager: AppWidgetManager,
            snapshot: FinanceWidgetSnapshot,
        ) {
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FinanceLoggerWidgetProvider::class.java),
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
                val views = RemoteViews(context.packageName, R.layout.widget_finance_logger)

                views.setOnClickPendingIntent(
                    R.id.logger_quick_bar,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_LOG_EXPENSE,
                        requestCode = 200,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.logger_btn_expense,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_LOG_EXPENSE,
                        requestCode = 201,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.logger_btn_income,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_LOG_INCOME,
                        requestCode = 202,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.logger_btn_transfer,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_LOG_TRANSFER,
                        requestCode = 203,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.logger_btn_receipt,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_SCAN_RECEIPT,
                        requestCode = 204,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.logger_capture_banner,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_CAPTURE_INBOX,
                        requestCode = 205,
                    ),
                )

                val today = if (s.signedIn) s.freshTodaySpend() else ""
                views.setTextViewText(
                    R.id.logger_today_pill,
                    if (today.isNotBlank()) "Today $today" else "",
                )

                if (s.signedIn && s.pendingCapturesCount > 0) {
                    val plural = if (s.pendingCapturesCount == 1) "capture" else "captures"
                    views.setViewVisibility(R.id.logger_capture_banner, View.VISIBLE)
                    views.setTextViewText(
                        R.id.logger_capture_text,
                        "● ${s.pendingCapturesCount} bank $plural waiting",
                    )
                } else {
                    views.setViewVisibility(R.id.logger_capture_banner, View.GONE)
                }

                manager.updateAppWidget(widgetId, views)
            } catch (e: Exception) {
                Log.e(TAG, "render failed for widgetId=$widgetId", e)
            }
        }
    }
}
