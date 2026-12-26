import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../../app_colors.dart';
import '../../../../models/finance/captured_transaction.dart';
import '../../../../models/finance/finance_category.dart';
import '../../../../models/finance/finance_parse_result.dart';
import '../../../../models/finance/financial_account.dart';
import '../../../../models/finance/transaction_record.dart';
import '../../../../presenters/capture_inbox_presenter.dart';
import '../../../../utils/app_radii.dart';
import '../../../../utils/finance_format.dart';
import '../../../widgets/system/system.dart';
import '../../widgets/web_widgets.dart';

/// Desktop Capture Inbox for Treasury Web.
///
/// Notifications captured on the user's Android phone sync via Supabase
/// (`finance_capture_inbox`) into [CaptureInboxPresenter]. Approving or
/// declining a row here writes to the ledger + inbox and syncs back to mobile
/// automatically.
class WebCaptureInboxPage extends StatefulWidget {
  final CaptureInboxPresenter presenter;
  final Widget? trailing;

  const WebCaptureInboxPage({
    super.key,
    required this.presenter,
    this.trailing,
  });

  @override
  State<WebCaptureInboxPage> createState() => _WebCaptureInboxPageState();
}

class _WebCaptureInboxPageState extends State<WebCaptureInboxPage> {
  bool _resolvedOpen = false;

  CaptureInboxPresenter get _p => widget.presenter;

  Future<void> _approve(CapturedTransaction item) async {
    try {
      final posted = await _p.approve(item.id);
      if (!mounted || posted == null) return;
      final twins = _p.lastAutoDeclinedLabels;
      final twinNote =
          twins.isEmpty ? '' : ' · ${twins.join(', ')} duplicate declined';
      AppToast.action(
        context,
        message:
            'Added ${formatPeso(posted.amount)} · ${posted.description}$twinNote',
        actionLabel: 'Undo',
        onAction: () => _p.undo(item.id),
        duration: const Duration(seconds: 6),
      );
    } on StateError {
      if (!mounted) return;
      final first = item.missing.isEmpty ? null : item.missing.first;
      AppToast.error(
        context,
        first == null
            ? 'This capture is missing required fields.'
            : 'Needs ${first.label.toLowerCase()} first.',
      );
    }
  }

  Future<void> _decline(CapturedTransaction item) async {
    await _p.decline(item.id);
    if (!mounted) return;
    AppToast.undo(
      context,
      message: 'Declined "${item.draft.description}"',
      onUndo: () => _p.undo(item.id),
    );
  }

  Future<void> _approveAll() async {
    final n = await _p.approveAllReady();
    if (!mounted) return;
    AppToast.success(
      context,
      'Approved $n transaction${n == 1 ? '' : 's'}',
    );
  }

