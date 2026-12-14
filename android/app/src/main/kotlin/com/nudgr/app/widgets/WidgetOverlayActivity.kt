package com.nudgr.app.widgets

import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Translucent floating overlay Activity for Android Finance widgets.
 *
 * Launches in its own task affinity with `excludeFromRecents="true"` and a
 * transparent Flutter surface so tapping Quick Log or Ask Nudgy on the home
 * screen pops a sleek bottom sheet directly over the user's wallpaper without
 * opening the full Nudgr Hub or cluttering Recent Apps.
 */
class WidgetOverlayActivity : FlutterFragmentActivity() {
    private val overlayChannelName = "com.nudgr.app/widget_overlay"
    private val widgetsChannelName = "com.nudgr.app/widgets"

    private var overlayChannel: MethodChannel? = null
    private var currentPayload: Map<String, String>? = null

    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent

    override fun getDartEntrypointFunctionName(): String = "widgetOverlayMain"

    override fun onCreate(savedInstanceState: Bundle?) {
        currentPayload = extractPayload(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = extractPayload(intent) ?: return
        currentPayload = payload
        val ch = overlayChannel
        if (ch != null) {
            Handler(Looper.getMainLooper()).post {
                ch.invokeMethod("onOverlayLaunch", payload)
            }
        }
    }

    private fun extractPayload(intent: Intent?): Map<String, String>? {
        val route = intent?.getStringExtra(FinanceWidgetStore.EXTRA_WIDGET_ROUTE)
        if (route.isNullOrBlank()) return null
        val prompt = intent.getStringExtra(FinanceWidgetStore.EXTRA_WIDGET_PROMPT)
        return buildMap {
            put("route", route)
            if (!prompt.isNullOrBlank()) put("prompt", prompt)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val oChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, overlayChannelName)
        overlayChannel = oChannel
        oChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getLaunchPayload" -> result.success(currentPayload)
                "dismissOverlay" -> {
                    result.success(null)
                    finish()
                    @Suppress("DEPRECATION")
                    overridePendingTransition(0, android.R.anim.fade_out)
                }
                else -> result.notImplemented()
            }
        }

        // Also expose the widgets snapshot channel so logging a transaction in
        // the overlay immediately refreshes all home-screen widgets before close.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, widgetsChannelName)
            .setMethodCallHandler { call, result ->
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
                    else -> result.notImplemented()
                }
            }
    }
}
