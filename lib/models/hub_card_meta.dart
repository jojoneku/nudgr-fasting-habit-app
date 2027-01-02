import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../presenters/hub_presenter.dart';

/// Pure presentation descriptor for a Hub card in the Customize Hub studio.
class HubCardMeta {
  const HubCardMeta({
    required this.type,
    required this.label,
    required this.description,
    required this.icon,
    required this.visualTag,
  });

  final HubCardType type;
  final String label;
  final String description;
  final IconData icon;
  final String visualTag;

  bool get isFinance => isFinanceHubCard(type);

  Color accentColor(BuildContext context) {
    final colors = context.appColors;
    final cs = Theme.of(context).colorScheme;
    return switch (type) {
      HubCardType.fasting => colors.fast,
      HubCardType.nutrition => colors.food,
      HubCardType.activity => colors.move,
      HubCardType.quests => cs.secondary,
      HubCardType.stats => cs.primary,
      HubCardType.weightLog => colors.weight,
      HubCardType.bodyMeasurements => colors.weight,
      HubCardType.treasury => colors.treasury,
      HubCardType.financeNetWorth => colors.fast,
      HubCardType.financeSpending => cs.primary,
      HubCardType.financeCategories => colors.weight,
      HubCardType.financeBudget => colors.move,
      HubCardType.financeBills => colors.bills,
      HubCardType.financeAccounts => colors.fast,
      HubCardType.financeCredit => cs.error,
      HubCardType.financeOutlook => colors.treasury,
      HubCardType.financeGoals => colors.move,
      HubCardType.financeRecentTxns => colors.food,
      HubCardType.financeCaptureInbox => colors.bills,
    };
  }
}

/// Returns the descriptor for [type].
HubCardMeta hubCardMetaOf(HubCardType type) => switch (type) {
      HubCardType.fasting => const HubCardMeta(
          type: HubCardType.fasting,
          label: 'Fasting Timer',
          description: 'Active fast countdown, metabolic phase & protocol.',
          icon: Icons.timer_outlined,
          visualTag: 'Ring',
        ),
      HubCardType.nutrition => const HubCardMeta(
          type: HubCardType.nutrition,
          label: 'Nutrition & Calories',
          description: 'Daily calorie progress bar and P / C / F macros.',
          icon: Icons.restaurant_outlined,
          visualTag: 'Bars',
        ),
      HubCardType.activity => const HubCardMeta(
          type: HubCardType.activity,
          label: 'Daily Activity',
          description: 'Step count, distance & daily movement goal.',
          icon: Icons.directions_run_outlined,
          visualTag: 'Progress',
        ),
      HubCardType.quests => const HubCardMeta(
          type: HubCardType.quests,
          label: 'Quests & Goals',
          description: 'Daily habits and urgent missions with quick check-off.',
          icon: Icons.assignment_outlined,
          visualTag: 'List',
        ),
      HubCardType.stats => const HubCardMeta(
          type: HubCardType.stats,
          label: 'Character Stats',
          description: 'Level, XP progress & RPG attribute summary.',
          icon: Icons.person_outlined,
          visualTag: 'Badge',
        ),
      HubCardType.weightLog => const HubCardMeta(
          type: HubCardType.weightLog,
          label: 'Weight & Body',
          description: 'Quick 2-up tile to log weight and measurements.',
          icon: Icons.monitor_weight_outlined,
          visualTag: 'Tile',
        ),
      HubCardType.bodyMeasurements => const HubCardMeta(
          type: HubCardType.bodyMeasurements,
          label: 'Body Measurements',
          description: 'Folded into Weight & Body tile.',
          icon: Icons.straighten_outlined,
          visualTag: 'Tile',
        ),
      HubCardType.treasury => const HubCardMeta(
          type: HubCardType.treasury,
          label: 'Finance Overview',
          description: 'All-in-one snapshot: forecast, cashflow & due bills.',
          icon: Icons.account_balance_outlined,
          visualTag: 'Summary',
        ),
      HubCardType.financeNetWorth => const HubCardMeta(
          type: HubCardType.financeNetWorth,
          label: 'Net Worth & Trend',
          description: 'Net worth hero, MoM momentum, cash flow & sparkline.',
          icon: Icons.trending_up_rounded,
          visualTag: 'Sparkline',
        ),
      HubCardType.financeSpending => const HubCardMeta(
          type: HubCardType.financeSpending,
          label: 'Spending Pulse',
          description: '7D / 30D daily bars & 6-month income vs expense.',
          icon: Icons.bar_chart_rounded,
          visualTag: 'Chart',
        ),
      HubCardType.financeCategories => const HubCardMeta(
          type: HubCardType.financeCategories,
          label: 'Expense Breakdown',
          description: 'Animated donut chart of top monthly categories.',
          icon: Icons.donut_large_rounded,
          visualTag: 'Donut',
        ),
      HubCardType.financeBudget => const HubCardMeta(
          type: HubCardType.financeBudget,
          label: 'Budget Health',
          description: 'Overall and per-group budget meters with status.',
          icon: Icons.pie_chart_outline_rounded,
          visualTag: 'Meters',
        ),
      HubCardType.financeBills => const HubCardMeta(
          type: HubCardType.financeBills,
          label: 'Upcoming Bills',
          description: 'Due-date countdown list with 1-tap Pay sheet.',
          icon: Icons.receipt_long_outlined,
          visualTag: 'Action',
        ),
      HubCardType.financeAccounts => const HubCardMeta(
          type: HubCardType.financeAccounts,
          label: 'Accounts & Cash',
          description: 'Total liquid cash and balances across your accounts.',
          icon: Icons.wallet_outlined,
          visualTag: 'List',
        ),
      HubCardType.financeCredit => const HubCardMeta(
          type: HubCardType.financeCredit,
          label: 'Credit & Cards',
          description: 'Utilization bars, available limits, due dates & Pay.',
          icon: Icons.credit_card_outlined,
          visualTag: 'Meters',
        ),
      HubCardType.financeOutlook => const HubCardMeta(
          type: HubCardType.financeOutlook,
          label: 'Cash Outlook',
          description: 'Signed month-end & next-month projection statement.',
          icon: Icons.waterfall_chart_rounded,
          visualTag: 'Statement',
        ),
      HubCardType.financeGoals => const HubCardMeta(
          type: HubCardType.financeGoals,
          label: 'Goals & Savings',
          description: 'Savings jars and target progress meters.',
          icon: Icons.savings_outlined,
          visualTag: 'Meters',
        ),
      HubCardType.financeRecentTxns => const HubCardMeta(
          type: HubCardType.financeRecentTxns,
          label: 'Recent Activity',
          description: 'Latest transactions feed with quick + Log button.',
          icon: Icons.history_rounded,
          visualTag: 'Feed',
        ),
      HubCardType.financeCaptureInbox => const HubCardMeta(
          type: HubCardType.financeCaptureInbox,
          label: 'Capture Inbox',
          description: 'Pending bank/e-wallet notifications to approve.',
          icon: Icons.inbox_outlined,
          visualTag: 'Queue',
        ),
    };
