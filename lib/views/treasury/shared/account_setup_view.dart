import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intermittent_fasting/utils/amount_input_formatter.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:intermittent_fasting/models/finance/credit_brand_presets.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/presenters/treasury_dashboard_presenter.dart';
import 'package:intermittent_fasting/utils/account_archive_copy.dart';
import 'package:intermittent_fasting/utils/account_badge.dart';
import 'package:intermittent_fasting/utils/account_category_label.dart';
import 'package:intermittent_fasting/utils/account_delete_copy.dart';
import 'package:intermittent_fasting/utils/account_form_rules.dart';
import 'package:intermittent_fasting/views/treasury/shared/account_badge_widget.dart';
import 'package:intermittent_fasting/views/treasury/shared/sheet_fields.dart';
import 'package:intermittent_fasting/views/widgets/system/system.dart';

class AccountSetupView extends StatefulWidget {
  final TreasuryDashboardPresenter presenter;
  final FinancialAccount? existing;
  final String? parentAccountId;
  final AccountCategory? initialCategory;

  const AccountSetupView({
    super.key,
    required this.presenter,
    this.existing,
    this.parentAccountId,
    this.initialCategory,
  });

  @override
  State<AccountSetupView> createState() => _AccountSetupViewState();
}

class _AccountSetupViewState extends State<AccountSetupView> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _balanceController = TextEditingController();
  final _goalTargetController = TextEditingController();
  final _creditLimitController = TextEditingController();
  final _financeRateController = TextEditingController();
  final _minimumFixedController = TextEditingController();
  final _last4Controller = TextEditingController();

  AccountCategory _category = AccountCategory.bank;
  String _selectedColor = kAccountColorOptions[0];

  /// Stored badge choice (catalog key / [kMonogramBadgeKey] / '' = default).
  String _iconKey = '';
  DateTime? _maturityDate;
  String? _linkedAccountId;
  int? _statementDay;
  int? _paymentDueDay;

  /// Payment-due rule: false = a fixed day of month ([_paymentDueDay]), true =
  /// a number of days after the statement closes ([_dueDaysAfterStatement]).
  bool _dueAfterStatement = false;
  int? _dueDaysAfterStatement;

  /// The user's explicit minimum-payment pick. Null means "not chosen yet", so
  /// a new account keeps following its category default as the category
  /// changes (see [_minimumRule]).
  CreditMinimumRule? _minimumRuleChoice;
  String? _creditBrand;

  /// Plan 072: the lender posts charges when an order is received.
  bool _postsOnReceipt = false;

  /// The card this account is a sub-limit of, or null for its own statement.
  String? _billedWithAccountId;

  /// The cards it can be a sub-limit of, read once when the form opens.
  late final List<FinancialAccount> _billedWithOptions =
      widget.presenter.billedWithOptions(accountId: widget.existing?.id);
  bool _isSubmitting = false;

  /// The parent this account belongs to. When editing an existing sub-account
  /// the form is often opened without `parentAccountId` (e.g. from the
  /// dashboard Goals section), so fall back to the account's own stored parent.
  /// Writing `widget.parentAccountId` (null) on save would detach the pocket
  /// while the parent's balance still counts it — double-counting net worth.
  /// Mirrors the web form (Plan 052 C1).
  String? get _effectiveParentId =>
      widget.existing?.parentAccountId ?? widget.parentAccountId;

  List<AccountCategory> get _availableCategories => _effectiveParentId == null
      ? kTopLevelAccountCategories
      : kSubAccountCategories;

  bool get _isGoal => _category == AccountCategory.goal;
  bool get _isTimeDeposit => _category == AccountCategory.timeDeposit;
  bool get _isCustodian => _category == AccountCategory.custodian;
  bool get _supportsLast4 =>
      _category != AccountCategory.cash &&
      _category != AccountCategory.custodian;
  // Liability categories carry credit details (limit, statement/due dates, rate).
  bool get _isCredit =>
      _category == AccountCategory.creditCard ||
      _category == AccountCategory.creditLine ||
      _category == AccountCategory.bnpl;

  /// The opening "balance" field means *amount owed* for credit accounts —
  /// the card's full total, installments included (see the presenter).
  String get _balanceLabel => widget.presenter.accountBalanceLabel(_category);
  String? get _balanceHint => widget.presenter
      .accountBalanceHint(_category, accountId: widget.existing?.id);
  String? _balanceError(String? text) => widget.presenter
      .accountBalanceError(_category, text, accountId: widget.existing?.id);

  /// Minimum-payment rule shown and saved: the explicit pick, else the
  /// category default (credit card → % of balance; line/BNPL → pay in full).
  CreditMinimumRule get _minimumRule =>
      _minimumRuleChoice ?? defaultMinimumRuleFor(_category);

  bool get _isFixedMinimum => _minimumRule == CreditMinimumRule.fixedAmount;

  @override
  void initState() {
    super.initState();
    if (widget.parentAccountId != null) {
      _category = AccountCategory.savings;
    }
    if (widget.initialCategory != null) {
      _category = widget.initialCategory!;
    }

    final existing = widget.existing;
    if (existing != null) {
      _nameController.text = existing.name;
      _balanceController.text = widget.presenter
          .accountBalanceFieldValue(existing)
          .toStringAsFixed(2);
      _category = existing.category;
      _selectedColor = existing.colorHex;
      _iconKey = existing.icon;
      _maturityDate = existing.maturityDate;
      _linkedAccountId = existing.linkedAccountId;
      if (existing.goalTarget != null) {
        _goalTargetController.text = existing.goalTarget!.toStringAsFixed(2);
      }
      if (existing.creditLimit != null) {
        _creditLimitController.text = existing.creditLimit!.toStringAsFixed(2);
      }
      _postsOnReceipt = existing.postsOnReceipt;
      // Only a card still offered: the picker cannot show one that is not.
      final billedWith = existing.billedWithAccountId;
      _billedWithAccountId =
          _billedWithOptions.any((a) => a.id == billedWith) ? billedWith : null;
      if (existing.financeChargeRate != null) {
        // Stored as a fraction (0.03); edited as a percent (3).
        _financeRateController.text =
            (existing.financeChargeRate! * 100).toStringAsFixed(2);
      }
      _statementDay = existing.statementDay;
      _paymentDueDay = existing.paymentDueDay;
      _dueDaysAfterStatement = existing.dueDaysAfterStatement;
      _dueAfterStatement = existing.dueDaysAfterStatement != null;
      // A saved credit account keeps the rule it bills under; a non-credit
      // account being re-categorised follows the new category's default.
      _minimumRuleChoice =
          existing.isLiability ? existing.effectiveMinimumRule : null;
      if (existing.minimumFixedAmount != null) {
        _minimumFixedController.text =
            existing.minimumFixedAmount!.toStringAsFixed(2);
      }
      _creditBrand = existing.creditBrand;
      if (existing.accountLast4 != null) {
        _last4Controller.text = existing.accountLast4!;
      }
    }
  }

  /// Opens the icon/monogram picker and stores the chosen badge key.
  Future<void> _pickIcon() async {
    final chosen = await showAccountBadgePicker(
      context,
      current: _iconKey,
      category: _category,
      name: _nameController.text.trim(),
      colorHex: _selectedColor,
    );
    if (chosen != null && mounted) setState(() => _iconKey = chosen);
  }

  /// Applies a brand preset's defaults into the editable fields. The user can
  /// still override the finance rate afterwards.
  void _applyBrand(String? key) {
    setState(() {
      _creditBrand = key;
      final preset = creditBrandPresetByKey(key);
      if (preset != null) {
        _financeRateController.text =
            (preset.monthlyFinanceRate * 100).toStringAsFixed(2);
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    _goalTargetController.dispose();
    _creditLimitController.dispose();
    _financeRateController.dispose();
    _minimumFixedController.dispose();
    _last4Controller.dispose();
    super.dispose();
  }

  Future<void> _pickMaturityDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate:
          _maturityDate ?? DateTime.now().add(const Duration(days: 180)),
      firstDate: DateTime.now(),
      lastDate: DateTime(2035),
    );
    if (picked != null) setState(() => _maturityDate = picked);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);

    try {
      final id = widget.existing?.id ??
          '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(9999)}';
      final balance = widget.presenter.balanceFromField(
        _category,
        double.tryParse(_balanceController.text.replaceAll(',', '')) ?? 0,
        accountId: widget.existing?.id,
      );
      final goalTarget = _isGoal && _goalTargetController.text.isNotEmpty
          ? double.tryParse(_goalTargetController.text.replaceAll(',', ''))
          : null;

      final creditLimit = _isCredit && _creditLimitController.text.isNotEmpty
          ? double.tryParse(_creditLimitController.text.replaceAll(',', ''))
          : null;
      final financeRatePercent = _isCredit
          ? double.tryParse(_financeRateController.text.replaceAll(',', ''))
          : null;
      final minimumFixedAmount = _isCredit && _isFixedMinimum
          ? double.tryParse(_minimumFixedController.text.replaceAll(',', ''))
          : null;

      final account = FinancialAccount(
        id: id,
        name: _nameController.text.trim(),
        category: _category,
        parentAccountId: _effectiveParentId,
        balance: balance,
        colorHex: _selectedColor,
        // The badge choice: a catalog key / monogram sentinel, or the category
        // name as the "default" marker when the user hasn't picked one.
        icon: _iconKey.isEmpty ? _category.name : _iconKey,
        goalTarget: goalTarget,
        maturityDate: _isTimeDeposit ? _maturityDate : null,
        linkedAccountId:
            _category == AccountCategory.custodian ? _linkedAccountId : null,
        creditLimit: creditLimit,
        statementDay: _isCredit ? _statementDay : null,
        // Exactly one due rule is stored: a fixed day OR an offset from close.
        paymentDueDay: _isCredit && !_dueAfterStatement ? _paymentDueDay : null,
        dueDaysAfterStatement:
            _isCredit && _dueAfterStatement ? _dueDaysAfterStatement : null,
        // Always saved explicitly for credit, so a later change to the
        // category default never silently re-rules an existing account.
        minimumRule: _isCredit ? _minimumRule : null,
        minimumFixedAmount: minimumFixedAmount,
        // Stored as a fraction; entered as a percent.
        financeChargeRate:
            (financeRatePercent != null && financeRatePercent > 0)
                ? financeRatePercent / 100
                : null,
        creditBrand: _isCredit ? _creditBrand : null,
        accountLast4: _supportsLast4
            ? FinancialAccount.normalizeLast4(_last4Controller.text)
            : null,
        postsOnReceipt: _isCredit && _postsOnReceipt,
        billedWithAccountId: _isCredit ? _billedWithAccountId : null,
      );

      if (widget.existing != null) {
        await widget.presenter.updateAccount(account);
      } else {
        await widget.presenter.addAccount(account);
      }

      if (mounted) Navigator.pop(context);
    } catch (e) {
      // Surface persistence failures instead of swallowing them — otherwise a
      // failed save looks identical to a successful one. Mirrors the delete
      // handler and the web form's error feedback.
      if (!mounted) return;
      AppToast.error(context, 'Could not save account: $e');
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  /// Only an editable, top-level liquid account (bank / e-wallet / cash) can
  /// hold nested pockets (savings, goals, time deposits). Sub-accounts and
  /// non-liquid roles don't nest further.
  bool get _canAddPocket =>
      widget.existing != null &&
      widget.parentAccountId == null &&
      widget.existing!.parentAccountId == null &&
      widget.existing!.isLiquid;

  /// Opens a fresh form bound to this account as the parent so the user can add
  /// a pocket/goal/time deposit under it. Stacks over the current edit sheet and
  /// pops back to it on save.
  void _showAddPocket() {
    AppBottomSheet.show(
      context: context,
      title: 'Add Pocket',
      body: AccountSetupView(
        presenter: widget.presenter,
        parentAccountId: widget.existing!.id,
      ),
    );
  }

  /// Archive is a goal-lifecycle action (`archiveGoal`), offered only on a
  /// completed goal — the same rule as the Completed rows on the Goals screen
  /// ([TreasuryDashboardPresenter.canArchiveAccount]).
  bool get _canArchive {
    final existing = widget.existing;
    return existing != null &&
        TreasuryDashboardPresenter.canArchiveAccount(existing);
  }

  Future<void> _confirmArchive() async {
    final account = widget.existing!;
    final confirmed = await AppConfirmDialog.confirm(
      context: context,
      title: accountArchiveTitle(account),
      body: accountArchiveMessage(account),
      confirmLabel: 'Archive',
    );
    if (!confirmed || !mounted) return;

    setState(() => _isSubmitting = true);
    try {
      await widget.presenter.archiveGoal(account.id);
      if (!mounted) return;
      AppToast.success(context, accountArchivedToast(account));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'Could not archive account: $e');
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Account?'),
        content: Text(accountDeleteMessage(widget.existing!)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isSubmitting = true);
    try {
      await widget.presenter.deleteAccount(widget.existing!.id);
      if (mounted) Navigator.pop(context);
    } on StateError catch (e) {
      if (!mounted) return;
      AppToast.error(context, accountDeleteError(e));
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;

    // AppBottomSheet.show owns the chrome (handle, title, close) and keyboard
    // inset padding — render only the form body here.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: _AccountSetupForm(
            formKey: _formKey,
            nameController: _nameController,
            balanceController: _balanceController,
            balanceLabel: _balanceLabel,
            balanceHint: _balanceHint,
            balanceValidator: _balanceError,
            goalTargetController: _goalTargetController,
            creditLimitController: _creditLimitController,
            financeRateController: _financeRateController,
            availableCategories: _availableCategories,
            category: _category,
            onCategoryChanged: (c) => setState(() => _category = c!),
            selectedColor: _selectedColor,
            onColorSelected: (hex) => setState(() => _selectedColor = hex),
            iconKey: _iconKey,
            accountName: _nameController.text,
            onEditIcon: _pickIcon,
            maturityDate: _maturityDate,
            onPickMaturityDate: _pickMaturityDate,
            linkedAccountId: _linkedAccountId,
            onLinkedAccountChanged: (id) =>
                setState(() => _linkedAccountId = id),
            liquidAccounts: widget.presenter.liquidAccounts,
            statementDay: _statementDay,
            onStatementDayChanged: (d) => setState(() => _statementDay = d),
            paymentDueDay: _paymentDueDay,
            onPaymentDueDayChanged: (d) => setState(() => _paymentDueDay = d),
            dueAfterStatement: _dueAfterStatement,
            onDueModeChanged: (v) => setState(() => _dueAfterStatement = v),
            dueDaysAfterStatement: _dueDaysAfterStatement,
            onDueDaysAfterStatementChanged: (d) =>
                setState(() => _dueDaysAfterStatement = d),
            minimumRule: _minimumRule,
            onMinimumRuleChanged: (r) => setState(() => _minimumRuleChoice = r),
            isFixedMinimum: _isFixedMinimum,
            minimumFixedController: _minimumFixedController,
            creditBrand: _creditBrand,
            onBrandChanged: _applyBrand,
            postsOnReceipt: _postsOnReceipt,
            onPostsOnReceiptChanged: (v) => setState(() => _postsOnReceipt = v),
            billedWithOptions: _billedWithOptions,
            billedWithAccountId: _billedWithAccountId,
            onBilledWithChanged: (id) =>
                setState(() => _billedWithAccountId = id),
            isGoal: _isGoal,
            isTimeDeposit: _isTimeDeposit,
            isCustodian: _isCustodian,
            isCredit: _isCredit,
            supportsLast4: _supportsLast4,
            last4Controller: _last4Controller,
            isEdit: isEdit,
            isSubmitting: _isSubmitting,
            onSubmit: _submit,
            onDelete: isEdit ? _confirmDelete : null,
            onArchive: _canArchive ? _confirmArchive : null,
            onAddSubAccount: _canAddPocket ? _showAddPocket : null,
          ),
        ),
      ],
    );
  }
}

