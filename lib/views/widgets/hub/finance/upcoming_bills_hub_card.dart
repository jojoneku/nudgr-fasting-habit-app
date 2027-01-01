import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../models/finance/bill.dart';
import '../../../../presenters/bills_receivables_presenter.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/finance_format.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';
import 'finance_hub_actions.dart';

/// Hub widget: Dedicated Upcoming Bills countdown card with inline 1-tap Pay.
class UpcomingBillsHubCard extends StatelessWidget {
  const UpcomingBillsHubCard({
    super.key,
    required this.treasury,
    required this.onNavigate,
    this.bills,
    this.isCompact = false,
  });

  final TreasuryDashboardPresenter treasury;
  final BillsReceivablesPresenter? bills;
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
        final upcoming = treasury.upcomingBills;
        final isActive = treasury.hasBillImminent;

        if (isCompact) {
          final subtitle = upcoming.isEmpty
              ? 'All bills paid'
              : '${upcoming.length} upcoming${treasury.hasOverdueBills ? ' · overdue' : ''}';
          return FinanceCompactTile(
            icon: Icons.receipt_long_outlined,
            accentColor: treasury.hasOverdueBills ? cs.error : c.bills,
            title: 'Upcoming Bills',
            subtitle: subtitle,
            trailingValue: upcoming.isEmpty
                ? '₱0'
                : formatPesoCompact(treasury.upcomingBillsTotal),
            trailingColor: treasury.hasOverdueBills ? cs.error : cs.onSurface,
            onTap: onNavigate,
          );
        }

        final visible = upcoming.take(4).toList();
        return AppCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppPressable(
                onTap: onNavigate,
                child: Row(
                  children: [
                    Expanded(
                      child: HubCardHeader(
                        icon: isActive
                            ? Icons.receipt_long
                            : Icons.receipt_long_outlined,
                        title: 'Upcoming Bills',
                        accentColor: c.bills,
                        isActive: isActive,
                      ),
                    ),
                    if (upcoming.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      AppBadge(
                        text: formatPesoCompact(treasury.upcomingBillsTotal),
                        color: treasury.hasOverdueBills ? cs.error : c.bills,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (visible.isEmpty)
                Row(
                  children: [
                    Icon(Icons.check_circle_outline, size: 16, color: c.move),
                    const SizedBox(width: 6),
                    Text(
                      'All caught up for this month.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                )
              else
                for (var i = 0; i < visible.length; i++) ...[
                  _BillItemRow(
                    bill: visible[i],
                    overdue: treasury.isBillOverdue(visible[i]),
                    onPay: bills == null
                        ? null
                        : () => showHubPayBillSheet(
                              context,
                              bills!,
                              visible[i],
                            ),
                  ),
                  if (i < visible.length - 1) const SizedBox(height: 2),
                ],
              if (upcoming.length > visible.length) ...[
                const SizedBox(height: 4),
                Text(
                  '+${upcoming.length - visible.length} more unpaid',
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

class _BillItemRow extends StatelessWidget {
  const _BillItemRow({
    required this.bill,
    required this.overdue,
    this.onPay,
  });

  final Bill bill;
  final bool overdue;
  final VoidCallback? onPay;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final imminent = overdue || (bill.dueDay - DateTime.now().day) <= 1;
    final dotColor = imminent ? cs.error : context.appColors.bills;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              bill.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.bodySmall,
            ),
          ),
          Text(
            hubBillDueLabel(bill.dueDay, overdue),
            style: AppTextStyles.labelSmall.copyWith(
              color: imminent ? cs.error : cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            formatPesoCompact(bill.amount),
            style: AppTextStyles.numeric(fontSize: 12, weight: FontWeight.w700),
          ),
          if (onPay != null) ...[
            const SizedBox(width: 2),
            SizedBox(
              height: 32,
              child: TextButton(
                onPressed: onPay,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  foregroundColor: context.appColors.gold,
                ),
                child: const Text('Pay'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
