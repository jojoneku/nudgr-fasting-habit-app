import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/presenters/bills_receivables_presenter.dart';
import 'package:intermittent_fasting/utils/amount_input_formatter.dart';
import 'package:intermittent_fasting/utils/finance_format.dart';
import 'package:intermittent_fasting/views/treasury/bills/saved_elsewhere_toast.dart';
import 'package:intermittent_fasting/views/treasury/shared/category_chips.dart';
import 'package:intermittent_fasting/views/treasury/shared/recurring_scope_field.dart';
import 'package:intermittent_fasting/views/treasury/shared/sheet_fields.dart';
import 'package:intermittent_fasting/views/widgets/system/system.dart';

/// Keys for [AddBillSheet], for tests.
abstract final class AddBillSheetKeys {
  static const moreOptions = ValueKey('add-bill-more-options');
}

class AddBillSheet extends StatefulWidget {
  final BillsReceivablesPresenter presenter;
  final Bill? existing;

  /// When true the sheet renders only its form + Save (no drag handle, title, or
  /// scroll) so it can be embedded inside the unified `NewEntrySheet`, which
  /// provides those. Standalone use keeps the full sheet chrome.
  final bool embedded;

  const AddBillSheet({
    super.key,
    required this.presenter,
    this.existing,
    this.embedded = false,
  });

  @override
  State<AddBillSheet> createState() => _AddBillSheetState();
}

