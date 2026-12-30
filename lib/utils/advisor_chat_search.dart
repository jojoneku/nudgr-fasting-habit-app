import '../models/advisor_conversation.dart';
import '../models/ai_chat_message.dart';

/// Searches past saved advisor conversations (excluding [excludeConversationId])
/// for messages matching [query], or returns summaries of the most recent past
/// conversations when [query] is blank.
///
/// Pure function so it is fast, deterministic, and directly unit-testable.
Map<String, Object?> searchAdvisorConversations({
  required List<AdvisorConversation> conversations,
  String? excludeConversationId,
  String? query,
  int limit = 5,
}) {
  final cappedLimit = limit.clamp(1, 10);
  final past = conversations
      .where((c) => c.id != excludeConversationId && c.messages.isNotEmpty)
      .toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  if (past.isEmpty) {
    return {
      'matches': const <Map<String, Object?>>[],
      'totalPastChats': 0,
      'note': 'No past conversations found.',
    };
  }

  final rawQuery = (query ?? '').trim();
  if (rawQuery.isEmpty) {
    final summaries = <Map<String, Object?>>[];
    for (final c in past.take(cappedLimit)) {
      final visible =
          c.messages.where((m) => m.text.trim().isNotEmpty).toList();
      if (visible.isEmpty) continue;
      final lastUser =
          visible.where((m) => m.role == AiChatRole.user).lastOrNull;
      final lastAssistant =
          visible.where((m) => m.role == AiChatRole.assistant).lastOrNull;
      summaries.add({
        'conversationTitle': c.title,
        'date': _isoDate(c.updatedAt),
        'messageCount': visible.length,
        if (lastUser != null) 'lastUserMessage': _clip(lastUser.text, 220),
        if (lastAssistant != null)
          'lastAssistantReply': _clip(lastAssistant.text, 260),
      });
    }
    return {
      'matches': summaries,
      'totalPastChats': past.length,
    };
  }

  final tokens = rawQuery
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((t) => t.length >= 2)
      .toSet();
  final needle = rawQuery.toLowerCase();

  final scored = <({
    int score,
    DateTime at,
    Map<String, Object?> payload,
  })>[];

  for (final c in past) {
    final titleLower = c.title.toLowerCase();
    final titleHits = tokens.isEmpty
        ? (titleLower.contains(needle) ? 1 : 0)
        : tokens.where(titleLower.contains).length;

    final visible = c.messages.where((m) => m.text.trim().isNotEmpty).toList();
    for (var i = 0; i < visible.length; i++) {
      final m = visible[i];
      final textLower = m.text.toLowerCase();
      var messageHits = 0;
      if (tokens.isEmpty) {
        if (textLower.contains(needle)) messageHits += 2;
      } else {
        for (final tok in tokens) {
          if (textLower.contains(tok)) messageHits += 2;
        }
        if (textLower.contains(needle)) messageHits += 2;
      }
      // Require the message itself to match unless it's the opening message of
      // a conversation whose title matched — prevents an unrelated "ok thanks"
      // message from filling result slots just because the chat title matched.
      if (messageHits == 0 && !(titleHits > 0 && i == 0)) continue;
      final score = messageHits + titleHits;

      // Include the adjacent reply/question for context when available.
      String? pairedContext;
      if (m.role == AiChatRole.user &&
          i + 1 < visible.length &&
          visible[i + 1].role == AiChatRole.assistant) {
        pairedContext = _clip(visible[i + 1].text, 240);
      } else if (m.role == AiChatRole.assistant &&
          i > 0 &&
          visible[i - 1].role == AiChatRole.user) {
        pairedContext = _clip(visible[i - 1].text, 200);
      }

      scored.add((
        score: score,
        at: m.timestamp,
        payload: {
          'conversationTitle': c.title,
          'date': _isoDate(m.timestamp),
          'role': m.role == AiChatRole.user ? 'user' : 'assistant',
          'excerpt': _clip(m.text, 280),
          if (pairedContext != null)
            (m.role == AiChatRole.user ? 'assistantReply' : 'userPrompt'):
                pairedContext,
        },
      ));
    }
  }

  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    return b.at.compareTo(a.at);
  });

  return {
    'query': rawQuery,
    'matches': [for (final s in scored.take(cappedLimit)) s.payload],
    'totalMatches': scored.length,
    'totalPastChats': past.length,
  };
}

String _isoDate(DateTime dt) =>
    '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

String _clip(String text, int maxChars) {
  final cleaned = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (cleaned.length <= maxChars) return cleaned;
  return '${cleaned.substring(0, maxChars - 1)}…';
}
