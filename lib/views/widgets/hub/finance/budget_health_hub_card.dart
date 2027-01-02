import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/finance_format.dart';
import '../../../treasury/shared/budget_status_color.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Budget Health overview with total progress and top group meters.
class BudgetHealthHubCard extends StatelessWidget {
  const BudgetHealthHubCard({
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
        final total = treasury.budgetHealthExpenseTotal;
        final statusColor = budgetStatusColor(context, total.status);

        if (isCompact) {
          final subtitle =
              treasury.hasBudget ? total.statusLabel : 'No budgets set yet';
          return FinanceCompactTile(
            icon: Icons.pie_chart_outline_rounded,
            accentColor: statusColor,
            title: 'Budget Health',
            subtitle: subtitle,
            trailingValue: treasury.hasBudget ? total.percentLabel : '—',
            trailingColor:
                treasury.hasBudget ? statusColor : cs.onSurfaceVariant,
            onTap: onNavigate,
          );
        }

        final rows =
            treasury.budgetHealthRows(includeSavings: false).take(3).toList();

        return AppCard(
          onTap: onNavigate,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          header: HubCardHeader(
            icon: Icons.pie_chart_outline_rounded,
            title: 'Budget Health',
            accentColor: statusColor,
            isActive: treasury.hasBudget,
          ),
          child: !treasury.hasBudget
              ? Text(
                  'Set a monthly budget in Treasury to track spending pace.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: cs.onSurfaceVariant),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _BudgetRow(row: total, isTotal: true),
                    if (rows.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Divider(
                        height: 1,
                        color: cs.outlineVariant.withValues(alpha: 0.4),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      for (var i = 0; i < rows.length; i++) ...[
                        _BudgetRow(row: rows[i], isTotal: false),
                        if (i < rows.length - 1) const SizedBox(height: 8),
                      ],
                    ],
                  ],
                ),
        );
      },
    );
  }
}

class _BudgetRow extends StatelessWidget {
  const _BudgetRow({required this.row, required this.isTotal});

  final BudgetHealthRow row;
  final bool isTotal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final color = budgetStatusColor(context, row.status);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                row.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (isTotal
                        ? theme.textTheme.bodyMedium
                        : theme.textTheme.bodySmall)
                    ?.copyWith(
                  fontWeight: isTotal ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            Text(
              row.percentLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '${formatPesoCompact(row.spent)} / ${formatPesoCompact(row.allocated)}',
              style:
                  AppTextStyles.numeric(fontSize: 11, weight: FontWeight.w600)
                      .copyWith(color: context.appColors.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 4),
        AppLinearProgress(
          value: row.progress,
          color: color,
          backgroundColor: cs.surfaceContainerHighest,
          height: isTotal ? 6 : 4,
        ),
      ],
    );
  }
}
