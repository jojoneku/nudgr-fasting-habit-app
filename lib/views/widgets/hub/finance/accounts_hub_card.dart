import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/account_category_label.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/finance_format.dart';
import '../../../treasury/shared/account_badge_widget.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Liquid accounts snapshot showing total liquid cash and balances.
class AccountsHubCard extends StatelessWidget {
  const AccountsHubCard({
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
        final liquid = treasury.liquidAccounts;

        if (isCompact) {
          return FinanceCompactTile(
            icon: Icons.wallet_outlined,
            accentColor: c.fast,
            title: 'Accounts & Cash',
            subtitle:
                '${liquid.length} liquid ${liquid.length == 1 ? 'account' : 'accounts'}',
            trailingValue: formatPesoCompactMinus(treasury.totalLiquidCash),
            onTap: onNavigate,
          );
        }

        final yours = treasury.yoursByAccountId;
        final sublines = treasury.dashboardAccountSublines;
        final overdrawn = treasury.overdrawnAccountIds;
        final visible = liquid.take(4).toList();

        return AppCard(
          onTap: onNavigate,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          header: HubCardHeader(
            icon: Icons.wallet_outlined,
            title: 'Accounts & Cash',
            accentColor: c.fast,
            isActive: liquid.isNotEmpty,
          ),
          child: liquid.isEmpty
              ? Text(
                  'No active liquid accounts yet.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: cs.onSurfaceVariant),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TOTAL LIQUID CASH',
                      style: AppTextStyles.labelSmall.copyWith(
                        color: cs.onSurfaceVariant,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatPesoMinus(treasury.totalLiquidCash),
                      style: AppTextStyles.numeric(
                        fontSize: 20,
                        weight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    for (var i = 0; i < visible.length; i++) ...[
                      Row(
                        children: [
                          AccountBadge.of(visible[i], size: 30),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  visible[i].name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  sublines[visible[i].id] ??
                                      visible[i].category.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: overdrawn.contains(visible[i].id)
                                        ? c.bills
                                        : c.textMuted,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatPesoMinus(
                              yours[visible[i].id] ?? visible[i].balance,
                            ),
                            style: AppTextStyles.numeric(
                              fontSize: 12.5,
                              weight: FontWeight.w700,
                            ).copyWith(
                              color: overdrawn.contains(visible[i].id)
                                  ? c.bills
                                  : cs.onSurface,
                            ),
                          ),
                        ],
                      ),
                      if (i < visible.length - 1) const SizedBox(height: 8),
                    ],
                    if (liquid.length > visible.length) ...[
                      const SizedBox(height: 6),
                      Text(
                        '+${liquid.length - visible.length} more accounts',
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}
