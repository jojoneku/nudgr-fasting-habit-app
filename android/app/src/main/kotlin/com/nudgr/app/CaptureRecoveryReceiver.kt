package com.nudgr.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log

/**
 * Re-establishes [TransactionNotificationListener] after an OTA self-update
 * (`MY_PACKAGE_REPLACED`) or a device reboot (`BOOT_COMPLETED`).
 *
 * Package replacement kills the old app process, and on several Android 14/15+
 * and OEM builds `NotificationManagerService` does not rebind a sideloaded
 * listener on its own until `requestRebind` runs. Waiting briefly lets
 * PackageManager finish registering the updated component before rebinding,
 * and `goAsync()` keeps the receiver process alive until the check finishes.
 */
class CaptureRecoveryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action !in HANDLED_ACTIONS) return

        val appContext = context.applicationContext
        CaptureQueue.init(appContext)
        if (!CaptureRebinder.isAccessGranted(appContext)) return

        val pendingResult = goAsync()
        Handler(Looper.getMainLooper()).postDelayed({
            try {
                CaptureRebinder.ensureBound(appContext) {
                    try {
                        pendingResult.finish()
                    } catch (_: Throwable) {
                    }
                }
            } catch (e: Throwable) {
                Log.w(TAG, "recovery rebind failed: ${e.javaClass.simpleName}")
                try {
                    pendingResult.finish()
                } catch (_: Throwable) {
                }
            }
        }, PACKAGE_SETTLE_DELAY_MS)
    }

    companion object {
        private const val TAG = "TxnCapture"
        private const val PACKAGE_SETTLE_DELAY_MS = 1500L
        private val HANDLED_ACTIONS = setOf(
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_BOOT_COMPLETED,
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON",
        )
    }
}