class _AddBillSheetState extends State<AddBillSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _amountController = TextEditingController();
  final _paymentNoteController = TextEditingController();

  int _dueDay = 1;
  BillType _billType = BillType.other;
  String? _selectedAccountId;
  String? _selectedCategoryId;
  bool _isRecurring = false;
  RecurrenceType _recurrenceType = RecurrenceType.monthly;
  bool _reminderOn = false;
  int _reminderDays = 2;
  bool _isSubmitting = false;

  /// How far this save reaches. Defaults to carrying forward: a recurring bill
  /// whose amount changed has almost always changed for good, and the months
  /// already generated ahead would otherwise stay frozen at the old figure.
  RecurringScope _scope = RecurringScope.thisAndFuture;

  /// Later months the scope switch would touch, recounted only when the bill's
  /// target month changes rather than on every rebuild (Rule 1).
  int _futureMonthCount = 0;

  @override
  void initState() {
    super.initState();
    final b = widget.existing;
    _dueMonth = b?.month ?? widget.presenter.selectedMonth;
    if (b != null) {
      _nameController.text = b.name;
      _amountController.text = b.amount.toStringAsFixed(2);
      _dueDay = b.dueDay.clamp(1, 31);
      // Hide the internal auto-statement marker from the editable note field —
      // it is not a user-facing note. _resolvePaymentNote re-applies it on save.
      _paymentNoteController.text =
          b.isAutoStatement ? '' : (b.paymentNote ?? '');
      _billType = b.billType;
      _selectedAccountId = b.accountId;
      _selectedCategoryId = b.categoryId.isEmpty ? null : b.categoryId;
      _isRecurring = b.isRecurring;
      _recurrenceType = b.recurrenceType ?? RecurrenceType.monthly;
      _reminderOn = b.reminderDaysBefore != null;
      _reminderDays = b.reminderDaysBefore ?? 2;
    } else {
      // Default the payment account to the first one so a new bill is one tap
      // closer to done; the user can still change or clear it.
      _selectedAccountId = widget.presenter.accounts.isNotEmpty
          ? widget.presenter.accounts.first.id
          : null;
    }
    _futureMonthCount = widget.presenter.futureBillReach(
      month: b?.month ?? widget.presenter.selectedMonth,
      existing: b,
    );
  }

  /// True when the bill recurs today, whatever the form's switch now says.
  /// Turning recurrence *off* is the one case where the scope choice still
  /// matters for a non-recurring bill: the months generated ahead are only
  /// there because it used to recur.
  bool get _wasRecurring => widget.existing?.isRecurring ?? false;

  bool get _dropsFutureMonths => !_isRecurring && _wasRecurring;

  bool get _moved =>
      widget.existing != null && widget.existing!.month != _dueMonth;

  /// The scope switch is only worth showing when there is something on the
  /// other side of it: later months this save could reach. Moving an existing
  /// bill to another month is a move, not a series edit.
  bool get _showScopeField =>
      !_moved && (_isRecurring || _wasRecurring) && _futureMonthCount > 0;

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    _paymentNoteController.dispose();
    super.dispose();
  }

  /// The "More options" fold opens on its own when a field inside has a
  /// value, so editing a bill never hides its category or note.
  bool get _moreOptionsHasValue =>
      _selectedCategoryId != null ||
      _paymentNoteController.text.trim().isNotEmpty;

  /// What sits inside "More options", named on its header.
  String get _moreOptionsHint =>
      _expenseCategories.isEmpty ? 'Payment note' : 'Category, payment note';

  List<FinanceCategory> get _expenseCategories => widget.presenter.categories
      .where((c) => c.type == CategoryType.expense)
      .toList();

  FinancialAccount? get _selectedAccount {
    for (final a in widget.presenter.accounts) {
      if (a.id == _selectedAccountId) return a;
    }
    return null;
  }

  /// The month this bill is due in (existing bill's month, or the month the
  /// user is viewing for a new one). Follows the due date picked, so a bill
  /// can be added to — or moved into — another month.
  late String _dueMonth;

  /// An auto-generated card statement belongs to its billing cycle's due
  /// month; moving it would split it from the cycle, so its picker stays
  /// within that month.
  bool get _monthLocked => widget.existing?.isAutoStatement ?? false;

  DateTime _resolveDueDate() =>
      widget.presenter.dateInMonth(_dueMonth, _dueDay);

  Future<void> _pickDueDate() async {
    final anchor = widget.presenter.dateInMonth(_dueMonth, 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: _resolveDueDate(),
      firstDate: _monthLocked ? anchor : DateTime(2020),
      lastDate: _monthLocked
          ? widget.presenter.dateInMonth(_dueMonth, 31)
          : DateTime(2035, 12, 31),
    );
    if (picked != null) {
      final newMonth = toMonthKey(picked);
      setState(() {
        _dueDay = picked.day;
        _dueMonth = newMonth;
        _futureMonthCount = widget.presenter.futureBillReach(
          month: newMonth,
          existing: widget.existing,
        );
      });
    }
  }

  Future<void> _pickAccount() async {
    final choice = await showAccountPicker(
      context,
      accounts: widget.presenter.accounts,
      selectedId: _selectedAccountId,
      allowNone: true,
      noneLabel: 'None',
    );
    if (choice != null) setState(() => _selectedAccountId = choice.id);
  }

  /// Resolves the note to persist. A user-typed note wins; otherwise we
  /// re-apply the auto-statement marker we hid from the field, so editing an
  /// auto-generated statement's other fields doesn't strip its flag.
  String? _resolvePaymentNote() {
    final typed = _paymentNoteController.text.trim();
    if (typed.isNotEmpty) return typed;
    final wasAuto = widget.existing?.isAutoStatement ?? false;
    return wasAuto ? Bill.autoStatementNote : null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);
    try {
      final amount = double.parse(_amountController.text.replaceAll(',', ''));
      final id = widget.existing?.id ??
          '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(9999)}';
      final bill = Bill(
        id: id,
        name: _nameController.text.trim(),
        billType: _billType,
        amount: amount,
        dueDay: _dueDay,
        month: _dueMonth,
        categoryId: _selectedCategoryId ?? '',
        accountId: _selectedAccountId,
        paymentNote: _resolvePaymentNote(),
        isRecurring: _isRecurring,
        recurrenceType: _isRecurring ? _recurrenceType : null,
        reminderDaysBefore: _reminderOn ? _reminderDays : null,
        // Preserve paid state, links, and the next-month override when editing
        // — this builds a fresh Bill rather than copyWith, so anything not
        // restated here is dropped.
        isPaid: widget.existing?.isPaid ?? false,
        paidDate: widget.existing?.paidDate,
        paidAmount: widget.existing?.paidAmount,
        transactionId: widget.existing?.transactionId,
        nextMonthAmount: widget.existing?.nextMonthAmount,
        // Without this the fresh Bill would drop the series link and the save
        // could no longer find the item's other months.
        seriesId: widget.existing?.seriesId,
      );
      final applyToFuture =
          _showScopeField && _scope == RecurringScope.thisAndFuture;
      if (widget.existing != null) {
        await widget.presenter.updateBill(bill, applyToFuture: applyToFuture);
      } else {
        await widget.presenter.addBill(bill, applyToFuture: applyToFuture);
      }
      if (mounted) await _offerToReplaceAutoStatement(bill);
      if (!mounted) return;
      showSavedElsewhereToast(context,
          presenter: widget.presenter, month: bill.month, noun: 'Bill');
      Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  /// The bill is saved either way — this only decides the fate of a generated
  /// statement it appears to duplicate, and dismissing keeps both. Asked here,
  /// at the moment the collision is created, because the alternative (resolving
  /// it in the auto-generation pass) happens on app open where a removed row
  /// cannot be seen or undone.
  Future<void> _offerToReplaceAutoStatement(Bill bill) async {
    final auto = widget.presenter.redundantAutoStatementFor(bill);
    if (auto == null) return;
    final removeIt = await AppConfirmDialog.confirm(
      context: context,
      title: 'Replace the auto statement?',
      body: '${monthLabel(auto.month)} already has an auto-generated '
          '"${auto.name}" for ${formatPeso(auto.amount)}. Remove it and track '
          'this bill instead, or keep both?',
      confirmLabel: 'Remove it',
      cancelLabel: 'Keep both',
      isDestructive: true,
    );
    if (!removeIt || !mounted) return;
    await widget.presenter.deleteBill(auto.id);
  }

  String _recurrenceLabel(RecurrenceType r) => switch (r) {
        RecurrenceType.monthly => 'Monthly',
        RecurrenceType.weekly => 'Weekly',
        RecurrenceType.yearly => 'Yearly',
        RecurrenceType.custom => 'Custom',
      };

  Widget _buildForm(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Name
          SheetLabeledField(
            label: 'Name',
            child: TextFormField(
              controller: _nameController,
              decoration: sheetFieldDecoration(context),
              textInputAction: TextInputAction.next,
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
            ),
          ),
          const SizedBox(height: 12),

          // Amount + Due Day
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SheetLabeledField(
                  label: 'Amount',
                  child: TextFormField(
                    controller: _amountController,
                    decoration: sheetFieldDecoration(context,
                        prefixText: '₱ ', emphasize: true),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: amountInputFormatters,
                    textInputAction: TextInputAction.next,
                    validator: (v) {
                      final p = double.tryParse(v ?? '');
                      if (p == null || p <= 0) return 'Must be > 0';
                      return null;
                    },
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SheetLabeledField(
                  label: 'Due Date',
                  child: SheetPickerBox(
                    key: const ValueKey('bill.dueDate'),
                    onTap: _pickDueDate,
                    trailingIcon: Icons.calendar_today_outlined,
                    child: Text(
                      DateFormat('MMM d, yyyy').format(_resolveDueDate()),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(color: colorScheme.onSurface, fontSize: 14),
                    ),
                  ),
                ),
              ),
            ],
          ),

          // Account — reference badge + name + caret picker (optional).
          if (widget.presenter.accounts.isNotEmpty) ...[
            const SizedBox(height: 12),
            const SheetFieldLabel('Pay from'),
            SheetAccountField(
              account: _selectedAccount,
              placeholder: 'None',
              onTap: _pickAccount,
            ),
          ],

          // Category and payment note are optional: fold them so Save stays
          // closer on a small phone. The fold opens on its own when either
          // already has a value, so editing never hides a filled field.
          const SizedBox(height: 16),
          AppFold(
            key: AddBillSheetKeys.moreOptions,
            title: 'More options',
            subtitle: _moreOptionsHint,
            initiallyOpen: _moreOptionsHasValue,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Category — account-style picker (icon + name), optional.
                if (_expenseCategories.isNotEmpty) ...[
                  SheetLabeledField(
                    label: 'Category',
                    child: CategoryPickerField(
                      categories: _expenseCategories,
                      selectedId: _selectedCategoryId,
                      placeholder: 'None',
                      onChanged: (id) =>
                          setState(() => _selectedCategoryId = id),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                SheetLabeledField(
                  label: 'Payment Note (optional)',
                  child: TextFormField(
                    controller: _paymentNoteController,
                    decoration: sheetFieldDecoration(context),
                    textInputAction: TextInputAction.done,
                  ),
                ),
              ],
            ),
          ),

          // Recurring toggle
          const SizedBox(height: 8),
          SwitchListTile(
            value: _isRecurring,
            // Carrying an edit forward is the helpful default; carrying a
            // *deletion* forward is not, so switching recurrence off resets the
            // scope to opt-in rather than leaving a destructive switch armed.
            onChanged: (v) => setState(() {
              _isRecurring = v;
              _scope = v
                  ? RecurringScope.thisAndFuture
                  : RecurringScope.thisMonthOnly;
            }),
            title: const Text('Recurring', style: TextStyle(fontSize: 14)),
            subtitle: Text('Auto-generate next month',
                style: TextStyle(
                    color: colorScheme.onSurfaceVariant, fontSize: 12)),
            secondary:
                Icon(Icons.autorenew_rounded, color: colorScheme.primary),
            contentPadding: EdgeInsets.zero,
          ),
          if (_isRecurring) ...[
            const SizedBox(height: 8),
            SheetLabeledField(
              label: 'Recurrence',
              child: DropdownButtonFormField<RecurrenceType>(
                initialValue: _recurrenceType,
                decoration: sheetFieldDecoration(context),
                items: RecurrenceType.values
                    .map((r) => DropdownMenuItem(
                        value: r, child: Text(_recurrenceLabel(r))))
                    .toList(),
                onChanged: (v) =>
                    setState(() => _recurrenceType = v ?? _recurrenceType),
              ),
            ),
          ],

          // How far this save reaches across the months already generated.
          if (_showScopeField) ...[
            const SizedBox(height: 12),
            RecurringScopeField(
              futureMonthCount: _futureMonthCount,
              month: _dueMonth,
              value: _scope,
              noun: 'amount',
              removesFutureMonths: _dropsFutureMonths,
              onChanged: (s) => setState(() => _scope = s),
            ),
            const SizedBox(height: 4),
          ],

          // Reminder toggle (per-bill lead-time)
          SwitchListTile(
            value: _reminderOn,
            onChanged: (v) => setState(() => _reminderOn = v),
            title: const Text('Remind me before due',
                style: TextStyle(fontSize: 14)),
            secondary: Icon(Icons.notifications_none_rounded,
                color: colorScheme.primary),
            contentPadding: EdgeInsets.zero,
          ),
          if (_reminderOn) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [1, 2, 3, 5, 7].map((d) {
                return ChoiceChip(
                  label: Text(d == 1 ? '1 day' : '$d days'),
                  selected: _reminderDays == d,
                  onSelected: (_) => setState(() => _reminderDays = d),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _saveButton() => AppPrimaryButton(
        label: widget.existing != null ? 'Save' : 'Save bill',
        onPressed: _isSubmitting ? null : _submit,
        isLoading: _isSubmitting,
      );

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildForm(context),
          const SizedBox(height: 20),
          _saveButton(),
          const SizedBox(height: 8),
        ],
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    final title = widget.existing != null ? 'Edit Bill' : 'Add Bill';

    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title,
                style: TextStyle(
                    color: colorScheme.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            _buildForm(context),
            const SizedBox(height: 20),
            _saveButton(),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
