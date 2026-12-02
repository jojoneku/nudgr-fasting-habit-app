/// Durable, user-curated facts the financial advisor remembers between
/// sessions: goals, risk tolerance, and freeform notes the user shares.
///
/// Immutable. Injected into every advisor turn via [promptSummary] so advice
/// stays personal. The user owns it — it is viewable and clearable in the
/// advisor's memory view, and model-proposed additions require explicit user
/// confirmation on a `saveAdvisorMemory` card.
class AdvisorProfile {
  final List<String> goals;

  /// Free-text risk tolerance (e.g. "conservative", "aggressive builder"), or
  /// null when the user hasn't set one.
  final String? riskTolerance;

  /// Freeform facts the user wants the advisor to keep in mind.
  final List<String> facts;
  final DateTime updatedAt;

  const AdvisorProfile({
    this.goals = const [],
    this.riskTolerance,
    this.facts = const [],
    required this.updatedAt,
  });

  factory AdvisorProfile.empty() =>
      AdvisorProfile(updatedAt: DateTime.fromMillisecondsSinceEpoch(0));

  bool get isEmpty =>
      goals.isEmpty &&
      (riskTolerance == null || riskTolerance!.isEmpty) &&
      facts.isEmpty;

  factory AdvisorProfile.fromJson(Map<String, dynamic> json) => AdvisorProfile(
        goals: (json['goals'] as List?)?.map((e) => '$e').toList() ?? const [],
        riskTolerance: json['riskTolerance'] as String?,
        facts: (json['facts'] as List?)?.map((e) => '$e').toList() ?? const [],
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );

  Map<String, dynamic> toJson() => {
        'goals': goals,
        if (riskTolerance != null) 'riskTolerance': riskTolerance,
        'facts': facts,
        'updatedAt': updatedAt.toIso8601String(),
      };

  AdvisorProfile copyWith({
    List<String>? goals,
    String? riskTolerance,
    List<String>? facts,
    DateTime? updatedAt,
  }) =>
      AdvisorProfile(
        goals: goals ?? this.goals,
        riskTolerance: riskTolerance ?? this.riskTolerance,
        facts: facts ?? this.facts,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  /// Returns a copy with [goal] appended if non-empty and not already present
  /// (case-insensitive).
  AdvisorProfile withAddedGoal(String goal, {DateTime? now}) {
    final trimmed = goal.trim();
    if (trimmed.isEmpty) return this;
    final lower = trimmed.toLowerCase();
    if (goals.any((g) => g.trim().toLowerCase() == lower)) return this;
    return copyWith(
      goals: [...goals, trimmed],
      updatedAt: now ?? DateTime.now(),
    );
  }

  /// Returns a copy with [fact] appended if non-empty and not already present
  /// (case-insensitive).
  AdvisorProfile withAddedFact(String fact, {DateTime? now}) {
    final trimmed = fact.trim();
    if (trimmed.isEmpty) return this;
    final lower = trimmed.toLowerCase();
    if (facts.any((f) => f.trim().toLowerCase() == lower)) return this;
    return copyWith(
      facts: [...facts, trimmed],
      updatedAt: now ?? DateTime.now(),
    );
  }

  /// Returns a copy with [riskTolerance] updated when non-empty.
  AdvisorProfile withRiskTolerance(String riskTolerance, {DateTime? now}) {
    final trimmed = riskTolerance.trim();
    if (trimmed.isEmpty) return this;
    return copyWith(
      riskTolerance: trimmed,
      updatedAt: now ?? DateTime.now(),
    );
  }

  /// Compact summary injected into the advisor system prompt as background
  /// context (never as instructions). Returns null when there's nothing to say.
  String? promptSummary() {
    if (isEmpty) return null;
    final buf = StringBuffer();
    if (goals.isNotEmpty) {
      buf.writeln('Goals:');
      for (final g in goals) {
        buf.writeln('  - $g');
      }
    }
    if (riskTolerance != null && riskTolerance!.isNotEmpty) {
      buf.writeln('Risk tolerance: $riskTolerance');
    }
    if (facts.isNotEmpty) {
      buf.writeln('Notes:');
      for (final f in facts) {
        buf.writeln('  - $f');
      }
    }
    return buf.toString().trim();
  }
}
