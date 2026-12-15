import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/voice_assistant_service.dart';
import 'settings_presenter.dart';

/// Presenter owning OS-level voice assistant launch triggers (Android Digital
/// Assistant long-press Power/Home, Quick Settings tile, App Shortcut) and the
/// configurable Default Digital Assistant status.
class VoiceAssistantPresenter extends ChangeNotifier {
  final VoiceAssistantService _service;
  final SettingsPresenter _settings;

  bool _isDefaultAssistant = false;
  int _voiceLaunchSeq = 0;
  late final StreamSubscription<void> _launchSub;

  VoiceAssistantPresenter({
    required VoiceAssistantService service,
    required SettingsPresenter settings,
  })  : _service = service,
        _settings = settings {
    _launchSub = _service.voiceLaunches.listen((_) => _onWarmLaunch());
  }

  bool get isSupported => _service.isSupported;
  bool get isDefaultAssistant => _isDefaultAssistant;
  bool get autoSend => _settings.voiceAutoSend;

  /// Monotonically incremented whenever a cold-start or warm-start OS voice
  /// trigger requests opening Nudgy in listening mode.
  int get voiceLaunchSeq => _voiceLaunchSeq;

  Future<void> init() async {
    if (!isSupported) return;
    final results = await Future.wait<bool>([
      _service.isDefaultAssistant(),
      _service.consumePendingVoiceLaunch(),
    ]);
    _isDefaultAssistant = results[0];
    if (results[1]) {
      _voiceLaunchSeq++;
    }
    notifyListeners();
  }

  Future<void> refreshAssistantStatus() async {
    if (!isSupported) return;
    final next = await _service.isDefaultAssistant();
    if (next != _isDefaultAssistant) {
      _isDefaultAssistant = next;
      notifyListeners();
    }
  }

  Future<bool> openAssistantSettings() => _service.openAssistantSettings();

  void _onWarmLaunch() {
    unawaited(_service.consumePendingVoiceLaunch());
    _voiceLaunchSeq++;
    notifyListeners();
  }

  @override
  void dispose() {
    _launchSub.cancel();
    _service.dispose();
    super.dispose();
  }
}
