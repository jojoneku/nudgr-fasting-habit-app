import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../presenters/ledger_presenter.dart';
import '../../../utils/finance_list_sort.dart';

/// Exposes [LedgerPresenter]'s live account/category usage stats and sort
/// preferences down the widget tree so shared pickers ([showAccountPicker],
/// [showCategoryPicker], [ReviewPickerSheet], etc.) rank by most-used/recent
/// automatically without every caller having to thread usage maps manually.
class FinanceUsageScope extends InheritedWidget {
  const FinanceUsageScope({
    super.key,
    required this.ledger,
    required super.child,
  });

  final LedgerPresenter ledger;

  /// Returns the nearest [LedgerPresenter] if a [FinanceUsageScope] is present
  /// above [context], or null (e.g. in isolated widget tests).
  static LedgerPresenter? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<FinanceUsageScope>()
        ?.ledger;
  }

  @override
  bool updateShouldNotify(FinanceUsageScope oldWidget) =>
      !identical(ledger, oldWidget.ledger);
}

/// Compact, 44px-tall sort toggle pill for account/category pickers and lists.
///
/// Cycles `Most used` → `Recent` → `A–Z` on tap so switching sort order takes
/// a single tap without opening a nested menu.
class ListSortButton extends StatelessWidget {
  const ListSortButton({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  final FinanceListSortMode mode;
  final ValueChanged<FinanceListSortMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Sort: ${mode.label} (tap to switch)',
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () {
          HapticFeedback.selectionClick();
          onChanged(mode.next);
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.sort_rounded, size: 15, color: cs.primary),
                const SizedBox(width: 5),
                Text(
                  mode.label,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
