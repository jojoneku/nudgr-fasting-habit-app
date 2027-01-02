import 'package:flutter/material.dart';

import '../../models/ai_coach_context.dart';
import '../../models/ai_financial_analysis.dart';
import '../../presenters/ai_coach_presenter.dart';
import '../../presenters/financial_analysis_presenter.dart';
import '../../utils/app_spacing.dart';
import '../widgets/ai_chat_sheet.dart';
import '../widgets/system/system.dart';
import 'widgets/analysis_charts_section.dart';
import 'widgets/analysis_hero_card.dart';
import 'widgets/analysis_sections.dart';

/// Dedicated AI Analysis page reachable from the Hub brief card and the
/// Finance dashboard/app bar.
class AiAnalysisScreen extends StatefulWidget {
  const AiAnalysisScreen({
    super.key,
    required this.presenter,
    this.aiCoachPresenter,
    this.initialCadence,
    this.initialPeriodKey,
  });

  final FinancialAnalysisPresenter presenter;
  final AiCoachPresenter? aiCoachPresenter;
  final SummaryCadence? initialCadence;
  final String? initialPeriodKey;

  @override
  State<AiAnalysisScreen> createState() => _AiAnalysisScreenState();
}

class _AiAnalysisScreenState extends State<AiAnalysisScreen> {
  FinancialAnalysisPresenter get _p => widget.presenter;

