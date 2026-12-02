// Haiku routing for Nudgy (Plan 065, phase 5).
//
// A conversation picks its model once, from its first message, and keeps it:
// each model writes its own prompt cache, so a route that changed turn by
// turn would pay for two caches of the same history. Only a lookup goes to
// Haiku. Anything that plans, asks for advice or reads like a change goes to
// Sonnet, and so does anything unclear: a lookup sent to Sonnet costs a few
// cents, while a plan sent to Haiku costs answer quality.

import '../models/advisor_route.dart';
import '../models/ai_tool.dart';
import 'planning_intent.dart';

/// "How much" and "how many" ask for a figure, so they do not count as the
/// planning word "how".
final _figureQuestion = RegExp(r'\bhow\s+(much|many)\b', caseSensitive: false);

/// Words that ask for a change, or for advice rather than a figure.
final _writeOrAdviceWords = RegExp(
  r'\b(add|log|record|create|delete|remove|edit|change|update|set|rename|'
  r'move|transfer|mark|pay|cancel|undo|split|afford|advice|advise|recommend|'
  r'suggest|why|review|analy[sz]e|compare|explain|help|improve|optimi[sz]e|'
  r'cut|reduce)\b',
  caseSensitive: false,
);

/// The route for a conversation whose first message is [text].
///
/// Haiku only for a lookup: no planning word (the quick-log veto list), no
/// write or advice word, and no image (a photo of a bill or an offer needs
/// the advisor model to read it).
AdvisorRoute routeForFirstMessage(String text, {required bool hasImages}) {
  if (hasImages || text.trim().isEmpty) return AdvisorRoute.sonnet;
  if (_writeOrAdviceWords.hasMatch(text)) return AdvisorRoute.sonnet;
  if (hasPlanningIntent(text.replaceAll(_figureQuestion, ' '))) {
    return AdvisorRoute.sonnet;
  }
  return AdvisorRoute.haiku;
}

/// Patterns that always belong to Nudgy's advisor tool loop rather than the
/// ledger's raw-transaction quick-log pipeline.
final _advisorOnlyIntent = RegExp(
  // Installments, by name or by their terms ("12 months", "0%").
  r'\b(instal{1,2}ments?|hulugan|bnpl)\b'
  r'|\b\d+\s*-?\s*(months?|mos?)\b'
  r'|\b0\s*%'
  // Set-asides and sinking funds.
  r'|\bset[\s-]?asides?\b|\bsinking\s+funds?\b'
  // Receivables.
  r'|\breceivables?\b'
  // A bill to track rather than one already paid: it has a due day.
  r'|\bdue\b'
  // Mutations, corrections, and undos.
  r'|\b(edit|delete|remove|undo|cancel|change|update|rename|fix|correct|'
  r'unpaid|unfund|unfunded|archive)\b'
  // Bill & receivable settlements.
  r'|\b(paid|pays|pay)\s+me\s+back\b'
  r'|\bpaid\s+back\b'
  r'|\bsent\s+me\b'
  r'|\breceived\s+from\b'
  r'|\bmark\b[\s\S]*\b(paid|unpaid|received)\b'
  r'|\balready\s+(paid|logged)\b'
  r'|\bsettled?\b'
  // Budgets & categories.
  r'|\b(budgets?|categor(?:y|ies)|allocate)\b'
  // Memory & health coaching commands ("fast" excludes "fast food").
  r'|\b(remember|memory|fasting|timer|weight|weigh|weighed|quests?)\b'
  r'|\bfast(?!\s*-?\s*food\b)\b',
  caseSensitive: false,
);

final _paymentOrSettlementCue = RegExp(
  r'\b(paid|pay|paying|settled|received)\b|\bgot\s+paid\b',
  caseSensitive: false,
);

final _creditPayVerb = RegExp(
  r'\b(paid|pay|paying)\b',
  caseSensitive: false,
);

/// Explicit credit-liability phrases (never bare `card`, which matches
/// ordinary expenses like "birthday card", "gift card", "sim card", or a bank
/// debit card).
final _explicitCreditLiabilityCue = RegExp(
  r'\b(credit\s+cards?|cc|credit\s+lines?|statements?)\b',
  caseSensitive: false,
);

const _nonAccountAfterFrom = {
  'last',
  'this',
  'next',
  'past',
  'previous',
  'yesterday',
  'today',
  'month',
  'months',
  'week',
  'weeks',
  'year',
  'years',
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
  'jan',
  'feb',
  'mar',
  'apr',
  'jun',
  'jul',
  'aug',
  'sep',
  'sept',
  'oct',
  'nov',
  'dec',
};

