package com.nudgr.app

import android.app.ActivityManager
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.Settings
import android.view.WindowManager
import com.nudgr.app.widgets.FinanceWidgetStore
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

class MainActivity : FlutterFragmentActivity() {
    private val channel = "com.nudgr.app/health_connect"
    private val systemSettingsChannel = "com.nudgr.app/system_settings"
    private val lockScreenChannel = "com.nudgr.app/lockscreen"
    private val captureChannel = "com.nudgr.app/capture"
    private val otaInstallerChannel = "com.nudgr.app/ota_installer"
    private val widgetsChannelName = "com.nudgr.app/widgets"
    private val summaryBatchChannelName = "com.nudgr.app/summary_batch"

    private var summaryBatchChannel: MethodChannel? = null
    private var pendingAnalysisPayload: String? = null

    private var widgetsMethodChannel: MethodChannel? = null
    private var pendingWidgetLaunch: Map<String, String>? = null
    private var voiceAssistantHandler: VoiceAssistantHandler? = null
    private var pendingColdStartVoiceIntent: Intent? = null

    /** True while this launch is allowed to draw over the keyguard. */
    private var showingOverLockScreen = false

    // Intent extra key flutter_local_notifications puts the payload under.
    private val notificationPayloadExtra = "payload"

    // Mirrors AlarmNotification.payloadFlag on the Dart side.
    private val alarmPayloadFlag = "alarm"

    // Present when the launch came from a notification ACTION BUTTON rather
    // than the alarm itself.
    private val notificationActionExtra = "actionId"

    override fun onCreate(savedInstanceState: Bundle?) {
        // Applied before super.onCreate so the window carries the flags the
        // first time it is shown — setting them after the activity is already
        // visible makes the lock screen flash before the alarm appears.
        applyLockScreenFlagsFor(intent)
        captureWidgetLaunch(intent, deliverImmediately = false)
        captureAnalysisLaunch(intent, deliverImmediately = false)
        pendingColdStartVoiceIntent = intent
        super.onCreate(savedInstanceState)
    }

    override fun onResume() {
        super.onResume()
        ApkSessionInstaller.setHostActivity(this)
    }

    override fun onDestroy() {
        if (ApkSessionInstaller.currentActivity() === this) {
            ApkSessionInstaller.setHostActivity(null)
        }
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // launchMode is singleTop, so an alarm or widget tap arriving while the
        // app is warm comes through here rather than onCreate.
        applyLockScreenFlagsFor(intent)
        captureWidgetLaunch(intent, deliverImmediately = true)
        captureAnalysisLaunch(intent, deliverImmediately = true)
        voiceAssistantHandler?.handleWarmStartIntent(intent)
    }

    private fun captureWidgetLaunch(intent: Intent?, deliverImmediately: Boolean) {
        val route = intent?.getStringExtra(FinanceWidgetStore.EXTRA_WIDGET_ROUTE)
        if (route.isNullOrBlank()) return
        val prompt = intent.getStringExtra(FinanceWidgetStore.EXTRA_WIDGET_PROMPT)
        val payload = buildMap {
            put("route", route)
            if (!prompt.isNullOrBlank()) put("prompt", prompt)
        }
        // Clear extras so a configuration change or activity recreation does
        // not replay the same widget tap.
        intent.removeExtra(FinanceWidgetStore.EXTRA_WIDGET_ROUTE)
        intent.removeExtra(FinanceWidgetStore.EXTRA_WIDGET_PROMPT)

        val channel = widgetsMethodChannel
        if (deliverImmediately && channel != null) {
            Handler(Looper.getMainLooper()).post {
                channel.invokeMethod("onWidgetLaunch", payload)
            }
        } else {
            pendingWidgetLaunch = payload
        }
    }

    /**
     * Grants this launch permission to wake the screen and draw over the
     * keyguard, but only when it was started by an alarm-style notification.
     * A normal launch (or a tap on an ordinary reminder) stays behind the lock
     * screen, which is what keeps the Hub off a locked phone.
     */
    private fun applyLockScreenFlagsFor(intent: Intent?) {
        if (!isAlarmLaunch(intent)) return
        setLockScreenFlags(true)
    }

