import 'package:speech_to_text/speech_to_text.dart';

/// Platform abstraction over on-device / browser Speech-to-Text recognition.
///
/// Decouples presenters and widget tests from the underlying [SpeechToText]
/// singleton and platform channels.
abstract class SpeechInputService {
  /// Whether the underlying speech recognizer is actively listening.
  bool get isListening;

  /// Initializes speech recognition and attaches active session callbacks.
  ///
  /// Returns `true` when speech recognition is supported and microphone
  /// permission is granted, or `false` otherwise.
  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorCode, bool permanent) onError,
  });

  /// Begins streaming partial and final speech recognition results.
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
  });

  /// Finishes the current dictation session, allowing final words to resolve.
  Future<void> stopListening();

  /// Aborts the current dictation session immediately, discarding pending words.
  Future<void> cancelListening();
}

/// Production [SpeechInputService] backed by `package:speech_to_text`
/// (Android `SpeechRecognizer`, iOS `SFSpeechRecognizer`, Web Speech API).
class PlatformSpeechInputService implements SpeechInputService {
  PlatformSpeechInputService({SpeechToText? speech})
      : _speech = speech ?? SpeechToText();

  final SpeechToText _speech;

  @override
  bool get isListening => _speech.isListening;

  @override
  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorCode, bool permanent) onError,
  }) async {
    try {
      if (_speech.isListening) {
        await _speech.cancel();
      }
      // `SpeechToText.initialize` short-circuits on subsequent calls once
      // initialized, without re-binding `statusListener` or `errorListener`.
      // Assign both listeners explicitly so whichever input bar is active
      // receives status and error callbacks.
      void handleError(dynamic err) {
        onError(err.errorMsg as String, err.permanent as bool);
      }

      _speech.statusListener = onStatus;
      _speech.errorListener = handleError;

      final available = await _speech.initialize(
        onStatus: onStatus,
        onError: handleError,
        options: [SpeechToText.androidNoBluetooth],
      );

      _speech.statusListener = onStatus;
      _speech.errorListener = handleError;
      return available;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
  }) async {
    await _speech.listen(
      onResult: (result) => onResult(
        result.recognizedWords,
        result.finalResult,
      ),
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.dictation,
        autoPunctuation: true,
        pauseFor: const Duration(seconds: 4),
        listenFor: const Duration(seconds: 30),
      ),
    );
  }

  @override
  Future<void> stopListening() async {
    try {
      await _speech.stop();
    } catch (_) {
      // Ignore stop failures on uninitialized or already-stopped channels.
    }
  }

  @override
  Future<void> cancelListening() async {
    try {
      await _speech.cancel();
    } catch (_) {
      // Ignore cancel failures on teardown.
    }
  }
}
