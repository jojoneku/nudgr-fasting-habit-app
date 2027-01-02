import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../models/finance/finance_category.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/category_colors.dart';
import '../../../../utils/finance_format.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Animated donut chart of this month's top expense categories.
class CategoryBreakdownHubCard extends StatelessWidget {
  const CategoryBreakdownHubCard({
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
        final slices = treasury.categorySpendThisMonth.take(4).toList();
        final total = treasury.categorySpendThisMonthTotal;

        if (isCompact) {
          final subtitle = slices.isEmpty
              ? 'No expenses this month'
              : '${slices.first.$1.name} · ${(total > 0 ? (slices.first.$2 / total * 100).round() : 0)}%';
          return FinanceCompactTile(
            icon: Icons.donut_large_rounded,
            accentColor: context.appColors.weight,
            title: 'Expense Breakdown',
            subtitle: subtitle,
            trailingValue: formatPesoCompact(total),
            onTap: onNavigate,
          );
        }

        return AppCard(
          onTap: onNavigate,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          header: HubCardHeader(
            icon: Icons.donut_large_rounded,
            title: 'Expense Breakdown',
            accentColor: context.appColors.weight,
            isActive: slices.isNotEmpty,
          ),
          child: slices.isEmpty
              ? Text(
                  'No expenses logged this month yet.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: cs.onSurfaceVariant),
                )
              : Row(
                  children: [
                    _AnimatedDonut(slices: slices, total: total),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < slices.length; i++) ...[
                            _SliceLegendRow(
                              category: slices[i].$1,
                              amount: slices[i].$2,
                              percent: total > 0 ? slices[i].$2 / total : 0,
                              index: i,
                            ),
                            if (i < slices.length - 1)
                              const SizedBox(height: 6),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _AnimatedDonut extends StatelessWidget {
  const _AnimatedDonut({required this.slices, required this.total});

  final List<(FinanceCategory, double)> slices;
  final double total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final disable = MediaQuery.of(context).disableAnimations;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: disable ? 1.0 : 0.0, end: 1.0),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (context, progress, _) => SizedBox(
        width: 108,
        height: 108,
        child: CustomPaint(
          painter: _DonutPainter(
            slices: slices,
            total: total,
            progress: progress,
            textColor: cs.onSurface,
            mutedColor: cs.onSurfaceVariant,
            brightness: theme.brightness,
          ),
        ),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.slices,
    required this.total,
    required this.progress,
    required this.textColor,
    required this.mutedColor,
    required this.brightness,
  });

  final List<(FinanceCategory, double)> slices;
  final double total;
  final double progress;
  final Color textColor;
  final Color mutedColor;
  final Brightness brightness;

  static const double _gap = 0.05;
  static const double _stroke = 16.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (total <= 0 || slices.isEmpty) return;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - _stroke / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final sliceSum = slices.fold(0.0, (s, e) => s + e.$2);
    final remainder = math.max(0.0, total - sliceSum);
    final hasOther = remainder > 0.01;
    final denom = hasOther ? total : (sliceSum > 0 ? sliceSum : total);
    final arcCount = slices.length + (hasOther ? 1 : 0);
    var start = -math.pi / 2;
    final usable = (2 * math.pi - _gap * arcCount) * progress;

    for (var i = 0; i < slices.length; i++) {
      final (cat, amount) = slices[i];
      final sweep = (amount / denom) * usable;
      final color = resolveSliceColor(cat.colorHex, i, brightness: brightness);
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..strokeCap = StrokeCap.butt,
      );
      start += sweep + _gap;
    }

    if (hasOther) {
      final sweep = (remainder / denom) * usable;
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..color = mutedColor.withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..strokeCap = StrokeCap.butt,
      );
    }

    if (progress > 0.75) {
      final tp = TextPainter(
        text: TextSpan(
          text: formatPesoCompact(total),
          style: AppTextStyles.numeric(fontSize: 12, weight: FontWeight.w700)
              .copyWith(color: textColor),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, center - Offset(tp.width / 2, tp.height));

      final sub = TextPainter(
        text: TextSpan(
          text: 'spent',
          style: TextStyle(color: mutedColor, fontSize: 9, letterSpacing: 0.4),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      sub.paint(canvas, center - Offset(sub.width / 2, -2));
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.progress != progress ||
      old.total != total ||
      old.brightness != brightness ||
      old.slices.length != slices.length ||
      old.mutedColor != mutedColor;
}

class _SliceLegendRow extends StatelessWidget {
  const _SliceLegendRow({
    required this.category,
    required this.amount,
    required this.percent,
    required this.index,
  });

  final FinanceCategory category;
  final double amount;
  final double percent;
  final int index;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final color = resolveSliceColor(
      category.colorHex,
      index,
      brightness: theme.brightness,
    );

    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            category.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '${(percent * 100).round()}%',
          style: theme.textTheme.labelSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          formatPesoCompact(amount),
          style: AppTextStyles.numeric(fontSize: 11, weight: FontWeight.w600)
              .copyWith(color: cs.onSurface),
        ),
      ],
    );
  }
}
