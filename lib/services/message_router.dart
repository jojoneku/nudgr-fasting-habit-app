import 'dart:typed_data';

import '../models/advisor_route.dart';

/// Semantic route returned by the backend `op=routeMessage` decision endpoint
/// (`gemini-decision-1`).
enum MessageRoute {
  quickLog,
  advisorHaiku,
  advisorSonnet;

  static MessageRoute? fromWire(Object? value) => switch (value) {
        'quick_log' => MessageRoute.quickLog,
        'advisor_haiku' => MessageRoute.advisorHaiku,
        'advisor_sonnet' => MessageRoute.advisorSonnet,
        _ => null,
      };

  /// The advisor model route when this decision targets Nudgy, or `null` for
  /// [quickLog].
  AdvisorRoute? get advisorRoute => switch (this) {
        MessageRoute.quickLog => null,
        MessageRoute.advisorHaiku => AdvisorRoute.haiku,
        MessageRoute.advisorSonnet => AdvisorRoute.sonnet,
      };
}

/// One calibrated routing + turn-shaping decision from `op=routeMessage`.
class MessageRouteDecision {
  final MessageRoute route;
  final double confidence;

  /// Suggested reasoning effort for `adviseFinance` (`'low'`, `'medium'`, `'high'`).
  final String? effort;

  /// Suggested reply depth (`'brief'` or `'detailed'`).
  final String? responseDepth;

  /// Confidently matched active account name, if any.
  final String? suggestedAccount;

  /// Confidently matched active category name, if any.
  final String? suggestedCategory;

  /// Confidently matched flow type (`'outflow'`, `'inflow'`, `'transfer'`).
  final String? suggestedType;

  const MessageRouteDecision({
    required this.route,
    required this.confidence,
    this.effort,
    this.responseDepth,
    this.suggestedAccount,
    this.suggestedCategory,
    this.suggestedType,
  });

  /// Wire map sent as `payload.turn_hints` on `adviseFinance`, or `null` when
  /// no per-turn hints are present.
  Map<String, Object?>? toTurnHintsJson({bool forceHighEffort = false}) {
    final map = <String, Object?>{
      if (forceHighEffort)
        'effort': 'high'
      else if (effort != null)
        'effort': effort,
      if (responseDepth != null) 'response_depth': responseDepth,
      if (suggestedAccount != null) 'suggested_account': suggestedAccount,
      if (suggestedCategory != null) 'suggested_category': suggestedCategory,
      if (suggestedType != null) 'suggested_type': suggestedType,
    };
    return map.isEmpty ? null : map;
  }
}

/// One multimodal photo triage decision from `op=triageImage`.
class ImageTriageDecision {
  /// `'receipt'`, `'bill_or_statement'`, `'credit_offer'`, `'food_plate'`, or `'other'`.
  final String imageKind;
  final double confidence;
  final double promptInjectionRisk;
  final bool isPromptInjection;
  final String? suggestedCategory;

  const ImageTriageDecision({
    required this.imageKind,
    required this.confidence,
    required this.promptInjectionRisk,
    required this.isPromptInjection,
    this.suggestedCategory,
  });

  Map<String, Object?> toTurnHintsJson({bool forceHighEffort = false}) => {
        if (forceHighEffort) 'effort': 'high',
        if (imageKind != 'other') 'image_kind': imageKind,
        if (suggestedCategory != null) 'suggested_category': suggestedCategory,
        if (isPromptInjection) 'image_injection_warning': true,
      };
}

/// Optional semantic message router backed by the Gemini Decisions API.
///
/// Implementations must never throw and must return `null` whenever the
/// backend feature flag is off, the device is offline, or the request times
/// out — allowing the caller to fall back cleanly to its local regex router.
abstract class MessageRouter {
  Future<MessageRouteDecision?> routeMessage(
    String text, {
    List<String> accounts = const [],
    List<String> categories = const [],
  });

  /// Multimodal photo triage + prompt-injection screening (`op=triageImage`).
  /// Returns `null` when disabled, offline, or timed out.
  Future<ImageTriageDecision?> triageImage(
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    String? caption,
    List<String> categories = const [],
  }) async =>
      null;
}
