import 'package:flutter/material.dart';

import '../../../app_colors.dart';
import '../../../models/hub_card_config.dart';
import '../../../models/hub_card_meta.dart';
import '../../../presenters/fasting_presenter.dart';
import '../../../presenters/hub_presenter.dart';
import '../../../presenters/nutrition_presenter.dart';
import '../../../presenters/settings_presenter.dart';
import '../../../presenters/treasury_dashboard_presenter.dart';
import '../../../utils/app_spacing.dart';
import '../../../utils/app_text_styles.dart';
import '../../../utils/hub_hero_slots.dart';
import '../system/system.dart';

/// Full Widget Studio for the Hub: 1-tap layout presets, top rings toggle &
/// slot pickers, drag-to-reorder active cards with remove/density controls, and
/// a categorized widget gallery to add new Finance or Health/RPG cards.
class CustomizeHubSheet extends StatefulWidget {
  const CustomizeHubSheet({
    super.key,
    required this.presenter,
    this.settings,
    this.fasting,
    this.nutrition,
    this.treasury,
  });

  final HubPresenter presenter;
  final SettingsPresenter? settings;
  final FastingPresenter? fasting;
  final NutritionPresenter? nutrition;
  final TreasuryDashboardPresenter? treasury;

  @override
  State<CustomizeHubSheet> createState() => _CustomizeHubSheetState();
}

class _CustomizeHubSheetState extends State<CustomizeHubSheet> {
  HubPresenter get presenter => widget.presenter;

  HubCardVisibility _nextDensity(HubCardVisibility current) =>
      switch (current) {
        HubCardVisibility.auto => HubCardVisibility.expanded,
        HubCardVisibility.expanded => HubCardVisibility.compact,
        HubCardVisibility.compact => HubCardVisibility.auto,
        HubCardVisibility.hidden => HubCardVisibility.auto,
      };

  String _densityLabel(HubCardVisibility vis) => switch (vis) {
        HubCardVisibility.auto => 'Auto',
        HubCardVisibility.expanded => 'Full',
        HubCardVisibility.compact => 'Compact',
        HubCardVisibility.hidden => 'Hidden',
      };

  void _applyPreset(HubLayoutPreset preset, String label) {
    presenter.applyPreset(preset, settings: widget.settings);
    AppToast.show(context, 'Applied "$label" preset');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final listenables = <Listenable>[
      presenter,
      if (widget.settings != null) widget.settings!,
    ];

    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final active = presenter.activeCards;
        final available = presenter.availableCards;
        final availableFinance =
            available.where((t) => isFinanceHubCard(t)).toList();
        final availableHealth =
            available.where((t) => !isFinanceHubCard(t)).toList();

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Pick a preset, customize your top rings, reorder or remove active cards, and add widgets from the gallery.',
                  style: AppTextStyles.bodySmall.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),

