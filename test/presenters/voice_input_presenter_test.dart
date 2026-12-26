import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/presenters/voice_input_presenter.dart';
import 'package:intermittent_fasting/services/speech_input_service.dart';

class FakeSpeechInputService implements SpeechInputService {
  bool available = true;
  bool throwOnStart = false;
  int stopCalls = 0;
  int cancelCalls = 0;

  @override
  bool isListening = false;

  void Function(String status)? _onStatus;
  void Function(String errorCode, bool permanent)? _onError;
  void Function(String recognizedWords, bool finalResult)? _onResult;

  @override
  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorCode, bool permanent) onError,
  }) async {
    _onStatus = onStatus;
    _onError = onError;
    return available;
  }

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
  }) async {
    if (throwOnStart) throw StateError('mic failed');
    isListening = true;
    _onResult = onResult;
  }

  @override
  Future<void> stopListening() async {
    stopCalls++;
    isListening = false;
  }

  @override
  Future<void> cancelListening() async {
    cancelCalls++;
    isListening = false;
  }

  void emitWords(String words, {bool isFinal = false}) {
    if (isFinal) isListening = false;
    _onResult?.call(words, isFinal);
  }

  void emitStatus(String status) {
    if (status == 'done' || status == 'notListening') {
      isListening = false;
    }
    _onStatus?.call(status);
  }

  void emitError(String code, {bool permanent = true}) {
    if (permanent) isListening = false;
    _onError?.call(code, permanent);
  }
}

void main() {
  late FakeSpeechInputService service;
  late VoiceInputPresenter presenter;

  setUp(() {
    service = FakeSpeechInputService();
    presenter = VoiceInputPresenter(service: service);
  });

  tearDown(() {
    presenter.dispose();
  });

  test('streams interim and final speech into draft callback', () async {
    String draft = '';

    await presenter.toggle(
      currentText: '',
      onTextChanged: (text) => draft = text,
    );

    expect(presenter.isListening, isTrue);
    expect(
        presenter.hintOr('Ask your coach…'), VoiceInputPresenter.listeningHint);

    service.emitWords('how much did I');
    expect(draft, 'how much did I');
    expect(presenter.isListening, isTrue);

    service.emitWords('how much did I spend on food', isFinal: true);
    expect(draft, 'how much did I spend on food');
    expect(presenter.isListening, isFalse);
    expect(presenter.hintOr('Ask your coach…'), 'Ask your coach…');
  });

  test('appends recognized speech after existing typed prefix', () async {
    String draft = '207 ';

    await presenter.toggle(
      currentText: draft,
      onTextChanged: (text) => draft = text,
    );

    service.emitWords('lunch at alturas maya card', isFinal: true);
    expect(draft, '207 lunch at alturas maya card');
  });

  test('second toggle stops active dictation and keeps transcribed text',
      () async {
    String draft = '';

    await presenter.toggle(
      currentText: '',
      onTextChanged: (text) => draft = text,
    );
    service.emitWords('two eggs and toast');
    expect(presenter.isListening, isTrue);

    await presenter.toggle(
      currentText: draft,
      onTextChanged: (text) => draft = text,
    );

    expect(presenter.isListening, isFalse);
    expect(service.stopCalls, 1);
    expect(draft, 'two eggs and toast');
  });

  test('cancel blocks trailing recognition results after Send clears input',
      () async {
    String draft = '';

    await presenter.toggle(
      currentText: '',
      onTextChanged: (text) => draft = text,
    );
    service.emitWords('pay bpi credit card');
    expect(draft, 'pay bpi credit card');

    // Simulate user tapping Send while recognizer is still open.
    await presenter.cancel();
    draft = '';

    // Trailing final callback from the platform must be ignored.
    service.emitWords('pay bpi credit card', isFinal: true);
    expect(draft, isEmpty);
    expect(service.cancelCalls, 1);
    expect(presenter.isListening, isFalse);
  });

  test('surfaces permission error when initialize returns false', () async {
    service.available = false;

    await presenter.toggle(
      currentText: '',
      onTextChanged: (_) {},
    );

    expect(presenter.isListening, isFalse);
    expect(presenter.errorMessage, contains('microphone'));
    presenter.clearError();
    expect(presenter.errorMessage, isNull);
  });

  test('silence timeout ends listening quietly without setting errorMessage',
      () async {
    await presenter.toggle(
      currentText: '',
      onTextChanged: (_) {},
    );
    expect(presenter.isListening, isTrue);

    service.emitError('error_speech_timeout', permanent: true);

    expect(presenter.isListening, isFalse);
    expect(presenter.errorMessage, isNull);
  });

  test('runs initialize inside AppLockExemption runner when provided',
      () async {
    var ranExempt = false;

    await presenter.toggle(
      currentText: '',
      onTextChanged: (_) {},
      runExempt: (action) async {
        ranExempt = true;
        return action();
      },
    );

    expect(ranExempt, isTrue);
    expect(presenter.isListening, isTrue);
  });

  test(
      'tracks local Whisper loading_model and transcribing states until final result lands',
      () async {
    String draft = '';

    await presenter.toggle(
      currentText: '',
      onTextChanged: (t) => draft = t,
    );
    expect(presenter.isListening, isTrue);

    await presenter.stop();
    expect(presenter.isListening, isFalse);

    service.emitStatus('loading_model');
    expect(presenter.isTranscribing, isTrue);
    expect(presenter.isBusySpinner, isTrue);
    expect(presenter.hintOr('Ask…'), VoiceInputPresenter.loadingModelHint);

    service.emitStatus('transcribing');
    expect(presenter.isTranscribing, isTrue);
    expect(
        presenter.hintOr('Ask…'), VoiceInputPresenter.transcribingStatusHint);

    service.emitWords('How much did I spend on food?', isFinal: true);
    service.emitStatus('done');

    expect(draft, 'How much did I spend on food?');
    expect(presenter.isTranscribing, isFalse);
    expect(presenter.isBusySpinner, isFalse);
    expect(presenter.hintOr('Ask…'), 'Ask…');
  });

  test('tapping toggle while transcribing cancels in-flight Whisper session',
      () async {
    await presenter.toggle(currentText: '', onTextChanged: (_) {});
    await presenter.stop();
    service.emitStatus('transcribing');
    expect(presenter.isTranscribing, isTrue);

    await presenter.toggle(currentText: '', onTextChanged: (_) {});
    expect(presenter.isTranscribing, isFalse);
    expect(service.cancelCalls, 1);
  });

  test(
      'web Whisper worker, audio bridge, and firebase Permissions-Policy exist',
      () {
    expect(File('web/whisper_worker.js').existsSync(), isTrue);
    expect(File('web/whisper_bridge.js').existsSync(), isTrue);
    expect(File('web/index.html').readAsStringSync(),
        contains('whisper_bridge.js'));

    final firebaseJson = jsonDecode(File('firebase.json').readAsStringSync())
        as Map<String, dynamic>;
    final headers = (firebaseJson['hosting'] as Map<String, dynamic>)['headers']
        as List<dynamic>;
    final serialized = jsonEncode(headers);
    expect(serialized, contains('microphone=(self)'));
  });
}
