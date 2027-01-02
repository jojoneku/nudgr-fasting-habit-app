import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/advisor_event.dart';
import 'package:intermittent_fasting/models/advisor_reply.dart';
import 'package:intermittent_fasting/models/ai_chat_message.dart';
import 'package:intermittent_fasting/models/ai_coach_context.dart';
import 'package:intermittent_fasting/models/ai_tool.dart';
import 'package:intermittent_fasting/models/nudgy_persona.dart';
import 'package:intermittent_fasting/models/on_device_model_spec.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/presenters/ai_coach_presenter.dart';
import 'package:intermittent_fasting/presenters/finance_tool_executor.dart';
import 'package:intermittent_fasting/presenters/settings_presenter.dart';
import 'package:intermittent_fasting/services/ai_coach_service.dart';
import 'package:intermittent_fasting/services/cloud_ai_coach_service.dart';
import 'package:intermittent_fasting/services/on_device_ai_coach_service.dart';
import 'package:intermittent_fasting/services/storage_service.dart';
import 'package:intermittent_fasting/utils/finance_tool_catalogue.dart';
import 'package:mockito/mockito.dart';

import '../mocks.mocks.dart';

class _FakePersonaStorage extends Fake implements StorageService {
  _FakePersonaStorage({this.preset, this.custom});

  String? preset;
  String? custom;
  final List<String> savedPresets = [];
  final List<String?> savedCustoms = [];

  @override
  Future<String?> loadThemeMode() async => null;

  @override
  Future<bool> loadUseCloudAi() async => false;

  @override
  Future<bool> loadVoiceAutoSend() async => true;

  @override
  Future<List<String>> loadHeroSlots() async => const [];

  @override
  Future<String?> loadNudgyPersonaPreset() async => preset;

  @override
  Future<void> saveNudgyPersonaPreset(String value) async {
    preset = value;
    savedPresets.add(value);
  }

  @override
  Future<String?> loadNudgyCustomPersona() async => custom;

  @override
  Future<void> saveNudgyCustomPersona(String? value) async {
    custom = value;
    savedCustoms.add(value);
  }
}

class _FakeToolExecutor implements FinanceToolExecutor {
  final List<AiToolCall> readCalls = [];

  @override
  Future<AiToolResult> runRead(AiToolCall call) async {
    readCalls.add(call);
    return AiToolResult(
      toolUseId: call.id,
      ok: true,
      summary: 'Total spent: ₱1,200',
    );
  }

  @override
  Future<AiToolResult> propose(AiToolCall call) async => AiToolResult(
        toolUseId: call.id,
        ok: true,
        summary: 'Proposed ${call.name}',
      );

  @override
  Future<List<AiToolResult>> proposeBatch(List<AiToolCall> calls) async => [
        for (final c in calls) await propose(c),
      ];
}

class _FakeOnDeviceAdvisor extends OnDeviceAiCoachService {
  _FakeOnDeviceAdvisor({
    required this.spec,
    this.scriptedReplies = const [],
  });

  final OnDeviceModelSpec spec;
  final List<AdvisorReply> scriptedReplies;
  int adviseCalls = 0;
  int respondCalls = 0;
  List<AiTool> lastTools = const [];
  AiCoachContext? lastContext;

  @override
  bool get isAvailable => true;

  @override
  OnDeviceModelSpec get activeSpec => spec;

  @override
  Stream<String> respond({
    required List<AiChatMessage> messages,
    required AiCoachContext context,
    bool isThinking = false,
  }) async* {
    respondCalls++;
    lastContext = context;
    yield 'Qwen read-only reply';
  }

  @override
  Stream<AdvisorEvent> adviseFinance({
    required List<AiChatMessage> messages,
    required AiCoachContext context,
    String? profile,
    String? historical,
    List<AiTool> tools = const [],
    String? route,
    Map<String, Object?>? turnHints,
  }) async* {
    lastTools = tools;
    lastContext = context;
    final reply = adviseCalls < scriptedReplies.length
        ? scriptedReplies[adviseCalls]
        : const AdvisorReply(text: 'Offline done');
    adviseCalls++;
    yield const AdvisorEvent.start();
    if (reply.text.isNotEmpty) {
      yield AdvisorEvent.delta(reply.text);
    }
    yield AdvisorEvent.end(reply);
  }
}

