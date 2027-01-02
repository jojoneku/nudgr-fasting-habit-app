import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../models/finance/financial_account.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/account_meter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/category_colors.dart';
import '../../../../utils/finance_format.dart';
import '../../../treasury/shared/account_badge_widget.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Goals & Savings progress meters.
class GoalsSavingsHubCard extends StatelessWidget {
  const GoalsSavingsHubCard({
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
        final goals = treasury.goalAndSavingsAccounts;
        final totalSaved = goals.fold(0.0, (sum, a) => sum + a.balance);

        if (isCompact) {
          return FinanceCompactTile(
            icon: Icons.savings_outlined,
            accentColor: c.move,
            title: 'Goals & Savings',
            subtitle: goals.isEmpty
                ? 'No goals yet'
                : '${goals.length} active ${goals.length == 1 ? 'account' : 'accounts'}',
            trailingValue: formatPesoCompact(totalSaved),
            onTap: onNavigate,
          );
        }

        final visible = goals.take(3).toList();
        return AppCard(
          onTap: onNavigate,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          header: HubCardHeader(
            icon: Icons.savings_outlined,
            title: 'Goals & Savings',
            accentColor: c.move,
            isActive: goals.isNotEmpty,
          ),
          child: visible.isEmpty
              ? Text(
                  'Create a savings account or goal to track progress here.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: cs.onSurfaceVariant),
                )
              : Column(
                  children: [
                    for (var i = 0; i < visible.length; i++) ...[
                      _GoalRow(account: visible[i], paletteIndex: i),
                      if (i < visible.length - 1) const SizedBox(height: 10),
                    ],
                  ],
                ),
        );
      },
    );
  }
}

class _GoalRow extends StatelessWidget {
  const _GoalRow({required this.account, required this.paletteIndex});

  final FinancialAccount account;
  final int paletteIndex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final color = resolveSliceColor(
      account.colorHex,
      paletteIndex,
      brightness: theme.brightness,
    );
    final progress = goalMeterFraction(account);
    final funded = account.goalStage == GoalStage.funded;

    return Row(
      children: [
        AccountBadge.of(account, size: 30, accent: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      account.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (funded)
                    Icon(Icons.check_circle,
                        size: 16, color: context.appColors.success)
                  else
                    Text(
                      account.goalTarget != null
                          ? '${(progress * 100).round()}%'
                          : formatPesoCompact(account.balance),
                      style: AppTextStyles.numeric(
                        fontSize: 12,
                        weight: FontWeight.w700,
                      ).copyWith(color: color),
                    ),
                ],
              ),
              if (account.goalTarget != null) ...[
                const SizedBox(height: 4),
                AppLinearProgress(
                  value: progress,
                  color: color,
                  backgroundColor: color.withValues(alpha: 0.14),
                  height: 5,
                ),
                const SizedBox(height: 2),
                Text(
                  '${formatPesoCompact(account.balance)} / ${formatPesoCompact(account.goalTarget!)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 10.5,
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
