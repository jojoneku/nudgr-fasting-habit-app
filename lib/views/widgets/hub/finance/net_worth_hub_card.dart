import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/finance_format.dart';
import '../../system/system.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Net Worth hero gradient card with MoM pill, mini cells, and
/// 6-month trend sparkline.
class NetWorthHubCard extends StatelessWidget {
  const NetWorthHubCard({
    super.key,
    required this.treasury,
    required this.onNavigate,
    this.isCompact = false,
  });

  final TreasuryDashboardPresenter treasury;
  final VoidCallback onNavigate;
  final bool isCompact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: treasury,
      builder: (context, _) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final c = context.appColors;

        if (isCompact) {
          final delta = treasury.netWorthMonthDelta;
          final subtitle = delta == null
              ? 'Total assets ${treasury.totalAssetsCompactLabel}'
              : '${delta >= 0 ? '+' : '−'}${formatPesoCompact(delta.abs())} this month';
          return FinanceCompactTile(
            icon: Icons.trending_up_rounded,
            accentColor: c.fast,
            title: 'Net Worth',
            subtitle: subtitle,
            trailingValue: formatPesoCompactMinus(treasury.netWorth),
            trailingColor: treasury.netWorth >= 0 ? cs.onSurface : cs.error,
            onTap: onNavigate,
          );
        }

        final isDark = theme.brightness == Brightness.dark;
        final blue = c.fast;
        final surface = cs.surface;
        Color blend(double alpha) =>
            Color.alphaBlend(blue.withValues(alpha: alpha), surface);

        final trend = treasury.netWorthTrend();
        final delta = treasury.netWorthMonthDelta;
        final pct = treasury.netWorthMonthDeltaPct;

        return AppPressable(
          onTap: onNavigate,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  blend(isDark ? 0.28 : 0.15),
                  blend(isDark ? 0.14 : 0.07),
                  surface,
                ],
                stops: const [0.0, 0.55, 1.0],
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: blue.withValues(alpha: isDark ? 0.34 : 0.22),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'NET WORTH',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: blue,
                        letterSpacing: 1.0,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    if (pct != null) _MomPill(pct: pct),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right,
                        size: 16, color: cs.onSurfaceVariant),
                  ],
                ),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatPesoMinus(treasury.netWorth),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                _DeltaLine(delta: delta),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: _MiniWell(
                        label: 'NET CASH FLOW',
                        value: treasury.monthNetCashFlowCompactLabel,
                        valueColor: treasury.monthNetCashFlowNegative
                            ? cs.error
                            : c.success,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _MiniWell(
                        label: 'TOTAL ASSETS',
                        value: treasury.totalAssetsCompactLabel,
                        valueColor: cs.onSurface,
                      ),
                    ),
                  ],
                ),
                if (trend.length >= 2) ...[
                  const SizedBox(height: AppSpacing.sm),
                  AppSparkline(
                    values: trend.map((p) => p.value).toList(),
                    color: blue,
                    height: 44,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MomPill extends StatelessWidget {
  const _MomPill({required this.pct});
  final double pct;

  @override
  Widget build(BuildContext context) {
    final up = pct >= 0;
    final color =
        up ? context.appColors.success : Theme.of(context).colorScheme.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            up ? Icons.trending_up_rounded : Icons.trending_down_rounded,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 3),
          Text(
            '${up ? '+' : ''}${(pct * 100).toStringAsFixed(1)}%',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}

class _DeltaLine extends StatelessWidget {
  const _DeltaLine({required this.delta});
  final double? delta;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = context.appColors.textMuted;
    if (delta == null) {
      return Text(
        'Tracking this month',
        style: theme.textTheme.bodySmall?.copyWith(color: muted),
      );
    }
    final up = delta! >= 0;
    final color = up ? context.appColors.success : theme.colorScheme.error;
    return Row(
      children: [
        Text(
          '${up ? '+' : '−'}${formatPeso(delta!.abs())}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          'this month',
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
      ],
    );
  }
}

class _MiniWell extends StatelessWidget {
  const _MiniWell({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: context.appColors.fast,
              letterSpacing: 0.6,
              fontWeight: FontWeight.w700,
              fontSize: 10,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: AppNumberDisplay(
              value: value,
              size: AppNumberSize.body,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
