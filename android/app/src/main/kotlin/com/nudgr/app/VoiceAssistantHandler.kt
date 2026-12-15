package com.nudgr.app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Handles Android Digital Assistant (`ACTION_ASSIST`), Quick Settings Tile,
 * and App Shortcut voice-launch intents, plus querying/opening Android's
 * Default Digital Assistant settings so users can switch between Nudgr and
 * Gemini anytime.
 *
 * Speech recognition itself is owned by Flutter's existing `speech_to_text`
 * stack (`VoiceInputPresenter`).
 */
class VoiceAssistantHandler(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    companion object {
        const val CHANNEL_NAME = "com.nudgr.app/voice_assistant"
        const val ACTION_VOICE_NUDGY = "com.nudgr.app.ACTION_VOICE_NUDGY"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingVoiceLaunch = false

    fun isVoiceLaunchIntent(intent: Intent?): Boolean {
        val action = intent?.action ?: return false
        return action == Intent.ACTION_ASSIST || action == ACTION_VOICE_NUDGY
    }

    /** Records a cold-start voice launch until Flutter consumes it. */
    fun recordColdStartIntent(intent: Intent?) {
        if (isVoiceLaunchIntent(intent)) {
            pendingVoiceLaunch = true
        }
    }

    /** Notifies Flutter immediately on a warm-start voice launch. */
    fun handleWarmStartIntent(intent: Intent?) {
        if (!isVoiceLaunchIntent(intent)) return
        pendingVoiceLaunch = true
        mainHandler.post {
            channel.invokeMethod("onVoiceLaunch", null)
        }
    }

    fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "consumePendingVoiceLaunch" -> {
                val pending = pendingVoiceLaunch
                pendingVoiceLaunch = false
                result.success(pending)
            }
            "isDefaultAssistant" -> {
                result.success(checkIsDefaultAssistant(activity))
            }
            "openAssistantSettings" -> {
                openDefaultAssistantSettings(result)
            }
            else -> result.notImplemented()
        }
    }

    private fun checkIsDefaultAssistant(context: Context): Boolean {
        return try {
            val resolver = context.contentResolver
            val assistant = Settings.Secure.getString(resolver, "assistant") ?: ""
            val voiceService =
                Settings.Secure.getString(resolver, "voice_interaction_service") ?: ""
            assistant.contains(context.packageName) ||
                voiceService.contains(context.packageName)
        } catch (_: Exception) {
            false
        }
    }

    private fun openDefaultAssistantSettings(result: MethodChannel.Result) {
        val candidates = listOf(
            Intent(Settings.ACTION_VOICE_INPUT_SETTINGS),
            Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS),
        )
        for (intent in candidates) {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(intent)
                result.success(true)
                return
            } catch (_: Exception) {
                // Fall through to the next candidate.
            }
        }
        result.success(false)
    }
}
