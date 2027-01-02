import 'package:flutter/material.dart';

import '../../../app_colors.dart';
import '../../../models/ai_financial_analysis.dart';
import '../../../models/insight.dart';
import '../../../presenters/ai_coach_presenter.dart';
import '../../../presenters/financial_analysis_presenter.dart';
import '../../../presenters/insights_presenter.dart';
import '../../../presenters/nutrition_presenter.dart';
import '../../../presenters/treasury_dashboard_presenter.dart';
import '../../../utils/finance_format.dart';
import '../../../utils/hub_coach.dart';
import '../../analysis/ai_analysis_screen.dart';
import 'daily_brief_sheet.dart';

/// The Hub's adaptive AI brief surface (upgraded in-place from the legacy
/// one-line nudge).
///
/// When [financialAnalysis] has a summary ready, renders a structured brief
/// card showing the highest-priority due cadence (`yearly > quarterly > monthly
/// > weekly > daily`), executive summary, compact verified stat chips, an
/// optional urgent alert pill from [insights], and "Also ready" pills when
/// multiple cadences fired today. Tapping navigates straight to
/// [AiAnalysisScreen]. Falls back cleanly to the legacy [DailyBriefSheet] when
/// [financialAnalysis] is not provided.
class HubCoachLine extends StatefulWidget {
  const HubCoachLine({
    super.key,
    this.insights,
    this.nutrition,
    this.treasury,
    this.financialAnalysis,
    this.aiCoach,
  });

  final InsightsPresenter? insights;
  final NutritionPresenter? nutrition;
  final TreasuryDashboardPresenter? treasury;
  final FinancialAnalysisPresenter? financialAnalysis;
  final AiCoachPresenter? aiCoach;

  @override
  State<HubCoachLine> createState() => _HubCoachLineState();
}

class _HubCoachLineState extends State<HubCoachLine> {
  static const _neutralFallback =
      'Small, consistent choices are how you level up.';