AiChatMessage _assistantText(String text) => AiChatMessage(
      id: 'a_$text',
      role: AiChatRole.assistant,
      text: text,
      timestamp: DateTime(2027, 1, 1),
    );

void main() {
  group('OnDeviceAiCoachService persona & zero-RPG prompts', () {
    final banned = RegExp(
      r'the system|shadow monarch|solo leveling|the player|\brpg\b|\blv\d|\bxp\b|\bhp\b',
      caseSensitive: false,
    );

    test(
        'buildSystemPrompt has zero RPG jargon across all entry points and applies persona',
        () {
      const persona = NudgyPersona(
        preset: NudgyPersonaPreset.direct,
        customStyle: 'Keep replies in Taglish',
      );
      for (final entryPoint in AiCoachEntryPoint.values) {
        final ctx = AiCoachContext(
          entryPoint: entryPoint,
          nudgyPersona: persona,
          fastingStreak: 5,
          isFasting: true,
          elapsedFastMinutes: 720,
          fastingGoalHours: 16,
          playerLevel: 12,
          playerXp: 450,
          playerHp: 80,
          monthBudget: 10000,
          monthSpent: 3200,
        );
        final prompt = OnDeviceAiCoachService.buildSystemPrompt(ctx);
        expect(banned.hasMatch(prompt), isFalse,
            reason: 'Entry point $entryPoint leaked RPG terms:\n$prompt');
        expect(prompt, contains('You are Nudgy'));
        expect(prompt, contains(NudgyPersonaPreset.direct.promptInstruction));
        expect(prompt, contains('Keep replies in Taglish'));
        expect(prompt, contains('Streak: 5d'));
      }
    });
  });

  group('OnDeviceAiCoachService offline tool allowlist & transcript trimming',
      () {
    test('filterOfflineTools exposes exact 6 safe tools and zero destroy tools',
        () {
      final filtered = OnDeviceAiCoachService.filterOfflineTools(kFinanceTools);
      final names = filtered.map((t) => t.name).toSet();
      expect(names, {
        'queryFinance',
        'queryHealthStatus',
        'logTransactions',
        'startFast',
        'stopFast',
        'logWeight',
      });
      expect(filtered.every((t) => t.kind != AiToolKind.destroy), isTrue);
    });

    test(
        'trimOfflineAdvisorTranscript trims old chat turns but keeps active tool loop',
        () {
      final messages = [
        AiChatMessage.user('msg 1'),
        _assistantText('reply 1'),
        AiChatMessage.user('msg 2'),
        _assistantText('reply 2'),
        AiChatMessage.user('msg 3'),
        _assistantText('reply 3'),
        AiChatMessage.user('how much did I spend?'),
        AiChatMessage.assistantToolUse(
          text: '',
          contentBlocks: [
            {
              'type': 'tool_use',
              'id': 'c1',
              'name': 'queryFinance',
              'input': {'metric': 'sum'},
            },
          ],
        ),
        AiChatMessage.toolResults([
          {
            'type': 'tool_result',
            'tool_use_id': 'c1',
            'content': '₱1,200',
          },
        ]),
      ];

      final trimmed = OnDeviceAiCoachService.trimOfflineAdvisorTranscript(
        messages,
        maxConversationalTurns: 4,
      );
      expect(trimmed.first.text, 'msg 2');
      expect(trimmed.any((m) => m.text == 'how much did I spend?'), isTrue);
      expect(trimmed.last.contentBlocks.first['type'], 'tool_result');
    });
  });

  group('CloudAiCoachService persona payload serialization', () {
    test(
        'respondPayload and advisorPayload include preset and optional customPersona',
        () {
      const ctx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.general,
        nudgyPersona: NudgyPersona(
          preset: NudgyPersonaPreset.coach,
          customStyle: 'Gentle encouragement',
        ),
      );
      final respond = CloudAiCoachService.respondPayload(
        messages: [AiChatMessage.user('Hi')],
        context: ctx,
      );
      final respondCtx = respond['context'] as Map<String, dynamic>;
      expect(respondCtx['personaPreset'], 'coach');
      expect(respondCtx['customPersona'], 'Gentle encouragement');

      final advisor = CloudAiCoachService.advisorPayload(
        messages: [AiChatMessage.user('Check budget')],
        context: ctx,
      );
      final advisorCtx = advisor['context'] as Map<String, Object?>;
      expect(advisorCtx['persona_preset'], 'coach');
      expect(advisorCtx['custom_persona'], 'Gentle encouragement');
    });

    test('omits customPersona when blank', () {
      const ctx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.general,
        nudgyPersona: NudgyPersona(preset: NudgyPersonaPreset.direct),
      );
      final respondCtx = CloudAiCoachService.contextToJson(ctx);
      expect(respondCtx['personaPreset'], 'direct');
      expect(respondCtx.containsKey('customPersona'), isFalse);
    });

    test(
        'advisorPayload omits persona for defaultPersona and includes both for friendly with customStyle',
        () {
      const defaultCtx = AiCoachContext(entryPoint: AiCoachEntryPoint.general);
      final defaultAdvisor = CloudAiCoachService.advisorPayload(
        messages: [AiChatMessage.user('Hi')],
        context: defaultCtx,
      );
      final defaultAdvisorCtx =
          defaultAdvisor['context'] as Map<String, Object?>;
      expect(defaultAdvisorCtx.containsKey('persona_preset'), isFalse);
      expect(defaultAdvisorCtx.containsKey('custom_persona'), isFalse);

      const customFriendlyCtx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.general,
        nudgyPersona: NudgyPersona(
          preset: NudgyPersonaPreset.friendly,
          customStyle: 'Keep it concise',
        ),
      );
      final customAdvisor = CloudAiCoachService.advisorPayload(
        messages: [AiChatMessage.user('Hi')],
        context: customFriendlyCtx,
      );
      final customAdvisorCtx = customAdvisor['context'] as Map<String, Object?>;
      expect(customAdvisorCtx['persona_preset'], 'friendly');
      expect(customAdvisorCtx['custom_persona'], 'Keep it concise');
    });
  });

  group('SettingsPresenter nudgyPersona persistence', () {
    test('loads, updates, sanitizes, and saves persona', () async {
      final storage = _FakePersonaStorage(
        preset: 'playful',
        custom: '  Keep it short\n',
      );
      final presenter = SettingsPresenter(storage);
      var notifications = 0;
      presenter.addListener(() => notifications++);
      await presenter.init();

      expect(presenter.nudgyPersona.preset, NudgyPersonaPreset.playful);
      expect(presenter.nudgyPersona.customStyle, 'Keep it short');

      await presenter.setNudgyPersonaPreset(NudgyPersonaPreset.direct);
      expect(presenter.nudgyPersona.preset, NudgyPersonaPreset.direct);
      expect(storage.savedPresets, ['direct']);

      await presenter.setNudgyCustomPersona('  Taglish   please  ');
      expect(presenter.nudgyPersona.customStyle, 'Taglish please');
      expect(storage.savedCustoms.last, 'Taglish please');

      await presenter.setNudgyCustomPersona('   ');
      expect(presenter.nudgyPersona.hasCustomStyle, isFalse);
      expect(storage.savedCustoms.last, isNull);
      expect(notifications, greaterThanOrEqualTo(4));
    });
  });

  group('AiCoachPresenter offline advisor routing', () {
    AiCoachPresenter buildPresenter({
      required _FakeOnDeviceAdvisor local,
      required _FakeToolExecutor executor,
      SettingsPresenter? settings,
    }) {
      final stats = MockStatsPresenter();
      final fasting = MockFastingPresenter();
      when(stats.stats).thenReturn(UserStats.initial());
      when(fasting.isFasting).thenReturn(false);
      when(fasting.fastingGoalHours).thenReturn(16);

      return AiCoachPresenter(
        stats: stats,
        fasting: fasting,
        service: local,
        toolExecutor: executor,
        settings: settings,
      );
    }

    test(
        'Gemma 4 E2B runs offline adviseFinance with curated subset and executes read tool',
        () async {
      final local = _FakeOnDeviceAdvisor(
        spec: OnDeviceModelSpec.gemma4E2b,
        scriptedReplies: const [
          AdvisorReply(
            text: '',
            toolCalls: [
              AiToolCall(
                id: 'off_1',
                name: 'queryFinance',
                input: {'metric': 'sum'},
              ),
            ],
            assistantContent: [
              {
                'type': 'tool_use',
                'id': 'off_1',
                'name': 'queryFinance',
                'input': {'metric': 'sum'},
              },
            ],
          ),
          AdvisorReply(text: 'You spent ₱1,200.'),
        ],
      );
      final executor = _FakeToolExecutor();
      final storage = _FakePersonaStorage(
        preset: 'coach',
        custom: 'Calm and brief',
      );
      final settings = SettingsPresenter(storage);
      await settings.init();

      final presenter = buildPresenter(
        local: local,
        executor: executor,
        settings: settings,
      );
      presenter.openSession(AiCoachEntryPoint.financeAdvisor);
      presenter.setTier(AiCoachTier.onDevice);

      await presenter.send('How much did I spend?');

      expect(local.adviseCalls, 2);
      expect(local.respondCalls, 0);
      expect(executor.readCalls.map((c) => c.name), ['queryFinance']);
      expect(local.lastTools.map((t) => t.name).toSet(), {
        'queryFinance',
        'queryHealthStatus',
        'startFast',
        'stopFast',
        'logTransactions',
      });
      expect(local.lastContext?.nudgyPersona.preset, NudgyPersonaPreset.coach);
      expect(local.lastContext?.nudgyPersona.customStyle, 'Calm and brief');
      expect(presenter.messages.last.text, 'You spent ₱1,200.');
    });

    test('Gemma 4 offline advisor respects maxOfflineToolHops = 2', () async {
      const loopingCall = AdvisorReply(
        text: '',
        toolCalls: [
          AiToolCall(id: 'loop', name: 'queryFinance', input: {}),
        ],
        assistantContent: [
          {
            'type': 'tool_use',
            'id': 'loop',
            'name': 'queryFinance',
            'input': {}
          },
        ],
      );
      final local = _FakeOnDeviceAdvisor(
        spec: OnDeviceModelSpec.gemma4E2b,
        scriptedReplies: [loopingCall, loopingCall, loopingCall],
      );
      final executor = _FakeToolExecutor();
      final presenter = buildPresenter(local: local, executor: executor);
      presenter.openSession(AiCoachEntryPoint.financeAdvisor);
      presenter.setTier(AiCoachTier.onDevice);

      await presenter.send('Loop check');

      expect(local.adviseCalls, AiCoachPresenter.maxOfflineToolHops);
      expect(
        presenter.messages.last.text,
        contains("couldn't finish that one"),
      );
    });

    test('Qwen3 0.6B stays on read-only respond() Q&A offline', () async {
      final local = _FakeOnDeviceAdvisor(spec: OnDeviceModelSpec.qwen3_06b);
      final executor = _FakeToolExecutor();
      final presenter = buildPresenter(local: local, executor: executor);
      presenter.openSession(AiCoachEntryPoint.financeAdvisor);
      presenter.setTier(AiCoachTier.onDevice);

      await presenter.send('Quick question');

      expect(local.respondCalls, 1);
      expect(local.adviseCalls, 0);
      expect(presenter.messages.last.text, 'Qwen read-only reply');
    });
  });
}
