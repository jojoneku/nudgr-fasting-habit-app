import 'package:flutter/foundation.dart';

import '../services/speech_input_service.dart';
import '../utils/safe_notifier.dart';

/// Presenter managing live voice-to-text dictation for a single prompt input.
///
/// Owns all dictation state, existing-draft prefix merging, session epochs
/// (preventing late recognition callbacks from refilling a field after Send),
/// local Whisper model-loading / transcribing states on web, and user-facing
/// status/error copy so Views stay purely declarative.
class VoiceInputPresenter extends ChangeNotifier with SafeNotifier {
  VoiceInputPresenter({SpeechInputService? service})
      : _service = service ?? PlatformSpeechInputService.create();

  final SpeechInputService _service;

  bool _isInitializing = false;
  bool _isListening = false;
  bool _isTranscribing = false;
  String _transcribingHint = transcribingStatusHint;
  String? _errorMessage;
  String _prefixText = '';
  int _sessionEpoch = 0;
  bool _endedDuringStart = false;

  bool get isInitializing => _isInitializing;
  bool get isListening => _isListening;
  bool get isTranscribing => _isTranscribing;
  bool get isBusySpinner => _isInitializing || _isTranscribing;
  bool get isActive => _isListening || _isInitializing || _isTranscribing;
  String? get errorMessage => _errorMessage;

  String get buttonTooltip {
    if (_isListening) return 'Stop voice input';
    if (_isTranscribing) return 'Cancel transcription';
    return 'Voice input';
  }

  static const String listeningHint = 'Listening… speak now';
  static const String loadingModelHint =
      'Loading local voice model (one-time)…';
  static const String transcribingStatusHint = 'Transcribing…';

  /// Returns the active voice status hint while listening or transcribing, or
  /// [defaultHint] when idle.
  String hintOr(String defaultHint) {
    if (_isListening) return listeningHint;
    if (_isTranscribing) return _transcribingHint;
    return defaultHint;
  }

  /// Whether the mic button should accept taps given the host field's [inputEnabled].
  /// Always interactive while listening or transcribing so the user can stop/cancel.
  bool canInteract({required bool inputEnabled}) =>
      inputEnabled || _isListening || _isTranscribing;

  /// Active background alpha for the pulsing listening indicator (`0.0` when idle).
  double pulseAlpha(double pulseProgress, {required bool reduceMotion}) {
    if (!_isListening) return 0.0;
    return reduceMotion ? 0.16 : 0.12 + 0.10 * pulseProgress;
  }

  /// Toggles voice dictation.
  ///
  /// When starting, preserves [currentText] as a prefix and streams recognized
  /// words into [onTextChanged] live so the user can review/edit before sending.
  /// [runExempt] optionally wraps initialization (e.g. `AppLockExemption.run`)
  /// so an OS microphone permission prompt does not trip the app lock.
  /// When [onFinalResult] is provided, it is invoked once speech finalizes with
  /// a non-empty merged transcript (used for hands-free auto-send).
  Future<void> toggle({
    required String currentText,
    required ValueChanged<String> onTextChanged,
    Future<bool> Function(Future<bool> Function() action)? runExempt,
    ValueChanged<String>? onFinalResult,
  }) async {
    if (_isInitializing) return;
    if (_isListening) {
      await stop();
      return;
    }
    if (_isTranscribing) {
      await cancel();
      return;
    }

    final session = ++_sessionEpoch;
    _endedDuringStart = false;
    _errorMessage = null;
    _isInitializing = true;
    notifyListeners();

    Future<bool> initAction() => _service.initialize(
          onStatus: (status) => _handleStatus(session, status),
          onError: (code, permanent) => _handleError(session, code, permanent),
        );

    final ready =
        runExempt != null ? await runExempt(initAction) : await initAction();

    if (session != _sessionEpoch) return;

    if (!ready) {
      _isInitializing = false;
      _isListening = false;
      _isTranscribing = false;
      _errorMessage =
          'Voice input is unavailable — check microphone permissions.';
      notifyListeners();
      return;
    }

    _prefixText = currentText.trimRight();

    try {
      await _service.startListening(
        onResult: (words, isFinal) {
          if (session != _sessionEpoch) return;
          final merged = mergeDraft(_prefixText, words);
          onTextChanged(merged);
          if (isFinal) {
            if (_isListening || _isTranscribing) {
              _isListening = false;
              _isTranscribing = false;
              notifyListeners();
            }
            if (onFinalResult != null && merged.trim().isNotEmpty) {
              onFinalResult(merged.trim());
            }
          }
        },
      );
      if (session != _sessionEpoch) return;
      _isInitializing = false;
      if (!_endedDuringStart && !_isTranscribing) {
        _isListening = true;
      }
      notifyListeners();
    } catch (_) {
      if (session != _sessionEpoch) return;
      _isInitializing = false;
      _isListening = false;
      _isTranscribing = false;
      _errorMessage = 'Could not start voice input. Please try again.';
      notifyListeners();
    }
  }

