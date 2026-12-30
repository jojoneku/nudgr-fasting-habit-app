import 'dart:typed_data';

import 'extracted_food_item.dart';
import 'finance/transaction_record.dart';

/// One image payload for [AiCoachService.classifyPhoto].
class PhotoUploadImage {
  const PhotoUploadImage({
    required this.bytes,
    this.mimeType = 'image/jpeg',
  });

  final Uint8List bytes;
  final String mimeType;
}

/// Outcome of the unified vision classifier ([AiCoachService.classifyPhoto]).
enum PhotoClassifyStatus {
  /// Single receipt, invoice, bill, transfer confirmation, or order checkout.
  receipt,

  /// Digital bank / e-wallet / Shopee / Lazada activity list with 1..N rows.
  transactionHistory,

  /// Food and/or drinks — [PhotoClassifyResult.mealResult] is populated.
  meal,

  /// Neither readable financial transactions nor food.
  unrecognized,

  /// Per-user daily AI cap reached (HTTP 429).
  rateLimited,

  /// Transport-level failure (no connection, DNS, timeout).
  networkError,

  /// Backend returned non-200 (not 429).
  serverError,

  /// No cloud vision service available (signed out, no endpoint, on-device).
  unavailable,

  /// 200 OK but the response body wasn't the expected shape.
  failed,
}

/// One raw transaction extracted from a photo before client-side binding
/// against the user's live accounts and categories.
class ClassifiedPhotoTransaction {
  const ClassifiedPhotoTransaction({
    required this.amount,
    required this.type,
    this.description,
    this.accountName,
    this.transferToAccountName,
    this.categoryName,
    this.categoryHint,
    this.date,
    this.confidence = 0.8,
  });

  final double amount;
  final TransactionType type;
  final String? description;
  final String? accountName;
  final String? transferToAccountName;
  final String? categoryName;
  final String? categoryHint;
  final DateTime? date;
  final double confidence;

  static ClassifiedPhotoTransaction? fromJson(Map<String, dynamic> json) {
    final amount = (json['amount'] as num?)?.toDouble();
    if (amount == null || amount <= 0) return null;

    final typeStr = (json['type'] as String?)?.trim().toLowerCase();
    final type = switch (typeStr) {
      'inflow' => TransactionType.inflow,
      'transfer' => TransactionType.transfer,
      _ => TransactionType.outflow,
    };

    String? cleanStr(String key) {
      final v = (json[key] as String?)?.trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    final rawDate = cleanStr('date');
    return ClassifiedPhotoTransaction(
      amount: amount,
      type: type,
      description: cleanStr('description'),
      accountName: cleanStr('account'),
      transferToAccountName: cleanStr('transfer_to'),
      categoryName: cleanStr('category'),
      categoryHint: cleanStr('category_hint'),
      date: rawDate == null ? null : DateTime.tryParse(rawDate),
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.8,
    );
  }
}

/// Unified result of classifying + extracting 1..5 photos in a single vision
/// call.
class PhotoClassifyResult {
  const PhotoClassifyResult(
    this.status, {
    this.sourceLabel,
    this.transactions = const [],
    this.mealResult,
    this.reason,
    this.httpStatus,
    this.detail,
  });

  final PhotoClassifyStatus status;

  /// Optional source app/merchant label (e.g. "GCash", "Shopee", "SM").
  final String? sourceLabel;

  /// Extracted transactions when [isFinance] is true.
  final List<ClassifiedPhotoTransaction> transactions;

  /// Extracted food items when [isMeal] is true.
  final PhotoParseResult? mealResult;

  /// Brief model-provided reason when [status] is [PhotoClassifyStatus.unrecognized].
  final String? reason;

  /// HTTP status code when [status] is [PhotoClassifyStatus.serverError].
  final int? httpStatus;

  /// Diagnostic detail for debug logs only.
  final String? detail;

  bool get isFinance =>
      (status == PhotoClassifyStatus.receipt ||
          status == PhotoClassifyStatus.transactionHistory) &&
      transactions.isNotEmpty;

  bool get isMeal =>
      status == PhotoClassifyStatus.meal &&
      mealResult != null &&
      mealResult!.items.isNotEmpty;

  factory PhotoClassifyResult.fromJson(Map<String, dynamic> json) {
    final kind = (json['kind'] as String?)?.trim().toLowerCase();

    if (kind == 'receipt' || kind == 'transaction_history') {
      final rawTxns = json['transactions'];
      final txns = <ClassifiedPhotoTransaction>[];
      if (rawTxns is List) {
        for (final item in rawTxns) {
          if (item is Map<String, dynamic>) {
            final parsed = ClassifiedPhotoTransaction.fromJson(item);
            if (parsed != null) txns.add(parsed);
          }
        }
      }
      if (txns.isEmpty) {
        return const PhotoClassifyResult(PhotoClassifyStatus.unrecognized);
      }
      final label = (json['source_label'] as String?)?.trim();
      return PhotoClassifyResult(
        kind == 'transaction_history'
            ? PhotoClassifyStatus.transactionHistory
            : PhotoClassifyStatus.receipt,
        sourceLabel: (label == null || label.isEmpty) ? null : label,
        transactions: txns,
      );
    }

    if (kind == 'meal') {
      final items = _foodItemsFromJson(json['items'] as List<dynamic>?);
      if (items.isEmpty) {
        return const PhotoClassifyResult(PhotoClassifyStatus.unrecognized);
      }
      final mealIntent =
          ParseFoodResult.intentFromJson(json['meal_intent'] as String?);
      return PhotoClassifyResult(
        PhotoClassifyStatus.meal,
        mealResult: PhotoParseResult(
          PhotoParseStatus.ok,
          items: items,
          intent: mealIntent,
        ),
      );
    }

    final reason = (json['reason'] as String?)?.trim();
    return PhotoClassifyResult(
      PhotoClassifyStatus.unrecognized,
      reason: (reason == null || reason.isEmpty) ? null : reason,
    );
  }

  static List<ExtractedFoodItem> _foodItemsFromJson(List<dynamic>? rawItems) {
    final parsed = <ExtractedFoodItem>[];
    for (final raw in (rawItems ?? const [])) {
      if (raw is! Map<String, dynamic>) continue;
      final name = (raw['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) continue;
      final macrosJson = raw['estimated_macros'] as Map<String, dynamic>?;
      final macros = macrosJson == null
          ? null
          : EstimatedMacros(
              calories: (macrosJson['calories'] as num?)?.toDouble() ?? 0,
              proteinG: (macrosJson['protein_g'] as num?)?.toDouble() ?? 0,
              carbsG: (macrosJson['carbs_g'] as num?)?.toDouble() ?? 0,
              fatG: (macrosJson['fat_g'] as num?)?.toDouble() ?? 0,
            );
      parsed.add(ExtractedFoodItem(
        name: name,
        grams: (raw['grams'] as num?)?.toDouble() ?? 100,
        hydeDescription: (raw['hyde'] as String?) ?? '',
        rawText: name,
        resolvedFoodId: null,
        resolverConfidence: (raw['confidence'] as num?)?.toDouble() ?? 0.6,
        estimatedMacros: macros,
      ));
    }
    return parsed;
  }
}
