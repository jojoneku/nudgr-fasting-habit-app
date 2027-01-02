import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/presenters/settings_presenter.dart';
import 'package:intermittent_fasting/presenters/voice_assistant_presenter.dart';
import 'package:intermittent_fasting/services/storage_service.dart';
import 'package:intermittent_fasting/services/voice_assistant_service.dart';

class _FakeAssistantStorage implements StorageService {
  bool voiceAutoSend = true;
  bool useCloudAi = true;
  String? themeMode;

  @override
  Future<bool> loadVoiceAutoSend() async => voiceAutoSend;

  @override
  Future<void> saveVoiceAutoSend(bool value) async {
    voiceAutoSend = value;
  }

  @override
  Future<bool> loadUseCloudAi() async => useCloudAi;

  @override
  Future<void> saveUseCloudAi(bool value) async {
    useCloudAi = value;
  }

  @override
  Future<String?> loadThemeMode() async => themeMode;

  @override
  Future<void> saveThemeMode(String mode) async {
    themeMode = mode;
  }

  @override
  Future<List<String>> loadHeroSlots() async => const [];

  @override
  Future<void> saveHeroSlots(List<String> slots) async {}

  @override
  Future<String?> loadNudgyPersonaPreset() async => null;

  @override
  Future<void> saveNudgyPersonaPreset(String preset) async {}

  @override
  Future<String?> loadNudgyCustomPersona() async => null;

  @override
  Future<void> saveNudgyCustomPersona(String? customStyle) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVoiceAssistantService implements VoiceAssistantService {
  @override
  bool isSupported;

  bool pendingLaunch = false;
  bool defaultAssistant = false;
  int openSettingsCalls = 0;

  final launchCtrl = StreamController<void>.broadcast();

  _FakeVoiceAssistantService({this.isSupported = true});

  @override
  Stream<void> get voiceLaunches => launchCtrl.stream;

  @override
  Future<bool> consumePendingVoiceLaunch() async {
    final v = pendingLaunch;
    pendingLaunch = false;
    return v;
  }

  @override
  Future<bool> isDefaultAssistant() async => defaultAssistant;

  @override
  Future<bool> openAssistantSettings() async {
    openSettingsCalls++;
    return true;
  }

  @override
  void dispose() {
    launchCtrl.close();
  }
}

void main() {
  group('VoiceAssistantPresenter', () {
    late _FakeAssistantStorage storage;
    late SettingsPresenter settings;
    late _FakeVoiceAssistantService service;
    late VoiceAssistantPresenter presenter;

    setUp(() async {
      storage = _FakeAssistantStorage();
      settings = SettingsPresenter(storage);
      await settings.init();
      service = _FakeVoiceAssistantService();
      presenter = VoiceAssistantPresenter(service: service, settings: settings);
    });

    tearDown(() {
      presenter.dispose();
    });

    test('init reads assistant role and cold-start voice launch', () async {
      service.defaultAssistant = true;
      service.pendingLaunch = true;

      await presenter.init();

      expect(presenter.isDefaultAssistant, isTrue);
      expect(presenter.voiceLaunchSeq, 1);
      expect(presenter.autoSend, isTrue);
    });

    test('warm-start voice launch increments voiceLaunchSeq', () async {
      await presenter.init();
      expect(presenter.voiceLaunchSeq, 0);

      service.launchCtrl.add(null);
      await Future<void>.delayed(Duration.zero);

      expect(presenter.voiceLaunchSeq, 1);
    });

    test('refreshAssistantStatus updates when user switches default assistant',
        () async {
      await presenter.init();
      expect(presenter.isDefaultAssistant, isFalse);

      service.defaultAssistant = true;
      await presenter.refreshAssistantStatus();
      expect(presenter.isDefaultAssistant, isTrue);
    });

    test('autoSend reflects SettingsPresenter.voiceAutoSend persistence',
        () async {
      expect(presenter.autoSend, isTrue);
      await settings.setVoiceAutoSend(false);
      expect(storage.voiceAutoSend, isFalse);
      expect(presenter.autoSend, isFalse);
    });

    test('unsupported platform safely no-ops', () async {
      final unsupportedService = _FakeVoiceAssistantService(isSupported: false);
      final unsupported = VoiceAssistantPresenter(
        service: unsupportedService,
        settings: settings,
      );
      addTearDown(unsupported.dispose);

      await unsupported.init();
      await unsupported.refreshAssistantStatus();

      expect(unsupported.isSupported, isFalse);
      expect(unsupported.voiceLaunchSeq, 0);
      expect(unsupported.isDefaultAssistant, isFalse);
    });
  });
}
