import 'dart:convert';

import '../models/ai_financial_analysis.dart';

/// Result of validating an LLM-generated narrative JSON against the source
/// [FinancialPeriodFacts].
class GroundingValidationResult {
  final bool isValid;
  final AiFinancialNarrative? narrative;
  final List<String> rejectedTokens;
  final String? reason;

  const GroundingValidationResult._({
    required this.isValid,
    this.narrative,
    this.rejectedTokens = const [],
    this.reason,
  });

  factory GroundingValidationResult.valid(AiFinancialNarrative narrative) =>
      GroundingValidationResult._(isValid: true, narrative: narrative);

  factory GroundingValidationResult.invalid(
    String reason, {
    List<String> rejectedTokens = const [],
  }) =>
      GroundingValidationResult._(
        isValid: false,
        rejectedTokens: rejectedTokens,
        reason: reason,
      );
}

/// Layer 3 anti-hallucination guard: parses raw LLM output into an
/// [AiFinancialNarrative] and verifies every currency figure and percentage
/// cited in the prose matches a real number in [FinancialPeriodFacts].
abstract final class AnalysisGroundingValidator {
  static final _thinkBlockRe = RegExp(r'<think>[\s\S]*?</think>');
  static final _currencyRe = RegExp(
      r'(?:₱|PHP\s*)(\d{1,3}(?:,\d{3})*(?:\.\d+)?|\d+(?:\.\d+)?)([kKmM])?',
      caseSensitive: false);
  static final _percentRe = RegExp(r'(\d+(?:\.\d+)?)\s*%');

  static GroundingValidationResult validate(
    String? rawOutput,
    FinancialPeriodFacts facts,
  ) {
    if (rawOutput == null || rawOutput.trim().isEmpty) {
      return GroundingValidationResult.invalid('Empty model response');
    }

    final jsonStr = _extractJsonObject(rawOutput);
    if (jsonStr == null) {
      return GroundingValidationResult.invalid('No JSON object found');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(jsonStr);
    } catch (e) {
      return GroundingValidationResult.invalid('Invalid JSON: $e');
    }

    if (decoded is! Map<String, dynamic>) {
      return GroundingValidationResult.invalid('Root JSON is not an object');
    }

    final narrative = AiFinancialNarrative.fromJson(decoded);
    if (narrative.headline.isEmpty || narrative.executiveSummary.isEmpty) {
      return GroundingValidationResult.invalid(
        'Missing required headline or executiveSummary',
      );
    }

    final whitelist = _buildNumericWhitelist(facts);
    final rejected = <String>[];

    for (final text in _allNarrativeTexts(narrative)) {
      for (final match in _currencyRe.allMatches(text)) {
        final rawNum = match.group(1)!.replaceAll(',', '');
        final suffix = match.group(2)?.toLowerCase();
        var val = double.tryParse(rawNum);
        if (val != null) {
          if (suffix == 'k') val *= 1000;
          if (suffix == 'm') val *= 1000000;
          final isCompact = suffix != null;
          if (!_isGrounded(val, whitelist,
              isCurrency: true, isCompact: isCompact)) {
            rejected.add(match.group(0)!);
          }
        }
      }
      for (final match in _percentRe.allMatches(text)) {
        final rawNum = match.group(1)!;
        final val = double.tryParse(rawNum);
        if (val != null && !_isGrounded(val, whitelist, isCurrency: false)) {
          rejected.add(match.group(0)!);
        }
      }
    }

    if (rejected.isNotEmpty) {
      return GroundingValidationResult.invalid(
        'Ungrounded figures detected: ${rejected.join(', ')}',
        rejectedTokens: rejected,
      );
    }

    return GroundingValidationResult.valid(narrative);
  }

  static String? _extractJsonObject(String raw) {
    var cleaned = raw.replaceAll(_thinkBlockRe, '').trim();
    cleaned =
        cleaned.replaceAll(RegExp(r'```(?:json)?', caseSensitive: false), '');
    cleaned = cleaned.replaceAll('```', '').trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start == -1 || end <= start) return null;
    return cleaned.substring(start, end + 1);
  }

  static Iterable<String> _allNarrativeTexts(AiFinancialNarrative n) sync* {
    yield n.headline;
    yield n.executiveSummary;
    for (final o in n.observations) {
      yield o.title;
      yield o.detail;
    }
    for (final w in n.watchOuts) {
      yield w.title;
      yield w.detail;
    }
    if (n.behaviorInsight != null) {
      yield n.behaviorInsight!.title;
      yield n.behaviorInsight!.detail;
    }
    for (final a in n.actionPlan) {
      yield a.title;
      yield a.detail;
    }
  }

  static List<double> _buildNumericWhitelist(FinancialPeriodFacts f) {
    final values = <double>[];
    void add(double? v) {
      if (v == null || v.isNaN || v.isInfinite) return;
      values.add(v.abs());
      values.add(v.abs().roundToDouble());
    }

    add(f.transactionCount.toDouble());
    add(f.spendingTxCount.toDouble());
    add(f.incomeTxCount.toDouble());
    add(f.activeDays.toDouble());
    add(f.totalDays.toDouble());
    add(f.totalSpent);
    add(f.totalIncome);
    add(f.netCashFlow);
    add(f.savingsContribution);
    add(f.savingsRatePct);
    add(f.dailyAvgSpend);
    add(f.priorSpent);
    add(f.spentDeltaAmount);
    add(f.spentDeltaPct);
    add(f.totalBudgetAllocated);
    add(f.budgetUsedPct);

    for (final c in f.categories) {
      add(c.amount);
      add(c.sharePct);
      add(c.txCount.toDouble());
      add(c.budgetAllocated);
      add(c.budgetUsedPct);
      add(c.priorAmount);
      add(c.deltaPct);
    }
    for (final m in f.topMerchants) {
      add(m.count.toDouble());
      add(m.totalAmount);
    }
    for (final o in f.largestOutflows) {
      add(o.amount);
    }

    final b = f.behaviorSignals;
    add(b.weekendSpendPct);
    add(b.smallTxCount.toDouble());
    add(b.smallTxTotal);
    if (b.smallTxCount > 0) add(300.0); // small-tx threshold constant
    add(b.peakSpendDayAmount);
    add(b.upcomingBillsCount.toDouble());
    add(b.upcomingBillsTotal);
    add(b.creditUtilizationPct);

    for (final p in f.chartSeries) {
      add(p.spent);
      add(p.income);
      add(p.baseline);
    }

    return values;
  }

  static bool _isGrounded(
    double value,
    List<double> whitelist, {
    required bool isCurrency,
    bool isCompact = false,
  }) {
    final absVal = value.abs();
    final tol = isCompact ? 55.0 : (isCurrency ? 1.5 : 1.0);
    for (final candidate in whitelist) {
      if ((absVal - candidate).abs() <= tol) return true;
      // Allow reasonable rounding on large amounts (within 0.5%, or 1.5% compact).
      final pctTol = isCompact ? 0.015 : 0.005;
      if (isCurrency &&
          candidate >= 100 &&
          (absVal - candidate).abs() / candidate <= pctTol) {
        return true;
      }
    }
    return false;
  }
}
