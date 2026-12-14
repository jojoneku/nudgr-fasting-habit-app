package com.nudgr.app.widgets

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.util.Log
import android.widget.RemoteViews
import com.nudgr.app.R

/**
 * Gemini-inspired "Ask Nudgy AI" Finance home-screen widget.
 *
 * Features a glowing "Ask Nudgy" hero bar with receipt-scan and quick-log
 * icon shortcuts, plus three one-tap starter prompt chips that open Nudgy
 * and immediately send the chosen financial question.
 */
class FinanceAiWidgetProvider : AppWidgetProvider() {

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
        private const val TAG = "FinanceAiWidget"

        private const val PROMPT_CHECKIN = "How am I tracking this month?"
        private const val PROMPT_BILLS = "What bills are coming up soon?"
        private const val PROMPT_SPENDING = "Where did most of my money go?"

        fun updateAll(
            context: Context,
            manager: AppWidgetManager,
            snapshot: FinanceWidgetSnapshot,
        ) {
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FinanceAiWidgetProvider::class.java),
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
                val views = RemoteViews(context.packageName, R.layout.widget_finance_ai)

                // Hero bar → open Nudgy Finance Advisor
                views.setOnClickPendingIntent(
                    R.id.ai_ask_bar,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_AI,
                        requestCode = 300,
                    ),
                )
                // Right-side icon buttons → Receipt scanner & Quick log
                views.setOnClickPendingIntent(
                    R.id.ai_btn_receipt,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_SCAN_RECEIPT,
                        requestCode = 301,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.ai_btn_log,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_LOG_EXPENSE,
                        requestCode = 302,
                    ),
                )

                // Starter prompt chips → open Nudgy and auto-send
                views.setOnClickPendingIntent(
                    R.id.ai_chip_checkin,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_AI_PROMPT,
                        requestCode = 303,
                        prompt = PROMPT_CHECKIN,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.ai_chip_bills,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_AI_PROMPT,
                        requestCode = 304,
                        prompt = PROMPT_BILLS,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.ai_chip_spending,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_AI_PROMPT,
                        requestCode = 305,
                        prompt = PROMPT_SPENDING,
                    ),
                )

                // Subtle live finance context under "Ask Nudgy"
                val statusLine = if (s.signedIn && s.heroValueLabel.isNotBlank()) {
                    val today = s.freshTodaySpend()
                    if (today.isNotBlank()) {
                        "Forecast ${s.heroValueLabel} · Today $today"
                    } else {
                        "Forecast ${s.heroValueLabel} · Out ${s.outflowLabel}"
                    }
                } else {
                    "Finance advisor & quick log"
                }
                views.setTextViewText(R.id.ai_status_line, statusLine)

                manager.updateAppWidget(widgetId, views)
            } catch (e: Exception) {
                Log.e(TAG, "render failed for widgetId=$widgetId", e)
            }
        }
    }
}