// ─── Form widget (separated so it can live inside AppBottomSheet.show body) ───

class _AccountSetupForm extends StatelessWidget {
  final GlobalKey<FormState> formKey;
  final TextEditingController nameController;
  final TextEditingController balanceController;
  final String balanceLabel;
  final String? balanceHint;
  final FormFieldValidator<String>? balanceValidator;
  final TextEditingController goalTargetController;
  final TextEditingController creditLimitController;
  final TextEditingController financeRateController;
  final TextEditingController last4Controller;
  final bool supportsLast4;
  final List<AccountCategory> availableCategories;
  final AccountCategory category;
  final ValueChanged<AccountCategory?> onCategoryChanged;
  final String selectedColor;
  final ValueChanged<String> onColorSelected;
  final String iconKey;
  final String accountName;
  final VoidCallback onEditIcon;
  final DateTime? maturityDate;
  final VoidCallback onPickMaturityDate;
  final String? linkedAccountId;
  final ValueChanged<String?> onLinkedAccountChanged;
  final List<FinancialAccount> liquidAccounts;
  final int? statementDay;
  final ValueChanged<int?> onStatementDayChanged;
  final int? paymentDueDay;
  final ValueChanged<int?> onPaymentDueDayChanged;
  final bool dueAfterStatement;
  final ValueChanged<bool> onDueModeChanged;
  final int? dueDaysAfterStatement;
  final ValueChanged<int?> onDueDaysAfterStatementChanged;
  final CreditMinimumRule minimumRule;
  final ValueChanged<CreditMinimumRule> onMinimumRuleChanged;
  final bool isFixedMinimum;
  final TextEditingController minimumFixedController;
  final String? creditBrand;
  final ValueChanged<String?> onBrandChanged;
  final bool postsOnReceipt;
  final ValueChanged<bool> onPostsOnReceiptChanged;
  final List<FinancialAccount> billedWithOptions;
  final String? billedWithAccountId;
  final ValueChanged<String?> onBilledWithChanged;
  final bool isGoal;
  final bool isTimeDeposit;
  final bool isCustodian;
  final bool isCredit;
  final bool isEdit;
  final bool isSubmitting;
  final VoidCallback onSubmit;
  final VoidCallback? onDelete;

