import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/ai_chat_message.dart';
import 'package:intermittent_fasting/services/on_device_ai_coach_service.dart';

AiChatMessage _assistant(String text) => AiChatMessage(
      id: 'a-$text',
      role: AiChatRole.assistant,
      text: text,
      timestamp: DateTime(2027),
    );

void main() {
  group('OnDeviceAiCoachService.canReuseChatSession', () {
    final baseHistory = [
      (role: AiChatRole.user, text: 'Hi'),
      (role: AiChatRole.assistant, text: 'Hello!'),
    ];

    test('reuses session when history matches prefix plus one user turn', () {
      final incoming = [
        AiChatMessage.user('Hi'),
        _assistant('Hello!'),
        AiChatMessage.user('How long is my fast?'),
      ];
      expect(
        OnDeviceAiCoachService.canReuseChatSession(
          cachedHistory: baseHistory,
          incoming: incoming,
          sameSessionConfig: true,
        ),
        isTrue,
      );
    });

    test('rejects reuse when config changed or history is empty', () {
      final incoming = [
        AiChatMessage.user('Hi'),
        _assistant('Hello!'),
        AiChatMessage.user('Next'),
      ];
      expect(
        OnDeviceAiCoachService.canReuseChatSession(
          cachedHistory: baseHistory,
          incoming: incoming,
          sameSessionConfig: false,
        ),
        isFalse,
      );
      expect(
        OnDeviceAiCoachService.canReuseChatSession(
          cachedHistory: const [],
          incoming: [AiChatMessage.user('Hi')],
          sameSessionConfig: true,
        ),
        isFalse,
      );
    });

    test('rejects reuse when earlier turn diverged or maxTurns exceeded', () {
      final diverged = [
        AiChatMessage.user('Different'),
        _assistant('Hello!'),
        AiChatMessage.user('Next'),
      ];
      expect(
        OnDeviceAiCoachService.canReuseChatSession(
          cachedHistory: baseHistory,
          incoming: diverged,
          sameSessionConfig: true,
        ),
        isFalse,
      );
      expect(
        OnDeviceAiCoachService.canReuseChatSession(
          cachedHistory: baseHistory,
          incoming: [
            AiChatMessage.user('Hi'),
            _assistant('Hello!'),
            AiChatMessage.user('Next'),
          ],
          sameSessionConfig: true,
          maxTurns: 2,
        ),
        isFalse,
      );
    });

    test('rejects reuse when trailing message is blank or non-user', () {
      expect(
        OnDeviceAiCoachService.canReuseChatSession(
          cachedHistory: baseHistory,
          incoming: [
            AiChatMessage.user('Hi'),
            _assistant('Hello!'),
            AiChatMessage.user('   '),
          ],
          sameSessionConfig: true,
        ),
        isFalse,
      );
      expect(
        OnDeviceAiCoachService.canReuseChatSession(
          cachedHistory: baseHistory,
          incoming: [
            AiChatMessage.user('Hi'),
            _assistant('Hello!'),
            _assistant('Extra'),
          ],
          sameSessionConfig: true,
        ),
        isFalse,
      );
    });
  });

  group('OnDeviceAiCoachService.formatRuntimeStats', () {
    test('formats backend, TPS, and TTFT', () {
      expect(
        OnDeviceAiCoachService.formatRuntimeStats(
          backend: PreferredBackend.gpu,
          metrics: const TurnMetrics(
            tokensPerSecond: 7.42,
            timeToFirstToken: Duration(milliseconds: 620),
          ),
        ),
        'GPU · 7.4 tok/s · 0.6s first token',
      );
    });

    test('uses fallback TPS when native metrics are unavailable', () {
      expect(
        OnDeviceAiCoachService.formatRuntimeStats(
          backend: PreferredBackend.cpu,
          fallbackTps: 3.1,
        ),
        'CPU · 3.1 tok/s',
      );
    });

    test('shows ready label when only backend is known', () {
      expect(
        OnDeviceAiCoachService.formatRuntimeStats(
          backend: PreferredBackend.gpu,
        ),
        'GPU ready',
      );
      expect(
        OnDeviceAiCoachService.formatRuntimeStats(
          backend: PreferredBackend.cpu,
        ),
        'CPU ready',
      );
    });

    test('returns null when nothing is known yet', () {
      expect(
        OnDeviceAiCoachService.formatRuntimeStats(backend: null),
        isNull,
      );
    });
  });
}
