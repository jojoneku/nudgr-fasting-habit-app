import 'package:speech_to_text/speech_to_text.dart';

import 'speech_input_service.dart';

SpeechInputService createPlatformSpeechInputService({SpeechToText? speech}) =>
    NativeSpeechInputService(speech: speech);

/// Native [SpeechInputService] backed by `package:speech_to_text`
/// (Android `SpeechRecognizer`, iOS `SFSpeechRecognizer`, Windows SAPI).
class NativeSpeechInputService implements SpeechInputService {
  NativeSpeechInputService({SpeechToText? speech})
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
