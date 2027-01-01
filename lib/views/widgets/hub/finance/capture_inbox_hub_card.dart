import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../presenters/capture_inbox_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/finance_format.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Capture Inbox queue showing pending auto-captured notifications.
class CaptureInboxHubCard extends StatelessWidget {
  const CaptureInboxHubCard({
    super.key,
    required this.inbox,
    required this.onNavigate,
    this.isCompact = false,
  });

  final CaptureInboxPresenter inbox;
  final VoidCallback onNavigate;
  final bool isCompact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: inbox,
      builder: (context, _) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final c = context.appColors;
        final count = inbox.pendingCount;

        if (isCompact) {
          final subtitle = !inbox.isSupported
              ? 'Android only'
              : (!inbox.isEnabled
                  ? 'Capture paused'
                  : (count == 0
                      ? 'All caught up'
                      : '$count waiting for review'));
          return FinanceCompactTile(
            icon: Icons.inbox_outlined,
            accentColor: count > 0 ? c.bills : cs.onSurfaceVariant,
            title: 'Capture Inbox',
            subtitle: subtitle,
            badgeText: count > 0 ? '$count NEW' : null,
            badgeColor: c.bills,
            onTap: onNavigate,
          );
        }

        final previews = inbox.pending.take(2).toList();
        return AppCard(
          onTap: onNavigate,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          header: HubCardHeader(
            icon: Icons.inbox_outlined,
            title: 'Capture Inbox',
            accentColor: c.bills,
            isActive: count > 0,
          ),
          child: !inbox.isSupported
              ? Text(
                  'Automatic notification capture is available on Android.',
                  style: AppTextStyles.bodySmall
                      .copyWith(color: cs.onSurfaceVariant),
                )
              : count == 0
                  ? Text(
                      inbox.isEnabled
                          ? 'No pending notifications to review.'
                          : 'Tap to enable bank & e-wallet notification capture.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: cs.onSurfaceVariant),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$count ${count == 1 ? 'transaction' : 'transactions'} ready to review',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: c.bills,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        for (final item in previews)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item.draft.description.isNotEmpty
                                        ? item.draft.description
                                        : item.sourceLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.bodySmall,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  formatPesoCompact(item.draft.amount ?? 0),
                                  style: AppTextStyles.numeric(
                                    fontSize: 12.5,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
        );
      },
    );
  }
}
