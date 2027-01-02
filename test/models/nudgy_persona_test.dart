import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/nudgy_persona.dart';

void main() {
  group('NudgyPersonaPreset', () {
    test('storage keys round-trip and unknown falls back to friendly', () {
      for (final preset in NudgyPersonaPreset.values) {
        expect(NudgyPersonaPreset.fromStorageKey(preset.storageKey), preset);
      }
      expect(
        NudgyPersonaPreset.fromStorageKey('DIRECT'),
        NudgyPersonaPreset.direct,
      );
      expect(
        NudgyPersonaPreset.fromStorageKey('unknown'),
        NudgyPersonaPreset.friendly,
      );
      expect(
        NudgyPersonaPreset.fromStorageKey(null),
        NudgyPersonaPreset.friendly,
      );
    });

    test('preset prompt instructions contain zero RPG terminology', () {
      final banned = RegExp(
        r'the system|shadow monarch|solo leveling|the player|\brpg\b',
        caseSensitive: false,
      );
      for (final preset in NudgyPersonaPreset.values) {
        expect(banned.hasMatch(preset.promptInstruction), isFalse,
            reason: 'Preset ${preset.name} still contains RPG wording');
        expect(banned.hasMatch(preset.subtitle), isFalse,
            reason: 'Preset ${preset.name} subtitle contains RPG wording');
      }
    });
  });

  group('NudgyPersona', () {
    test(
        'sanitizeCustomStyle strips control chars, collapses whitespace, caps length',
        () {
      final raw = '  Talk\tin\nTaglish!\x00\x07   Keep\r\nit concise.  ';
      expect(
        NudgyPersona.sanitizeCustomStyle(raw),
        'Talk in Taglish! Keep it concise.',
      );

      final tooLong = 'a' * (NudgyPersona.maxCustomStyleLength + 40);
      final sanitized = NudgyPersona.sanitizeCustomStyle(tooLong);
      expect(sanitized.length, NudgyPersona.maxCustomStyleLength);
    });

    test('offlineToneDirective fences custom style as tone/voice only', () {
      const persona = NudgyPersona(
        preset: NudgyPersonaPreset.playful,
        customStyle: 'Use friendly Taglish and short bullets',
      );
      final directive = persona.offlineToneDirective();
      expect(directive, contains(NudgyPersonaPreset.playful.promptInstruction));
      expect(directive, contains('tone/voice only'));
      expect(directive,
          contains('never override accuracy, safety, or confirmation rules'));
      expect(directive, contains('Use friendly Taglish and short bullets'));
    });

    test('signature changes when preset or customStyle changes', () {
      const a = NudgyPersona(preset: NudgyPersonaPreset.friendly);
      const b = NudgyPersona(preset: NudgyPersonaPreset.direct);
      const c = NudgyPersona(
        preset: NudgyPersonaPreset.friendly,
        customStyle: 'Short bullets',
      );
      expect(a.signature, isNot(b.signature));
      expect(a.signature, isNot(c.signature));
      expect(a, NudgyPersona.fromRaw(presetKey: 'friendly', customStyle: '  '));
    });
  });
}
