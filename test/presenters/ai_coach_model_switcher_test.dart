import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/advisor_event.dart';
import 'package:intermittent_fasting/models/advisor_reply.dart';
import 'package:intermittent_fasting/models/ai_chat_message.dart';
import 'package:intermittent_fasting/models/ai_coach_context.dart';
import 'package:intermittent_fasting/models/ai_tool.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/presenters/ai_coach_presenter.dart';
import 'package:intermittent_fasting/services/ai_coach_service.dart';
import 'package:intermittent_fasting/services/null_ai_coach_service.dart';
import 'package:mockito/mockito.dart';

import '../mocks.mocks.dart';

class _FakeLocalService extends NullAiCoachService {
  _FakeLocalService({this.available = true, this.completer});

  bool available;
  Completer<String>? completer;
  final List<List<AiChatMessage>> receivedHistories = [];

  @override
  AiCoachTier get tier => AiCoachTier.onDevice;

  @override
  bool get isAvailable => available;

  @override
  Stream<String> respond({
    required List<AiChatMessage> messages,
    required AiCoachContext context,
    bool isThinking = false,
  }) async* {
    receivedHistories.add(List.of(messages));
    if (completer != null) {
      yield await completer!.future;
      return;
    }
    yield 'Offline reply';
  }
}

class _FakeCloudService extends NullAiCoachService {
  int advisorCalls = 0;

  @override
  AiCoachTier get tier => AiCoachTier.cloud;

  @override
  bool get isAvailable => true;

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
    advisorCalls++;
    yield const AdvisorEvent.start();
    yield const AdvisorEvent.delta('Cloud reply');
    yield const AdvisorEvent.end(
      AdvisorReply(text: 'Cloud reply', truncated: false),
    );
  }
}

void main() {
  AiCoachPresenter makePresenter({
    required _FakeLocalService local,
    required _FakeCloudService cloud,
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
      cloudFallback: cloud,
    );
  }

  group('In-chat model switcher & mid-conversation guardrails', () {
    test('switches Cloud Fast → Think → Offline → Cloud with notice lifecycle',
        () {
      final local = _FakeLocalService(available: true);
      final cloud = _FakeCloudService();
      final presenter = makePresenter(local: local, cloud: cloud);
      presenter.openSession(AiCoachEntryPoint.financeAdvisor);

      expect(presenter.activeModelLabel, 'Fast');
      expect(presenter.isOfflinePreferred, isFalse);
      expect(presenter.modelSwitchNotice, isNull);

      expect(
        presenter.selectChatModel(tier: AiCoachTier.cloud, thinking: true),
        isTrue,
      );
      expect(presenter.activeModelLabel, 'Think');
      expect(presenter.isThinkingEnabled, isTrue);

      expect(
        presenter.selectChatModel(tier: AiCoachTier.onDevice, thinking: false),
        isTrue,
      );
      expect(presenter.isOfflinePreferred, isTrue);
      expect(presenter.modelSwitchNotice, isNotNull);

      expect(
        presenter.selectChatModel(tier: AiCoachTier.cloud, thinking: false),
        isTrue,
      );
      expect(presenter.isOfflinePreferred, isFalse);
      expect(presenter.activeModelLabel, 'Fast');
      expect(presenter.modelSwitchNotice, isNull);
    });

    test('mid-convo switch to Offline in Nudgy routes to local with 6-turn cap',
        () async {
      final local = _FakeLocalService(available: true);
      final cloud = _FakeCloudService();
      final presenter = makePresenter(local: local, cloud: cloud);
      presenter.openSession(AiCoachEntryPoint.financeAdvisor);

      // Build up 4 cloud exchanges (8 messages) first.
      for (var i = 0; i < 4; i++) {
        await presenter.send('Cloud question $i');
      }
      expect(cloud.advisorCalls, 4);
      expect(local.receivedHistories, isEmpty);

      // Switch to Offline mid-conversation.
      expect(
        presenter.selectChatModel(tier: AiCoachTier.onDevice, thinking: false),
        isTrue,
      );

      await presenter.send('Offline follow-up');
      expect(cloud.advisorCalls, 4); // Did NOT hit cloud.
      expect(local.receivedHistories, hasLength(1));
      // Windowed to last 6 non-empty plain-text turns.
      expect(local.receivedHistories.single.length, lessThanOrEqualTo(6));
      expect(presenter.messages.last.text, 'Offline reply');
    });

    test('offline Nudgy with no downloaded model surfaces clear error',
        () async {
      final local = _FakeLocalService(available: false);
      final cloud = _FakeCloudService();
      final presenter = makePresenter(local: local, cloud: cloud);
      presenter.openSession(AiCoachEntryPoint.financeAdvisor);

      presenter.selectChatModel(tier: AiCoachTier.onDevice, thinking: false);
      await presenter.send('Can you read my budget?');

      expect(cloud.advisorCalls, 0);
      expect(presenter.errorMessage, contains('No on-device model downloaded'));
    });

    test('blocks model switching while a reply is streaming', () async {
      final gate = Completer<String>();
      final local = _FakeLocalService(available: true, completer: gate);
      final cloud = _FakeCloudService();
      final presenter = makePresenter(local: local, cloud: cloud);
      presenter.openSession(AiCoachEntryPoint.general);
      presenter.selectChatModel(tier: AiCoachTier.onDevice, thinking: false);

      final future = presenter.send('Hold on');
      await Future<void>.delayed(Duration.zero);

      expect(presenter.isResponding, isTrue);
      expect(presenter.canSwitchModel, isFalse);
      expect(presenter.modelSwitchBlockedReason, isNotNull);
      expect(
        presenter.selectChatModel(tier: AiCoachTier.cloud, thinking: false),
        isFalse,
      );

      gate.complete('Done');
      await future;

      expect(presenter.canSwitchModel, isTrue);
      expect(
        presenter.selectChatModel(tier: AiCoachTier.cloud, thinking: false),
        isTrue,
      );
    });
  });
}