    private fun isAlarmLaunch(intent: Intent?): Boolean {
        val extras = intent?.extras ?: return false
        // An action-button tap ("Mark as Done" shows UI, so it launches the
        // activity) carries the same alarm payload as the alarm itself. Treat
        // it as an ordinary launch: the user is acting from the shade, and
        // granting it the keyguard would put the Hub on a locked screen —
        // precisely what scoping these flags is meant to prevent. Dart's
        // handler makes the same distinction on actionId.
        if (extras.getString(notificationActionExtra) != null) return false
        // Fast path: the key flutter_local_notifications uses today. The
        // fallback scan keeps this working if the plugin ever renames it —
        // the extras bundle is a handful of entries, and Dart re-asserts the
        // flags via `acquire` regardless, so a miss only costs a brief flash.
        val payload = extras.getString(notificationPayloadExtra)
        if (payload != null) return carriesAlarmFlag(payload)
        return extras.keySet().any { key ->
            carriesAlarmFlag(extras.getString(key))
        }
    }

    private fun carriesAlarmFlag(payload: String?): Boolean {
        if (payload.isNullOrEmpty()) return false
        return try {
            JSONObject(payload).optBoolean(alarmPayloadFlag, false)
        } catch (e: Exception) {
            false // not JSON (e.g. the OTA install path)
        }
    }

