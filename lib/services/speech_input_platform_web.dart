import 'dart:async';
import 'dart:js_interop';

import 'package:speech_to_text/speech_to_text.dart';

import 'speech_input_service.dart';

@JS('NudgrSpeech')
external _NudgrSpeechBridge? get _nudgrSpeech;

extension type _NudgrSpeechBridge._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> shouldUseWhisper();
  external void forceWhisperFallback();
  external JSBoolean isListening();
  external JSPromise<JSBoolean> start(_NudgrSpeechCallbacks callbacks);
  external void stop();
  external void cancel();
}

extension type _NudgrSpeechCallbacks._(JSObject _) implements JSObject {
  external factory _NudgrSpeechCallbacks({
    required JSFunction onStatus,
    required JSFunction onResult,
    required JSFunction onError,
  });
}

SpeechInputService createPlatformSpeechInputService({SpeechToText? speech}) =>
    WebSpeechInputService(speech: speech);

/// Web [SpeechInputService] combining:
/// 1. Native browser `Web Speech API` (Chrome, Edge, Safari) for instant zero-download streaming.
/// 2. In-browser WebAssembly Whisper via `window.NudgrSpeech` (`getUserMedia` +
///    `whisper_worker.js`) on Brave, Firefox, and Chromium forks that disable
///    Google's Web Speech servers.
class WebSpeechInputService implements SpeechInputService {
  WebSpeechInputService({SpeechToText? speech})
      : _speech = speech ?? SpeechToText();

  final SpeechToText _speech;
  bool _useWhisper = false;

  void Function(String status)? _onStatus;
  void Function(String errorCode, bool permanent)? _onError;
  void Function(String recognizedWords, bool finalResult)? _onResult;

  @override
  bool get isListening {
    if (_useWhisper) {
      return _nudgrSpeech?.isListening().toDart ?? false;
    }
    return _speech.isListening;
  }

  @override
  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorCode, bool permanent) onError,
  }) async {
    _onStatus = onStatus;
    _onError = onError;

    final bridge = _nudgrSpeech;
    if (bridge != null) {
      try {
        _useWhisper = (await bridge.shouldUseWhisper().toDart).toDart;
      } catch (_) {
        _useWhisper = false;
      }
    }

    if (_useWhisper) {
      return bridge != null;
    }

    // Try native Web Speech API (Chrome / Edge / Safari).
    try {
      if (_speech.isListening) {
        await _speech.cancel();
      }

      void handleNativeError(dynamic err) {
        final code = (err.errorMsg as String).toLowerCase();
        // Chromium forks without `navigator.brave` (Vivaldi, Opera, Arc,
        // Ungoogled-Chromium) expose `webkitSpeechRecognition` but fail on
        // start with `service-not-allowed` or `network`. Latch Whisper fallback
        // and switch transparently.
        if (bridge != null &&
            (code.contains('service-not-allowed') ||
                code.contains('not_supported') ||
                code.contains('not supported') ||
                (code.contains('network') && !_speech.hasRecognized))) {
          bridge.forceWhisperFallback();
          _useWhisper = true;
          final resultCb = _onResult;
          if (resultCb != null) {
            unawaited(_startWhisper(bridge, resultCb));
            return;
          }
        }
        _onError?.call(err.errorMsg as String, true);
      }

      _speech.statusListener = onStatus;
      _speech.errorListener = handleNativeError;

      final available = await _speech.initialize(
        onStatus: onStatus,
        onError: handleNativeError,
      );

      _speech.statusListener = onStatus;
      _speech.errorListener = handleNativeError;

      if (!available && bridge != null) {
        bridge.forceWhisperFallback();
        _useWhisper = true;
        return true;
      }
      return available;
    } catch (_) {
      if (bridge != null) {
        bridge.forceWhisperFallback();
        _useWhisper = true;
        return true;
      }
      return false;
    }
  }

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
  }) async {
    _onResult = onResult;
    final bridge = _nudgrSpeech;
    if (_useWhisper && bridge != null) {
      await _startWhisper(bridge, onResult);
      return;
    }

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

  Future<void> _startWhisper(
    _NudgrSpeechBridge bridge,
    void Function(String recognizedWords, bool finalResult) onResult,
  ) async {
    final callbacks = _NudgrSpeechCallbacks(
      onStatus: ((JSString status) {
        _onStatus?.call(status.toDart);
      }).toJS,
      onResult: ((JSString text, JSBoolean isFinal) {
        onResult(text.toDart, isFinal.toDart);
      }).toJS,
      onError: ((JSString code) {
        _onError?.call(code.toDart, true);
      }).toJS,
    );
    await bridge.start(callbacks).toDart;
  }

  @override
  Future<void> stopListening() async {
    if (_useWhisper) {
      _nudgrSpeech?.stop();
      return;
    }
    try {
      await _speech.stop();
    } catch (_) {}
  }

  @override
  Future<void> cancelListening() async {
    if (_useWhisper) {
      _nudgrSpeech?.cancel();
      return;
    }
    try {
      await _speech.cancel();
    } catch (_) {}
  }
}