  @override
  void initState() {
    super.initState();
    // Kick the Insight Engine & Financial Summary refresh off the build path.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final insights = widget.insights;
      if (insights != null) {
        insights.refresh();
        insights.generateDailyBriefIfDue();
      }
      widget.financialAnalysis?.generateDueSummariesIfNeeded();
    });
  }

  void _openAnalysis({SummaryCadence? cadence, String? periodKey}) {
    final fa = widget.financialAnalysis;
    if (fa == null) {
      _openLegacyBrief();
      return;
    }
    final target = cadence != null && periodKey != null
        ? '${cadence.name}:$periodKey'
        : fa.hubHeadlineAnalysis?.storageKey;
    if (target != null) fa.markRead(target);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AiAnalysisScreen(
          presenter: fa,
          aiCoachPresenter: widget.aiCoach,
          initialCadence: cadence,
          initialPeriodKey: periodKey,
        ),
      ),
    );
  }

  void _openLegacyBrief() {
    final insights = widget.insights;
    if (insights == null) return;
    DailyBriefSheet.show(context, insights: insights);
    insights.markRead();
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      if (widget.financialAnalysis != null) widget.financialAnalysis!,
      if (widget.insights != null) widget.insights!,
      if (widget.nutrition != null) widget.nutrition!,
      if (widget.treasury != null) widget.treasury!,
    ];
    if (listenables.isEmpty) return _content(context);
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) => _content(context),
    );
  }

  Widget _content(BuildContext context) {
    final headline = widget.financialAnalysis?.hubHeadlineAnalysis;
    if (headline != null) {
      return _buildFinancialBriefCard(context, headline);
    }
    return _buildLegacyLine(context);
  }

  Widget _buildFinancialBriefCard(
    BuildContext context,
    AiFinancialAnalysis analysis,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = context.appColors;

    final tint = switch (analysis.narrative.sentiment) {
      AnalysisSentiment.positive => c.move,
      AnalysisSentiment.neutral => cs.primary,
      AnalysisSentiment.caution => c.gold,
      AnalysisSentiment.alert => cs.error,
    };

    final deltaPct = analysis.facts.spentDeltaPct;
    final hasDelta = analysis.facts.hasPriorPeriodData && deltaPct != null;
    final deltaLabel = hasDelta
        ? '${deltaPct > 0 ? '↑' : '↓'} ${deltaPct.abs().round()}%'
        : null;

    final urgentInsight = widget.insights?.current;
    final showUrgent =
        urgentInsight != null && urgentInsight.mood == InsightMood.urgent;
    final alsoReady = widget.financialAnalysis?.alsoReadyToday ?? const [];
    final hasUnread = analysis.isUnread || (widget.insights?.hasUnread == true);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openAnalysis(
          cadence: analysis.cadence,
          periodKey: analysis.periodKey,
        ),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          constraints: const BoxConstraints(minHeight: 44),
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tint.withValues(alpha: 0.24)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome, color: tint, size: 15),
                  const SizedBox(width: 6),
                  Text(
                    analysis.cadence.displayLabel.toUpperCase(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tint,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '· ${analysis.source.badgeLabel}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  if (hasUnread) ...[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                analysis.narrative.executiveSummary,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurface,
                  height: 1.42,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _MiniChip(
                    label:
                        '${formatPesoCompact(analysis.facts.totalSpent)} spent',
                    color: cs.onSurfaceVariant,
                  ),
                  _MiniChip(
                    label:
                        '${analysis.facts.spendingTxCount} ${analysis.facts.spendingTxCount == 1 ? 'txn' : 'txns'}',
                    color: cs.onSurfaceVariant,
                  ),
                  if (deltaPct != null && analysis.facts.hasPriorPeriodData)
                    _MiniChip(
                      label: deltaLabel!,
                      color: deltaPct > 5
                          ? cs.error
                          : deltaPct < -5
                              ? c.move
                              : cs.onSurfaceVariant,
                    ),
                  if (showUrgent)
                    _MiniChip(
                      icon: Icons.warning_amber_rounded,
                      label: urgentInsight.text,
                      color: cs.error,
                    ),
                ],
              ),
              if (alsoReady.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Also ready:',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    for (final other in alsoReady)
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => _openAnalysis(
                            cadence: other.cadence,
                            periodKey: other.periodKey,
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minWidth: 44,
                              minHeight: 44,
                            ),
                            child: Center(
                              widthFactor: 1.0,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  other.cadence.shortLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: cs.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLegacyLine(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = context.appColors;

    final insights = widget.insights;
    final current = insights?.current;

    final HubCoachMood mood;
    if (current != null) {
      mood = switch (current.mood) {
        InsightMood.urgent => HubCoachMood.urgent,
        InsightMood.positive => HubCoachMood.positive,
        InsightMood.neutral => HubCoachMood.neutral,
      };
    } else {
      final n = widget.nutrition;
      mood = resolveHubCoachMood(
        overGoal: n != null &&
            n.todayCalories > 0 &&
            n.todayCalories > n.effectiveGoal,
        billImminent: widget.treasury?.hasBillImminent == true,
        goalsMet: n?.isCalorieGoalMet == true,
      );
    }

    final (tint, icon) = switch (mood) {
      HubCoachMood.urgent => (cs.error, Icons.warning_amber_rounded),
      HubCoachMood.positive => (c.move, Icons.auto_awesome),
      HubCoachMood.neutral => (c.fast, Icons.tips_and_updates_outlined),
    };

    final text = current?.text ?? _neutralFallback;
    final hasUnread = insights?.hasUnread == true;
    final tappable = insights != null || widget.financialAnalysis != null;

    final content = Container(
      padding: const EdgeInsets.all(12),
      constraints: const BoxConstraints(minHeight: 44),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tint.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Icon(icon, color: tint, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
            ),
          ),
          if (hasUnread) ...[
            const SizedBox(width: 10),
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: cs.primary,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    );

    if (!tappable) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: widget.financialAnalysis != null
            ? () => _openAnalysis()
            : _openLegacyBrief,
        borderRadius: BorderRadius.circular(14),
        child: content,
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip({
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
