import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../app_colors.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

enum _PulseMode { days7, days30, inOut }

/// Hub widget: Interactive daily spending bars (7D / 30D) or 6-month Income vs
/// Expense comparison bars.
class SpendingPulseHubCard extends StatefulWidget {
  const SpendingPulseHubCard({
    super.key,
    required this.treasury,
    required this.onNavigate,
    this.isCompact = false,
  });

  final TreasuryDashboardPresenter treasury;
  final VoidCallback onNavigate;
  final bool isCompact;

  @override
  State<SpendingPulseHubCard> createState() => _SpendingPulseHubCardState();
}

class _SpendingPulseHubCardState extends State<SpendingPulseHubCard> {
  _PulseMode _mode = _PulseMode.days7;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.treasury,
      builder: (context, _) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final t = widget.treasury;

        if (widget.isCompact) {
          final summary = t.spendingSummary(SpendRange.last7);
          return FinanceCompactTile(
            icon: Icons.bar_chart_rounded,
            accentColor: cs.primary,
            title: 'Spending (7D)',
            subtitle: 'Avg ${summary.avgDailyLabel}/day',
            trailingValue: summary.totalLabel,
            onTap: widget.onNavigate,
          );
        }

        return AppCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppPressable(
                onTap: widget.onNavigate,
                child: HubCardHeader(
                  icon: Icons.bar_chart_rounded,
                  title: 'Spending Pulse',
                  accentColor: cs.primary,
                  isActive: true,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              _ModeToggle(
                mode: _mode,
                onChanged: (m) => setState(() => _mode = m),
              ),
              const SizedBox(height: AppSpacing.md),
              if (_mode == _PulseMode.inOut)
                _InOutSection(summary: t.incomeExpenseTrendSummary())
              else
                _DailySpendSection(
                  summary: t.spendingSummary(
                    _mode == _PulseMode.days7
                        ? SpendRange.last7
                        : SpendRange.last30,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ModeToggle extends StatelessWidget {
  const _ModeToggle({required this.mode, required this.onChanged});

  final _PulseMode mode;
  final ValueChanged<_PulseMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const items = [
      (_PulseMode.days7, '7D'),
      (_PulseMode.days30, '30D'),
      (_PulseMode.inOut, 'In vs Out'),
    ];
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          for (final (value, label) in items)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  constraints: const BoxConstraints(minHeight: 36),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: value == mode ? cs.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          value == mode ? FontWeight.w700 : FontWeight.w600,
                      color: value == mode ? cs.onPrimary : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DailySpendSection extends StatelessWidget {
  const _DailySpendSection({required this.summary});
  final SpendingRangeSummary summary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = context.appColors;
    return Column(
      children: [
        SizedBox(
          height: 108,
          width: double.infinity,
          child: summary.hasData
              ? CustomPaint(
                  painter: _SpendBarsPainter(
                    days: summary.days,
                    peak: summary.peak,
                    primaryColor: cs.primary,
                    peakColor: c.bills,
                    mutedColor: cs.onSurfaceVariant,
                  ),
                )
              : Center(
                  child: Text(
                    'No spending in this range',
                    style: AppTextStyles.bodySmall
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: _StatItem(label: 'TOTAL', value: summary.totalLabel),
            ),
            Expanded(
              child: _StatItem(label: 'AVG/DAY', value: summary.avgDailyLabel),
            ),
            Expanded(
              child: _StatItem(
                label: 'PEAK',
                value: summary.peakAmountLabel,
                color: c.bills,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _InOutSection extends StatelessWidget {
  const _InOutSection({required this.summary});
  final IncomeExpenseTrendSummary summary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = context.appColors;
    return Column(
      children: [
        SizedBox(
          height: 108,
          width: double.infinity,
          child: summary.hasChart
              ? CustomPaint(
                  painter: _PairBarsPainter(
                    income: summary.incomeFractions,
                    expense: summary.expenseFractions,
                    labels: summary.labels,
                    incomeColor: c.move,
                    expenseColor: cs.error,
                    labelColor: cs.onSurfaceVariant,
                  ),
                )
              : Center(
                  child: Text(
                    summary.emptyText,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.bodySmall
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: _StatItem(
                label: 'AVG IN',
                value: summary.avgIncomeLabel,
                color: c.move,
              ),
            ),
            Expanded(
              child: _StatItem(
                label: 'AVG OUT',
                value: summary.avgExpenseLabel,
                color: cs.error,
              ),
            ),
            Expanded(
              child: _StatItem(
                label: 'AVG NET',
                value: summary.avgNetLabel,
                color: summary.avgNet < 0 ? cs.error : c.move,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({
    required this.label,
    required this.value,
    this.color,
  });

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: AppTextStyles.labelSmall.copyWith(
            color: cs.onSurfaceVariant,
            fontSize: 10,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: AppTextStyles.numeric(fontSize: 14, weight: FontWeight.w700)
                .copyWith(color: color ?? cs.onSurface),
          ),
        ),
      ],
    );
  }
}

class _SpendBarsPainter extends CustomPainter {
  const _SpendBarsPainter({
    required this.days,
    required this.peak,
    required this.primaryColor,
    required this.peakColor,
    required this.mutedColor,
  });

  final List<DailySpend> days;
  final double peak;
  final Color primaryColor;
  final Color peakColor;
  final Color mutedColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (days.isEmpty) return;
    final showLabels = days.length <= 10;
    final labelH = showLabels ? 18.0 : 4.0;
    final bottom = size.height - labelH;
    final barGap = days.length <= 10 ? 6.0 : 2.0;
    final barW = ((size.width - barGap * (days.length - 1)) / days.length)
        .clamp(2.0, 28.0);
    final totalW = barW * days.length + barGap * (days.length - 1);
    final offsetX = (size.width - totalW) / 2;
    final today = DateTime.now();

    final dayFmt = DateFormat('E');
    for (var i = 0; i < days.length; i++) {
      final d = days[i];
      final x = offsetX + i * (barW + barGap);
      final isToday = d.date.year == today.year &&
          d.date.month == today.month &&
          d.date.day == today.day;
      final isPeak = peak > 0 && d.amount == peak;

      // Track
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 4, barW, bottom - 4),
          const Radius.circular(3),
        ),
        Paint()..color = mutedColor.withValues(alpha: 0.08),
      );

      if (d.amount > 0 && peak > 0) {
        final h = math.max(4.0, (d.amount / peak) * (bottom - 6));
        final color = isToday
            ? primaryColor
            : (isPeak ? peakColor : primaryColor.withValues(alpha: 0.45));
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, bottom - h, barW, h),
            const Radius.circular(3),
          ),
          Paint()..color = color,
        );
      }

      if (showLabels) {
        final tp = TextPainter(
          text: TextSpan(
            text: dayFmt.format(d.date).substring(0, 1),
            style: TextStyle(
              color:
                  isToday ? primaryColor : mutedColor.withValues(alpha: 0.75),
              fontSize: 10,
              fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x + (barW - tp.width) / 2, bottom + 4));
      }
    }
  }

  @override
  bool shouldRepaint(_SpendBarsPainter old) =>
      old.peak != peak ||
      old.primaryColor != primaryColor ||
      !listEquals(old.days, days);
}

class _PairBarsPainter extends CustomPainter {
  const _PairBarsPainter({
    required this.income,
    required this.expense,
    required this.labels,
    required this.incomeColor,
    required this.expenseColor,
    required this.labelColor,
  });

  final List<double> income;
  final List<double> expense;
  final List<String> labels;
  final Color incomeColor;
  final Color expenseColor;
  final Color labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    final n = income.length;
    if (n == 0) return;
    const labelH = 18.0;
    final bottom = size.height - labelH;
    final h = bottom - 6;
    final groupW = size.width / n;
    final barW = (groupW * 0.28).clamp(3.0, 12.0);
    const gap = 3.0;

    for (var i = 0; i < n; i++) {
      final center = groupW * i + groupW / 2;
      final inH = h * income[i].clamp(0.0, 1.0);
      final outH = h * expense[i].clamp(0.0, 1.0);
      if (inH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(center - gap / 2 - barW, bottom - inH, barW, inH),
            const Radius.circular(3),
          ),
          Paint()..color = incomeColor,
        );
      }
      if (outH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(center + gap / 2, bottom - outH, barW, outH),
            const Radius.circular(3),
          ),
          Paint()..color = expenseColor,
        );
      }
      if (i < labels.length) {
        final tp = TextPainter(
          text: TextSpan(
            text: labels[i],
            style: TextStyle(
              color: labelColor.withValues(alpha: 0.75),
              fontSize: 10,
              fontWeight: FontWeight.w500,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(center - tp.width / 2, bottom + 4));
      }
    }
    canvas.drawLine(
      Offset(0, bottom),
      Offset(size.width, bottom),
      Paint()
        ..color = labelColor.withValues(alpha: 0.2)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_PairBarsPainter old) =>
      !listEquals(old.income, income) ||
      !listEquals(old.expense, expense) ||
      !listEquals(old.labels, labels);
}
