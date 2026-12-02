import 'package:flutter/material.dart';
import 'package:intermittent_fasting/presenters/bills_receivables_presenter.dart';
import 'package:intermittent_fasting/views/widgets/system/system.dart';

/// After a Bills form saves into a month other than the one on screen, says
/// where the entry went and offers to jump there — otherwise it looks like the
/// save vanished. No-op when the entry stayed in the open month.
///
/// Call it before the form pops, while [context] is still mounted; the toast
/// binds to the page's messenger and outlives the sheet or dialog. The View
/// action only touches the presenter.
void showSavedElsewhereToast(
  BuildContext context, {
  required BillsReceivablesPresenter presenter,
  required String month,
  required String noun,
}) {
  final message = presenter.savedElsewhereMessage(month, noun);
  if (message == null) return;
  AppToast.action(
    context,
    message: message,
    actionLabel: 'View',
    onAction: () => presenter.setMonth(month),
  );
}
