import 'package:flutter/foundation.dart';

import '../services/speech_input_service.dart';
import '../utils/safe_notifier.dart';

/// Presenter managing live voice-to-text dictation for a single prompt input.
///
/// Owns all dictation state, existing-draft prefix merging, session epochs
/// (preventing late recognition callbacks from refilling a field after Send),
/// and user-facing status/error copy so Views stay purely declarative.
class VoiceInputPresenter extends ChangeNotifier with SafeNotifier {
  VoiceInputPresenter({SpeechInputService? service})
      : _service = service ?? PlatformSpeechInputService();

  final SpeechInputService _service;

  bool _isInitializing = false;
  bool _isListening = false;
  String? _errorMessage;
  String _prefixText = '';
  int _sessionEpoch = 0;

  bool get isInitializing => _isInitializing;
  bool get isListening => _isListening;
  bool get isActive => _isListening || _isInitializing;
  String? get errorMessage => _errorMessage;

  String get buttonTooltip => _isListening ? 'Stop voice input' : 'Voice input';

  static const String listeningHint = 'Listening… speak now';

  /// Returns [listeningHint] while actively listening, or [defaultHint] when idle.
  String hintOr(String defaultHint) =>
      _isListening ? listeningHint : defaultHint;

  /// Whether the mic button should accept taps given the host field's [inputEnabled].
  /// Always interactive while listening so the user can stop dictation.
  bool canInteract({required bool inputEnabled}) =>
      inputEnabled || _isListening;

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

    final session = ++_sessionEpoch;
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
      _errorMessage =
          'Voice input is unavailable — check microphone permissions.';
      notifyListeners();
      return;
    }

    _prefixText = currentText.trimRight();
    _isInitializing = false;
    _isListening = true;
    notifyListeners();

    try {
      await _service.startListening(
        onResult: (words, isFinal) {
          if (session != _sessionEpoch) return;
          final merged = mergeDraft(_prefixText, words);
          onTextChanged(merged);
          if (isFinal) {
            if (_isListening) {
              _isListening = false;
              notifyListeners();
            }
            if (onFinalResult != null && merged.trim().isNotEmpty) {
              onFinalResult(merged.trim());
            }
          }
        },
      );
    } catch (_) {
      if (session != _sessionEpoch) return;
      _isListening = false;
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

  /// Stops active listening gracefully, allowing final words from the current
  /// utterance to land in the input field.
  Future<void> stop() async {
    if (!_isListening && !_isInitializing) return;
    _isInitializing = false;
    _isListening = false;
    notifyListeners();
    await _service.stopListening();
  }

  /// Immediately aborts dictation and invalidates the current session epoch so
  /// trailing speech callbacks cannot write into a cleared or disposed field.
  Future<void> cancel() async {
    _sessionEpoch++;
    final wasActive = _isListening || _isInitializing;
    _isInitializing = false;
    _isListening = false;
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
    if (status == 'done' ||
        status == 'notListening' ||
        status == 'doneNoResult') {
      if (_isListening || _isInitializing) {
        _isInitializing = false;
        _isListening = false;
        notifyListeners();
      }
    }
  }

  void _handleError(int session, String errorCode, bool permanent) {
    if (session != _sessionEpoch) return;
    final lower = errorCode.toLowerCase();

    // Silence timeouts ("no match" / "speech timeout" / web "no-speech" /
    // "aborted") end listening quietly without alarming error toasts.
    final isSilenceOrAbort = lower.contains('no_match') ||
        lower.contains('no-speech') ||
        lower.contains('speech_timeout') ||
        lower.contains('aborted');

    if (!isSilenceOrAbort) {
      if (lower.contains('permission') || lower.contains('not-allowed')) {
        _errorMessage =
            'Microphone permission denied — allow access to use voice input.';
      } else if (lower.contains('network')) {
        _errorMessage = 'Network issue interrupted voice recognition.';
      } else if (permanent) {
        _errorMessage = 'Voice input stopped unexpectedly. Please try again.';
      }
    }

    if (permanent || isSilenceOrAbort || !_service.isListening) {
      _isInitializing = false;
      _isListening = false;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _sessionEpoch++;
    if (_isListening || _isInitializing) {
      _service.cancelListening();
    }
    super.dispose();
  }
}