  @override
  void initState() {
    super.initState();
    final cadence = widget.initialCadence;
    final periodKey = widget.initialPeriodKey;
    if (cadence != null && periodKey != null) {
      _p.selectPeriod(cadence, periodKey, notify: false);
    } else if (cadence != null) {
      _p.selectCadence(cadence, notify: false);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final selected = _p.selectedAnalysis;
      if (selected != null && selected.isUnread) {
        _p.markRead(selected.storageKey);
      } else if (selected == null && _p.isLoaded && !_p.isGenerating) {
        _p.generateDueSummariesIfNeeded();
      }
    });
  }

  void _openAskNudgy(AiFinancialAnalysis? analysis) {
    final coach = widget.aiCoachPresenter;
    if (coach == null) return;
    final prompt =
        analysis != null ? _p.buildAdvisorFollowUpPrompt(analysis) : null;
    AiChatSheet.show(
      context,
      presenter: coach,
      entryPoint: AiCoachEntryPoint.financeAdvisor,
      initialPrompt: prompt,
    );
  }

  Future<void> _regenerate({SummaryEnginePreference? overridePref}) async {
    await _p.generateForPeriod(
      _p.selectedCadence,
      _p.selectedPeriodKey,
      overridePreference: overridePref,
      force: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return ListenableBuilder(
      listenable: _p,
      builder: (context, _) {
        final analysis = _p.selectedAnalysis;
        return Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          appBar: AppBar(
            backgroundColor: theme.scaffoldBackgroundColor,
            title: const Text('AI Analysis'),
            actions: [
              PopupMenuButton<String>(
                tooltip: 'Analysis options',
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (value) {
                  if (value == 'regen_default') {
                    _regenerate();
                  } else if (value == 'regen_cloud') {
                    _regenerate(
                      overridePref: SummaryEnginePreference.cloudFirst,
                    );
                  } else if (value == 'regen_offline') {
                    _regenerate(
                      overridePref: SummaryEnginePreference.offlineOnly,
                    );
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'regen_default',
                    child: Text('Regenerate summary'),
                  ),
                  const PopupMenuItem(
                    value: 'regen_offline',
                    child: Text('Re-analyze on device'),
                  ),
                  if (_p.hasCloudAvailable)
                    const PopupMenuItem(
                      value: 'regen_cloud',
                      child: Text('Re-analyze with Cloud'),
                    ),
                ],
              ),
            ],
          ),
          bottomNavigationBar: _BottomActionBar(
            isGenerating: _p.isGenerating,
            hasCoach: widget.aiCoachPresenter != null,
            onAskNudgy: () => _openAskNudgy(analysis),
            onRegenerate: () => _regenerate(),
          ),
          body: Column(
            children: [
              _CadenceBar(
                selected: _p.selectedCadence,
                onSelected: (c) {
                  _p.selectCadence(c);
                  final cur = _p.selectedAnalysis;
                  if (cur != null && cur.isUnread) {
                    _p.markRead(cur.storageKey);
                  }
                },
              ),
              _PeriodStepper(
                label: _p.selectedPeriodLabel,
                canStepForward: _p.canStepForward,
                onBack: () => _p.stepPeriod(-1),
                onForward: () => _p.stepPeriod(1),
              ),
              if (_p.isGenerating)
                LinearProgressIndicator(
                  minHeight: 2,
                  color: cs.primary,
                  backgroundColor: cs.surfaceContainerHighest,
                ),
              Expanded(
                child: analysis == null
                    ? _EmptyPeriodView(
                        cadence: _p.selectedCadence,
                        periodLabel: _p.selectedPeriodLabel,
                        isGenerating: _p.isGenerating,
                        errorMessage: _p.lastError,
                        onGenerate: () => _regenerate(),
                      )
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: ListView(
                          key: ValueKey(analysis.storageKey),
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.sm,
                            AppSpacing.md,
                            AppSpacing.xl,
                          ),
                          children: [
                            AnalysisHeroCard(analysis: analysis),
                            const SizedBox(height: AppSpacing.md),
                            AnalysisChartsSection(facts: analysis.facts),
                            const SizedBox(height: AppSpacing.md),
                            AnalysisNarrativeSections(
                              narrative: analysis.narrative,
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CadenceBar extends StatelessWidget {
  const _CadenceBar({
    required this.selected,
    required this.onSelected,
  });

  final SummaryCadence selected;
  final ValueChanged<SummaryCadence> onSelected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          for (final cadence in SummaryCadence.values) ...[
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(cadence.shortLabel),
                selected: cadence == selected,
                onSelected: (_) => onSelected(cadence),
                selectedColor: cs.primary.withValues(alpha: 0.18),
                labelStyle: TextStyle(
                  color: cadence == selected ? cs.primary : cs.onSurfaceVariant,
                  fontWeight:
                      cadence == selected ? FontWeight.w700 : FontWeight.w500,
                ),
                materialTapTargetSize: MaterialTapTargetSize.padded,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PeriodStepper extends StatelessWidget {
  const _PeriodStepper({
    required this.label,
    required this.canStepForward,
    required this.onBack,
    required this.onForward,
  });

  final String label;
  final bool canStepForward;
  final VoidCallback onBack;
  final VoidCallback onForward;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      child: Row(
        children: [
          IconButton(
            onPressed: onBack,
            tooltip: 'Previous period',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          Expanded(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
          ),
          IconButton(
            onPressed: canStepForward ? onForward : null,
            tooltip: 'Next period',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    );
  }
}

class _EmptyPeriodView extends StatelessWidget {
  const _EmptyPeriodView({
    required this.cadence,
    required this.periodLabel,
    required this.isGenerating,
    required this.errorMessage,
    required this.onGenerate,
  });

  final SummaryCadence cadence;
  final String periodLabel;
  final bool isGenerating;
  final String? errorMessage;
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.insights_outlined,
              size: 44,
              color: cs.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'No ${cadence.shortLabel.toLowerCase()} analysis yet',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              errorMessage ??
                  'Generate a grounded financial review for $periodLabel.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: errorMessage != null ? cs.error : cs.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.lg),
            AppPrimaryButton(
              label: isGenerating ? 'Analyzing…' : 'Generate Analysis',
              isLoading: isGenerating,
              onPressed: isGenerating ? null : onGenerate,
            ),
          ],
        ),
      ),
    );
  }
}

class _BottomActionBar extends StatelessWidget {
  const _BottomActionBar({
    required this.isGenerating,
    required this.hasCoach,
    required this.onAskNudgy,
    required this.onRegenerate,
  });

  final bool isGenerating;
  final bool hasCoach;
  final VoidCallback onAskNudgy;
  final VoidCallback onRegenerate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm + 2,
            AppSpacing.md,
            AppSpacing.sm + 2,
          ),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: hasCoach ? onAskNudgy : onRegenerate,
                  icon: Icon(
                    hasCoach ? Icons.auto_awesome : Icons.refresh_rounded,
                    size: 18,
                  ),
                  label: Text(
                    hasCoach ? 'Ask Nudgy about this' : 'Refresh Analysis',
                  ),
                ),
              ),
              if (hasCoach) ...[
                const SizedBox(width: AppSpacing.sm),
                IconButton.filledTonal(
                  tooltip: 'Regenerate',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: isGenerating ? null : onRegenerate,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