  /// Archives a completed goal. Null hides the button (not a completed goal,
  /// or a new account).
  final VoidCallback? onArchive;

  /// Opens a nested sub-account (pocket/goal/time deposit) form. Null when the
  /// account can't hold pockets (not an editable liquid parent).
  final VoidCallback? onAddSubAccount;

  const _AccountSetupForm({
    required this.formKey,
    required this.nameController,
    required this.balanceController,
    required this.balanceLabel,
    this.balanceHint,
    this.balanceValidator,
    required this.goalTargetController,
    required this.creditLimitController,
    required this.financeRateController,
    required this.availableCategories,
    required this.category,
    required this.onCategoryChanged,
    required this.selectedColor,
    required this.onColorSelected,
    required this.iconKey,
    required this.accountName,
    required this.onEditIcon,
    required this.maturityDate,
    required this.onPickMaturityDate,
    required this.linkedAccountId,
    required this.onLinkedAccountChanged,
    required this.liquidAccounts,
    required this.statementDay,
    required this.onStatementDayChanged,
    required this.paymentDueDay,
    required this.onPaymentDueDayChanged,
    required this.dueAfterStatement,
    required this.onDueModeChanged,
    required this.dueDaysAfterStatement,
    required this.onDueDaysAfterStatementChanged,
    required this.minimumRule,
    required this.onMinimumRuleChanged,
    required this.isFixedMinimum,
    required this.minimumFixedController,
    required this.creditBrand,
    required this.onBrandChanged,
    required this.postsOnReceipt,
    required this.onPostsOnReceiptChanged,
    required this.billedWithOptions,
    required this.billedWithAccountId,
    required this.onBilledWithChanged,
    required this.isGoal,
    required this.isTimeDeposit,
    required this.isCustodian,
    required this.isCredit,
    required this.supportsLast4,
    required this.last4Controller,
    required this.isEdit,
    required this.isSubmitting,
    required this.onSubmit,
    required this.onDelete,
    this.onArchive,
    required this.onAddSubAccount,
  });

