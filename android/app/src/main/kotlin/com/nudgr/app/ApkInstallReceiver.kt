package com.nudgr.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log

/**
 * Handles the asynchronous status callback from [ApkSessionInstaller].
 *
 * When Android requires interactive confirmation (for example on the first
 * session upgrade over a previous file-manager sideload), the system supplies
 * a confirmation [Intent] under [Intent.EXTRA_INTENT] with status
 * [PackageInstaller.STATUS_PENDING_USER_ACTION], which we launch right away.
 */
class ApkInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != ACTION_INSTALL_STATUS) return
        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE,
        )
        val sessionId = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (confirm != null) {
                    val host = ApkSessionInstaller.currentActivity()
                    if (host != null) {
                        // Launch from the foreground Activity so Android 14–16
                        // Background Activity Launch (BAL) restrictions never
                        // silently drop the PackageInstaller confirmation dialog.
                        Handler(Looper.getMainLooper()).post {
                            try {
                                host.startActivity(confirm)
                                ApkSessionInstaller.resolveSession(sessionId, null)
                            } catch (e: Throwable) {
                                Log.e(TAG, "host startActivity failed; retrying from context", e)
                                val ok = launchFromContext(context, confirm)
                                ApkSessionInstaller.resolveSession(
                                    sessionId,
                                    if (ok) null else ApkSessionInstaller.FALLBACK_OPEN_FILEX,
                                )
                            }
                        }
                    } else {
                        val ok = launchFromContext(context, confirm)
                        ApkSessionInstaller.resolveSession(
                            sessionId,
                            if (ok) null else ApkSessionInstaller.FALLBACK_OPEN_FILEX,
                        )
                    }
                } else {
                    ApkSessionInstaller.resolveSession(
                        sessionId,
                        ApkSessionInstaller.FALLBACK_OPEN_FILEX,
                    )
                }
            }
            PackageInstaller.STATUS_SUCCESS -> {
                Log.i(TAG, "OTA session install completed")
                ApkSessionInstaller.resolveSession(sessionId, null)
            }
            PackageInstaller.STATUS_FAILURE_ABORTED -> {
                Log.i(TAG, "OTA session install cancelled by user")
                ApkSessionInstaller.resolveSession(sessionId, null)
            }
            PackageInstaller.STATUS_FAILURE_CONFLICT,
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE,
            PackageInstaller.STATUS_FAILURE_STORAGE,
            -> {
                val msg = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                    ?: "Code $status"
                Log.w(TAG, "OTA session install failed: $msg")
                ApkSessionInstaller.resolveSession(
                    sessionId,
                    "Update could not be installed ($msg)",
                )
            }
            else -> {
                val msg = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                    ?: "Code $status"
                Log.w(TAG, "OTA session install failed ($msg); falling back to OpenFilex")
                ApkSessionInstaller.resolveSession(
                    sessionId,
                    ApkSessionInstaller.FALLBACK_OPEN_FILEX,
                )
            }
        }
    }

    private fun launchFromContext(context: Context, confirm: Intent): Boolean {
        confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(confirm)
            true
        } catch (e: Throwable) {
            Log.e(TAG, "failed to launch install confirmation", e)
            false
        }
    }

    companion object {
        private const val TAG = "OtaInstaller"
        const val ACTION_INSTALL_STATUS = "com.nudgr.app.ACTION_APK_INSTALL_STATUS"
    }
}
