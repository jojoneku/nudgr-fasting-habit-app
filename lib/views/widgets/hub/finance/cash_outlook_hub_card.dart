import 'package:flutter/material.dart';

import '../../../../app_colors.dart';
import '../../../../presenters/treasury_dashboard_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../treasury/dashboard/statement_card.dart';
import '../../system/system.dart';
import '../hub_card_header.dart';
import 'finance_compact_tile.dart';

/// Hub widget: Signed Month-End Outlook & Next Month Forecast switcher.
class CashOutlookHubCard extends StatefulWidget {
  const CashOutlookHubCard({
    super.key,
    required this.treasury,
    required this.onNavigate,
    this.isCompact = false,
  });

  final TreasuryDashboardPresenter treasury;
  final VoidCallback onNavigate;
  final bool isCompact;

  @override
  State<CashOutlookHubCard> createState() => _CashOutlookHubCardState();
}

class _CashOutlookHubCardState extends State<CashOutlookHubCard> {
  bool _showNextMonth = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.treasury,
      builder: (context, _) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final c = context.appColors;
        final outlook = widget.treasury.monthEndOutlook;

        if (widget.isCompact) {
          return FinanceCompactTile(
            icon: Icons.waterfall_chart_rounded,
            accentColor: c.treasury,
            title: 'Cash Outlook',
            subtitle: 'Projected month-end',
            trailingValue: outlook.projectedLabel,
            trailingColor: statementToneColor(context, outlook.projectedTone),
            onTap: widget.onNavigate,
          );
        }

        final forecast = widget.treasury.nextMonthForecast;
        final lines = _showNextMonth ? forecast.lines : outlook.lines;
        final endingTitle =
            _showNextMonth ? forecast.endingTitle : outlook.projectedTitle;
        final endingCaption =
            _showNextMonth ? forecast.changeLabel : outlook.projectedCaption;
        final endingAmount =
            _showNextMonth ? forecast.endingLabel : outlook.projectedLabel;
        final endingTone =
            _showNextMonth ? forecast.endingTone : outlook.projectedTone;

        return AppCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppPressable(
                onTap: widget.onNavigate,
                child: HubCardHeader(
                  icon: Icons.waterfall_chart_rounded,
                  title: 'Cash Outlook',
                  accentColor: c.treasury,
                  isActive: true,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    _ChipOption(
                      label: 'This Month',
                      selected: !_showNextMonth,
                      onTap: () => setState(() => _showNextMonth = false),
                    ),
                    _ChipOption(
                      label: 'Next Month',
                      selected: _showNextMonth,
                      onTap: () => setState(() => _showNextMonth = true),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          line.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Text(
                        line.amount,
                        style: AppTextStyles.numeric(
                          fontSize: 12.5,
                          weight: FontWeight.w600,
                        ).copyWith(
                          color: statementToneColor(context, line.tone),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: AppSpacing.sm),
              StatementEndingPanel(
                title: endingTitle,
                caption: endingCaption,
                amount: endingAmount,
                color: statementToneColor(context, endingTone),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ChipOption extends StatelessWidget {
  const _ChipOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 34),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? cs.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? cs.onPrimary : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
