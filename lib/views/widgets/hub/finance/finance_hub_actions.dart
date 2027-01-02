import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../models/finance/bill.dart';
import '../../../../presenters/bills_receivables_presenter.dart';
import '../../../../utils/app_spacing.dart';
import '../../../../utils/app_text_styles.dart';
import '../../../../utils/finance_format.dart';
import '../../system/system.dart';

/// Human day-count label from today to a bill's day-of-month.
String hubBillDueLabel(int dueDay, bool overdue) {
  if (overdue) return 'Overdue';
  final today = DateTime.now().day;
  final diff = dueDay - today;
  if (diff <= 0) return 'Due today';
  if (diff == 1) return 'Tomorrow';
  return 'in ${diff}d';
}

/// Confirm sheet for paying a bill from the Hub: shows the amount (editable)
/// and a source-account selector preselected to the bill's usual account.
/// Nothing is committed until the user confirms.
Future<void> showHubPayBillSheet(
  BuildContext context,
  BillsReceivablesPresenter bills,
  Bill bill,
) {
  return AppBottomSheet.show<void>(
    context: context,
    title: 'Pay ${bill.name}',
    body: _HubPayBillSheet(bills: bills, bill: bill),
  );
}

class _HubPayBillSheet extends StatefulWidget {
  const _HubPayBillSheet({required this.bills, required this.bill});

  final BillsReceivablesPresenter bills;
  final Bill bill;

  @override
  State<_HubPayBillSheet> createState() => _HubPayBillSheetState();
}

class _HubPayBillSheetState extends State<_HubPayBillSheet> {
  late final TextEditingController _amountCtrl;
  String? _accountId;
  bool _paying = false;

  @override
  void initState() {
    super.initState();
    _amountCtrl = TextEditingController(
      text: widget.bill.amount.toStringAsFixed(2),
    );
    final accounts = widget.bills.accounts;
    final preferredId = widget.bill.accountId;
    final hasPreferred =
        preferredId != null && accounts.any((a) => a.id == preferredId);
    _accountId = hasPreferred
        ? preferredId
        : (accounts.isNotEmpty ? accounts.first.id : null);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final amount =
        double.tryParse(_amountCtrl.text.trim().replaceAll(',', '.'));
    if (amount == null || amount <= 0 || _accountId == null || _paying) return;
    setState(() => _paying = true);
    await widget.bills.markBillPaid(
      widget.bill.id,
      paidAmount: amount,
      accountId: _accountId,
    );
    if (!mounted) return;
    Navigator.of(context).pop();
    AppToast.success(
      context,
      '${widget.bill.name} paid · ${formatPeso(amount)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final accounts = widget.bills.accounts;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LabeledField(
          label: 'Amount',
          child: TextField(
            controller: _amountCtrl,
            enabled: !_paying,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            style: AppTextStyles.bodyMedium,
            decoration: const InputDecoration(prefixText: '₱ '),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        LabeledField(
          label: 'Pay from',
          child: DropdownButtonFormField<String>(
            initialValue: _accountId,
            items: accounts
                .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
                .toList(),
            onChanged: _paying ? null : (v) => setState(() => _accountId = v),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          onPressed: _paying || _accountId == null ? null : _confirm,
          child: _paying
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _amountCtrl,
                  builder: (context, value, _) {
                    final parsed = double.tryParse(
                      value.text.trim().replaceAll(',', '.'),
                    );
                    final displayAmount = (parsed != null && parsed > 0)
                        ? parsed
                        : widget.bill.amount;
                    return Text(
                        'Confirm payment · ${formatPeso(displayAmount)}');
                  },
                ),
        ),
      ],
    );
  }
}
