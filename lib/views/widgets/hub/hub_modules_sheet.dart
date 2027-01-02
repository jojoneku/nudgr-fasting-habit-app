import 'package:flutter/material.dart';

import '../../../app_colors.dart';
import '../../../presenters/capture_inbox_presenter.dart';
import '../../../utils/app_spacing.dart';
import '../../../utils/app_text_styles.dart';
import '../system/system.dart';

/// Quick-jump launcher sheet so every Finance and Health/RPG page remains 1 tap
/// away even when its Hub card is removed or hidden.
class HubModulesSheet extends StatelessWidget {
  const HubModulesSheet({
    super.key,
    required this.onOpenTreasuryTab,
    this.captureInbox,
    this.onOpenCaptureInbox,
    this.onOpenNutrition,
    required this.onOpenFasting,
    this.onOpenActivity,
    this.onOpenWeight,
    this.onOpenBody,
    required this.onOpenQuests,
    this.onOpenStats,
  });

  final ValueChanged<int> onOpenTreasuryTab;
  final CaptureInboxPresenter? captureInbox;
  final VoidCallback? onOpenCaptureInbox;
  final VoidCallback? onOpenNutrition;
  final VoidCallback onOpenFasting;
  final VoidCallback? onOpenActivity;
  final VoidCallback? onOpenWeight;
  final VoidCallback? onOpenBody;
  final VoidCallback onOpenQuests;
  final VoidCallback? onOpenStats;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final cs = Theme.of(context).colorScheme;

    void launch(VoidCallback action) {
      Navigator.of(context).pop();
      action();
    }

    final financeItems = <_ModuleItem>[
      _ModuleItem(
        icon: Icons.dashboard_outlined,
        label: 'Dashboard',
        color: c.treasury,
        onTap: () => launch(() => onOpenTreasuryTab(0)),
      ),
      _ModuleItem(
        icon: Icons.list_alt_outlined,
        label: 'Ledger',
        color: c.food,
        onTap: () => launch(() => onOpenTreasuryTab(1)),
      ),
      _ModuleItem(
        icon: Icons.receipt_long_outlined,
        label: 'Bills & Credit',
        color: c.bills,
        onTap: () => launch(() => onOpenTreasuryTab(2)),
      ),
      _ModuleItem(
        icon: Icons.pie_chart_outline_rounded,
        label: 'Budget',
        color: c.move,
        onTap: () => launch(() => onOpenTreasuryTab(3)),
      ),
      _ModuleItem(
        icon: Icons.history_rounded,
        label: 'History',
        color: c.fast,
        onTap: () => launch(() => onOpenTreasuryTab(4)),
      ),
      _ModuleItem(
        icon: Icons.shopping_cart_outlined,
        label: 'Grocery Cart',
        color: c.weight,
        onTap: () => launch(() => onOpenTreasuryTab(5)),
      ),
      _ModuleItem(
        icon: Icons.savings_outlined,
        label: 'Goals & Savings',
        color: c.move,
        onTap: () => launch(() => onOpenTreasuryTab(6)),
      ),
      if (captureInbox != null && onOpenCaptureInbox != null)
        _ModuleItem(
          icon: Icons.inbox_outlined,
          label: 'Capture Inbox',
          color: c.bills,
          badgeCount: captureInbox!.pendingCount,
          onTap: () => launch(onOpenCaptureInbox!),
        ),
    ];

    final healthItems = <_ModuleItem>[
      if (onOpenNutrition != null)
        _ModuleItem(
          icon: Icons.restaurant_outlined,
          label: 'Food Logger',
          color: c.food,
          onTap: () => launch(onOpenNutrition!),
        ),
      _ModuleItem(
        icon: Icons.timer_outlined,
        label: 'Fasting Timer',
        color: c.fast,
        onTap: () => launch(onOpenFasting),
      ),
      if (onOpenActivity != null)
        _ModuleItem(
          icon: Icons.directions_run_outlined,
          label: 'Activity',
          color: c.move,
          onTap: () => launch(onOpenActivity!),
        ),
      if (onOpenWeight != null)
        _ModuleItem(
          icon: Icons.monitor_weight_outlined,
          label: 'Weight Log',
          color: c.weight,
          onTap: () => launch(onOpenWeight!),
        ),
      if (onOpenBody != null)
        _ModuleItem(
          icon: Icons.straighten_outlined,
          label: 'Measurements',
          color: c.weight,
          onTap: () => launch(onOpenBody!),
        ),
      _ModuleItem(
        icon: Icons.assignment_outlined,
        label: 'Quests',
        color: cs.secondary,
        onTap: () => launch(onOpenQuests),
      ),
      if (onOpenStats != null)
        _ModuleItem(
          icon: Icons.person_outline,
          label: 'Character Stats',
          color: cs.primary,
          onTap: () => launch(onOpenStats!),
        ),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const _SectionLabel('FINANCE'),
          const SizedBox(height: AppSpacing.sm),
          _ModuleGrid(items: financeItems),
          const SizedBox(height: AppSpacing.lg),
          const _SectionLabel('HEALTH & RPG'),
          const SizedBox(height: AppSpacing.sm),
          _ModuleGrid(items: healthItems),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTextStyles.labelSmall.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        letterSpacing: 0.8,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _ModuleItem {
  const _ModuleItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final int badgeCount;
}

class _ModuleGrid extends StatelessWidget {
  const _ModuleGrid({required this.items});
  final List<_ModuleItem> items;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: AppSpacing.sm,
        crossAxisSpacing: AppSpacing.sm,
        childAspectRatio: 2.75,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) => _ModuleTile(item: items[i]),
    );
  }
}

class _ModuleTile extends StatelessWidget {
  const _ModuleTile({required this.item});
  final _ModuleItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AppCard(
      onTap: item.onTap,
      variant: AppCardVariant.outlined,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: item.color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(item.icon, size: 18, color: item.color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
          ),
          if (item.badgeCount > 0) ...[
            const SizedBox(width: 4),
            AppBadge(
              text: '${item.badgeCount}',
              color: item.color,
            ),
          ],
        ],
      ),
    );
  }
}
