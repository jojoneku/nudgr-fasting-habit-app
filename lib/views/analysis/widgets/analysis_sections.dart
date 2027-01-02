import 'package:flutter/material.dart';

import '../../../app_colors.dart';
import '../../../models/ai_financial_analysis.dart';
import '../../../utils/app_spacing.dart';
import '../../widgets/system/system.dart';

/// Structured advisor prose sections: What We Noticed, Careful With, Spending
/// Behavior, and Suggested Next Steps.
class AnalysisNarrativeSections extends StatelessWidget {
  const AnalysisNarrativeSections({
    super.key,
    required this.narrative,
  });

  final AiFinancialNarrative narrative;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = context.appColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (narrative.observations.isNotEmpty) ...[
          AppSection(
            title: 'What We Noticed',
            child: AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                children: [
                  for (var i = 0; i < narrative.observations.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 18,
                        color: cs.outlineVariant.withValues(alpha: 0.4),
                      ),
                    _DetailRow(
                      icon: Icons.insights_outlined,
                      tint: cs.primary,
                      title: narrative.observations[i].title,
                      detail: narrative.observations[i].detail,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (narrative.watchOuts.isNotEmpty) ...[
          AppSection(
            title: 'Careful With',
            child: AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                children: [
                  for (var i = 0; i < narrative.watchOuts.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 18,
                        color: cs.outlineVariant.withValues(alpha: 0.4),
                      ),
                    () {
                      final w = narrative.watchOuts[i];
                      final (tint, icon) = switch (w.severity) {
                        WatchOutSeverity.urgent => (
                            cs.error,
                            Icons.error_outline_rounded
                          ),
                        WatchOutSeverity.warning => (
                            c.gold,
                            Icons.warning_amber_rounded
                          ),
                        WatchOutSeverity.info => (
                            cs.primary,
                            Icons.info_outline_rounded
                          ),
                      };
                      return _DetailRow(
                        icon: icon,
                        tint: tint,
                        title: w.title,
                        detail: w.detail,
                      );
                    }(),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (narrative.behaviorInsight != null) ...[
          AppSection(
            title: 'Spending Behavior',
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: c.fast.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: c.fast.withValues(alpha: 0.25)),
              ),
              child: _DetailRow(
                icon: Icons.psychology_outlined,
                tint: c.fast,
                title: narrative.behaviorInsight!.title,
                detail: narrative.behaviorInsight!.detail,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (narrative.actionPlan.isNotEmpty) ...[
          AppSection(
            title: 'Suggested Next Steps',
            child: AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < narrative.actionPlan.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 18,
                        color: cs.outlineVariant.withValues(alpha: 0.4),
                      ),
                    _DetailRow(
                      icon: Icons.check_circle_outline_rounded,
                      tint: c.move,
                      title: narrative.actionPlan[i].title,
                      detail: narrative.actionPlan[i].detail,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.xs),
        Text(
          'All numbers are verified directly against your ledger.',
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.tint,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 17, color: tint),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title.isNotEmpty)
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (detail.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.42,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
