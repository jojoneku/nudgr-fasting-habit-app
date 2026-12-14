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
 * Accounts & Balances home-screen widget (Purple single accent).
 *
 * Shows liquid cash total, up to 4 active account balances in a compact 2×2
 * grid, and a 44dp Transfer shortcut that opens the floating Transfer overlay.
 */
class FinanceAccountsWidgetProvider : AppWidgetProvider() {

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
        private const val TAG = "FinanceAccountsWidget"

        fun updateAll(
            context: Context,
            manager: AppWidgetManager,
            snapshot: FinanceWidgetSnapshot,
        ) {
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FinanceAccountsWidgetProvider::class.java),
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
                val views = RemoteViews(context.packageName, R.layout.widget_finance_accounts)
                views.setOnClickPendingIntent(
                    R.id.accounts_root,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_DASHBOARD,
                        requestCode = 600,
                    ),
                )
                views.setOnClickPendingIntent(
                    R.id.accounts_btn_transfer,
                    FinanceWidgetStore.launchPendingIntent(
                        context,
                        FinanceWidgetStore.ROUTE_FINANCE_LOG_TRANSFER,
                        requestCode = 601,
                    ),
                )

                val liquidPill = if (s.signedIn && s.liquidLabel.isNotBlank()) {
                    "Liquid ${s.liquidLabel}"
                } else {
                    "Liquid ₱0"
                }
                views.setTextViewText(R.id.accounts_liquid_pill, liquidPill)

                if (!s.signedIn || s.topAccounts.isEmpty()) {
                    views.setViewVisibility(R.id.accounts_grid, View.GONE)
                    views.setViewVisibility(R.id.accounts_empty_text, View.VISIBLE)
                    views.setTextViewText(
                        R.id.accounts_empty_text,
                        if (!s.signedIn) "Open Nudgr to view accounts" else "Add an account in Treasury",
                    )
                    manager.updateAppWidget(widgetId, views)
                    return
                }

                views.setViewVisibility(R.id.accounts_empty_text, View.GONE)
                views.setViewVisibility(R.id.accounts_grid, View.VISIBLE)

                val accts = s.topAccounts
                views.setTextViewText(R.id.acct_name_1, accts[0].name)
                views.setTextViewText(R.id.acct_bal_1, accts[0].balanceLabel)

                if (accts.size > 1) {
                    views.setViewVisibility(R.id.acct_tile_2, View.VISIBLE)
                    views.setTextViewText(R.id.acct_name_2, accts[1].name)
                    views.setTextViewText(R.id.acct_bal_2, accts[1].balanceLabel)
                } else {
                    views.setViewVisibility(R.id.acct_tile_2, View.GONE)
                }

                if (accts.size > 2) {
                    views.setViewVisibility(R.id.accounts_row_2, View.VISIBLE)
                    views.setTextViewText(R.id.acct_name_3, accts[2].name)
                    views.setTextViewText(R.id.acct_bal_3, accts[2].balanceLabel)
                    if (accts.size > 3) {
                        views.setViewVisibility(R.id.acct_tile_4, View.VISIBLE)
                        views.setTextViewText(R.id.acct_name_4, accts[3].name)
                        views.setTextViewText(R.id.acct_bal_4, accts[3].balanceLabel)
                    } else {
                        views.setViewVisibility(R.id.acct_tile_4, View.GONE)
                    }
                } else {
                    views.setViewVisibility(R.id.accounts_row_2, View.GONE)
                }

                manager.updateAppWidget(widgetId, views)
            } catch (e: Exception) {
                Log.e(TAG, "render failed for widgetId=$widgetId", e)
            }
        }
    }
}
