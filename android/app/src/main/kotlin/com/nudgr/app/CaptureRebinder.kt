package com.nudgr.app

import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.util.Log
import androidx.core.app.NotificationManagerCompat

/**
 * Keeps [TransactionNotificationListener] bound across process kills, phone
 * reboots, and OTA package updates.
 *
 * Strategy:
 *  1. Never touch the service if Notification access is not granted or if it
 *     is already connected in this process.
 *  2. Ask for a clean [NotificationListenerService.requestRebind] first and
 *     poll briefly. On Android 14/15+, avoiding unnecessary component state
 *     toggles prevents PackageManager throttling and ManagedServices desync.
 *  3. Only if the listener is still unbound after [DIRECT_REBIND_CHECKS] polls
 *     (OEM task killers such as MIUI/HyperOS after a swipe-away), flip the
 *     component disabled -> enabled, let `ACTION_PACKAGE_CHANGED` settle for
 *     [COMPONENT_FLIP_SETTLE_MS], and call `requestRebind` again.
 */
object CaptureRebinder {
    private const val TAG = "TxnCapture"
    private const val POLL_INTERVAL_MS = 250L
    private const val DIRECT_REBIND_CHECKS = 4 // up to 1,000 ms
    private const val COMPONENT_FLIP_SETTLE_MS = 500L
    private const val POST_FLIP_CHECKS = 3 // up to 750 ms

    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var rebindInFlight = false
    private val pendingCallbacks = ArrayList<() -> Unit>()

    fun listenerComponent(context: Context): ComponentName =
        ComponentName(context.packageName, TransactionNotificationListener::class.java.name)

    fun isAccessGranted(context: Context): Boolean {
        val appContext = context.applicationContext
        val component = listenerComponent(appContext)
        val viaCompat = {
            NotificationManagerCompat.getEnabledListenerPackages(appContext)
                .contains(appContext.packageName)
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return viaCompat()
        val nm = appContext.getSystemService(NotificationManager::class.java) ?: return viaCompat()
        return try {
            nm.isNotificationListenerAccessGranted(component)
        } catch (e: Exception) {
            viaCompat()
        }
    }

    /**
     * Ensures the listener is bound when Notification access is granted.
     * Invokes [onDone] on the main thread once the rebind attempt settles.
     */
    fun ensureBound(context: Context, onDone: (() -> Unit)? = null) {
        val appContext = context.applicationContext
        mainHandler.post {
            if (!isAccessGranted(appContext) || TransactionNotificationListener.connected) {
                onDone?.invoke()
                return@post
            }
            if (onDone != null) pendingCallbacks.add(onDone)
            if (rebindInFlight) return@post
            rebindInFlight = true

            val component = listenerComponent(appContext)
            try {
                NotificationListenerService.requestRebind(component)
            } catch (e: Throwable) {
                Log.w(TAG, "direct requestRebind failed: ${e.javaClass.simpleName}")
            }
            pollDirectRebind(appContext, component, remaining = DIRECT_REBIND_CHECKS)
        }
    }

    private fun pollDirectRebind(
        appContext: Context,
        component: ComponentName,
        remaining: Int,
    ) {
        mainHandler.postDelayed({
            if (TransactionNotificationListener.connected || !isAccessGranted(appContext)) {
                finishCallbacks()
                return@postDelayed
            }
            if (remaining > 1) {
                pollDirectRebind(appContext, component, remaining - 1)
                return@postDelayed
            }
            flipComponentAndRebind(appContext, component)
        }, POLL_INTERVAL_MS)
    }

    private fun flipComponentAndRebind(appContext: Context, component: ComponentName) {
        try {
            val pm = appContext.packageManager
            pm.setComponentEnabledSetting(
                component,
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
            pm.setComponentEnabledSetting(
                component,
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP,
            )
        } catch (e: Throwable) {
            Log.w(TAG, "component toggle failed: ${e.javaClass.simpleName}")
            finishCallbacks()
            return
        }

        mainHandler.postDelayed({
            try {
                if (!TransactionNotificationListener.connected && isAccessGranted(appContext)) {
                    NotificationListenerService.requestRebind(component)
                }
            } catch (e: Throwable) {
                Log.w(TAG, "post-toggle requestRebind failed: ${e.javaClass.simpleName}")
            }
            pollPostFlip(appContext, remaining = POST_FLIP_CHECKS)
        }, COMPONENT_FLIP_SETTLE_MS)
    }

    private fun pollPostFlip(appContext: Context, remaining: Int) {
        mainHandler.postDelayed({
            if (TransactionNotificationListener.connected ||
                !isAccessGranted(appContext) ||
                remaining <= 1
            ) {
                finishCallbacks()
            } else {
                pollPostFlip(appContext, remaining - 1)
            }
        }, POLL_INTERVAL_MS)
    }

    private fun finishCallbacks() {
        rebindInFlight = false
        val callbacks = ArrayList(pendingCallbacks)
        pendingCallbacks.clear()
        callbacks.forEach { cb ->
            try {
                cb.invoke()
            } catch (_: Throwable) {
            }
        }
    }
}
