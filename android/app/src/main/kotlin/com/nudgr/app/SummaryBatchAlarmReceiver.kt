package com.nudgr.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.content.ContextCompat

/**
 * Receives the daily 05:00 AM summary batch alarm (and boot / package-update
 * broadcasts to re-arm it). Re-schedules tomorrow's alarm immediately and
 * hands off execution to [SummaryBatchService].
 */
class SummaryBatchAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON",
            -> {
                SummaryBatchScheduler.rescheduleIfEnabled(context)
            }
            SummaryBatchScheduler.ACTION_RUN_BATCH -> {
                // Immediately arm tomorrow's run before starting the service.
                SummaryBatchScheduler.rescheduleIfEnabled(context)
                try {
                    val serviceIntent = Intent(context, SummaryBatchService::class.java)
                    ContextCompat.startForegroundService(context, serviceIntent)
                } catch (e: Exception) {
                    Log.w("SummaryBatchReceiver", "Could not start batch service: ${e.message}")
                }
            }
        }
    }
}