  /// Combines [prefix] (text already in the box before tapping the mic) with
  /// [spoken] words, separated by a single space when both are non-empty.
  @visibleForTesting
  static String mergeDraft(String prefix, String spoken) {
    final cleanPrefix = prefix.trimRight();
    final cleanSpoken = spoken.trim();
    if (cleanPrefix.isEmpty) return cleanSpoken;
    if (cleanSpoken.isEmpty) return cleanPrefix;
    return '$cleanPrefix $cleanSpoken';
  }

  /// Stops active listening gracefully, allowing final words (or local Whisper
  /// transcription of the recorded audio) to land in the input field.
  Future<void> stop() async {
    if (!_isListening && !_isInitializing) return;
    _isInitializing = false;
    _isListening = false;
    notifyListeners();
    await _service.stopListening();
  }

  /// Immediately aborts dictation/transcription and invalidates the current
  /// session epoch so trailing speech callbacks cannot write into a cleared or
  /// disposed field.
  Future<void> cancel() async {
    _sessionEpoch++;
    final wasActive = _isListening || _isInitializing || _isTranscribing;
    _isInitializing = false;
    _isListening = false;
    _isTranscribing = false;
    if (wasActive) notifyListeners();
    await _service.cancelListening();
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  void _handleStatus(int session, String status) {
    if (session != _sessionEpoch) return;
    switch (status) {
      case 'listening':
        _isInitializing = false;
        _isTranscribing = false;
        _isListening = true;
        notifyListeners();
      case 'loading_model':
        _isInitializing = false;
        _isListening = false;
        _isTranscribing = true;
        _transcribingHint = loadingModelHint;
        notifyListeners();
      case 'transcribing':
        _isInitializing = false;
        _isListening = false;
        _isTranscribing = true;
        _transcribingHint = transcribingStatusHint;
        notifyListeners();
      case 'notListening':
        if (_isListening || _isInitializing) {
          _endedDuringStart = true;
          _isInitializing = false;
          _isListening = false;
          notifyListeners();
        }
      case 'done':
      case 'doneNoResult':
        _endedDuringStart = true;
        if (_isListening || _isInitializing || _isTranscribing) {
          _isInitializing = false;
          _isListening = false;
          _isTranscribing = false;
          notifyListeners();
        }
    }
  }

  void _handleError(int session, String errorCode, bool permanent) {
    if (session != _sessionEpoch) return;
    _endedDuringStart = true;
    final lower = errorCode.toLowerCase();

    // Silence timeouts ("no match" / "speech timeout" / web "no-speech" /
    // "aborted") end listening quietly without alarming error toasts.
    final isSilenceOrAbort = lower.contains('no_match') ||
        lower.contains('no-speech') ||
        lower.contains('speech_timeout') ||
        lower.contains('aborted');

    var terminalError = false;
    if (!isSilenceOrAbort) {
      if (lower.contains('whisper_')) {
        _errorMessage =
            'Could not load or run the local voice model — check your connection and try again.';
        terminalError = true;
      } else if (lower.contains('service-not-allowed') ||
          lower.contains('not_supported') ||
          lower.contains('not supported') ||
          lower.contains('recognizer_disabled')) {
        _errorMessage =
            'Voice input is not supported in this browser or device.';
        terminalError = true;
      } else if (lower.contains('audio-capture') ||
          lower.contains('audio_error')) {
        _errorMessage =
            'No microphone detected — check your audio input device.';
        terminalError = true;
      } else if (lower.contains('permission') ||
          lower.contains('not-allowed')) {
        _errorMessage =
            'Microphone permission denied — allow access in site or system settings.';
        terminalError = true;
      } else if (lower.contains('network')) {
        _errorMessage = 'Network issue interrupted voice recognition.';
        terminalError = true;
      } else if (permanent) {
        _errorMessage = 'Voice input stopped unexpectedly. Please try again.';
      }
    }

    if (permanent ||
        isSilenceOrAbort ||
        terminalError ||
        !_service.isListening) {
      _isInitializing = false;
      _isListening = false;
      _isTranscribing = false;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _sessionEpoch++;
    if (_isListening || _isInitializing || _isTranscribing) {
      _service.cancelListening();
    }
    super.dispose();
  }
}
