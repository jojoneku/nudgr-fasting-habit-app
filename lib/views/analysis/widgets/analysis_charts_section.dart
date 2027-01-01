import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../app_colors.dart';
import '../../../models/ai_financial_analysis.dart';
import '../../../utils/app_spacing.dart';
import '../../../utils/finance_format.dart';
import '../../widgets/system/system.dart';

/// Deterministic KPI grid, trend chart, and category breakdown powered strictly
/// by [FinancialPeriodFacts] (zero LLM-generated figures).
class AnalysisChartsSection extends StatelessWidget {
  const AnalysisChartsSection({
    super.key,
    required this.facts,
  });

  final FinancialPeriodFacts facts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = context.appColors;

    final deltaPct = facts.spentDeltaPct;
    final deltaBadge = (facts.hasPriorPeriodData && deltaPct != null)
        ? '${deltaPct > 0 ? '↑' : '↓'} ${deltaPct.abs().round()}% ${facts.comparisonLabel}'
        : null;
    final deltaColor = deltaPct == null
        ? cs.onSurfaceVariant
        : deltaPct > 5
            ? cs.error
            : deltaPct < -5
                ? c.move
                : cs.onSurfaceVariant;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 2×2 KPI metric strip
        Row(
          children: [
            Expanded(
              child: _KpiTile(
                label: 'Spent',
                value: formatPesoCompact(facts.totalSpent),
                subtitle: deltaBadge,
                subtitleColor: deltaColor,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: _KpiTile(
                label: 'Income',
                value: formatPesoCompact(facts.totalIncome),
                subtitle: facts.incomeTxCount > 0
                    ? '${facts.incomeTxCount} ${facts.incomeTxCount == 1 ? 'inflow' : 'inflows'}'
                    : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: _KpiTile(
                label: 'Net Cash Flow',
                value: formatPesoCompactMinus(facts.netCashFlow),
                valueColor: facts.netCashFlow >= 0 ? c.move : cs.error,
                subtitle: facts.savingsRatePct != null
                    ? '${facts.savingsRatePct!.round()}% saved'
                    : null,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: _KpiTile(
                label: 'Transactions',
                value: '${facts.spendingTxCount}',
                subtitle: facts.totalDays > 1
                    ? '${facts.activeDays}/${facts.totalDays} active days'
                    : null,
              ),
            ),
          ],
        ),
        if (facts.chartSeries.isNotEmpty && !facts.isQuietPeriod) ...[
          const SizedBox(height: AppSpacing.md),
          AppSection(
            title: _chartTitle(facts.cadence),
            child: AppCard(
              padding: const EdgeInsets.fromLTRB(12, 16, 16, 10),
              child: SizedBox(
                height: 190,
                child: _TrendBarChart(facts: facts),
              ),
            ),
          ),
        ],
        if (facts.categories.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          AppSection(
            title: 'Top Categories',
            child: AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: _CategoryBreakdown(categories: facts.categories),
            ),
          ),
        ],
      ],
    );
  }

  static String _chartTitle(SummaryCadence cadence) => switch (cadence) {
        SummaryCadence.daily => 'Spend vs 7-Day Average',
        SummaryCadence.weekly => 'Daily Spending',
        SummaryCadence.monthly => 'Weekly Cash Flow',
        SummaryCadence.quarterly => 'Income vs Expenses',
        SummaryCadence.yearly => 'Monthly Trend',
      };
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    this.subtitle,
    this.valueColor,
    this.subtitleColor,
  });

  final String label;
  final String value;
  final String? subtitle;
  final Color? valueColor;
  final Color? subtitleColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: valueColor ?? cs.onSurface,
              ),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: subtitleColor ?? cs.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TrendBarChart extends StatelessWidget {
  const _TrendBarChart({required this.facts});

  final FinancialPeriodFacts facts;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = context.appColors;
    final series = facts.chartSeries;
    final showIncome = facts.cadence == SummaryCadence.quarterly ||
        facts.cadence == SummaryCadence.yearly;

    final maxVal = series.fold<double>(0, (m, p) {
      final top = showIncome ? math.max(p.spent, p.income) : p.spent;
      return math.max(m, top);
    });
    final maxY = maxVal <= 0 ? 100.0 : maxVal * 1.2;

    return BarChart(
      BarChartData(
        maxY: maxY,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: maxY / 3,
          getDrawingHorizontalLine: (_) => FlLine(
            color: cs.outlineVariant.withValues(alpha: 0.4),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => cs.surfaceContainerHighest,
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              final label = series[group.x.toInt()].label;
              final kind =
                  showIncome ? (rodIndex == 0 ? 'In' : 'Out') : 'Spent';
              return BarTooltipItem(
                '$label\n$kind: ${formatPesoCompact(rod.toY)}',
                TextStyle(
                  color: cs.onSurface,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              );
            },
          ),
        ),
        titlesData: FlTitlesData(
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              interval: maxY / 2,
              getTitlesWidget: (value, meta) {
                if (value == 0) return const SizedBox.shrink();
                return Text(
                  formatPesoCompact(value),
                  style: TextStyle(
                    fontSize: 10,
                    color: cs.onSurfaceVariant,
                  ),
                );
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                final i = value.toInt();
                if (i < 0 || i >= series.length) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    series[i].label,
                    style: TextStyle(
                      fontSize: 10,
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < series.length; i++)
            BarChartGroupData(
              x: i,
              barsSpace: 3,
              barRods: showIncome
                  ? [
                      BarChartRodData(
                        toY: series[i].income,
                        width: series.length > 8 ? 6 : 12,
                        color: c.move,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(4),
                        ),
                      ),
                      BarChartRodData(
                        toY: series[i].spent,
                        width: series.length > 8 ? 6 : 12,
                        color: cs.primary,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(4),
                        ),
                      ),
                    ]
                  : [
                      BarChartRodData(
                        toY: series[i].spent,
                        width: series.length <= 2 ? 28 : 16,
                        color: i == 1 && facts.cadence == SummaryCadence.daily
                            ? cs.outline
                            : cs.primary,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(6),
                        ),
                      ),
                    ],
            ),
        ],
      ),
    );
  }
}

class _CategoryBreakdown extends StatelessWidget {
  const _CategoryBreakdown({required this.categories});

  final List<CategoryFact> categories;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = context.appColors;
    final palette = <Color>[
      cs.primary,
      c.move,
      c.gold,
      c.fast,
      cs.tertiary,
      cs.error,
    ];

    final shown = categories.take(5).toList();
    return Column(
      children: [
        SizedBox(
          height: 150,
          child: PieChart(
            PieChartData(
              sectionsSpace: 2,
              centerSpaceRadius: 36,
              sections: [
                for (var i = 0; i < shown.length; i++)
                  PieChartSectionData(
                    value: math.max(shown[i].amount, 0.01),
                    color: palette[i % palette.length],
                    radius: 26,
                    title: shown[i].sharePct >= 10
                        ? '${shown[i].sharePct.round()}%'
                        : '',
                    titleStyle: TextStyle(
                      color: cs.onPrimary,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        for (var i = 0; i < shown.length; i++) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: palette[i % palette.length],
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    shown[i].name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${shown[i].sharePct.round()}%',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  formatPesoCompact(shown[i].amount),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (shown[i].budgetUsedPct != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: LinearProgressIndicator(
                value: (shown[i].budgetUsedPct! / 100).clamp(0.0, 1.0),
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
                backgroundColor: cs.surfaceContainerHighest,
                color: shown[i].budgetUsedPct! > 100
                    ? cs.error
                    : palette[i % palette.length],
              ),
            ),
        ],
      ],
    );
  }
}
