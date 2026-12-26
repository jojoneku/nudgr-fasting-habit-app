import 'package:speech_to_text/speech_to_text.dart';

import 'speech_input_platform_io.dart'
    if (dart.library.js_interop) 'speech_input_platform_web.dart' as platform;

/// Platform abstraction over Speech-to-Text recognition.
///
/// Decouples presenters and widget tests from platform channels and browser JS.
abstract class SpeechInputService {
  /// Whether the underlying speech recognizer is actively recording/listening.
  bool get isListening;

  /// Initializes speech recognition and attaches active session callbacks.
  ///
  /// Returns `true` when speech recognition is supported and ready to start,
  /// or `false` otherwise.
  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorCode, bool permanent) onError,
  });

  /// Begins capturing speech and streaming partial/final recognition results.
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
  });

  /// Finishes the current dictation session, allowing final words to resolve.
  Future<void> stopListening();

  /// Aborts the current dictation session immediately, discarding pending words.
  Future<void> cancelListening();
}

/// Production [SpeechInputService]:
/// - Android / iOS / Desktop: `package:speech_to_text`
/// - Web (Chrome / Edge / Safari): Web Speech API, with automatic fallback
/// - Web (Brave / Firefox / Chromium forks): `getUserMedia` + local WASM Whisper
abstract final class PlatformSpeechInputService {
  PlatformSpeechInputService._();

  static SpeechInputService create({SpeechToText? speech}) =>
      platform.createPlatformSpeechInputService(speech: speech);
}