  @override
  Widget build(BuildContext context) {
    return Form(
      key: formKey,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Account details card
            AppCard(
              variant: AppCardVariant.outlined,
              child: Column(
                children: [
                  SheetLabeledField(
                    label: 'Account Name',
                    child: TextFormField(
                      controller: nameController,
                      decoration: sheetFieldDecoration(context),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Enter account name'
                          : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _CategoryDropdown(
                          categories: availableCategories,
                          value: category,
                          onChanged: onCategoryChanged,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SheetLabeledField(
                          label: balanceLabel,
                          child: TextFormField(
                            controller: balanceController,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            inputFormatters: amountInputFormatters,
                            decoration: sheetFieldDecoration(
                              context,
                              prefixText: '₱ ',
                              helperText: balanceHint,
                            ).copyWith(helperMaxLines: 3, errorMaxLines: 3),
                            validator: balanceValidator,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (supportsLast4) ...[
                    const SizedBox(height: 12),
                    SheetLabeledField(
                      label: 'Card / Account Last 4 Digits (Optional)',
                      child: TextFormField(
                        controller: last4Controller,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(4),
                        ],
                        decoration: sheetFieldDecoration(
                          context,
                          prefixText: '•••• ',
                          hint: '1234',
                          helperText:
                              'Used by Capture Inbox and Nudgy to match notifications & receipts',
                        ).copyWith(helperMaxLines: 2),
                        validator: (v) {
                          final trimmed = v?.trim() ?? '';
                          if (trimmed.isEmpty) return null;
                          if (trimmed.length < 3) {
                            return 'Enter 3–4 digits or leave blank';
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Icon / monogram picker card
            AppCard(
              variant: AppCardVariant.outlined,
              header: Text(
                'Icon',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              child: InkWell(
                onTap: onEditIcon,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      AccountBadge(
                        category: category,
                        name: accountName,
                        iconKey: iconKey,
                        colorHex: selectedColor,
                        size: 44,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Tap to choose an icon or monogram',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Color picker card
            AppCard(
              variant: AppCardVariant.outlined,
              header: Text(
                'Color',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              child: _ColorPicker(
                options: kAccountColorOptions,
                selected: selectedColor,
                onSelected: onColorSelected,
              ),
            ),
            const SizedBox(height: 12),

            // Conditional fields
            if (isGoal) ...[
              SheetLabeledField(
                label: 'Goal Target',
                child: TextFormField(
                  controller: goalTargetController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: amountInputFormatters,
                  decoration: sheetFieldDecoration(
                    context,
                    prefixText: '₱ ',
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (isTimeDeposit) ...[
              _MaturityDateRow(date: maturityDate, onTap: onPickMaturityDate),
              const SizedBox(height: 12),
            ],
            if (isCustodian) ...[
              _StoredInDropdown(
                accounts: liquidAccounts,
                selectedId: linkedAccountId,
                onChanged: onLinkedAccountChanged,
              ),
              const SizedBox(height: 12),
            ],
            if (isCredit) ...[
              _CreditDetailsCard(
                creditLimitController: creditLimitController,
                financeRateController: financeRateController,
                statementDay: statementDay,
                onStatementDayChanged: onStatementDayChanged,
                paymentDueDay: paymentDueDay,
                onPaymentDueDayChanged: onPaymentDueDayChanged,
                dueAfterStatement: dueAfterStatement,
                onDueModeChanged: onDueModeChanged,
                dueDaysAfterStatement: dueDaysAfterStatement,
                onDueDaysAfterStatementChanged: onDueDaysAfterStatementChanged,
                minimumRule: minimumRule,
                onMinimumRuleChanged: onMinimumRuleChanged,
                isFixedMinimum: isFixedMinimum,
                minimumFixedController: minimumFixedController,
                creditBrand: creditBrand,
                onBrandChanged: onBrandChanged,
                postsOnReceipt: postsOnReceipt,
                onPostsOnReceiptChanged: onPostsOnReceiptChanged,
                billedWithOptions: billedWithOptions,
                billedWithAccountId: billedWithAccountId,
                onBilledWithChanged: onBilledWithChanged,
              ),
              const SizedBox(height: 12),
            ],

            const SizedBox(height: 8),

            // Save button
            AppPrimaryButton(
              label: isEdit ? 'Save' : 'Add Account',
              onPressed: isSubmitting ? null : onSubmit,
              isLoading: isSubmitting,
            ),

            // Add a nested pocket / goal under this liquid account (edit only).
            if (onAddSubAccount != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: isSubmitting ? null : onAddSubAccount,
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: const Text('Add savings pocket / goal'),
              ),
            ],

            // Archive (completed goals only, edit only)
            if (onArchive != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('accountSetup.archive'),
                onPressed: isSubmitting ? null : onArchive,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                ),
                icon: const Icon(Icons.inventory_2_outlined, size: 18),
                label: const Text('Archive goal'),
              ),
            ],

            // Delete button (edit only)
            if (onDelete != null) ...[
              const SizedBox(height: 8),
              AppDestructiveButton(
                label: 'Delete Account',
                leading: Icons.delete_outline_rounded,
                onPressed: isSubmitting ? null : onDelete,
                isLoading: isSubmitting,
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

// ─── Sub-widgets ──────────────────────────────────────────────────────────────

class _CategoryDropdown extends StatelessWidget {
  final List<AccountCategory> categories;
  final AccountCategory value;
  final ValueChanged<AccountCategory?> onChanged;

  const _CategoryDropdown({
    required this.categories,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SheetLabeledField(
      label: 'Category',
      child: DropdownButtonFormField<AccountCategory>(
        initialValue: value,
        decoration: sheetFieldDecoration(context),
        items: categories
            .map((c) => DropdownMenuItem(value: c, child: Text(c.label)))
            .toList(),
        onChanged: onChanged,
      ),
    );
  }
}

class _ColorPicker extends StatelessWidget {
  final List<String> options;
  final String selected;
  final ValueChanged<String> onSelected;

  const _ColorPicker({
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  Color _parse(String hex) {
    try {
      final clean = hex.replaceFirst('#', '');
      return Color(int.parse('FF$clean', radix: 16));
    } catch (_) {
      return Colors.blue;
    }
  }

  String _toHex(Color color) {
    final r = (color.r * 255).round().clamp(0, 255);
    final g = (color.g * 255).round().clamp(0, 255);
    final b = (color.b * 255).round().clamp(0, 255);
    return '#${r.toRadixString(16).padLeft(2, '0')}'
            '${g.toRadixString(16).padLeft(2, '0')}'
            '${b.toRadixString(16).padLeft(2, '0')}'
        .toUpperCase();
  }

  bool _isPreset(String hex) =>
      options.any((o) => o.toLowerCase() == hex.toLowerCase());

  void _openCustomPicker(BuildContext context) {
    Color pickerColor = _parse(selected);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom Color'),
        content: SingleChildScrollView(
          child: HueRingPicker(
            pickerColor: pickerColor,
            onColorChanged: (c) => pickerColor = c,
            enableAlpha: false,
            displayThumbColor: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              onSelected(_toHex(pickerColor));
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isCustom = !_isPreset(selected);

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        ...options.map((hex) {
          final color = _parse(hex);
          final isSelected = hex.toLowerCase() == selected.toLowerCase();
          // Contrast the ring/check against the swatch itself, not a fixed
          // white — otherwise a pale swatch in light mode shows an invisible
          // selection.
          final onSwatch = accountBadgeForeground(color);
          return Semantics(
            label: 'Color $hex',
            selected: isSelected,
            child: GestureDetector(
              onTap: () => onSelected(hex),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: isSelected
                      ? Border.all(color: onSwatch, width: 2.5)
                      : null,
                  boxShadow: isSelected
                      ? [
                          BoxShadow(
                              color: color.withValues(alpha: 0.5),
                              blurRadius: 6)
                        ]
                      : null,
                ),
                child: isSelected
                    ? Icon(Icons.check, color: onSwatch, size: 18)
                    : null,
              ),
            ),
          );
        }),
        // Custom color swatch
        Semantics(
          label: 'Pick custom color',
          child: GestureDetector(
            onTap: () => _openCustomPicker(context),
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isCustom
                      ? accountBadgeForeground(_parse(selected))
                      : Theme.of(context).colorScheme.outlineVariant,
                  width: isCustom ? 2.5 : 1.5,
                ),
                color: isCustom ? _parse(selected) : Colors.transparent,
                boxShadow: isCustom
                    ? [
                        BoxShadow(
                            color: _parse(selected).withValues(alpha: 0.5),
                            blurRadius: 6)
                      ]
                    : null,
              ),
              child: isCustom
                  ? Icon(
                      Icons.check,
                      color: accountBadgeForeground(_parse(selected)),
                      size: 18,
                    )
                  : Icon(
                      Icons.colorize_rounded,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurfaceVariant
                          .withValues(alpha: 0.6),
                      size: 18,
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MaturityDateRow extends StatelessWidget {
  final DateTime? date;
  final VoidCallback onTap;

  const _MaturityDateRow({required this.date, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AppCard(
        variant: AppCardVariant.outlined,
        child: Row(
          children: [
            Icon(Icons.event_outlined, color: cs.onSurfaceVariant, size: 18),
            const SizedBox(width: 12),
            Text(
              date != null
                  ? 'Matures: ${date!.year}-${date!.month.toString().padLeft(2, '0')}-${date!.day.toString().padLeft(2, '0')}'
                  : 'Maturity Date',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: date != null ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Credit-only details: brand preset, limit, statement/due rule, minimum
/// payment rule, finance rate.
class _CreditDetailsCard extends StatelessWidget {
  final TextEditingController creditLimitController;
  final TextEditingController financeRateController;
  final int? statementDay;
  final ValueChanged<int?> onStatementDayChanged;
  final int? paymentDueDay;
  final ValueChanged<int?> onPaymentDueDayChanged;
  final bool dueAfterStatement;
  final ValueChanged<bool> onDueModeChanged;
  final int? dueDaysAfterStatement;
  final ValueChanged<int?> onDueDaysAfterStatementChanged;
  final CreditMinimumRule minimumRule;
  final ValueChanged<CreditMinimumRule> onMinimumRuleChanged;
  final bool isFixedMinimum;
  final TextEditingController minimumFixedController;
  final String? creditBrand;
  final ValueChanged<String?> onBrandChanged;
  final bool postsOnReceipt;
  final ValueChanged<bool> onPostsOnReceiptChanged;
  final List<FinancialAccount> billedWithOptions;
  final String? billedWithAccountId;
  final ValueChanged<String?> onBilledWithChanged;

  const _CreditDetailsCard({
    required this.creditLimitController,
    required this.financeRateController,
    required this.statementDay,
    required this.onStatementDayChanged,
    required this.paymentDueDay,
    required this.onPaymentDueDayChanged,
    required this.dueAfterStatement,
    required this.onDueModeChanged,
    required this.dueDaysAfterStatement,
    required this.onDueDaysAfterStatementChanged,
    required this.minimumRule,
    required this.onMinimumRuleChanged,
    required this.isFixedMinimum,
    required this.minimumFixedController,
    required this.creditBrand,
    required this.onBrandChanged,
    required this.postsOnReceipt,
    required this.onPostsOnReceiptChanged,
    required this.billedWithOptions,
    required this.billedWithAccountId,
    required this.onBilledWithChanged,
  });

  bool get _isSubLimit => billedWithAccountId != null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AppCard(
      variant: AppCardVariant.outlined,
      header: Text(
        'Credit details',
        style:
            theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Brand preset — seeds the finance rate when picked.
          SheetLabeledField(
            label: 'Card type (optional)',
            child: DropdownButtonFormField<String?>(
              initialValue: creditBrand,
              decoration: sheetFieldDecoration(
                context,
                helperText: 'Pick a card to prefill its finance rate',
              ),
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text('— Manual —',
                      style: TextStyle(color: cs.onSurfaceVariant)),
                ),
                ...kCreditBrandPresets.map(
                  (p) => DropdownMenuItem<String?>(
                      value: p.key, child: Text(p.label)),
                ),
              ],
              onChanged: onBrandChanged,
            ),
          ),
          const SizedBox(height: 12),
          SheetLabeledField(
            label: 'Credit Limit',
            child: TextFormField(
              controller: creditLimitController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: amountInputFormatters,
              // Blank is fine (no limit); anything else must parse, or a typo
              // like "1.2.3" would be saved as no limit with no warning.
              validator: optionalAmountValidator,
              decoration: sheetFieldDecoration(
                context,
                prefixText: '₱ ',
              ),
            ),
          ),
          if (billedWithOptions.isNotEmpty) ...[
            const SizedBox(height: 12),
            // A second limit on the same card, e.g. BPI's installment-only
            // "Madness" limit: no statement of its own.
            SheetLabeledField(
              label: 'Bills with (optional)',
              child: DropdownButtonFormField<String?>(
                key: const ValueKey('account.billedWith'),
                initialValue: billedWithAccountId,
                isExpanded: true,
                decoration: sheetFieldDecoration(
                  context,
                  helperText: _billedWithHelp,
                ).copyWith(helperMaxLines: 3),
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text('— Its own statement —',
                        style: TextStyle(color: cs.onSurfaceVariant)),
                  ),
                  ...billedWithOptions.map(
                    (a) => DropdownMenuItem<String?>(
                        value: a.id,
                        child: Text(a.name, overflow: TextOverflow.ellipsis)),
                  ),
                ],
                onChanged: onBilledWithChanged,
              ),
            ),
          ],
          // A sub-limit's statement, due date, minimum and rate are the
          // card's, so there is nothing to set here.
          if (!_isSubLimit) ...[
            const SizedBox(height: 12),
            SheetLabeledField(
              label: 'Payment due',
              child: _FullWidthSegments<bool>(
                selected: dueAfterStatement,
                onChanged: onDueModeChanged,
                segments: _dueModeSegments,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _DayNumberDropdown(
                    label: 'Statement day',
                    value: statementDay,
                    onChanged: onStatementDayChanged,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  // Keyed per mode: the two pickers hold different numbers, and
                  // a shared FormField state would carry one into the other.
                  child: dueAfterStatement
                      ? _DayNumberDropdown(
                          key: const ValueKey('due-days-after'),
                          label: 'Due after',
                          value: dueDaysAfterStatement,
                          max: kMaxDueDaysAfterStatement,
                          itemLabel: _daysAfterLabel,
                          onChanged: onDueDaysAfterStatementChanged,
                        )
                      : _DayNumberDropdown(
                          key: const ValueKey('due-day-of-month'),
                          label: 'Due day',
                          value: paymentDueDay,
                          onChanged: onPaymentDueDayChanged,
                        ),
                ),
              ],
            ),
            if (dueAfterStatement) ...[
              const SizedBox(height: 6),
              Text(
                _dueAfterStatementHelp,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 12),
            SheetLabeledField(
              label: 'Minimum payment',
              child: _FullWidthSegments<CreditMinimumRule>(
                selected: minimumRule,
                onChanged: onMinimumRuleChanged,
                segments: _minimumRuleSegments,
              ),
            ),
            if (isFixedMinimum) ...[
              const SizedBox(height: 12),
              SheetLabeledField(
                label: 'Minimum amount',
                child: TextFormField(
                  controller: minimumFixedController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: amountInputFormatters,
                  decoration: sheetFieldDecoration(
                    context,
                    prefixText: '₱ ',
                    helperText: 'e.g. a monthly installment',
                  ),
                  validator: positiveAmountValidator,
                ),
              ),
            ],
            const SizedBox(height: 12),
            SheetLabeledField(
              label: 'Monthly finance rate',
              child: TextFormField(
                controller: financeRateController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: amountInputFormatters,
                decoration: sheetFieldDecoration(
                  context,
                  suffixText: '% / mo',
                  helperText: 'Interest on unpaid balance (BSP cap 3%)',
                ),
              ),
            ),
            const SizedBox(height: 4),
            // Plan 072: Shopee PayLater style lenders bill an order when it is
            // received, so its purchases get a received date.
            SwitchListTile(
              key: const ValueKey('account.postsOnReceipt'),
              contentPadding: EdgeInsets.zero,
              value: postsOnReceipt,
              onChanged: onPostsOnReceiptChanged,
              title: const Text('Charges post when the order is received'),
              subtitle: Text(
                'For Shopee PayLater, Lazada PayLater and similar. Lets you '
                'set a received date so an order lands on the right statement.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

const _dueModeSegments = <({bool value, String label, IconData? icon})>[
  (value: false, label: 'Day of month', icon: null),
  (value: true, label: 'Days after statement', icon: null),
];

const _minimumRuleSegments =
    <({CreditMinimumRule value, String label, IconData? icon})>[
  (
    value: CreditMinimumRule.percentOfBalance,
    label: '% of balance',
    icon: null
  ),
  (value: CreditMinimumRule.fixedAmount, label: 'Fixed amount', icon: null),
  (value: CreditMinimumRule.payInFull, label: 'Pay in full', icon: null),
];

const _billedWithHelp =
    'For a separate limit on the same card, like BPI Madness. Its '
    'installments use this limit; each month is billed on that card\'s '
    'statement.';

const _dueAfterStatementHelp =
    'Some issuers count days from the statement, e.g. due 15 days after.';

String _daysAfterLabel(int d) => d == 1 ? '1 day' : '$d days';

/// [AppSegmentedControl] stretched to the field width, with tighter segment
/// padding so three labels fit a phone-width sheet without truncating.
class _FullWidthSegments<T> extends StatelessWidget {
  final List<({T value, String label, IconData? icon})> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  const _FullWidthSegments({
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: AppSegmentedControl<T>(
        segments: segments,
        selected: selected,
        onChanged: onChanged,
        style: const ButtonStyle(
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
        ),
      ),
    );
  }
}

/// Dropdown for choosing a day number: a day of month (1–28 by default, to
/// stay valid in February) or, with [max], a count of days.
class _DayNumberDropdown extends StatelessWidget {
  final String label;
  final int? value;
  final int max;
  final String Function(int)? itemLabel;
  final ValueChanged<int?> onChanged;

  const _DayNumberDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.max = 28,
    this.itemLabel,
  });

  @override
  Widget build(BuildContext context) {
    return SheetLabeledField(
      label: label,
      child: DropdownButtonFormField<int?>(
        initialValue: value,
        isExpanded: true,
        decoration: sheetFieldDecoration(context),
        items: [
          DropdownMenuItem<int?>(
            value: null,
            child: Text('—',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          for (int d = 1; d <= max; d++)
            DropdownMenuItem<int?>(
                value: d, child: Text(itemLabel?.call(d) ?? '$d')),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

class _StoredInDropdown extends StatelessWidget {
  final List<FinancialAccount> accounts;
  final String? selectedId;
  final ValueChanged<String?> onChanged;

  const _StoredInDropdown({
    required this.accounts,
    required this.selectedId,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    // Guard against a dangling link: if the previously-stored account was since
    // deleted/deactivated it won't be in [accounts], and feeding a value with no
    // matching item trips DropdownButton's "exactly one item" assertion and
    // crashes the edit sheet. Fall back to "not linked". Mirrors the web form.
    final safeSelected =
        accounts.any((a) => a.id == selectedId) ? selectedId : null;
    return SheetLabeledField(
      label: 'Stored in account (optional)',
      child: DropdownButtonFormField<String>(
        initialValue: safeSelected,
        decoration: sheetFieldDecoration(
          context,
          helperText: 'These funds physically live in this account',
        ),
        items: [
          DropdownMenuItem<String>(
            value: null,
            child: Text(
              '— Not linked —',
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
          ...accounts.map((a) =>
              DropdownMenuItem<String>(value: a.id, child: Text(a.name))),
        ],
        onChanged: onChanged,
      ),
    );
  }
}
