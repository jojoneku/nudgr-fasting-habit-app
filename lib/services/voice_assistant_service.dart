import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform bridge for Android's Digital Assistant (`ACTION_ASSIST`),
/// Quick Settings Tile, and App Shortcut voice-launch intents.
///
/// Off Android (web, desktop, iOS), [isSupported] is `false` and every method
/// safely no-ops.
abstract class VoiceAssistantService {
  bool get isSupported;

  /// Fires when a warm-start voice launch intent (`ACTION_ASSIST` or
  /// `ACTION_VOICE_NUDGY`) brings the app to the foreground.
  Stream<void> get voiceLaunches;

  Future<bool> consumePendingVoiceLaunch();
  Future<bool> isDefaultAssistant();
  Future<bool> openAssistantSettings();
  void dispose();
}

/// Production [VoiceAssistantService] backed by `com.nudgr.app/voice_assistant`
/// in `VoiceAssistantHandler.kt`.
class MethodChannelVoiceAssistantService implements VoiceAssistantService {
  static const _channelName = 'com.nudgr.app/voice_assistant';

  final MethodChannel _channel;
  final bool _supported;
  final _launchCtrl = StreamController<void>.broadcast();
  bool _disposed = false;

  MethodChannelVoiceAssistantService({
    MethodChannel? channel,
    bool? isSupportedOverride,
  })  : _channel = channel ?? const MethodChannel(_channelName),
        _supported = isSupportedOverride ??
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    if (_supported) {
      _channel.setMethodCallHandler(_onNativeCall);
    }
  }

  @override
  bool get isSupported => _supported;

  @override
  Stream<void> get voiceLaunches => _launchCtrl.stream;

  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'onVoiceLaunch') {
      _launchCtrl.add(null);
    }
    return null;
  }

  @override
  Future<bool> consumePendingVoiceLaunch() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('consumePendingVoiceLaunch') ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isDefaultAssistant() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('isDefaultAssistant') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openAssistantSettings() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('openAssistantSettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_supported) {
      _channel.setMethodCallHandler(null);
    }
    _launchCtrl.close();
  }
}
