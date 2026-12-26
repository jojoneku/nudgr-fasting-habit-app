// Parser + validator for the AI classifier's JSON response (Plan 026 §3.3).
//
// Pulled out of [OnDeviceAiCoachService] so it can be unit-tested without
// mocking flutter_gemma. Pure logic — no I/O.
//
// Every named entity in the model output is validated against the live
// account / category lists; hallucinated names downgrade the step to
// [StepGiveUp] rather than passing through.

import 'dart:convert';

import '../models/finance/finance_category.dart';
import '../models/finance/finance_parse_result.dart';
import '../models/finance/financial_account.dart';
import '../models/finance/transaction_record.dart';

/// Below this confidence the AI's `resolved` step is downgraded to `clarify`
/// to ask the user to confirm explicitly.
const double kFinanceClassifierConfidenceFloor = 0.6;

/// Hard ceiling on clarify turns before the classifier gives up and hands off
/// to the manual form. Shared by every AI tier (on-device + cloud) so the
/// budget — and the prompt that references it — stay in sync.
const int kMaxFinanceClarifyTurns = 3;

/// Builds the JSON-only finance-classifier prompt sent to the model. Shared by
/// [OnDeviceAiCoachService] and [CloudAiCoachService] so both tiers reason from
/// an identical instruction set and the response always matches
/// [parseFinanceClassifierResponse]. Pure — no I/O.
String buildFinanceClassifierPrompt({
  required List<LedgerChatTurn> conversation,
  required PreparseResult preparse,
  required List<FinanceCategory> categories,
  required List<FinancialAccount> accounts,
  required Map<String, String> learnedMappings,
}) {
  String? accountName(String id) {
    for (final a in accounts) {
      if (a.id == id) return a.name;
    }
    return null;
  }

  // Each account carries its kind, so a model asked about "bpi personal" can
  // tell a bank account from a credit card without being told twice. Names
  // alone left it guessing between siblings that share a prefix.
  final accountsJson = jsonEncode(accounts
      .map((a) => {
            'name': a.name,
            'kind': a.category.name,
            if (a.isLiability) 'liability': true,
            if (a.accountLast4 != null) 'last4': a.accountLast4,
          })
      .toList(growable: false));
  final categoriesJson = jsonEncode(categories
      .map((c) => {'name': c.name, 'type': c.type.name})
      .toList(growable: false));
  final dictJson = jsonEncode(learnedMappings);

  final transcript = StringBuffer();
  for (final t in conversation) {
    transcript.writeln(
      '  [${t.isUser ? 'user' : 'ai'}] "${t.text.replaceAll('"', "'")}"',
    );
  }

  final resolvedAccount =
      preparse.accountId == null ? null : accountName(preparse.accountId!);
  final resolvedTransferTo = preparse.transferToAccountId == null
      ? null
      : accountName(preparse.transferToAccountId!);
  final resolvedCategory = preparse.categoryId == null
      ? null
      : categories
          .firstWhere(
            (c) => c.id == preparse.categoryId,
            orElse: () => categories.first,
          )
          .name;

  final preparseSummary = jsonEncode({
    'amount': preparse.amount,
    'type': preparse.type?.name,
    'account': resolvedAccount,
    'transferTo': resolvedTransferTo,
    'category': resolvedCategory,
    'unresolved': preparse.unresolvedTokens,
    'ambiguous': preparse.ambiguousAccountTokens,
  });

  // Spell out what is already known and therefore off-limits as a question.
  // The preparser resolves the fields it can before the model is ever called,
  // so re-asking about one is pure friction — the user already said it.
  final settled = <String>[
    if (preparse.amount != null) 'amount',
    if (preparse.type != null) 'type',
    if (resolvedAccount != null) 'account ($resolvedAccount)',
    if (resolvedTransferTo != null) 'transferTo ($resolvedTransferTo)',
    if (resolvedCategory != null) 'category ($resolvedCategory)',
  ];
  final settledLine = settled.isEmpty
      ? '- Nothing is settled yet; infer what you can.\n'
      : '- ALREADY SETTLED — reuse verbatim, never ask about these: '
          '${settled.join(', ')}.\n';

  // The floor the response parser actually enforces. Naming a higher bar here
  // (it used to say 0.8) made the model ask a clarifying question for answers
  // that would have been accepted, which reads as it ignoring what you typed.
  final floor = kFinanceClassifierConfidenceFloor.toStringAsFixed(1);

  return 'You are a finance transaction assistant. Output JSON only.\n'
      '\n'
      'Existing accounts: $accountsJson\n'
      'Existing categories: $categoriesJson\n'
      'Learned token→category: $dictJson\n'
      '\n'
      'Conversation:\n$transcript\n'
      'Preparser knowledge: $preparseSummary\n'
      '\n'
      'Rules:\n'
      '- Pick accounts ONLY from the existing list, matching on "name". Never '
      'invent.\n'
      '- Pick categories ONLY from the existing list. Never invent.\n'
      '$settledLine'
      '- Resolve rather than ask whenever you reasonably can. Ask only when the '
      'answer would change which account or category is used AND the message '
      'genuinely does not say.\n'
      '- Infer the category from what was bought: the merchant, item, or '
      'purpose, then the learned token→category map above, then the closest '
      'existing category by meaning. A category is a near-certain inference for '
      'most everyday purchases — do not ask for one you can name.\n'
      '- When several accounts share a name prefix, use the rest of the '
      'message and each account\'s "kind" to choose (e.g. a card payment means '
      'the liability account). Ask only if nothing distinguishes them.\n'
      '- If you have all required fields with confidence >= $floor, return '
      'step:"resolved".\n'
      '- If unsure, return step:"clarify" with one question and optional quickReplies.\n'
      '- After $kMaxFinanceClarifyTurns clarify turns total, return step:"give_up".\n'
      '- description: a short, natural Title Case label for what the money was '
      'for (e.g. "Lunch", "Grab ride", "Jollibee", "Electric bill"). Capture the '
      'item/merchant/purpose only — never include the amount, the account name, '
      'or a bare restatement of the category, and never echo the raw input '
      'verbatim. Keep it under ~5 words.\n'
      '- owedBy: only when this is money someone owes back ("spotted Jana 800", '
      '"lent Maria 500"), the person\'s name as written. Null otherwise. Never '
      'an account name, and never a guess when no person is named.\n'
      '\n'
      'Required fields:\n'
      '- inflow/outflow: amount, type, account, category, description\n'
      '- transfer:       amount, account, transferTo, description (no category)\n'
      '\n'
      'Output ONE of:\n'
      '  {"step":"resolved","amount":number,"type":"outflow|inflow|transfer",\n'
      '   "account":"<name>","transferTo":"<name>|null","category":"<name>|null",\n'
      '   "description":"<short Title Case label, e.g. Lunch>",\n'
      '   "owedBy":"<person name>|null",\n'
      '   "learnedToken":"<lowercase>|null","confidence":0.0-1.0,\n'
      '   "summaryText":"Log ₱500 outflow → Food (GCash)?"}\n'
      '  {"step":"clarify","question":"...",'
      '"quickReplies":[{"label":"...","replyText":"..."}]}\n'
      '  {"step":"give_up","reason":"..."}\n'
      'Output:';
}

