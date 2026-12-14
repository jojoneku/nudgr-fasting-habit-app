package com.nudgr.app

import android.app.Activity
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

/**
 * Installs a verified OTA update APK through [PackageInstaller.Session].
 *
 * Unlike legacy `ACTION_VIEW` (`application/vnd.android.package-archive`)
 * file intents — which Android 13–15+ treat as untrusted non-session sideloads
 * that can re-trigger *Restricted settings* and reset Notification access — a
 * session-based self-update records proper installer provenance and, with
 * `UPDATE_PACKAGES_WITHOUT_USER_ACTION` on API 31+, can update seamlessly once
 * Nudgr is the installer of record.
 */
object ApkSessionInstaller {
    private const val TAG = "OtaInstaller"
    private val ioExecutor = Executors.newSingleThreadExecutor()

    @Volatile
    private var hostActivityRef: WeakReference<Activity>? = null

    fun setHostActivity(activity: Activity?) {
        hostActivityRef = if (activity != null) WeakReference(activity) else null
    }

    fun currentActivity(): Activity? {
        val act = hostActivityRef?.get() ?: return null
        return if (act.isFinishing || act.isDestroyed) null else act
    }

    /**
     * Streams [apkPath] into a [PackageInstaller.Session] and commits it on a
     * background thread, delivering `null` on success or a user-facing error
     * string to [callback].
     */
    fun installAsync(
        context: Context,
        apkPath: String,
        callback: (String?) -> Unit,
    ) {
        if (context is Activity) {
            setHostActivity(context)
        }
        val appContext = context.applicationContext
        if (!appContext.packageManager.canRequestPackageInstalls()) {
            openUnknownSourcesSettings(appContext)
            callback("Allow 'Install unknown apps' for Nudgr, then tap Install again.")
            return
        }
        ioExecutor.execute {
            val error = commitSession(appContext, apkPath)
            callback(error)
        }
    }

    private fun commitSession(appContext: Context, apkPath: String): String? {
        val file = File(apkPath)
        if (!file.exists() || !file.isFile || file.length() <= 0L) {
            return "Downloaded update file was not found."
        }

        val packageInstaller = appContext.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL,
        ).apply {
            setAppPackageName(appContext.packageName)
            setSize(file.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(
                    PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED,
                )
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                setPackageSource(PackageInstaller.PACKAGE_SOURCE_STORE)
            }
        }

        var sessionId = -1
        var session: PackageInstaller.Session? = null
        var committed = false
        return try {
            sessionId = packageInstaller.createSession(params)
            session = packageInstaller.openSession(sessionId)
            file.inputStream().use { input ->
                session.openWrite("nudgr_ota_update.apk", 0, file.length()).use { output ->
                    input.copyTo(output, bufferSize = 64 * 1024)
                    session.fsync(output)
                }
            }

            val statusIntent = Intent(appContext, ApkInstallReceiver::class.java).apply {
                action = ApkInstallReceiver.ACTION_INSTALL_STATUS
                setPackage(appContext.packageName)
            }
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    PendingIntent.FLAG_MUTABLE
                } else {
                    0
                }
            val pendingIntent = PendingIntent.getBroadcast(
                appContext,
                sessionId,
                statusIntent,
                pendingFlags,
            )

            session.commit(pendingIntent.intentSender)
            committed = true
            session.close()
            null
        } catch (e: Throwable) {
            Log.e(TAG, "session commit failed", e)
            try {
                session?.close()
            } catch (_: Throwable) {
            }
            if (!committed && sessionId >= 0) {
                try {
                    packageInstaller.abandonSession(sessionId)
                } catch (_: Throwable) {
                }
            }
            e.message ?: "Installer error (${e.javaClass.simpleName})"
        }
    }

    private fun openUnknownSourcesSettings(appContext: Context) {
        try {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${appContext.packageName}"),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            appContext.startActivity(intent)
        } catch (e: Throwable) {
            Log.w(TAG, "failed to open unknown-sources settings: ${e.javaClass.simpleName}")
        }
    }
}
