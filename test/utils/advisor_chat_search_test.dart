import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/advisor_conversation.dart';
import 'package:intermittent_fasting/models/ai_chat_message.dart';
import 'package:intermittent_fasting/utils/advisor_chat_search.dart';

void main() {
  final oldChat = AdvisorConversation(
    id: 'c_old',
    title: 'Japan trip budget',
    createdAt: DateTime(2026, 11, 1),
    updatedAt: DateTime(2026, 11, 2),
    messages: [
      AiChatMessage(
        id: 'm1',
        role: AiChatRole.user,
        text: 'How much should I save each month for Japan?',
        timestamp: DateTime(2026, 11, 1, 10, 0),
      ),
      AiChatMessage(
        id: 'm2',
        role: AiChatRole.assistant,
        text: 'Aim for ₱8,000/month in your SeaBank travel fund.',
        timestamp: DateTime(2026, 11, 1, 10, 1),
      ),
    ],
  );

  final recentChat = AdvisorConversation(
    id: 'c_recent',
    title: 'BPI card strategy',
    createdAt: DateTime(2026, 12, 15),
    updatedAt: DateTime(2026, 12, 16),
    messages: [
      AiChatMessage(
        id: 'm3',
        role: AiChatRole.user,
        text: 'Should I pay my BPI credit card early?',
        timestamp: DateTime(2026, 12, 15, 9, 0),
      ),
      AiChatMessage(
        id: 'm4',
        role: AiChatRole.assistant,
        text: 'Keep the cash in SeaBank until 3 days before the due date.',
        timestamp: DateTime(2026, 12, 15, 9, 1),
      ),
    ],
  );

  final currentChat = AdvisorConversation(
    id: 'c_current',
    title: 'Current chat',
    createdAt: DateTime(2026, 12, 30),
    updatedAt: DateTime(2026, 12, 30),
    messages: [
      AiChatMessage(
        id: 'm5',
        role: AiChatRole.user,
        text: 'Remember Japan?',
        timestamp: DateTime(2026, 12, 30, 12, 0),
      ),
    ],
  );

  group('searchAdvisorConversations', () {
    test('matches keywords in past chats and excludes current conversation',
        () {
      final result = searchAdvisorConversations(
        conversations: [oldChat, recentChat, currentChat],
        excludeConversationId: 'c_current',
        query: 'Japan save',
      );

      final matches = result['matches'] as List<Map<String, Object?>>;
      expect(matches, isNotEmpty);
      expect(matches.first['conversationTitle'], 'Japan trip budget');
      expect(matches.first['excerpt'], contains('Japan'));
      expect(matches.first['assistantReply'], contains('SeaBank'));
      expect(
        matches.every((m) => m['conversationTitle'] != 'Current chat'),
        isTrue,
      );
    });

    test('blank query returns summaries of most recent past chats', () {
      final result = searchAdvisorConversations(
        conversations: [oldChat, recentChat, currentChat],
        excludeConversationId: 'c_current',
      );

      final matches = result['matches'] as List<Map<String, Object?>>;
      expect(matches, hasLength(2));
      expect(matches[0]['conversationTitle'], 'BPI card strategy');
      expect(matches[1]['conversationTitle'], 'Japan trip budget');
    });

    test('returns empty matches when there are no other conversations', () {
      final result = searchAdvisorConversations(
        conversations: [currentChat],
        excludeConversationId: 'c_current',
        query: 'Japan',
      );

      expect(result['matches'], isEmpty);
      expect(result['totalPastChats'], 0);
    });
  });
}
