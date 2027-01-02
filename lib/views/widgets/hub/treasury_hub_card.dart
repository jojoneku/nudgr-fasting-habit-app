import 'package:flutter/material.dart';
import '../../../models/finance/bill.dart';
import '../../../presenters/bills_receivables_presenter.dart';
import '../../../presenters/treasury_dashboard_presenter.dart';
import '../system/system.dart';
import '../../../app_colors.dart';
import '../../../utils/app_spacing.dart';
import '../../../utils/app_text_styles.dart';
import '../../../utils/finance_format.dart';
import 'finance/finance_hub_actions.dart';
import 'hub_card_header.dart';

class TreasuryHubCard extends StatelessWidget {
  const TreasuryHubCard({
    super.key,
    required this.treasury,
    required this.onNavigate,
    this.bills,
    this.isCompact = false,
  });

  final TreasuryDashboardPresenter treasury;
  final VoidCallback onNavigate;
  final bool isCompact;

  /// When provided, upcoming bills expose a Pay action (gated behind a confirm
  /// sheet — never a silent money mutation).
  final BillsReceivablesPresenter? bills;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: treasury,
      builder: (context, _) {
        final theme = Theme.of(context);
        final isActive = treasury.hasBillImminent;

        if (isCompact) {
          final nw = treasury.netWorth;
          final billsCount = treasury.upcomingBills.length;
          final subtitle = billsCount > 0
              ? '$billsCount upcoming'
              : 'Net worth ${formatPeso(nw)}';
          return AppCard(
            onTap: onNavigate,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: context.appColors.gold.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.account_balance_outlined,
                      size: 18, color: context.appColors.gold),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Finance',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  formatPeso(treasury.forecastedNetBalance),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right,
                    size: 18, color: theme.colorScheme.onSurfaceVariant),
              ],
            ),
          );
        }

        // The header + overview navigate into the module; the bill list (with
        // Pay actions) must NOT, so we wrap only the top region in the tap
        // target instead of the whole AppCard.
        return AppCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppPressable(
                onTap: onNavigate,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HubCardHeader(
                      icon: isActive
                          ? Icons.account_balance
                          : Icons.account_balance_outlined,
                      title: 'Finance',
                      accentColor: context.appColors.gold,
                      isActive: isActive,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _FinanceHero(treasury: treasury),
                    const SizedBox(height: AppSpacing.md),
                    _CashflowBars(treasury: treasury),
                  ],
                ),
              ),
              if (treasury.upcomingBills.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                _UpcomingBills(treasury: treasury, bills: bills),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Hero metric: the forecasted ending cash balance (liquid − set-asides −
/// bills − remaining budget), with a net-worth variant in the last days of the
/// month. A savings-rate chip sits alongside.
class _FinanceHero extends StatelessWidget {
  const _FinanceHero({required this.treasury});
  final TreasuryDashboardPresenter treasury;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;

    final now = DateTime.now();
    final daysInMonth = DateUtils.getDaysInMonth(now.year, now.month);
    final monthEnd = now.day >= daysInMonth - 2;

    final value = monthEnd ? treasury.netWorth : treasury.forecastedNetBalance;
    final label = monthEnd ? 'NET WORTH' : 'FORECASTED ENDING BALANCE';
    final sr = treasury.savingsRate;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTextStyles.labelSmall.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                formatPeso(value),
                style: AppTextStyles.numeric(
                        fontSize: 24, weight: FontWeight.w800)
                    .copyWith(
                        color: value >= 0 ? c.fast : theme.colorScheme.error),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (sr != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: c.move.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${formatPercent(sr)} saved',
                  style: AppTextStyles.labelSmall
                      .copyWith(color: c.move, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// In/out cashflow for the month as two proportional bars.
class _CashflowBars extends StatelessWidget {
  const _CashflowBars({required this.treasury});
  final TreasuryDashboardPresenter treasury;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inflow = treasury.monthTotalInflow;
    final outflow = treasury.monthTotalOutflow;
    final max = [inflow, outflow, 1.0].reduce((a, b) => a > b ? a : b);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: AppLinearProgress(
            value: inflow / max,
            label: 'In',
            valueText: formatPesoCompact(inflow),
            color: context.appColors.move,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: AppLinearProgress(
            value: outflow / max,
            label: 'Out',
            valueText: formatPesoCompact(outflow),
            color: theme.colorScheme.error,
          ),
        ),
      ],
    );
  }
}

/// Upcoming unpaid bills for the month with a day countdown + Pay action. Sits
/// outside the navigation tap target so per-bill actions don't push a screen.
class _UpcomingBills extends StatelessWidget {
  const _UpcomingBills({required this.treasury, this.bills});
  final TreasuryDashboardPresenter treasury;
  final BillsReceivablesPresenter? bills;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final upcoming = treasury.upcomingBills.take(3).toList();
    if (upcoming.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'COMING UP',
          style: AppTextStyles.labelSmall.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        for (final bill in upcoming)
          _BillRow(
            bill: bill,
            overdue: treasury.isBillOverdue(bill),
            onPay: bills == null
                ? null
                : () => showHubPayBillSheet(context, bills!, bill),
          ),
      ],
    );
  }
}

class _BillRow extends StatelessWidget {
  const _BillRow({required this.bill, required this.overdue, this.onPay});
  final Bill bill;
  final bool overdue;
  final VoidCallback? onPay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imminent = overdue || (bill.dueDay - DateTime.now().day) <= 1;
    final dot = imminent ? theme.colorScheme.error : context.appColors.bills;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(bill.name, style: AppTextStyles.bodySmall)),
          Text(
            hubBillDueLabel(bill.dueDay, overdue),
            style: AppTextStyles.labelSmall.copyWith(
              color: imminent
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            formatPeso(bill.amount),
            style:
                AppTextStyles.bodySmall.copyWith(fontWeight: FontWeight.w700),
          ),
          if (onPay != null) ...[
            const SizedBox(width: AppSpacing.xs),
            SizedBox(
              height: 32,
              child: TextButton(
                onPressed: onPay,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 32),
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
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
