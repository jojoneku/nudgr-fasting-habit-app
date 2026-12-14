# Flutter Local Notifications
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-dontwarn com.dexterous.flutterlocalnotifications.**

# Keep standard Android classes used for Notifications
-keep class androidx.core.app.** { *; }
-keep class android.support.v4.app.** { *; }

# Keep resources logic
-keep class **.R$* {
    <fields>;
}

# Timezone data might utilize reflection or specific resource loading
-keep class org.threeten.bp.** { *; }
-keep class kotlinx.datetime.** { *; }

# Gson Configuration (CRITICAL for flutter_local_notifications in release mode)
# Fixes: java.lang.RuntimeException: Missing type parameter
-keepattributes Signature
-keepattributes *Annotation*
-keep class sun.misc.Unsafe { *; }
-keep class com.google.gson.** { *; }

# Fix for TypeToken generic type parameters being stripped
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken

# MediaPipe (flutter_gemma) — suppress missing proto classes not shipped in release
-dontwarn com.google.mediapipe.proto.CalculatorProfileProto$CalculatorProfile
-dontwarn com.google.mediapipe.proto.GraphTemplateProto$CalculatorGraphTemplate

# Plan 070 + OTA recovery: instantiated by the Android system by class name.
-keep class com.nudgr.app.TransactionNotificationListener { *; }
-keep class com.nudgr.app.CaptureRecoveryReceiver { *; }
-keep class com.nudgr.app.ApkInstallReceiver { *; }

# Android Finance home-screen widgets: instantiated by AppWidgetManager.
-keep class com.nudgr.app.widgets.** { *; }