    private fun setLockScreenFlags(enabled: Boolean) {
        showingOverLockScreen = enabled
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(enabled)
            setTurnScreenOn(enabled)
        } else {
            // API 26: the setters do not exist yet, so use the window flags
            // they replaced.
            val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            @Suppress("DEPRECATION")
            if (enabled) window.addFlags(flags) else window.clearFlags(flags)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Digital Assistant / Quick Settings / App Shortcut voice launch bridge.
        val voiceAssistantChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VoiceAssistantHandler.CHANNEL_NAME,
        )
        val batchChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            summaryBatchChannelName,
        )
        summaryBatchChannel = batchChannel
        batchChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> {
                    val hour = call.argument<Int>("hour") ?: 5
                    val minute = call.argument<Int>("minute") ?: 0
                    SummaryBatchScheduler.schedule(this, hour, minute)
                    result.success(null)
                }
                "cancel" -> {
                    SummaryBatchScheduler.cancel(this)
                    result.success(null)
                }
                "takePendingPayload" -> {
                    val payload = pendingAnalysisPayload
                    pendingAnalysisPayload = null
                    result.success(payload)
                }
                else -> result.notImplemented()
            }
        }
        val assistantHandler = VoiceAssistantHandler(this, voiceAssistantChannel).also {
            it.recordColdStartIntent(pendingColdStartVoiceIntent)
            pendingColdStartVoiceIntent = null
        }
        voiceAssistantHandler = assistantHandler
        voiceAssistantChannel.setMethodCallHandler { call, result ->
            assistantHandler.handleMethodCall(call, result)
        }
        // Lets the alarm screen hand the keyguard back once it is dismissed,
        // so the app behind it is not left visible on a locked device.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, lockScreenChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        setLockScreenFlags(true)
                        result.success(null)
                    }
                    "release" -> {
                        setLockScreenFlags(false)
                        result.success(null)
                    }
                    "isShowingOverLockScreen" -> result.success(showingOverLockScreen)
                    // App lock: blank the recent-apps preview without
                    // FLAG_SECURE, so screenshots keep working. API 33+ only;
                    // older versions keep the normal preview.
                    "setRecentsPrivacy" -> {
                        val enabled = call.arguments as? Boolean ?: false
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            setRecentsScreenshotEnabled(!enabled)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // App-level system settings deep links (e.g. when notifications are
        // blocked and the runtime prompt can no longer be shown).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, systemSettingsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Android 14+ (API 34) stopped auto-granting
                    // USE_FULL_SCREEN_INTENT to apps that are not calling or
                    // alarm-clock apps. Without it an alarm-style quest
                    // silently degrades to an ordinary heads-up banner, so the
                    // quest editor checks this before promising otherwise.
                    "canUseFullScreenIntent" -> {
                        if (Build.VERSION.SDK_INT < 34) {
                            result.success(true)
                        } else {
                            val nm = getSystemService(NotificationManager::class.java)
                            result.success(nm?.canUseFullScreenIntent() ?: false)
                        }
                    }
                    "openFullScreenIntentSettings" -> {
                        try {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                                Uri.parse("package:$packageName"),
                            ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                            startActivity(intent)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "openNotificationSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "getDeviceSpecs" -> {
                        try {
                            val am = getSystemService(ActivityManager::class.java)
                            val memInfo = ActivityManager.MemoryInfo()
                            am?.getMemoryInfo(memInfo)
                            val totalRamMb = (memInfo.totalMem / (1024L * 1024L)).toInt()
                            val stat = StatFs(filesDir.path)
                            val availableStorageMb =
                                (stat.availableBytes / (1024L * 1024L)).toInt()
                            val socManufacturer =
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                    Build.SOC_MANUFACTURER
                                } else {
                                    null
                                }
                            result.success(
                                mapOf(
                                    "totalRamMb" to totalRamMb,
                                    "availableStorageMb" to availableStorageMb,
                                    "socManufacturer" to socManufacturer,
                                    "hardware" to Build.HARDWARE,
                                ),
                            )
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // Android home-screen finance widgets: atomic JSON snapshot push +
        // race-free deep-link delivery (cold start + warm resume).
        val wChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, widgetsChannelName)
        widgetsMethodChannel = wChannel
        wChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "updateSnapshot" -> {
                    val json = call.arguments as? String
                    if (json.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        FinanceWidgetStore.saveJson(this, json)
                        result.success(true)
                    }
                }
                "clearSnapshot" -> {
                    FinanceWidgetStore.clear(this)
                    result.success(true)
                }
                "takeInitialLaunch" -> {
                    val launch = pendingWidgetLaunch
                    pendingWidgetLaunch = null
                    result.success(launch)
                }
                "isRequestPinSupported" -> {
                    result.success(FinanceWidgetStore.isRequestPinSupported(this))
                }
                "requestPinWidget" -> {
                    val type = call.arguments as? String ?: ""
                    result.success(FinanceWidgetStore.requestPinWidget(this, type))
                }
                else -> result.notImplemented()
            }
        }

        // Session-based OTA self-updater: avoids legacy ACTION_VIEW sideload
        // intents that can re-trigger Android 13–15+ Restricted Settings on
        // NotificationListenerService across updates.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, otaInstallerChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val path = (call.arguments as? Map<*, *>)?.get("path") as? String
                            ?: call.arguments as? String
                        if (path.isNullOrBlank()) {
                            result.success("Update APK path is empty.")
                        } else {
                            val mainHandler = Handler(Looper.getMainLooper())
                            ApkSessionInstaller.installAsync(this, path) { error ->
                                mainHandler.post { result.success(error) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // Transaction capture (Plan 070): notification-listener access plus the
        // queue the listener fills. Mirrors CaptureBridgeService on the Dart
        // side; every method answers from CaptureQueue / CaptureRebinder.
        CaptureQueue.init(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, captureChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAccessGranted" -> result.success(CaptureRebinder.isAccessGranted(this))
                    "isConnected" -> result.success(TransactionNotificationListener.connected)
                    "openAccessSettings" -> {
                        try {
                            openCaptureAccessSettings()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "requestRebind" -> {
                        try {
                            CaptureRebinder.ensureBound(this) {
                                result.success(null)
                            }
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "setAllowlist" -> {
                        // Either a bare package list (older Dart) or
                        // {"packages": [...], "titleFilters": {pkg: [words]}}.
                        val args = call.arguments
                        val packages: Set<String>
                        val filters = mutableMapOf<String, List<String>>()
                        if (args is Map<*, *>) {
                            packages = (args["packages"] as? List<*>)
                                ?.filterIsInstance<String>()?.toSet() ?: emptySet()
                            (args["titleFilters"] as? Map<*, *>)?.forEach { (k, v) ->
                                val words = (v as? List<*>)?.filterIsInstance<String>() ?: emptyList()
                                if (k is String && words.isNotEmpty()) filters[k] = words
                            }
                        } else {
                            packages = (args as? List<*>)?.filterIsInstance<String>()?.toSet() ?: emptySet()
                        }
                        CaptureQueue.setAllowlist(packages, filters)
                        result.success(null)
                    }
                    "drainRaw" -> result.success(CaptureQueue.drain())
                    "requeue" -> {
                        val captures = (call.arguments as? List<*>)
                            ?.filterIsInstance<Map<*, *>>()
                            ?: emptyList()
                        CaptureQueue.requeue(captures)
                        result.success(null)
                    }
                    "recentApps" ->
                        result.success(CaptureQueue.recentApps(System.currentTimeMillis()))
                    "lastConnectedAt" -> result.success(CaptureQueue.lastConnectedAt)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getOnDeviceStepsSpn" -> {
                        // Canonical resolution of the device's on-device steps
                        // Synthetic Package Name via HealthConnectManager
                        // .getCurrentDeviceDataSource() (Android 14, SDK
                        // extension 20+). Reflection avoids a compileSdk
                        // dependency on the extension symbols; any failure
                        // returns null so Dart falls back to the SPN prefix.
                        try {
                            if (Build.VERSION.SDK_INT < 34) {
                                result.success(null)
                            } else {
                                val mgrClass = Class.forName(
                                    "android.health.connect.HealthConnectManager")
                                val mgr = getSystemService(mgrClass)
                                if (mgr == null) {
                                    result.success(null)
                                } else {
                                    val dataSource = mgrClass
                                        .getMethod("getCurrentDeviceDataSource")
                                        .invoke(mgr)
                                    val origin = dataSource?.javaClass
                                        ?.getMethod("getDeviceDataOrigin")
                                        ?.invoke(dataSource)
                                    val pkg = origin?.javaClass
                                        ?.getMethod("getPackageName")
                                        ?.invoke(origin) as? String
                                    result.success(pkg)
                                }
                            }
                        } catch (e: Throwable) {
                            result.success(null)
                        }
                    }
                    "openPermissionsSettings" -> {
                        try {
                            // Opens Health Connect permissions screen for our app directly
                            val intent = Intent("android.health.connect.action.MANAGE_HEALTH_PERMISSIONS").apply {
                                putExtra(Intent.EXTRA_PACKAGE_NAME, packageName)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(null)
                        } catch (e: Exception) {
                            // Fallback: open Health Connect main app
                            try {
                                val fallback = packageManager
                                    .getLaunchIntentForPackage("com.google.android.apps.healthdata")
                                if (fallback != null) {
                                    startActivity(fallback)
                                    result.success(null)
                                } else {
                                    result.error("NOT_FOUND", "Health Connect not installed", null)
                                }
                            } catch (e2: Exception) {
                                result.error("ERROR", e2.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // ── Transaction capture helpers (Plan 070) ───────────────────────────

    private fun captureListenerComponent(): ComponentName =
        CaptureRebinder.listenerComponent(this)

    /**
     * Android 11+ can open our listener's own toggle page; anything older (or a
     * ROM that lacks the detail page) gets the generic Notification access list.
     */
    private fun captureAnalysisLaunch(intent: Intent?, deliverImmediately: Boolean) {
        val payload = intent?.getStringExtra(SummaryBatchScheduler.EXTRA_ANALYSIS_PAYLOAD)
        if (payload.isNullOrBlank()) return
        intent.removeExtra(SummaryBatchScheduler.EXTRA_ANALYSIS_PAYLOAD)
        val ch = summaryBatchChannel
        if (deliverImmediately && ch != null) {
            Handler(Looper.getMainLooper()).post {
                ch.invokeMethod("onAnalysisLaunch", payload)
            }
        } else {
            pendingAnalysisPayload = payload
        }
    }

    private fun openCaptureAccessSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val detail = Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).apply {
                    putExtra(
                        Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                        captureListenerComponent().flattenToString(),
                    )
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(detail)
                return
            } catch (e: Exception) {
                // Fall through to the generic page.
            }
        }
        val generic = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(generic)
    }
}
