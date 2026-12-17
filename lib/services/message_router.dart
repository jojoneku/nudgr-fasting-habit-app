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

/// One calibrated routing decision from `op=routeMessage`.
class MessageRouteDecision {
  final MessageRoute route;
  final double confidence;

  const MessageRouteDecision({
    required this.route,
    required this.confidence,
  });
}

/// Optional semantic message router backed by the Gemini Decisions API.
///
/// Implementations must never throw and must return `null` whenever the
/// backend feature flag is off, the device is offline, or the request times
/// out — allowing the caller to fall back cleanly to its local regex router.
abstract class MessageRouter {
  Future<MessageRouteDecision?> routeMessage(String text);
}
