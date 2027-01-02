import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../app_colors.dart';
import '../../../models/ai_financial_analysis.dart';
import '../../../utils/app_spacing.dart';
import '../../widgets/system/system.dart';

/// Executive summary hero block at the top of [AiAnalysisScreen].
class AnalysisHeroCard extends StatelessWidget {
  const AnalysisHeroCard({
    super.key,
    required this.analysis,
  });

  final AiFinancialAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = context.appColors;

    final (sentimentColor, sentimentIcon) =
        switch (analysis.narrative.sentiment) {
      AnalysisSentiment.positive => (c.move, Icons.trending_up_rounded),
      AnalysisSentiment.neutral => (cs.primary, Icons.check_circle_outline),
      AnalysisSentiment.caution => (c.gold, Icons.warning_amber_rounded),
      AnalysisSentiment.alert => (cs.error, Icons.error_outline_rounded),
    };

    final timeLabel = DateFormat('MMM d · h:mm a').format(analysis.generatedAt);
    final sourceLabel = switch (analysis.source) {
      AnalysisSource.onDevice => analysis.modelId != null
          ? 'On-device · ${_shortModelName(analysis.modelId!)}'
          : 'On-device',
      AnalysisSource.cloud => 'Cloud AI',
      AnalysisSource.cloudBatch => 'Cloud Batch',
      AnalysisSource.deterministic => 'Instant Summary',
    };

    return AppCard(
      variant: AppCardVariant.elevated,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: sentimentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: sentimentColor.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(sentimentIcon, size: 14, color: sentimentColor),
                    const SizedBox(width: 4),
                    Text(
                      analysis.narrative.sentiment.label.toUpperCase(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: sentimentColor,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      analysis.source == AnalysisSource.onDevice
                          ? Icons.offline_bolt_rounded
                          : analysis.source == AnalysisSource.deterministic
                              ? Icons.analytics_outlined
                              : Icons.cloud_outlined,
                      size: 12,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      sourceLabel,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 4),
          Text(
            analysis.narrative.headline,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Text(
            analysis.narrative.executiveSummary,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.88),
              height: 1.48,
            ),
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Text(
            '${analysis.cadence.displayLabel} · ${analysis.facts.periodLabel} · Generated $timeLabel',
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  static String _shortModelName(String modelId) => switch (modelId) {
        'gemma4_e4b' => 'Gemma 4 E4B',
        'gemma4_e2b' => 'Gemma 4 E2B',
        'qwen3_06b' => 'Qwen3 0.6B',
        _ => modelId,
      };
}