  Future<void> _declineAll() async {
    final ok = await AppConfirmDialog.confirm(
      context: context,
      title: 'Decline all ${_p.pendingCount} captures?',
      body: 'Every waiting notification will be dismissed. You can still undo '
          'individual items from Recently Resolved.',
      confirmLabel: 'Decline all',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    final n = await _p.declineAll();
    if (!mounted) return;
    AppToast.show(context, 'Declined $n capture${n == 1 ? '' : 's'}');
  }

  Future<void> _openEdit(CapturedTransaction item) async {
    await showWebDialog<void>(
      context,
      builder: (_) => _WebCaptureEditDialog(presenter: _p, item: item),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _p,
      builder: (context, _) {
        final pending = _p.pending;
        final resolved = _p.recentlyResolved;
        final readyCount = _p.readyCount;
        final subtitle = pending.isEmpty
            ? 'Synced from Android · all caught up'
            : '${pending.length} waiting for review · $readyCount ready to approve';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WebPageHeaderV2(
              title: 'Capture Inbox',
              subtitle: subtitle,
              actions: [
                if (pending.isNotEmpty)
                  OutlinedButton(
                    onPressed: _declineAll,
                    child: const Text('Decline all'),
                  ),
                if (readyCount > 0)
                  FilledButton.icon(
                    onPressed: _approveAll,
                    icon: const Icon(Icons.done_all_rounded, size: 18),
                    label: Text('Approve all ready ($readyCount)'),
                  ),
                if (widget.trailing != null) widget.trailing!,
              ],
            ),
            const SizedBox(height: WebInsets.lg),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (pending.isEmpty)
                      _EmptyInboxCard(hasResolved: resolved.isNotEmpty)
                    else
                      for (final item in pending) ...[
                        _WebCaptureCard(
                          presenter: _p,
                          item: item,
                          onEdit: () => _openEdit(item),
                          onApprove: () => _approve(item),
                          onDecline: () => _decline(item),
                        ),
                        const SizedBox(height: WebInsets.md),
                      ],
                    if (resolved.isNotEmpty) ...[
                      const SizedBox(height: WebInsets.md),
                      _ResolvedSection(
                        items: resolved,
                        expanded: _resolvedOpen,
                        onToggle: () =>
                            setState(() => _resolvedOpen = !_resolvedOpen),
                        onUndo: (item) async {
                          await _p.undo(item.id);
                          if (!mounted) return;
                          AppToast.show(
                            this.context,
                            'Moved "${item.draft.description}" back to Inbox',
                          );
                        },
                      ),
                    ],
                    const SizedBox(height: WebInsets.xl),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _EmptyInboxCard extends StatelessWidget {
  final bool hasResolved;
  const _EmptyInboxCard({required this.hasResolved});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 44),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: AppRadii.lgBorder,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.12),
              borderRadius: AppRadii.mdBorder,
            ),
            alignment: Alignment.center,
            child: Icon(Icons.inbox_rounded, color: cs.primary, size: 26),
          ),
          const SizedBox(height: 14),
          Text(
            hasResolved ? 'Inbox is clear' : 'No captured notifications yet',
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(
              'Bank and e-wallet notifications captured on your Android phone '
              'sync here automatically so you can review and approve them from '
              'your desktop.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _WebCaptureCard extends StatefulWidget {
  final CaptureInboxPresenter presenter;
  final CapturedTransaction item;
  final VoidCallback onEdit;
  final VoidCallback onApprove;
  final VoidCallback onDecline;

  const _WebCaptureCard({
    required this.presenter,
    required this.item,
    required this.onEdit,
    required this.onApprove,
    required this.onDecline,
  });

  @override
  State<_WebCaptureCard> createState() => _WebCaptureCardState();
}

class _WebCaptureCardState extends State<_WebCaptureCard> {
  bool _showRaw = false;

  static final _timeFmt = DateFormat('MMM d · h:mm a');

  Color _typeColor(BuildContext context, TransactionType? t) {
    final cs = Theme.of(context).colorScheme;
    return switch (t) {
      TransactionType.inflow => context.appColors.success,
      TransactionType.outflow => cs.error,
      TransactionType.transfer => cs.primary,
      null => cs.onSurfaceVariant,
    };
  }

  IconData _typeIcon(TransactionType? t) => switch (t) {
        TransactionType.inflow => Icons.arrow_downward_rounded,
        TransactionType.outflow => Icons.arrow_upward_rounded,
        TransactionType.transfer => Icons.swap_horiz_rounded,
        null => Icons.help_outline_rounded,
      };

  String _amountText(double? amount, TransactionType? t) {
    if (amount == null) return '—';
    final f = formatPeso(amount);
    return switch (t) {
      TransactionType.inflow => '+$f',
      TransactionType.outflow => '−$f',
      _ => f,
    };
  }

  String _accountLabel(FinancialAccount a) =>
      a.accountLast4 != null ? '${a.name} (•••• ${a.accountLast4})' : a.name;

  Future<void> _setType(TransactionType picked) async {
    var draft = widget.item.draft.copyWith(type: picked);
    if (picked == TransactionType.transfer) {
      draft = draft.copyWith(categoryId: FinanceCategory.transferCategoryId);
    } else if (draft.categoryId == FinanceCategory.transferCategoryId) {
      draft = ParsedTransaction(
        amount: draft.amount,
        type: picked,
        accountId: draft.accountId,
        description: draft.description,
        descriptionIsClean: draft.descriptionIsClean,
        date: draft.date,
        note: draft.note,
      );
    }
    await widget.presenter.setDraft(widget.item.id, draft);
  }

  Future<void> _setAccount(String id, {required bool destination}) async {
    final draft = destination
        ? widget.item.draft.copyWith(transferToAccountId: id)
        : widget.item.draft.copyWith(accountId: id);
    await widget.presenter.setDraft(widget.item.id, draft);
    if (destination) return;
    final last4 = widget.item.accountLast4;
    if (last4 != null) {
      await widget.presenter.setLast4Account(last4, id);
    }
  }

  Future<void> _setCategory(String id) async {
    await widget.presenter.setDraft(
      widget.item.id,
      widget.item.draft.copyWith(categoryId: id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final item = widget.item;
    final d = item.draft;
    final color = _typeColor(context, d.type);
    final ready = item.isReady;
    final isTransfer = d.type == TransactionType.transfer;
    final twin = widget.presenter.twinOf(item);
    final duplicate =
        twin == null && widget.presenter.isPossibleDuplicate(item);
    final lowConfidence = item.confidence > 0 && item.confidence < 0.6;
    final accounts = widget.presenter.accounts;
    final wantCatType = d.type == TransactionType.inflow
        ? CategoryType.income
        : CategoryType.expense;
    final categories = widget.presenter.categories
        .where((c) => c.type == wantCatType)
        .toList();

    return Container(
      padding: const EdgeInsets.all(WebInsets.lg),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: AppRadii.lgBorder,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Meta row: source · time · badges
          Row(
            children: [
              Text(
                '${item.sourceLabel} · ${_timeFmt.format(item.capturedAt)}',
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              if (item.accountLast4 != null) ...[
                const SizedBox(width: 8),
                AppBadge(
                  text: '•••• ${item.accountLast4}',
                  color: cs.primary,
                ),
              ],
              const Spacer(),
              if (twin != null) ...[
                AppBadge(
                  text: 'Same as ${twin.sourceLabel}',
                  color: cs.secondary,
                ),
                const SizedBox(width: 6),
              ] else if (duplicate) ...[
                AppBadge(text: 'Possible duplicate', color: cs.secondary),
                const SizedBox(width: 6),
              ],
              if (lowConfidence && !duplicate && twin == null)
                AppBadge(text: 'Check this', color: cs.tertiary),
            ],
          ),
          const SizedBox(height: 12),
          // Title + amount
          Row(
            children: [
              AppIconBadge(
                icon: _typeIcon(d.type),
                color: color,
                size: 38,
                iconSize: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.description.isNotEmpty
                          ? d.description
                          : 'No description',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (!ready && item.missing.isNotEmpty)
                      Text(
                        'Needs ${item.missing.map((m) => m.label.toLowerCase()).join(', ')}',
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: cs.tertiary),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _amountText(d.amount, d.type),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: d.amount == null ? cs.onSurfaceVariant : color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Inline pickers + actions
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _InlineDropdown<TransactionType>(
                hint: 'Pick type',
                value: d.type,
                items: const [
                  DropdownMenuItem(
                    value: TransactionType.outflow,
                    child: Text('Expense'),
                  ),
                  DropdownMenuItem(
                    value: TransactionType.inflow,
                    child: Text('Income'),
                  ),
                  DropdownMenuItem(
                    value: TransactionType.transfer,
                    child: Text('Transfer'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) _setType(v);
                },
              ),
              _InlineDropdown<String>(
                hint: isTransfer ? 'From account' : 'Pick account',
                value: accounts.any((a) => a.id == d.accountId)
                    ? d.accountId
                    : null,
                items: [
                  for (final a in accounts)
                    DropdownMenuItem(
                      value: a.id,
                      child: Text(
                        _accountLabel(a),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) _setAccount(v, destination: false);
                },
              ),
              if (isTransfer)
                _InlineDropdown<String>(
                  hint: 'To account',
                  value: accounts.any((a) => a.id == d.transferToAccountId)
                      ? d.transferToAccountId
                      : null,
                  items: [
                    for (final a in accounts)
                      if (a.id != d.accountId)
                        DropdownMenuItem(
                          value: a.id,
                          child: Text(
                            _accountLabel(a),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                  ],
                  onChanged: (v) {
                    if (v != null) _setAccount(v, destination: true);
                  },
                )
              else if (d.type != null)
                _InlineDropdown<String>(
                  hint: 'Pick category',
                  value: categories.any((c) => c.id == d.categoryId)
                      ? d.categoryId
                      : null,
                  items: [
                    for (final c in categories)
                      DropdownMenuItem(
                        value: c.id,
                        child: Text(c.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) _setCategory(v);
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Footer: raw notification toggle + Edit / Decline / Approve
          Row(
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _showRaw = !_showRaw),
                style: TextButton.styleFrom(
                  foregroundColor: cs.onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: Icon(
                  _showRaw
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                ),
                label: Text(_showRaw ? 'Hide raw text' : 'Notification text'),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: widget.onEdit,
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit'),
              ),
              const SizedBox(width: 4),
              TextButton(
                onPressed: widget.onDecline,
                style:
                    TextButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
                child: const Text('Decline'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: ready ? widget.onApprove : null,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('Approve'),
              ),
            ],
          ),
          if (_showRaw) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: AppRadii.smBorder,
                border: Border.all(color: cs.outlineVariant),
              ),
              child: SelectableText(
                [
                  if (item.rawTitle.trim().isNotEmpty) item.rawTitle.trim(),
                  if (item.rawText.trim().isNotEmpty) item.rawText.trim(),
                ].join('\n'),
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

class _InlineDropdown<T> extends StatelessWidget {
  final String hint;
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  const _InlineDropdown({
    required this.hint,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final empty = value == null;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: empty
            ? cs.tertiaryContainer.withValues(alpha: 0.25)
            : cs.surfaceContainerHigh,
        borderRadius: AppRadii.smBorder,
        border: Border.all(
          color: empty ? cs.tertiary : cs.outlineVariant,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          hint: Text(
            hint,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: cs.tertiary,
            ),
          ),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
          isDense: true,
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _ResolvedSection extends StatelessWidget {
  final List<CapturedTransaction> items;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<CapturedTransaction> onUndo;

  const _ResolvedSection({
    required this.items,
    required this.expanded,
    required this.onToggle,
    required this.onUndo,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: AppRadii.lgBorder,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: AppRadii.lgBorder,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Text(
                    'Recently resolved (${items.length})',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: cs.outlineVariant),
            for (final item in items)
              ListTile(
                dense: true,
                title: Text(
                  item.draft.description.isNotEmpty
                      ? item.draft.description
                      : item.sourceLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${item.sourceLabel} · '
                  '${item.status == CaptureStatus.approved ? 'Approved' : 'Declined'}'
                  '${item.draft.amount != null ? ' · ${formatPeso(item.draft.amount!)}' : ''}',
                ),
                trailing: TextButton(
                  onPressed: () => onUndo(item),
                  child: const Text('Undo'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _WebCaptureEditDialog extends StatefulWidget {
  final CaptureInboxPresenter presenter;
  final CapturedTransaction item;

  const _WebCaptureEditDialog({
    required this.presenter,
    required this.item,
  });

  @override
  State<_WebCaptureEditDialog> createState() => _WebCaptureEditDialogState();
}

class _WebCaptureEditDialogState extends State<_WebCaptureEditDialog> {
  late final TextEditingController _amountCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _noteCtrl;
  late TransactionType _type;
  String? _accountId;
  String? _toAccountId;
  String? _categoryId;
  String? _error;

  @override
  void initState() {
    super.initState();
    final d = widget.item.draft;
    _amountCtrl = TextEditingController(
      text: d.amount != null ? d.amount!.toStringAsFixed(2) : '',
    );
    _descCtrl = TextEditingController(text: d.description);
    _noteCtrl = TextEditingController(text: d.note ?? '');
    _type = d.type ?? TransactionType.outflow;
    _accountId = d.accountId;
    _toAccountId = d.transferToAccountId;
    _categoryId = d.categoryId;
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _descCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save({required bool approve}) async {
    final amount = double.tryParse(_amountCtrl.text.replaceAll(',', '').trim());
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter a valid amount greater than 0.');
      return;
    }
    final isTransfer = _type == TransactionType.transfer;
    final nextDraft = ParsedTransaction(
      amount: amount,
      type: _type,
      accountId: _accountId,
      transferToAccountId: isTransfer ? _toAccountId : null,
      categoryId: isTransfer ? FinanceCategory.transferCategoryId : _categoryId,
      description: _descCtrl.text.trim(),
      descriptionIsClean: true,
      date: widget.item.draft.date ?? widget.item.capturedAt,
      note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
    );
    await widget.presenter.setDraft(widget.item.id, nextDraft);
    if (approve) {
      final updated = widget.presenter.byId(widget.item.id);
      if (updated == null || !updated.isReady) {
        setState(
            () => _error = 'Fill in all required fields before approving.');
        return;
      }
      await widget.presenter.approve(widget.item.id);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final accounts = widget.presenter.accounts;
    final wantCatType = _type == TransactionType.inflow
        ? CategoryType.income
        : CategoryType.expense;
    final categories = widget.presenter.categories
        .where((c) => c.type == wantCatType)
        .toList();

    return WebDialog(
      title: 'Edit captured transaction',
      subtitle: widget.item.sourceLabel,
      secondary: TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      primary: FilledButton(
        onPressed: () => _save(approve: true),
        child: const Text('Save & approve'),
      ),
      destructive: TextButton(
        onPressed: () => _save(approve: false),
        child: const Text('Save draft'),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_error != null) ...[
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: WebInsets.md),
          ],
          WebField(
            label: 'Description',
            child: WebInput(
              controller: _descCtrl,
              hint: 'Merchant or counterparty',
            ),
          ),
          const SizedBox(height: WebInsets.md),
          WebField(
            label: 'Amount (₱)',
            child: WebInput(
              controller: _amountCtrl,
              hint: '0.00',
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
              ],
            ),
          ),
          const SizedBox(height: WebInsets.md),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _InlineDropdown<TransactionType>(
                hint: 'Type',
                value: _type,
                items: const [
                  DropdownMenuItem(
                    value: TransactionType.outflow,
                    child: Text('Expense'),
                  ),
                  DropdownMenuItem(
                    value: TransactionType.inflow,
                    child: Text('Income'),
                  ),
                  DropdownMenuItem(
                    value: TransactionType.transfer,
                    child: Text('Transfer'),
                  ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _type = v;
                    if (v == TransactionType.transfer) {
                      _categoryId = FinanceCategory.transferCategoryId;
                    } else if (_categoryId ==
                        FinanceCategory.transferCategoryId) {
                      _categoryId = null;
                    }
                  });
                },
              ),
              _InlineDropdown<String>(
                hint: _type == TransactionType.transfer
                    ? 'From account'
                    : 'Account',
                value:
                    accounts.any((a) => a.id == _accountId) ? _accountId : null,
                items: [
                  for (final a in accounts)
                    DropdownMenuItem(value: a.id, child: Text(a.name)),
                ],
                onChanged: (v) => setState(() => _accountId = v),
              ),
              if (_type == TransactionType.transfer)
                _InlineDropdown<String>(
                  hint: 'To account',
                  value: accounts.any((a) => a.id == _toAccountId)
                      ? _toAccountId
                      : null,
                  items: [
                    for (final a in accounts)
                      if (a.id != _accountId)
                        DropdownMenuItem(value: a.id, child: Text(a.name)),
                  ],
                  onChanged: (v) => setState(() => _toAccountId = v),
                )
              else
                _InlineDropdown<String>(
                  hint: 'Category',
                  value: categories.any((c) => c.id == _categoryId)
                      ? _categoryId
                      : null,
                  items: [
                    for (final c in categories)
                      DropdownMenuItem(value: c.id, child: Text(c.name)),
                  ],
                  onChanged: (v) => setState(() => _categoryId = v),
                ),
            ],
          ),
          const SizedBox(height: WebInsets.md),
          WebField(
            label: 'Note (optional)',
            child: WebInput(
              controller: _noteCtrl,
              hint: 'Add a note…',
            ),
          ),
        ],
      ),
    );
  }
}
