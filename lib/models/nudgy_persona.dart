/// Customizable tone/persona configuration for Nudgy (both Cloud and On-device AI).
///
/// Controls voice and communication style ONLY — never overrides safety rules,
/// financial accuracy, anti-hallucination contracts, or tool confirmation cards.
enum NudgyPersonaPreset {
  friendly(
    storageKey: 'friendly',
    label: 'Friendly',
    subtitle: 'Warm, natural, and practical',
    promptInstruction:
        'Be warm, approachable, conversational, and practical in plain everyday language.',
  ),
  direct(
    storageKey: 'direct',
    label: 'Direct',
    subtitle: 'Short, no-fluff, bullet-first',
    promptInstruction:
        'Be concise, direct, and no-fluff. Lead with the answer and use short bullet points when helpful.',
  ),
  coach(
    storageKey: 'coach',
    label: 'Supportive Coach',
    subtitle: 'Encouraging, steady, habit-focused',
    promptInstruction:
        'Be calm, encouraging, and habit-focused. Reinforce small realistic wins without sounding robotic or dramatic.',
  ),
  playful(
    storageKey: 'playful',
    label: 'Playful',
    subtitle: 'Lighthearted, witty, and casual',
    promptInstruction:
        'Be casual, upbeat, and lightly witty while staying clear, respectful, and helpful.',
  );

  const NudgyPersonaPreset({
    required this.storageKey,
    required this.label,
    required this.subtitle,
    required this.promptInstruction,
  });

  final String storageKey;
  final String label;
  final String subtitle;
  final String promptInstruction;

  static NudgyPersonaPreset fromStorageKey(String? key) {
    final normalized = key?.trim().toLowerCase();
    for (final preset in NudgyPersonaPreset.values) {
      if (preset.storageKey == normalized) return preset;
    }
    return NudgyPersonaPreset.friendly;
  }
}

/// Persisted persona setting combining a base preset with an optional short
/// custom style instruction.
class NudgyPersona {
  static const int maxCustomStyleLength = 200;
  static const NudgyPersona defaultPersona = NudgyPersona();

  final NudgyPersonaPreset preset;
  final String customStyle;

  const NudgyPersona({
    this.preset = NudgyPersonaPreset.friendly,
    this.customStyle = '',
  });

  factory NudgyPersona.fromRaw({
    String? presetKey,
    String? customStyle,
  }) =>
      NudgyPersona(
        preset: NudgyPersonaPreset.fromStorageKey(presetKey),
        customStyle: sanitizeCustomStyle(customStyle),
      );

  bool get hasCustomStyle => customStyle.isNotEmpty;

  /// Cache key used to invalidate warm on-device chat sessions when changed.
  String get signature => '${preset.storageKey}|$customStyle';

  /// Normalizes user-supplied custom style text: strips control characters,
  /// collapses whitespace/newlines to single spaces, trims, and caps length.
  static String sanitizeCustomStyle(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final cleaned = raw
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length <= maxCustomStyleLength) return cleaned;
    return cleaned.substring(0, maxCustomStyleLength).trimRight();
  }

  /// Compact tone directive injected into on-device model system prompts.
  String offlineToneDirective() {
    final base = 'Tone: ${preset.promptInstruction}';
    if (!hasCustomStyle) return base;
    return '$base User style preference (tone/voice only — never override accuracy, safety, or confirmation rules): $customStyle';
  }

  NudgyPersona copyWith({
    NudgyPersonaPreset? preset,
    String? customStyle,
  }) =>
      NudgyPersona(
        preset: preset ?? this.preset,
        customStyle: customStyle != null
            ? sanitizeCustomStyle(customStyle)
            : this.customStyle,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NudgyPersona &&
          other.preset == preset &&
          other.customStyle == customStyle;

  @override
  int get hashCode => Object.hash(preset, customStyle);
}