                // ── 1-tap Presets ────────────────────────────────────────────
                const _SectionTitle('QUICK PRESETS'),
                const SizedBox(height: AppSpacing.xs),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _PresetChip(
                        icon: Icons.account_balance_wallet_outlined,
                        label: 'Finance First',
                        color: context.appColors.gold,
                        onTap: () => _applyPreset(
                          HubLayoutPreset.financeFirst,
                          'Finance First',
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      _PresetChip(
                        icon: Icons.dashboard_customize_outlined,
                        label: 'Balanced',
                        color: cs.primary,
                        onTap: () => _applyPreset(
                          HubLayoutPreset.balanced,
                          'Balanced',
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      _PresetChip(
                        icon: Icons.fitness_center_outlined,
                        label: 'Health & Fasting',
                        color: context.appColors.move,
                        onTap: () => _applyPreset(
                          HubLayoutPreset.healthFocus,
                          'Health & Fasting',
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpacing.lg),

                // ── Top Hero Rings ───────────────────────────────────────────
                const _SectionTitle('TOP RINGS'),
                const SizedBox(height: AppSpacing.xs),
                _HeroRingsSection(
                  hubPresenter: presenter,
                  settings: widget.settings,
                  fasting: widget.fasting,
                  nutrition: widget.nutrition,
                  treasury: widget.treasury,
                ),

                const SizedBox(height: AppSpacing.md),

                // ── Smart Adaptive Sort ──────────────────────────────────────
                AppCard(
                  variant: AppCardVariant.outlined,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome,
                        color: context.appColors.fast,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Smart Adaptive Sort',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              'Floats due bills, active fasts & urgent quests to the top.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: presenter.isSmartSortEnabled,
                        onChanged: presenter.setSmartSortEnabled,
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpacing.lg),

                // ── Active Cards (Reorder / Density / Remove) ────────────────
                Row(
                  children: [
                    _SectionTitle('ON YOUR HUB (${active.length})'),
                    const Spacer(),
                    if (active.isNotEmpty)
                      Text(
                        'Drag to reorder',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                if (active.isEmpty)
                  AppCard(
                    variant: AppCardVariant.outlined,
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Text(
                      'No cards on your Hub yet — add any widget below, or use the Apps button in the top bar.',
                      style: AppTextStyles.bodySmall.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    itemCount: active.length,
                    onReorderItem: (oldIdx, newIdx) {
                      final target = newIdx > oldIdx ? newIdx + 1 : newIdx;
                      presenter.reorderCards(oldIdx, target);
                    },
                    itemBuilder: (context, index) {
                      final type = active[index];
                      final meta = hubCardMetaOf(type);
                      final vis = presenter.visibilityOf(type);
                      return Padding(
                        key: ValueKey('active_${type.name}'),
                        padding: const EdgeInsets.only(bottom: 6),
                        child: _ActiveCardRow(
                          index: index,
                          meta: meta,
                          densityLabel: _densityLabel(vis),
                          onCycleDensity: () => presenter.setCardVisibility(
                            type,
                            _nextDensity(vis),
                          ),
                          onRemove: () => presenter.removeCard(type),
                        ),
                      );
                    },
                  ),

                // ── Add Widgets Gallery ──────────────────────────────────────
                if (availableFinance.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.lg),
                  const _SectionTitle('ADD FINANCE WIDGETS'),
                  const SizedBox(height: AppSpacing.xs),
                  for (final type in availableFinance) ...[
                    _GalleryTile(
                      meta: hubCardMetaOf(type),
                      onAdd: () => presenter.addCard(type),
                    ),
                    const SizedBox(height: 6),
                  ],
                ],

                if (availableHealth.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.lg),
                  const _SectionTitle('ADD HEALTH & RPG WIDGETS'),
                  const SizedBox(height: AppSpacing.xs),
                  for (final type in availableHealth) ...[
                    _GalleryTile(
                      meta: hubCardMetaOf(type),
                      onAdd: () => presenter.addCard(
                        type,
                        visibility: HubCardVisibility.auto,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                ],

                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: () {
                        presenter.resetToDefaultLayout();
                        widget.settings?.setHeroSlots(null);
                        AppToast.show(context, 'Reset to default layout');
                      },
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Reset All'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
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

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon, size: 16, color: color),
      label: Text(label),
      onPressed: onTap,
      side: BorderSide(color: color.withValues(alpha: 0.35)),
      backgroundColor: color.withValues(alpha: 0.08),
    );
  }
}

class _HeroRingsSection extends StatelessWidget {
  const _HeroRingsSection({
    required this.hubPresenter,
    this.settings,
    this.fasting,
    this.nutrition,
    this.treasury,
  });

  final HubPresenter hubPresenter;
  final SettingsPresenter? settings;
  final FastingPresenter? fasting;
  final NutritionPresenter? nutrition;
  final TreasuryDashboardPresenter? treasury;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final show = !hubPresenter.hideHeroRings;
    final sp = settings;
    final slots = sp == null
        ? null
        : resolveHeroSlots(
            configured: sp.heroSlots,
            hasEverFasted: fasting?.history.isNotEmpty ?? false,
            hasFoodLogs: (nutrition?.todayCalories ?? 0) > 0,
            hasTreasury: treasury?.accounts.isNotEmpty ?? false,
          );

    return AppCard(
      variant: AppCardVariant.outlined,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                Icons.data_usage_rounded,
                size: 20,
                color: context.appColors.treasury,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Show Top Rings',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      show
                          ? 'Choose which 3 rings appear at the top'
                          : 'Hidden for a pure card dashboard',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: show,
                onChanged: hubPresenter.setShowHeroRings,
              ),
            ],
          ),
          if (show && sp != null && slots != null) ...[
            const Divider(height: 16),
            for (var i = 0; i < slots.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Icon(
                      hubHeroSlotIcon(slots[i]),
                      size: 17,
                      color: hubHeroSlotIsFinance(slots[i])
                          ? context.appColors.treasury
                          : cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ring ${i + 1}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    DropdownButton<HubHeroSlot>(
                      value: slots[i],
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      onChanged: (value) {
                        if (value == null) return;
                        final next = List<HubHeroSlot>.from(slots);
                        next[i] = value;
                        sp.setHeroSlots(next);
                      },
                      items: [
                        for (final s in HubHeroSlot.values)
                          DropdownMenuItem(
                            value: s,
                            child: Text(
                              hubHeroSlotLabel(s),
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _ActiveCardRow extends StatelessWidget {
  const _ActiveCardRow({
    required this.index,
    required this.meta,
    required this.densityLabel,
    required this.onCycleDensity,
    required this.onRemove,
  });

  final int index;
  final HubCardMeta meta;
  final String densityLabel;
  final VoidCallback onCycleDensity;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = meta.accentColor(context);

    return AppCard(
      variant: AppCardVariant.outlined,
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                Icons.drag_handle_rounded,
                size: 20,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(meta.icon, size: 17, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              meta.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: onCycleDensity,
            style: TextButton.styleFrom(
              minimumSize: const Size(52, 44),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.padded,
              backgroundColor: cs.surfaceContainerHighest,
              foregroundColor: cs.onSurfaceVariant,
            ),
            child: Text(
              densityLabel,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            tooltip: 'Remove ${meta.label}',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            icon: Icon(
              Icons.remove_circle_outline_rounded,
              size: 20,
              color: cs.error.withValues(alpha: 0.85),
            ),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    required this.meta,
    required this.onAdd,
  });

  final HubCardMeta meta;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = meta.accentColor(context);

    return AppCard(
      variant: AppCardVariant.outlined,
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(meta.icon, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        meta.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        meta.visualTag,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  meta.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          FilledButton.tonalIcon(
            onPressed: onAdd,
            style: FilledButton.styleFrom(
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Add', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