/// True when [text] asks for an action or workflow that belongs to Nudgy's
/// advisor tools rather than `LedgerPresenter.sendChatInput`.
///
/// Prevents the quick-log pre-router from hijacking mutations/undos, bill and
/// receivable settlements (explicit cues or active entity names paired with a
/// payment cue), credit-card payments lacking an explicit `from <account>`
/// funding source, budget/category adjustments, and memory/health commands.
bool shouldRouteToAdvisorTools(
  String text, {
  Iterable<String> upcomingBillNames = const [],
  Iterable<String> outstandingReceivableNames = const [],
  Iterable<String> creditAccountNames = const [],
  Iterable<String> liquidAccountNames = const [],
  bool? hasCreditAccounts,
}) {
  final lower = text.trim().toLowerCase();
  if (lower.isEmpty) return false;
  if (_advisorOnlyIntent.hasMatch(lower)) return true;

  // Credit-card / liability payments without an explicit `from <account>`
  // liquid funding leg route to Nudgy so `payCredit` handles them cleanly.
  // When the caller explicitly reports `hasCreditAccounts == false`, only an
  // unmistakable credit-liability phrase ("credit card", "cc", "statement")
  // routes to Nudgy — never a generic `<bank> card` expense.
  final mentionsNamedCredit = _mentionsNamedEntity(lower, creditAccountNames);
  final explicitCreditPhrase = _explicitCreditLiabilityCue.hasMatch(lower);
  final canBeCreditPayment = hasCreditAccounts == false
      ? explicitCreditPhrase
      : (explicitCreditPhrase || mentionsNamedCredit);
  final isCreditPayment = _creditPayVerb.hasMatch(lower) && canBeCreditPayment;
  final hasFromFundingLeg =
      isCreditPayment && _hasExplicitFromFundingLeg(lower, liquidAccountNames);
  if (isCreditPayment && !hasFromFundingLeg) {
    return true;
  }

  // Active unpaid bill or pending receivable name match alongside a payment or
  // settlement cue (e.g. "I paid Meralco 2500", "Jana paid 800").
  if (_paymentOrSettlementCue.hasMatch(lower)) {
    if (_mentionsNamedEntity(lower, outstandingReceivableNames)) {
      return true;
    }
    // Keep the `pay <card> <amt> from <liquid>` fast-path open even when an
    // auto-generated credit statement appears in [upcomingBillNames].
    final billsToCheck = hasFromFundingLeg
        ? upcomingBillNames.where((name) {
            final norm = name.trim().toLowerCase();
            return !_explicitCreditLiabilityCue.hasMatch(norm) &&
                !_mentionsNamedEntity(norm, creditAccountNames);
          })
        : upcomingBillNames;
    if (_mentionsNamedEntity(lower, billsToCheck)) {
      return true;
    }
  }

  return false;
}

bool _mentionsNamedEntity(String lowerText, Iterable<String> names) {
  for (final raw in names) {
    final cleaned = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.length < 3) continue;
    final pattern = cleaned.split(' ').map(RegExp.escape).join(r'\s+');
    final re = RegExp('(?<![a-z0-9])$pattern(?![a-z0-9])');
    if (re.hasMatch(lowerText)) return true;
  }
  return false;
}

bool _hasExplicitFromFundingLeg(
  String lowerText,
  Iterable<String> liquidAccountNames,
) {
  final match = RegExp(r'\bfrom\s+(.+)$').firstMatch(lowerText);
  if (match == null) return false;
  final afterFrom = match.group(1)!.trim();
  if (afterFrom.isEmpty) return false;

  final accounts = liquidAccountNames
      .map((n) => n.trim().toLowerCase())
      .where((n) => n.isNotEmpty)
      .toList(growable: false);

  if (accounts.isNotEmpty) {
    if (_mentionsNamedEntity(afterFrom, accounts)) return true;
    final tokens = afterFrom
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length >= 3 && !_nonAccountAfterFrom.contains(t));
    for (final tok in tokens) {
      for (final acc in accounts) {
        final words = acc.split(RegExp(r'\s+'));
        if (words.any((w) => w.startsWith(tok))) return true;
      }
    }
    return false;
  }

  // Fallback when no account inventory was supplied: accept an alphabetic
  // account-like word right after `from` (excluding temporal words like
  // "from last month").
  final firstWord =
      RegExp(r'^([a-z][a-z0-9]*)').firstMatch(afterFrom)?.group(1);
  if (firstWord == null || firstWord.length < 2) return false;
  if (RegExp(r'^(my|the|our|a|an)$').hasMatch(firstWord)) {
    final rest = afterFrom.substring(firstWord.length).trimLeft();
    final nextWord = RegExp(r'^([a-z][a-z0-9]*)').firstMatch(rest)?.group(1);
    return nextWord != null &&
        nextWord.length >= 2 &&
        !_nonAccountAfterFrom.contains(nextWord);
  }
  return !_nonAccountAfterFrom.contains(firstWord);
}

/// Why [input] does not fit [tool]'s schema, or null when it fits.
///
/// Checks the top level only: every `required` key is present, each known
/// property has its JSON type, and an `enum` property holds one of its values.
/// The executor still checks each call in full; this is the signal that the
/// routing model is not coping, so the conversation moves to Sonnet.
String? toolInputProblem(AiTool tool, Map<String, Object?> input) {
  final schema = tool.inputSchema;
  final required = schema['required'];
  if (required is List) {
    for (final key in required) {
      if (input[key] == null) return '$key is required';
    }
  }
  final properties = schema['properties'];
  if (properties is! Map) return null;
  for (final entry in input.entries) {
    final spec = properties[entry.key];
    final value = entry.value;
    if (spec is! Map || value == null) continue;
    final type = spec['type'];
    final types = type is List ? type : [type];
    if (type != null && !types.any((t) => _hasJsonType(value, t))) {
      return '${entry.key} must be $type';
    }
    final allowed = spec['enum'];
    if (allowed is List && !allowed.contains(value)) {
      return '${entry.key} must be one of ${allowed.join(', ')}';
    }
  }
  return null;
}

bool _hasJsonType(Object value, Object? type) => switch (type) {
      'string' => value is String,
      'number' => value is num,
      'integer' => value is int || (value is double && value % 1 == 0),
      'boolean' => value is bool,
      'array' => value is List,
      'object' => value is Map,
      'null' => false,
      _ => true,
    };
