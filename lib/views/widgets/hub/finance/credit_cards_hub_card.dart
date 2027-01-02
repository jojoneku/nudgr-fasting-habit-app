import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../models/finance/financial_account.dart';
import '../../../../presenters/bills_receivables_presenter.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/finance_format.dart';
import '../../../treasury/shared/settle_sheet.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Credit & Cards utilization meters, due dates, and inline Pay.
class CreditCardsHubCard extends StatelessWidget {
  const CreditCardsHubCard({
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
        final cards = treasury.creditAccounts;

        if (isCompact) {
          final subtitle = cards.isEmpty
              ? 'No credit accounts'
              : '${cards.length} ${cards.length == 1 ? 'card' : 'cards'} · ${formatPesoCompact(treasury.totalCreditAvailable)} avail';
          return FinanceCompactTile(
            icon: Icons.credit_card_outlined,
            accentColor: cs.error,
            title: 'Credit & Cards',
            subtitle: subtitle,
            trailingValue: formatPesoCompact(treasury.totalCreditOwed),
            trailingColor:
                treasury.totalCreditOwed > 0 ? cs.error : cs.onSurface,
            onTap: onNavigate,
          );
        }

        final visible = cards.take(3).toList();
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HubCardHeader(
                      icon: Icons.credit_card_outlined,
                      title: 'Credit & Cards',
                      accentColor: cs.error,
                      isActive: treasury.totalCreditOwed > 0,
                    ),
                    if (cards.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        treasury.creditSummaryLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (visible.isEmpty)
                Text(
                  'No credit cards or BNPL accounts added yet.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: cs.onSurfaceVariant),
                )
              else
                for (var i = 0; i < visible.length; i++) ...[
                  _CardRow(
                    account: visible[i],
                    availableLabel: treasury.creditAvailableLabel(visible[i]),
                    nearLimit: treasury.creditNearLimit(visible[i]),
                    dueInfo: treasury.creditDueInfo(visible[i]),
                    canPay: bills != null && treasury.canPayCredit(visible[i]),
                    onPay: bills == null
                        ? null
                        : () => showCardPaymentSheet(
                              context,
                              card: visible[i],
                              presenter: bills!,
                            ),
                  ),
                  if (i < visible.length - 1) const SizedBox(height: 10),
                ],
            ],
          ),
        );
      },
    );
  }
}

class _CardRow extends StatelessWidget {
  const _CardRow({
    required this.account,
    required this.availableLabel,
    required this.nearLimit,
    required this.dueInfo,
    required this.canPay,
    this.onPay,
  });

  final FinancialAccount account;
  final String availableLabel;
  final bool nearLimit;
  final ({String label, bool imminent})? dueInfo;
  final bool canPay;
  final VoidCallback? onPay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final util = account.utilization;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                account.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              formatPesoCompactMinus(account.totalDebt),
              style: AppTextStyles.numeric(
                      fontSize: 13, weight: FontWeight.w700)
                  .copyWith(
                      color: account.totalDebt > 0 ? cs.error : cs.onSurface),
            ),
            if (canPay && onPay != null) ...[
              const SizedBox(width: 4),
              SizedBox(
                height: 30,
                child: TextButton(
                  onPressed: onPay,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    foregroundColor: context.appColors.gold,
                  ),
                  child: const Text('Pay'),
                ),
              ),
            ],
          ],
        ),
        if (util != null) ...[
          const SizedBox(height: 4),
          AppLinearProgress(
            value: util.clamp(0.0, 1.0),
            color: nearLimit ? cs.error : cs.primary,
            backgroundColor: cs.surfaceContainerHighest,
            height: 5,
          ),
          const SizedBox(height: 2),
          Text(
            availableLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ],
        if (dueInfo != null) ...[
          const SizedBox(height: 2),
          Text(
            dueInfo!.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: dueInfo!.imminent ? cs.error : cs.onSurfaceVariant,
              fontWeight: dueInfo!.imminent ? FontWeight.w600 : FontWeight.w400,
              fontSize: 11,
            ),
          ),
        ],
      ],
    );
  }
}
