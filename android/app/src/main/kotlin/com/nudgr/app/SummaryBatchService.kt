package com.nudgr.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Short-lived foreground `dataSync` service that wakes a headless
 * [FlutterEngine] at 05:00 AM (screen off) to run Dart's `summaryBatchMain()`.
 *
 * Bounded by a hard 3-minute timeout and partial [PowerManager.WakeLock] so it
 * can never hang or drain the battery overnight.
 */
class SummaryBatchService : Service() {
    companion object {
        private const val TAG = "SummaryBatchService"
        private const val CHANNEL_ID = "daily_brief"
        private const val CHANNEL_NAME = "System Analysis"
        private const val PROGRESS_NOTIF_ID = 520
        private const val READY_NOTIF_ID = 521
        private const val RUNNER_CHANNEL = "com.nudgr.app/summary_batch_runner"
        private const val ENTRYPOINT = "summaryBatchMain"
        private const val TIMEOUT_MS = 3 * 60 * 1000L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var finishing = false
    private val timeoutRunnable = Runnable {
        Log.w(TAG, "Batch runner timed out — tearing down")
        shutdown()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannel()
        val ongoing = buildProgressNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                PROGRESS_NOTIF_ID,
                ongoing,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(PROGRESS_NOTIF_ID, ongoing)
        }

        if (engine != null) return START_NOT_STICKY

        acquireWakeLock()
        mainHandler.postDelayed(timeoutRunnable, TIMEOUT_MS)
        startHeadlessDart()
        return START_NOT_STICKY
    }

    private fun startHeadlessDart() {
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            if (!loader.initialized()) {
                loader.startInitialization(applicationContext)
            }
            loader.ensureInitializationComplete(applicationContext, null)

            val newEngine = FlutterEngine(applicationContext)
            engine = newEngine

            MethodChannel(newEngine.dartExecutor.binaryMessenger, RUNNER_CHANNEL)
                .setMethodCallHandler { call, result ->
                    if (call.method == "complete") {
                        val generatedCount = call.argument<Int>("generatedCount") ?: 0
                        val title = call.argument<String>("title")
                        val body = call.argument<String>("body")
                        val payload = call.argument<String>("payload")
                        result.success(null)
                        if (generatedCount > 0 && !title.isNullOrBlank() && !body.isNullOrBlank()) {
                            postReadyNotification(title, body, payload)
                        }
                        shutdown()
                    } else {
                        result.notImplemented()
                    }
                }

            val entrypoint = DartExecutor.DartEntrypoint(
                loader.findAppBundlePath(),
                ENTRYPOINT,
            )
            newEngine.dartExecutor.executeDartEntrypoint(entrypoint)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start headless summary engine", e)
            shutdown()
        }
    }

    private fun postReadyNotification(title: String, body: String, payload: String?) {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (!payload.isNullOrBlank()) {
                putExtra(SummaryBatchScheduler.EXTRA_ANALYSIS_PAYLOAD, payload)
            }
        }
        val pi = PendingIntent.getActivity(
            this,
            READY_NOTIF_ID,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setContentIntent(pi)
            .build()
        val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        mgr.notify(READY_NOTIF_ID, notification)
    }

    private fun buildProgressNotification(): Notification =
        NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Preparing morning financial brief")
            .setContentText("Analyzing your latest transactions on device…")
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (mgr.getNotificationChannel(CHANNEL_ID) == null) {
                mgr.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID,
                        CHANNEL_NAME,
                        NotificationManager.IMPORTANCE_DEFAULT,
                    ).apply {
                        description = "Morning reminder that your financial analysis is ready"
                    },
                )
            }
        }
    }

    private fun acquireWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "nudgr:summary_batch_wakelock",
            ).apply {
                setReferenceCounted(false)
                acquire(TIMEOUT_MS)
            }
        } catch (e: Exception) {
            Log.w(TAG, "WakeLock acquisition failed: ${e.message}")
        }
    }

    private fun shutdown() {
        if (finishing) return
        finishing = true
        mainHandler.removeCallbacks(timeoutRunnable)
        try {
            engine?.destroy()
        } catch (_: Exception) {
        } finally {
            engine = null
        }
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Exception) {
        } finally {
            wakeLock = null
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        shutdown()
        super.onDestroy()
    }
}
