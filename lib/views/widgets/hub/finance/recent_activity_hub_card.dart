import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../app_colors.dart';
import '../../../../models/finance/finance_category.dart';
import '../../../../models/finance/transaction_record.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/category_colors.dart';
import '../../../../utils/finance_format.dart';
import '../../../treasury/shared/category_badge_widget.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Latest 4 transactions feed with quick + Log action.
class RecentActivityHubCard extends StatelessWidget {
  const RecentActivityHubCard({
    super.key,
    required this.treasury,
    required this.onNavigate,
    this.onAddTransaction,
    this.isCompact = false,
  });

  final TreasuryDashboardPresenter treasury;
  final VoidCallback onNavigate;
  final VoidCallback? onAddTransaction;
  final bool isCompact;

  static final DateFormat _shortDate = DateFormat('MMM d');

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: treasury,
      builder: (context, _) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final c = context.appColors;
        final txns = treasury.recentTransactions(limit: 4);

        if (isCompact) {
          final latest = txns.firstOrNull;
          final subtitle = latest == null
              ? 'No transactions yet'
              : (latest.description.isNotEmpty
                  ? latest.description
                  : (treasury.categoryById(latest.categoryId)?.name ??
                      'Transaction'));
          return FinanceCompactTile(
            icon: Icons.history_rounded,
            accentColor: c.food,
            title: 'Recent Activity',
            subtitle: subtitle,
            trailingValue: latest == null ? null : _signedAmount(latest),
            trailingColor: latest == null ? null : _amountColor(latest, cs, c),
            onTap: onNavigate,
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
              Row(
                children: [
                  Expanded(
                    child: AppPressable(
                      onTap: onNavigate,
                      child: HubCardHeader(
                        icon: Icons.history_rounded,
                        title: 'Recent Activity',
                        accentColor: c.food,
                        isActive: txns.isNotEmpty,
                      ),
                    ),
                  ),
                  if (onAddTransaction != null)
                    SizedBox(
                      height: 36,
                      child: TextButton.icon(
                        onPressed: onAddTransaction,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(44, 36),
                        ),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Log'),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              if (txns.isEmpty)
                Text(
                  'No transactions logged yet.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: cs.onSurfaceVariant),
                )
              else
                for (var i = 0; i < txns.length; i++) ...[
                  _TxnRow(
                    txn: txns[i],
                    category: treasury.categoryById(txns[i].categoryId),
                    accountName:
                        treasury.accountById(txns[i].accountId)?.name ?? '',
                    index: i,
                  ),
                  if (i < txns.length - 1) const SizedBox(height: 8),
                ],
            ],
          ),
        );
      },
    );
  }

  static String _signedAmount(TransactionRecord t) => switch (t.type) {
        TransactionType.inflow => '+${formatPesoCompact(t.amount)}',
        TransactionType.outflow => '−${formatPesoCompact(t.amount)}',
        TransactionType.transfer => formatPesoCompact(t.amount),
      };

  static Color _amountColor(
    TransactionRecord t,
    ColorScheme cs,
    AppThemeExtension c,
  ) =>
      switch (t.type) {
        TransactionType.inflow => c.move,
        TransactionType.outflow => cs.onSurface,
        TransactionType.transfer => cs.onSurfaceVariant,
      };
}

class _TxnRow extends StatelessWidget {
  const _TxnRow({
    required this.txn,
    required this.category,
    required this.accountName,
    required this.index,
  });

  final TransactionRecord txn;
  final FinanceCategory? category;
  final String accountName;
  final int index;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = context.appColors;
    final color = resolveSliceColor(
      category?.colorHex ?? '#FFFFFF',
      index,
      brightness: theme.brightness,
    );
    final label = txn.description.isNotEmpty
        ? txn.description
        : (category?.name ?? 'Transaction');
    final dateLabel = RecentActivityHubCard._shortDate.format(txn.date);
    final subline =
        accountName.isNotEmpty ? '$accountName · $dateLabel' : dateLabel;

    return Row(
      children: [
        CategoryBadge(
          iconKey: category?.icon,
          name: category?.name ?? label,
          type: category?.type ??
              (txn.type == TransactionType.inflow
                  ? CategoryType.income
                  : (txn.type == TransactionType.transfer
                      ? CategoryType.transfer
                      : CategoryType.expense)),
          color: color,
          size: 32,
          iconSize: 15,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(
                subline,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          RecentActivityHubCard._signedAmount(txn),
          style: AppTextStyles.numeric(fontSize: 12.5, weight: FontWeight.w700)
              .copyWith(color: RecentActivityHubCard._amountColor(txn, cs, c)),
        ),
      ],
    );
  }
}