/// Parses [text] (raw AI output, possibly with prose around the JSON) into a
/// [ClassifierStep]. Returns null when no JSON object can be extracted or
/// when the response shape is unrecognized.
ClassifierStep? parseFinanceClassifierResponse({
  required String text,
  required List<FinancialAccount> accounts,
  required List<FinanceCategory> categories,
  required PreparseResult preparse,
}) {
  final match = RegExp(r'\{[\s\S]*\}').firstMatch(text);
  if (match == null) return null;

  final dynamic decoded;
  try {
    decoded = jsonDecode(match.group(0)!);
  } catch (_) {
    return null;
  }
  if (decoded is! Map<String, dynamic>) return null;

  final step = decoded['step'] as String?;
  final draft = preparse.toDraft();

  switch (step) {
    case 'clarify':
      final question = (decoded['question'] as String?)?.trim() ?? '';
      if (question.isEmpty) return null;
      final rawReplies = decoded['quickReplies'];
      final replies = (rawReplies is List)
          ? rawReplies
              .whereType<Map<String, dynamic>>()
              .map(QuickReply.fromJson)
              .where((r) => r.label.isNotEmpty)
              .toList()
          : null;
      return StepClarify(
        question: question,
        quickReplies: replies == null || replies.isEmpty ? null : replies,
        partialDraft: draft,
      );

    case 'give_up':
      return StepGiveUp(
        reason: (decoded['reason'] as String?)?.trim() ?? 'Could not resolve.',
        partialDraft: draft,
      );

    case 'resolved':
      final confidence = (decoded['confidence'] as num?)?.toDouble();
      if (confidence != null &&
          confidence < kFinanceClassifierConfidenceFloor) {
        return StepClarify(
          question: 'I\'m not sure — can you confirm the account and category?',
          partialDraft: draft,
        );
      }

      final amount = (decoded['amount'] as num?)?.toDouble() ?? preparse.amount;
      final typeName = decoded['type'] as String?;
      final type =
          TransactionType.values.where((t) => t.name == typeName).firstOrNull;
      if (amount == null || amount <= 0 || type == null) {
        return StepGiveUp(
            reason: 'Missing required fields.', partialDraft: draft);
      }

      final accountId =
          _findAccountIdByName(decoded['account'] as String?, accounts);
      if (accountId == null) {
        return StepGiveUp(
            reason: 'Account not in the list.', partialDraft: draft);
      }

      String? transferToId;
      String? categoryId;
      if (type == TransactionType.transfer) {
        transferToId =
            _findAccountIdByName(decoded['transferTo'] as String?, accounts);
        if (transferToId == null || transferToId == accountId) {
          return StepGiveUp(
              reason: 'Transfer destination missing.', partialDraft: draft);
        }
      } else {
        final cat =
            _findCategoryByName(decoded['category'] as String?, categories);
        if (cat == null) {
          return StepGiveUp(
              reason: 'Category not in the list.', partialDraft: draft);
        }
        final wanted = cat.type == CategoryType.income
            ? TransactionType.inflow
            : TransactionType.outflow;
        if (type != wanted) {
          return StepGiveUp(
              reason: 'Category type doesn\'t match the amount sign.',
              partialDraft: draft);
        }
        categoryId = cat.id;
      }

      final summary = (decoded['summaryText'] as String?)?.trim() ??
          'Log this transaction?';
      final learnedToken = (decoded['learnedToken'] as String?)?.trim();

      // Prefer the model's clean, human-written label; fall back to the raw
      // input (which the commit path then strips of extraction tokens).
      final aiDescription = (decoded['description'] as String?)?.trim();
      final hasAiDescription =
          aiDescription != null && aiDescription.isNotEmpty;

      // The model is asked for owedBy but never for the date or note: those the
      // preparser extracts deterministically, and a model that omitted them
      // would silently erase them.
      final aiOwedBy = (decoded['owedBy'] as String?)?.trim();

      return StepResolved(
        transaction: ParsedTransaction(
          amount: amount,
          type: type,
          accountId: accountId,
          transferToAccountId: transferToId,
          categoryId: categoryId,
          // Carried from the preparse, not rebuilt from the response. These
          // were previously dropped whenever the AI resolved a turn, so a
          // "work expense" the preparser had already flagged reimbursable
          // committed as an ordinary expense with no linked receivable.
          reimbursable:
              preparse.reimbursable && type == TransactionType.outflow,
          date: preparse.date,
          note: preparse.note,
          owedBy: (aiOwedBy != null && aiOwedBy.isNotEmpty)
              ? aiOwedBy
              : preparse.owedBy,
          expectedReimbursementDate: preparse.expectedReimbursementDate,
          description: hasAiDescription ? aiDescription : preparse.rawInput,
          descriptionIsClean: hasAiDescription,
        ),
        learnedToken: (learnedToken == null || learnedToken.isEmpty)
            ? null
            : learnedToken,
        summaryText: summary,
      );
  }
  return null;
}

String? _findAccountIdByName(String? name, List<FinancialAccount> accounts) {
  if (name == null || name.trim().isEmpty) return null;
  final n = name.trim().toLowerCase();
  for (final a in accounts) {
    if (a.name.toLowerCase() == n) return a.id;
  }
  return null;
}

FinanceCategory? _findCategoryByName(
    String? name, List<FinanceCategory> categories) {
  if (name == null || name.trim().isEmpty) return null;
  final n = name.trim().toLowerCase();
  for (final c in categories) {
    if (c.name.toLowerCase() == n) return c;
  }
  return null;
}
