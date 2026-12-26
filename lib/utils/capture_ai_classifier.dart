import 'dart:convert';

import '../models/finance/finance_category.dart';
import '../models/finance/financial_account.dart';
import '../models/finance/raw_capture.dart';
import '../models/finance/transaction_record.dart';

/// Structured verdict from Nudgy's AI capture classifier for an ambiguous
/// Android notification.
class CaptureAiDecision {
  final bool isTransaction;
  final double? amount;
  final TransactionType? type;
  final String? accountId;
  final String? transferToAccountId;
  final String? categoryId;
  final String? description;

  const CaptureAiDecision({
    required this.isTransaction,
    this.amount,
    this.type,
    this.accountId,
    this.transferToAccountId,
    this.categoryId,
    this.description,
  });
}

/// Builds a compact JSON-only prompt asking Nudgy's AI tier (Cloud Bedrock
/// Haiku via `classifyFinance`, or on-device `flutter_gemma` offline fallback)
/// whether [raw] is a real completed money movement vs. marketing/promo/noise,
/// and extracting structured fields matched against the user's own accounts
/// (including `accountLast4`) and categories.
String buildCaptureDecisionPrompt({
  required RawCapture raw,
  required List<FinancialAccount> accounts,
  required List<FinanceCategory> categories,
}) {
  final activeAccounts = accounts
      .where((a) => a.isActive && !a.isCustodian)
      .map((a) => {
            'name': a.name,
            'kind': a.category.name,
            if (a.isLiability) 'liability': true,
            if (a.accountLast4 != null) 'last4': a.accountLast4,
          })
      .toList(growable: false);

  final activeCategories = categories
      .where((c) => c.type != CategoryType.transfer)
      .map((c) => {'name': c.name, 'type': c.type.name})
      .toList(growable: false);

  final safeTitle = raw.title.replaceAll('\n', ' ').trim();
  final safeText = raw.text.replaceAll('\n', ' ').trim();
  final safeApp =
      raw.appLabel.trim().isNotEmpty ? raw.appLabel : raw.packageName;

  return 'You decide if a phone notification from a bank/e-wallet/shopping app '
      'is a REAL COMPLETED financial transaction or noise (marketing, promo, '
      'voucher, cashback offer, loan offer, bill reminder, statement-ready/SOA, '
      'shipping/delivery update, OTP, or failed/pending/declined alert).\n'
      'Output JSON ONLY — no prose, no code fences.\n'
      '\n'
      'ACCOUNTS (match by exact "name" or card/account "last4"): '
      '${jsonEncode(activeAccounts)}\n'
      'CATEGORIES (match by exact "name"): ${jsonEncode(activeCategories)}\n'
      '\n'
      'NOTIFICATION:\n'
      'App: $safeApp\n'
      'Title: $safeTitle\n'
      'Text: $safeText\n'
      '\n'
      'OUTPUT SHAPE:\n'
      '{"is_transaction":true|false,"type":"outflow"|"inflow"|"transfer"|null,'
      '"amount":0.0|null,"account":"exact account name"|null,'
      '"transferTo":"exact account name"|null,'
      '"category":"exact category name"|null,"description":"short label"|null}\n'
      '\n'
      'RULES:\n'
      '1. Set "is_transaction": false for ANY marketing, promo, deal, discount, '
      'voucher, raffle, loan/credit offer, interest-rate promo, bill due '
      'reminder, SOA/eStatement ready, order shipped/delivered, OTP, or '
      'failed/declined/pending notice — even if it contains a peso amount.\n'
      '2. Set "is_transaction": true ONLY when money has already moved.\n'
      '3. If the notification mentions card/account digits (e.g. ending in 1637 '
      'or XXXX637), match the account whose "last4" ends with those digits.\n'
      '4. "account", "transferTo", and "category" MUST be exact names from the '
      'lists above or null. Never invent names.\n'
      '5. For "transfer" (between two listed accounts), set both "account" '
      '(source) and "transferTo" (destination), and set "category": null.\n'
      '6. "amount" must be the principal transaction amount as a plain number '
      '(not a balance, limit, or fee).';
}

/// Parses the JSON object returned by Nudgy's AI capture classifier.
/// Returns `null` if the text cannot be parsed as a valid verdict.
CaptureAiDecision? parseCaptureDecisionResponse({
  required String text,
  required List<FinancialAccount> accounts,
  required List<FinanceCategory> categories,
}) {
  var cleaned = text.trim();
  // Strip optional <think>...</think> blocks from on-device Qwen3.
  cleaned = cleaned.replaceAll(
    RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false),
    '',
  );
  cleaned = cleaned
      .replaceAll(RegExp(r'^```(?:json)?\s*', multiLine: true), '')
      .replaceAll(RegExp(r'\s*```$', multiLine: true), '')
      .trim();

  final start = cleaned.indexOf('{');
  final end = cleaned.lastIndexOf('}');
  if (start < 0 || end <= start) return null;

  Map<String, dynamic> map;
  try {
    final decoded = jsonDecode(cleaned.substring(start, end + 1));
    if (decoded is! Map<String, dynamic>) return null;
    map = decoded;
  } catch (_) {
    return null;
  }

  final rawIsTxn = map['is_transaction'];
  if (rawIsTxn is! bool) return null;
  if (!rawIsTxn) {
    return const CaptureAiDecision(isTransaction: false);
  }

  TransactionType? type;
  final rawType = (map['type'] as String?)?.toLowerCase().trim();
  if (rawType == 'outflow') {
    type = TransactionType.outflow;
  } else if (rawType == 'inflow') {
    type = TransactionType.inflow;
  } else if (rawType == 'transfer') {
    type = TransactionType.transfer;
  }

  double? amount;
  final rawAmt = map['amount'];
  if (rawAmt is num && rawAmt > 0) {
    amount = rawAmt.toDouble();
  } else if (rawAmt is String) {
    final parsed = double.tryParse(rawAmt.replaceAll(RegExp(r'[^0-9.]'), ''));
    if (parsed != null && parsed > 0) amount = parsed;
  }

  String? findAccount(Object? rawName) {
    if (rawName is! String || rawName.trim().isEmpty) return null;
    final needle = rawName.trim().toLowerCase();
    for (final a in accounts) {
      if (a.isActive && a.name.trim().toLowerCase() == needle) return a.id;
    }
    return null;
  }

  final accountId = findAccount(map['account']);
  var transferToId = findAccount(map['transferTo']);
  if (transferToId != null && transferToId == accountId) {
    transferToId = null;
  }

  String? categoryId;
  if (type == TransactionType.transfer) {
    categoryId = FinanceCategory.transferCategoryId;
  } else {
    final rawCat = map['category'];
    if (rawCat is String && rawCat.trim().isNotEmpty) {
      final needle = rawCat.trim().toLowerCase();
      final wantType = type == TransactionType.inflow
          ? CategoryType.income
          : CategoryType.expense;
      for (final c in categories) {
        if (c.type == wantType && c.name.trim().toLowerCase() == needle) {
          categoryId = c.id;
          break;
        }
      }
    }
  }

  final rawDesc = (map['description'] as String?)?.trim();
  final description = (rawDesc != null && rawDesc.isNotEmpty) ? rawDesc : null;

  return CaptureAiDecision(
    isTransaction: true,
    amount: amount,
    type: type,
    accountId: accountId,
    transferToAccountId: transferToId,
    categoryId: categoryId,
    description: description,
  );
}
