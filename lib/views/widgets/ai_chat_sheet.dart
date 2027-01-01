import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../models/ai_chat_message.dart';
import '../../models/ai_coach_context.dart';
import '../../presenters/ai_coach_presenter.dart';
import '../../presenters/ledger_presenter.dart';
import '../../presenters/voice_input_presenter.dart';
import '../../services/ai_coach_service.dart';
import '../../services/clipboard_image_paste.dart';
import '../../services/speech_input_service.dart';
import '../app_lock/app_lock_exemption.dart';
import 'advisor_log_card.dart';
import 'advisor_memory_sheet.dart';
import 'chat_markdown.dart';
import 'on_device_model_picker.dart';
import 'system/system.dart';
import 'voice_mic_button.dart';

/// Entry point labels and icons per context.
const _entryMeta = {
  AiCoachEntryPoint.nutrition: (
    label: 'Nutrition Scan',
    icon: Icons.restaurant_outlined
  ),
  AiCoachEntryPoint.fasting: (
    label: 'Fast Commander',
    icon: Icons.timer_outlined
  ),
  AiCoachEntryPoint.stats: (
    label: 'Shadow Monarch',
    icon: Icons.bar_chart_outlined
  ),
  AiCoachEntryPoint.treasury: (
    label: 'Ledger Protocol',
    icon: Icons.account_balance_wallet_outlined
  ),
  AiCoachEntryPoint.financeAdvisor: (
    label: 'Nudgy',
    icon: Icons.savings_outlined
  ),
  AiCoachEntryPoint.general: (
    label: 'The System',
    icon: Icons.psychology_outlined
  ),
};

/// Default starter prompts shown in the empty chat state per [AiCoachEntryPoint]
/// when the caller does not pass an explicit `suggestions` override.
const _defaultSuggestions = <AiCoachEntryPoint, List<String>>{
  AiCoachEntryPoint.financeAdvisor: [
    'How am I tracking this month?',
    'What bills are coming up soon?',
    'Where did most of my money go?',
  ],
  AiCoachEntryPoint.treasury: [
    'How am I tracking this month?',
    'What bills are coming up soon?',
    'Where did most of my money go?',
  ],
  AiCoachEntryPoint.nutrition: [
    'How are my macros looking today?',
    'Suggest a high-protein meal idea',
    'How many calories do I have left?',
  ],
  AiCoachEntryPoint.fasting: [
    'How is my current fast going?',
    'Tips to stay focused while fasting',
    'What should I break my fast with?',
  ],
  AiCoachEntryPoint.stats: [
    'Summarize my weekly progress',
    'Which habit needs attention today?',
    'How close am I to my next level?',
  ],
  AiCoachEntryPoint.general: [
    'Give me a quick check-in for today',
    'What should I focus on next?',
    'Review my habits this week',
  ],
};

/// Shows the AI Coach chat sheet. Opens as a draggable bottom sheet.
///
/// Usage:
/// ```dart
/// AiChatSheet.show(context, presenter: aiCoachPresenter,
///     entryPoint: AiCoachEntryPoint.nutrition);
/// ```
class AiChatSheet extends StatelessWidget {
  final AiCoachPresenter presenter;
  final AiCoachEntryPoint entryPoint;
  final SpeechInputService? speechService;
  final bool autoStartVoice;
  final bool voiceAutoSend;

  const AiChatSheet({
    super.key,
    required this.presenter,
    required this.entryPoint,
    this.speechService,
    this.autoStartVoice = false,
    this.voiceAutoSend = true,
  });

  static Future<void> show(
    BuildContext context, {
    required AiCoachPresenter presenter,
    AiCoachEntryPoint entryPoint = AiCoachEntryPoint.general,
    SpeechInputService? speechService,
    String? initialPrompt,
    bool autoStartVoice = false,
    bool voiceAutoSend = true,
  }) {
    presenter.openSession(entryPoint);
    final prompt = initialPrompt?.trim();
    if (prompt != null && prompt.isNotEmpty && !presenter.isResponding) {
      presenter.send(prompt);
    }
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AiChatSheet(
        presenter: presenter,
        entryPoint: entryPoint,
        speechService: speechService,
        autoStartVoice: autoStartVoice,
        voiceAutoSend: voiceAutoSend,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, __) => Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: AiChatBody(
          presenter: presenter,
          entryPoint: entryPoint,
          showDragHandle: true,
          speechService: speechService,
          autoStartVoice: autoStartVoice,
          voiceAutoSend: voiceAutoSend,
        ),
      ),
    );
  }
}

/// The chat surface itself — header, message list, advisor log card, and input
/// bar — with no opinion about its container.
///
/// Mobile wraps it in [AiChatSheet]'s draggable bottom sheet; the web companion
/// wraps it in a docked side panel. Extracted so the two platforms share one
/// chat implementation rather than one per form factor.
class AiChatBody extends StatefulWidget {
  final AiCoachPresenter presenter;
  final AiCoachEntryPoint entryPoint;

  /// Bottom-sheet affordance — off in a docked container, which is not
  /// draggable.
  final bool showDragHandle;

  /// Whether the header prints the entry-point label. Off in the web dock,
  /// which is narrow enough that the label competes with the four trailing
  /// controls and ellipsises to "Mone…"; the dock prints the name itself in the
  /// strip above, where there is room.
  final bool showEntryLabel;

  /// Whether an unavailable model should offer the on-device download flow.
  /// False on web, which has no on-device tier: there the unavailable state is
  /// terminal (sign in / configure the endpoint), and offering a download the
  /// platform cannot perform would be a dead end.
  final bool allowModelDownload;

  /// Drops the body's own header row (entry icon, Conversations, Advisor
  /// memory, Think/Fast) and its divider. For a host that draws one header of
  /// its own and places those controls there — the web Nudgy rail — so the
  /// column does not show two title rows. The host reaches the controls via
  /// [AiThinkingToggle], [showConversations] and `AdvisorMemorySheet.show`.
  /// Off by default: the mobile sheet is unchanged.
  final bool compactHeader;

  /// Replaces the presenter's resting hint ("Ask your coach…") while the input
  /// is enabled. The presenter's hints for a disabled input (getting ready,
  /// working, not ready) still show — they explain *why* it is disabled, and
  /// a host must not paper over that.
  final String? inputHint;

  /// A row rendered directly above the input bar, inside the chat's own
  /// bottom padding (the web rail's quick-action chips).
  final Widget? aboveInput;

  /// Optional starter prompt chips for the empty chat state. When null,
  /// falls back to [_defaultSuggestions] for [entryPoint].
  final List<String>? suggestions;

  /// Optional callback invoked when an empty-state suggestion chip is tapped.
  /// When null, tapping a chip sends the prompt via [presenter.send].
  final ValueChanged<String>? onSelectSuggestion;

  /// Optional speech recognition service override (for deterministic tests).
  final SpeechInputService? speechService;

  /// When true, starts live voice dictation as soon as the chat opens (used by
  /// Digital Assistant / Quick Settings / App Shortcut / Hub long-press).
  final bool autoStartVoice;

  /// When true and [autoStartVoice] is triggered, sends the transcript
  /// automatically once speech finalizes; when false, leaves it in the input
  /// box so the user can edit and tap Send.
  final bool voiceAutoSend;

  const AiChatBody({
    super.key,
    required this.presenter,
    required this.entryPoint,
    this.showDragHandle = false,
    this.showEntryLabel = true,
    this.allowModelDownload = true,
    this.compactHeader = false,
    this.inputHint,
    this.aboveInput,
    this.suggestions,
    this.onSelectSuggestion,
    this.speechService,
    this.autoStartVoice = false,
    this.voiceAutoSend = true,
  });

  /// Opens the saved-conversations browser for [presenter]. Public so a host
  /// with [compactHeader] on can offer the same control from its own header.
  static Future<void> showConversations(
    BuildContext context,
    AiCoachPresenter presenter,
  ) =>
      _ConversationsSheet.show(context, presenter);

  @override
  State<AiChatBody> createState() => _AiChatBodyState();
}

class _AiChatBodyState extends State<AiChatBody> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _focusNode = FocusNode();
  late final VoiceInputPresenter _voice =
      VoiceInputPresenter(service: widget.speechService);

  /// Within this many pixels of the end counts as "reading the newest message",
  /// so the list keeps following incoming content. Past it the user is reading
  /// history and is left alone.
  static const _followThreshold = 72.0;

  /// The jump button only appears once the newest message is comfortably
  /// offscreen, so it doesn't flicker in at the tail of a normal scroll.
  static const _jumpButtonThreshold = 220.0;

  AiCoachPresenter get _presenter => widget.presenter;

  bool get _advisorMode =>
      widget.entryPoint == AiCoachEntryPoint.financeAdvisor &&
      _presenter.advisorLedger != null;
  LedgerPresenter? get _ledger => _presenter.advisorLedger;

  String? _lastLoggedSummary;

  /// Ctrl/Cmd+V of an image into the input. A no-op off the web. Advisor mode
  /// only — the advisor op is the only one wired for vision.
  ClipboardImagePaste? _paste;

  /// Whether the list should stay pinned to the newest message. Turned off the
  /// moment the user scrolls up to read history, back on when they return to
  /// the bottom, send a turn, or tap the jump button.
  bool _followTail = true;
  bool _showJumpButton = false;

  /// Last rendered conversation shape — message count plus the length of the
  /// tail message, which is what grows while a reply streams. Auto-scroll is
  /// driven by changes to *these*, never by a rebuild: rebuilds also happen for
  /// reasons that have nothing to do with new content (keyboard, theme, a
  /// screenshot's metrics change), and scrolling on those yanked the user out
  /// of the history they were reading.
  int _lastMessageCount = 0;
  int _lastTailLength = 0;

  @override
  void initState() {
    super.initState();
    if (_advisorMode) _ledger!.addListener(_onLedgerSideEffects);
    _lastMessageCount = _presenter.messages.length;
    _lastTailLength =
        _presenter.messages.isEmpty ? 0 : _presenter.messages.last.text.length;
    _presenter.addListener(_onPresenterContentChanged);
    _scrollController.addListener(_onScroll);
    if (_advisorMode) {
      _paste = ClipboardImagePaste(
        isActive: () => mounted && _focusNode.hasFocus,
        onImages: _addImages,
      )..start();
    }
    if (widget.autoStartVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startVoiceSession();
      });
    }
  }

  void _startVoiceSession() {
    if (_voice.isActive) return;
    unawaited(
      _voice.toggle(
        currentText: _controller.text,
        onTextChanged: (text) {
          if (!mounted) return;
          _controller.value = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          );
        },
        runExempt: (action) => AppLockExemption.run(context, action),
        onFinalResult: widget.voiceAutoSend
            ? (finalText) {
                if (!mounted || !_presenter.canType) return;
                if (finalText.trim().isEmpty) return;
                _controller.text = finalText;
                _send();
              }
            : null,
      ),
    );
  }

  /// Bridge ledger commits back into the conversation: post a "✓ Logged …"
  /// note when an in-chat entry commits, and swallow any form-fallback so it
  /// doesn't leak to the hub bar behind this sheet.
  void _onLedgerSideEffects() {
    if (!mounted) return;
    final ledger = _ledger!;
    final summary = ledger.lastCommittedSummary;
    if (summary != null && summary != _lastLoggedSummary) {
      _lastLoggedSummary = summary;
      _presenter.appendAssistantNote('✓ $summary');
      ledger.clearLastCommittedSummary();
      // A commit the user just confirmed — show them the receipt.
      _followTail = true;
      _scrollToBottom();
    }
    // A message can be part committed and part unresolved. Consuming the
    // prefill here dropped whatever the parser couldn't pin down — including
    // the rest of a multi-entry message, which the presenter had queued
    // precisely so it wouldn't vanish. Leave the queue alone: the surface that
    // owns the transaction form drains it. Say what is still outstanding so a
    // partial result never reads as a whole one.
    final pending = ledger.pendingFormPrefill;
    if (pending != null) {
      final outstanding = 1 + ledger.queuedFormPrefillCount;
      _presenter.appendAssistantNote(outstanding == 1
          ? "One entry needs details I couldn't infer — I've opened the form "
              'for it.'
          : "$outstanding entries need details I couldn't infer — I've opened "
              'the form for them.');
      _followTail = true;
      _scrollToBottom();
    }
  }

  @override
  void dispose() {
    if (_advisorMode) _ledger!.removeListener(_onLedgerSideEffects);
    _presenter.removeListener(_onPresenterContentChanged);
    _scrollController.removeListener(_onScroll);
    _paste?.dispose();
    _voice.dispose();
    _controller.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty && !_presenter.hasPendingImages) return;
    unawaited(_voice.cancel());
    _controller.clear();
    // Dismiss keyboard first so its animation starts before the rebuild.
    FocusScope.of(context).unfocus();
    // Sending a turn is an explicit request to follow the conversation again,
    // even if the user was reading back through history.
    _followTail = true;
    Future.delayed(Duration.zero, () {
      _presenter.sendWithAttachments(text);
      _scrollToBottom();
    });
  }

  void _sendPrompt(String prompt) {
    if (_presenter.isResponding) return;
    FocusScope.of(context).unfocus();
    _followTail = true;
    final handler = widget.onSelectSuggestion;
    if (handler != null) {
      handler(prompt);
    } else {
      _presenter.send(prompt);
    }
    _scrollToBottom();
  }

  void _sendWithCaption(String prompt) {
    if (_presenter.isResponding || !_presenter.hasPendingImages) return;
    unawaited(_voice.cancel());
    _controller.clear();
    FocusScope.of(context).unfocus();
    _followTail = true;
    _presenter.sendWithAttachments(prompt);
    _scrollToBottom();
  }

  /// Edits a question already asked and asks the new one.
  ///
  /// Everything below the edited message goes with it — those answers were to a
  /// question that no longer exists. The dialog says how much will go, because
  /// it is not otherwise visible until it happens and it cannot be undone.
  Future<void> _editMessage(AiChatMessage message) async {
    final index = _presenter.messages.indexWhere((m) => m.id == message.id);
    if (index < 0) return;
    final droppedBelow = _presenter.messages.length - index - 1;

    final edited = await showDialog<String>(
      context: context,
      builder: (_) => _EditQuestionDialog(
        initialText: message.text,
        droppedBelow: droppedBelow,
      ),
    );

    if (!mounted) return;
    if (edited == null || edited.isEmpty) return;

    // Re-asking is an explicit request to follow the conversation again.
    _followTail = true;
    await _presenter.editAndResend(message.id, edited);
    if (!mounted) return;
    _scrollToBottom();
  }

  /// Pick bill / receipt / statement photos (camera or gallery) to attach.
  ///
  /// The gallery picks several at once, up to the slots left (max 10); the
  /// camera supports rapid multi-capture by offering "Take another" after each
  /// shot until the user taps Done or hits the cap.
  Future<void> _attachPhoto() async {
    unawaited(_voice.cancel());
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (_) => const _PhotoSourceSheet(),
    );
    if (source == null || !mounted) return;
    if (source == ImageSource.camera) {
      await _captureCameraLoop();
      return;
    }
    final slots = _presenter.remainingAttachmentSlots;
    if (slots <= 0) return;
    try {
      final picker = ImagePicker();
      // `pickMultiImage` refuses a limit below 2, so one slot left is a
      // single pick.
      // Exempt from the app lock: the picker backgrounds the app on purpose.
      final List<XFile> picked = await AppLockExemption.run(context, () async {
        if (slots > 1) {
          return picker.pickMultiImage(
            maxWidth: 2048,
            maxHeight: 2048,
            imageQuality: 90,
            limit: slots,
          );
        }
        final one = await picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: 2048,
          maxHeight: 2048,
          imageQuality: 90,
        );
        return [if (one != null) one];
      });
      if (picked.isEmpty || !mounted) return;
      final images = await Future.wait(picked.map((f) => f.readAsBytes()));
      _addImages(images);
    } catch (_) {
      // Permission denied / no gallery — no-op.
    }
  }

  /// Rapid multi-capture loop for the system camera: takes a shot, attaches it
  /// immediately, then asks whether to snap another while slots remain.
  Future<void> _captureCameraLoop() async {
    final picker = ImagePicker();
    while (mounted && _presenter.remainingAttachmentSlots > 0) {
      XFile? shot;
      try {
        shot = await AppLockExemption.run(
          context,
          () => picker.pickImage(
            source: ImageSource.camera,
            maxWidth: 2048,
            maxHeight: 2048,
            imageQuality: 90,
          ),
        );
      } catch (_) {
        // Permission denied / no camera.
        return;
      }
      if (shot == null || !mounted) return;
      final bytes = await shot.readAsBytes();
      if (!mounted) return;
      _addImages([bytes]);
      if (_presenter.remainingAttachmentSlots <= 0) {
        AppToast.show(context, _presenter.attachmentLimitMessage);
        return;
      }
      final count = _presenter.pendingImages.length;
      final takeAnother = await AppConfirmDialog.confirm(
        context: context,
        title: '$count of ${AiCoachPresenter.maxAttachments} photos attached',
        body: 'Snap another receipt or page, or tap Done to return to Nudgy.',
        confirmLabel: 'Take another',
        cancelLabel: 'Done',
      );
      if (!takeAnother || !mounted) return;
    }
  }

  /// Stages picked, pasted or keyboard-inserted images, and says so when the
  /// per-message cap left some out.
  void _addImages(List<Uint8List> images) {
    if (!mounted) return;
    final dropped = _presenter.addAttachments(images);
    if (dropped > 0) AppToast.show(context, _presenter.attachmentLimitMessage);
  }

  /// Re-evaluate whether the conversation grew, and follow it if the user is
  /// still reading the tail. Fires on every presenter notification, so it must
  /// stay cheap and must no-op when the content is unchanged.
  void _onPresenterContentChanged() {
    if (!mounted) return;
    final messages = _presenter.messages;
    final count = messages.length;
    final tailLength = messages.isEmpty ? 0 : messages.last.text.length;
    if (count == _lastMessageCount && tailLength == _lastTailLength) return;

    // A conversation swap replaces the list rather than appending to it — the
    // reopened thread should always land on its newest message.
    final swapped = count < _lastMessageCount || count > _lastMessageCount + 1;
    final newBubble = count != _lastMessageCount;
    _lastMessageCount = count;
    _lastTailLength = tailLength;
    if (swapped) _followTail = true;

    if (_followTail) {
      // A new bubble animates in. Streaming only extends the tail by a few
      // pixels per token, so jump for those — restarting a 200ms animation on
      // every token stutters.
      _scrollToBottom(animate: newBubble);
    } else {
      // The list grew out of view — make sure the jump affordance is offered.
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateJumpButton());
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    _followTail =
        position.maxScrollExtent - position.pixels <= _followThreshold;
    _updateJumpButton();
  }

  void _updateJumpButton() {
    if (!mounted || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    final show =
        position.maxScrollExtent - position.pixels > _jumpButtonThreshold;
    if (show != _showJumpButton) setState(() => _showJumpButton = show);
  }

  /// Jump button tap: resume following and ride down to the newest message.
  void _jumpToBottom() {
    _followTail = true;
    _scrollToBottom();
  }

  void _scrollToBottom({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (animate) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // viewInsetsOf, not MediaQuery.of: this pads for the keyboard only, and a
    // full MediaQuery dependency rebuilt the whole chat on unrelated metrics
    // changes (screenshot overlays, system bars, orientation).
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    // Measured, not guessed: the confirm card sits in this Column's fixed
    // (non-scrolling) tail, so its ceiling has to come from the height this
    // shell actually got. The sheet can be dragged down to 40% of the screen,
    // and the keyboard eats into that again — a screen-fraction ceiling would
    // be taller than the whole sheet there, which is the overflow this fixes.
    //
    // The 88 is the card's own chrome that the rows do not get: its padding
    // plus the action row that must stay reachable at any height.
    return LayoutBuilder(
      builder: (context, constraints) => _body(
        context,
        bottomInset,
        cardRowsCap: ((constraints.maxHeight - bottomInset) * 0.42 - 88)
            .clamp(88.0, 340.0),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    double bottomInset, {
    required double cardRowsCap,
  }) {
    final meta = _entryMeta[widget.entryPoint]!;

    return Column(
      children: [
        if (widget.showDragHandle) _DragHandle(),
        if (!widget.compactHeader) ...[
          _SheetHeader(
            meta: meta,
            presenter: _presenter,
            showLabel: widget.showEntryLabel,
          ),
          Divider(
              height: 1, color: Theme.of(context).colorScheme.outlineVariant),
        ],
        ListenableBuilder(
          listenable: _presenter,
          builder: (_, __) {
            final notice = _presenter.modelSwitchNotice;
            if (notice == null) return const SizedBox.shrink();
            return _ModelSwitchNoticeBanner(
              message: notice,
              onDismiss: _presenter.dismissModelSwitchNotice,
            );
          },
        ),
        Expanded(
          child: Stack(
            // expand so the chat area keeps the tight full-height constraints
            // it had before the Stack was introduced.
            fit: StackFit.expand,
            children: [
              _chatArea(context),
              // Floating "back to newest" affordance, over the list and clear
              // of the input bar below it.
              Positioned(
                right: 14,
                bottom: 12,
                child: _JumpToBottomButton(
                  visible: _showJumpButton,
                  onTap: _jumpToBottom,
                ),
              ),
            ],
          ),
        ),
        // Listened to rather than read straight out of build(): this Column no
        // longer rebuilds on incidental metrics changes, so the chip needs its
        // own subscription to appear the moment an error lands.
        ListenableBuilder(
          listenable: _presenter,
          builder: (_, __) {
            final error = _presenter.errorMessage;
            if (error == null) return const SizedBox.shrink();
            return _ErrorChip(
              message: error,
              onDismiss: _presenter.clearError,
              // Only when trying again could actually work. A button that can
              // only fail again is worse than no button.
              onRetry:
                  _presenter.canRetryLastTurn ? _presenter.retryLastTurn : null,
            );
          },
        ),
        // What Nudgy is doing between the moment it stops writing and the
        // moment a confirm card lands. Without it a tool-calling turn shows a
        // finished-looking reply over a disabled input for the length of a
        // whole extra round trip, which reads as the app having given up.
        ListenableBuilder(
          listenable: _presenter,
          builder: (_, __) => _StatusStrip(label: _presenter.advisorStatus),
        ),
        if (_advisorMode)
          ListenableBuilder(
            // Both drive this one card: the ledger for logging, the proposal
            // host for a change Nudgy asked to make. The presenter decides
            // whether the card can hand its message back to Nudgy.
            listenable: Listenable.merge([
              _ledger!,
              _presenter,
              if (_presenter.financeProposals != null)
                _presenter.financeProposals!,
            ]),
            builder: (_, __) => AdvisorLogCard(
              ledger: _ledger!,
              proposals: _presenter.financeProposals,
              maxRowsHeight: cardRowsCap,
              onAskNudgy: _presenter.canAskNudgyInstead
                  ? _presenter.askNudgyInstead
                  : null,
            ),
          ),
        Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_advisorMode)
                ListenableBuilder(
                  listenable: _presenter,
                  builder: (_, __) {
                    final images = _presenter.pendingImages;
                    if (images.isEmpty) return const SizedBox.shrink();
                    final canAct = _presenter.isModelAvailable &&
                        !_presenter.isInitializing &&
                        !_presenter.isResponding;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        StagedImagesRow(
                          images: images,
                          onRemove: _presenter.removeAttachment,
                        ),
                        _StagedImageQuickIntents(
                          enabled: canAct,
                          intents: _presenter.imageIntentPrompts,
                          onSelectIntent: _sendWithCaption,
                        ),
                      ],
                    );
                  },
                ),
              if (widget.aboveInput != null) widget.aboveInput!,
              ListenableBuilder(
                listenable: Listenable.merge([_presenter, _voice]),
                builder: (_, __) {
                  // Open while Nudgy's batch waits, so a typed reply can
                  // answer it (Plan 065 phase 4).
                  final enabled = _presenter.canType;
                  final baseHint = enabled
                      ? (widget.inputHint ?? _presenter.inputHint)
                      : _presenter.inputHint;
                  return _InputBar(
                    controller: _controller,
                    focusNode: _focusNode,
                    voice: _voice,
                    enabled: enabled,
                    hint: _voice.hintOr(baseHint),
                    onSend: _send,
                    working: _presenter.isWorking,
                    canStop: _presenter.canStop,
                    draftAnswersBatch: _presenter.isAwaitingBatch,
                    onStop: _presenter.stop,
                    // Photo upload is an advisor-only capability (its op is
                    // the only one wired for vision).
                    onAttach: _advisorMode ? _attachPhoto : null,
                    canAttach: _presenter.canAddAttachment,
                    onImagesInserted: _advisorMode ? _addImages : null,
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The model-state machine: loading, unavailable, downloading, or the
  /// conversation itself.
  Widget _chatArea(BuildContext context) {
    return ListenableBuilder(
      listenable: _presenter,
      builder: (_, __) {
        if (_presenter.isInitializing) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(
                  color: Theme.of(context).colorScheme.primary,
                  strokeWidth: 2,
                ),
                const SizedBox(height: 12),
                Text(
                  'Loading AI Coach…',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          );
        }
        if (!_presenter.isModelAvailable && !_presenter.isDownloading) {
          return widget.allowModelDownload
              ? _DownloadPrompt(presenter: _presenter)
              : const _CloudUnavailable();
        }
        if (_presenter.isDownloading) {
          return _DownloadProgress(presenter: _presenter);
        }
        final suggestions = widget.suggestions ??
            (_presenter.starterPrompts.isNotEmpty
                ? _presenter.starterPrompts
                : (_defaultSuggestions[widget.entryPoint] ?? const <String>[]));
        return _MessageList(
          messages: _presenter.messages,
          scrollController: _scrollController,
          isResponding: _presenter.isResponding,
          canEdit: _presenter.canEdit,
          onEdit: _editMessage,
          suggestions: suggestions,
          onSelectSuggestion: _presenter.isResponding ? null : _sendPrompt,
        );
      },
    );
  }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────────

class _DragHandle extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: Theme.of(context)
                .colorScheme
                .onSurfaceVariant
                .withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      );
}

/// Model switcher pill (Claude / Gemini style): displays the active mode
/// (`Fast`, `Think`, or the active offline model name) and opens a modal
/// selector sheet. Inert while a reply is streaming or a confirm batch is
/// awaiting approval. Public so hosts that hide the chat's own header
/// (`AiChatBody.compactHeader`) can mount the same control in their header.
class AiThinkingToggle extends StatelessWidget {
  final AiCoachPresenter presenter;
  const AiThinkingToggle({super.key, required this.presenter});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: presenter,
      builder: (_, __) {
        final isOffline = presenter.isOfflinePreferred;
        final isThink = !isOffline && presenter.isThinkingEnabled;
        final canSwitch = presenter.canSwitchModel;
        final accent = isOffline || isThink;
        final icon = isOffline
            ? Icons.phone_android_outlined
            : (isThink ? Icons.psychology_outlined : Icons.bolt_outlined);
        final label = presenter.activeModelLabel;

        return Tooltip(
          message: presenter.modelSwitchBlockedReason ?? 'Switch AI model',
          child: Semantics(
            button: true,
            enabled: canSwitch,
            label: 'AI model: $label',
            child: GestureDetector(
              onTap: canSwitch ? () => _showModelSwitcher(context) : null,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: canSwitch ? 1.0 : 0.5,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: accent
                        ? cs.primary.withValues(alpha: 0.16)
                        : cs.onSurfaceVariant.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: accent
                          ? cs.primary.withValues(alpha: 0.45)
                          : cs.onSurfaceVariant.withValues(alpha: 0.2),
                      width: 0.5,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        color: accent ? cs.primary : cs.onSurfaceVariant,
                        size: 13,
                      ),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 96),
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: accent ? cs.primary : cs.onSurfaceVariant,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.keyboard_arrow_down,
                        color: accent ? cs.primary : cs.onSurfaceVariant,
                        size: 14,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showModelSwitcher(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _ModelSwitcherSheet(presenter: presenter),
    );
  }
}

class _ModelSwitcherSheet extends StatelessWidget {
  final AiCoachPresenter presenter;
  const _ModelSwitcherSheet({required this.presenter});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: presenter,
          builder: (ctx, _) {
            final isOffline = presenter.isOfflinePreferred;
            final isThink = !isOffline && presenter.isThinkingEnabled;
            final isFast = !isOffline && !presenter.isThinkingEnabled;
            final blocked = presenter.modelSwitchBlockedReason;

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: _DragHandle()),
                  const SizedBox(height: 4),
                  Text(
                    'Switch AI Model',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Pick Cloud for full Nudgy tools or Offline for private '
                    'on-device replies.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  if (blocked != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      blocked,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  _SwitcherOptionRow(
                    icon: Icons.bolt_outlined,
                    title: 'Cloud · Fast',
                    subtitle: 'Quick replies & lookups (Claude)',
                    selected: isFast,
                    enabled: presenter.canSwitchModel,
                    onTap: () {
                      presenter.selectChatModel(
                        tier: AiCoachTier.cloud,
                        thinking: false,
                      );
                      Navigator.of(ctx).pop();
                    },
                  ),
                  const SizedBox(height: 8),
                  _SwitcherOptionRow(
                    icon: Icons.psychology_outlined,
                    title: 'Cloud · Think',
                    subtitle: 'Deeper financial reasoning & planning (Claude)',
                    selected: isThink,
                    enabled: presenter.canSwitchModel,
                    onTap: () {
                      presenter.selectChatModel(
                        tier: AiCoachTier.cloud,
                        thinking: true,
                      );
                      Navigator.of(ctx).pop();
                    },
                  ),
                  if (!kIsWeb) ...[
                    const SizedBox(height: 8),
                    _SwitcherOptionRow(
                      icon: Icons.phone_android_outlined,
                      title: 'Offline · ${presenter.activeModel.displayName}',
                      subtitle: presenter.isOfflineModelAvailable
                          ? 'Runs on your phone · read-only in Nudgy'
                              '${presenter.onDeviceRuntimeStatsLabel != null ? ' · ${presenter.onDeviceRuntimeStatsLabel}' : ''}'
                          : (presenter.onDeviceLoadError != null
                              ? 'Could not load — pick another model below'
                              : 'Not downloaded yet — pick a model below'),
                      selected: isOffline,
                      enabled: presenter.canSwitchModel,
                      onTap: () {
                        presenter.selectChatModel(
                          tier: AiCoachTier.onDevice,
                          thinking: false,
                        );
                        if (presenter.isOfflineModelAvailable) {
                          Navigator.of(ctx).pop();
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    Divider(
                      height: 1,
                      color: cs.outlineVariant.withValues(alpha: 0.4),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'On-device models',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OnDeviceModelPicker(presenter: presenter),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SwitcherOptionRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _SwitcherOptionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: selected
          ? cs.primary.withValues(alpha: 0.12)
          : cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color:
              selected ? cs.primary : cs.outlineVariant.withValues(alpha: 0.4),
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: selected ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle, size: 18, color: cs.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModelSwitchNoticeBanner extends StatelessWidget {
  final String message;
  final VoidCallback onDismiss;
  const _ModelSwitchNoticeBanner({
    required this.message,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
      color: cs.primaryContainer.withValues(alpha: 0.35),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 15, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 11,
                height: 1.35,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 16),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            padding: EdgeInsets.zero,
            tooltip: 'Dismiss notice',
            color: cs.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _SheetHeader extends StatelessWidget {
  final ({String label, IconData icon}) meta;
  final AiCoachPresenter presenter;
  final bool showLabel;
  const _SheetHeader({
    required this.meta,
    required this.presenter,
    this.showLabel = true,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 8, 12),
      child: Row(
        children: [
          Icon(meta.icon, color: cs.onSurfaceVariant, size: 18),
          if (showLabel) ...[
            const SizedBox(width: 10),
            // Expanded, not Flexible + Spacer: both are flex-1, so a Spacer
            // claimed half the free width and the title ellipsised to
            // "Money Men…" with room to spare beside it. Expanded hands the
            // title every pixel the trailing controls don't need, and pins
            // them right on its own. The ellipsis stays as a floor for
            // containers genuinely too narrow (the web dock hides the label).
            Expanded(
              child: Text(
                meta.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          // With no title to push against, take the slack instead so the
          // trailing controls stay right-aligned.
          if (!showLabel) const Spacer(),
          if (presenter.entryPoint == AiCoachEntryPoint.financeAdvisor) ...[
            IconButton(
              icon: Icon(Icons.forum_outlined,
                  color: cs.onSurfaceVariant, size: 20),
              tooltip: 'Conversations',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: () => _ConversationsSheet.show(context, presenter),
            ),
            IconButton(
              icon: Icon(Icons.bookmark_border,
                  color: cs.onSurfaceVariant, size: 20),
              tooltip: 'Advisor memory',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: () => AdvisorMemorySheet.show(context, presenter),
            ),
          ],
          AiThinkingToggle(presenter: presenter),
          // The "AI" badge only earns its ~40px when the persona label isn't
          // printed (the web dock prints the title above instead). Beside
          // "Nudgy" + a Think/Fast toggle it says nothing new, and it
          // was part of what squeezed the title into an ellipsis.
          if (!showLabel) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: cs.primary.withValues(alpha: 0.3),
                  width: 0.5,
                ),
              ),
              child: Text(
                'AI',
                style: TextStyle(
                  color: cs.primary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MessageList extends StatefulWidget {
  final List<AiChatMessage> messages;
  final ScrollController scrollController;
  final bool isResponding;

  /// Asks to edit a question already sent. Null for messages that are not
  /// editable prompts, and while a turn is in flight.
  final void Function(AiChatMessage)? onEdit;

  /// Whether this message may be edited. Kept as a predicate rather than baked
  /// into [onEdit] so the bubble can decide whether to show its affordance
  /// without the list having to build one callback per row.
  final bool Function(AiChatMessage)? canEdit;

  final List<String> suggestions;
  final ValueChanged<String>? onSelectSuggestion;

  const _MessageList({
    required this.messages,
    required this.scrollController,
    required this.isResponding,
    this.onEdit,
    this.canEdit,
    this.suggestions = const [],
    this.onSelectSuggestion,
  });

  @override
  State<_MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<_MessageList> {
  @override
  void initState() {
    super.initState();
    // Open a restored conversation at its newest message. Once, when the list
    // first mounts — every later scroll is driven by content changes in
    // _AiChatBodyState, never by a rebuild.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final controller = widget.scrollController;
      if (!mounted || !controller.hasClients) return;
      controller.jumpTo(controller.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.messages.isEmpty) {
      return _EmptyChatState(
        suggestions: widget.suggestions,
        onSelectSuggestion:
            widget.isResponding ? null : widget.onSelectSuggestion,
      );
    }

    // SelectionArea, so a reply can be selected and copied. The bubbles are
    // Text/Text.rich widgets, which are inert on their own — the coach's
    // numbers and plans were trapped in the sheet with no way to get them out.
    // It spans the list rather than each bubble so a selection can also run
    // across a whole exchange.
    return SelectionArea(
      child: ListView.builder(
        controller: widget.scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: widget.messages.length,
        itemBuilder: (_, i) {
          final message = widget.messages[i];
          final editable = widget.canEdit?.call(message) ?? false;
          return _MessageBubble(
            message: message,
            onEdit: editable && widget.onEdit != null
                ? () => widget.onEdit!(message)
                : null,
          );
        },
      ),
    );
  }
}

/// Welcoming empty conversation state with a subtle sparkle badge and tappable
/// starter prompts. Scrollable so squeezed bottom-sheet detents or open
/// keyboards never overflow vertically.
class _EmptyChatState extends StatelessWidget {
  final List<String> suggestions;
  final ValueChanged<String>? onSelectSuggestion;

  const _EmptyChatState({
    required this.suggestions,
    this.onSelectSuggestion,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - 40).clamp(0.0, double.infinity),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: cs.primary.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Icon(
                    Icons.auto_awesome,
                    size: 20,
                    color: cs.primary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'How can I help today?',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Ask me anything.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                if (suggestions.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final prompt in suggestions)
                        _ChatQuickChip(
                          label: prompt,
                          onTap: onSelectSuggestion == null
                              ? null
                              : () => onSelectSuggestion!(prompt),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Quick-intent chips rendered right above the input bar whenever photos are
/// staged so the user can log or ask about an attached image in one tap.
class _StagedImageQuickIntents extends StatelessWidget {
  final bool enabled;
  final List<({String label, String prompt})> intents;
  final ValueChanged<String> onSelectIntent;

  const _StagedImageQuickIntents({
    required this.enabled,
    required this.intents,
    required this.onSelectIntent,
  });

  @override
  Widget build(BuildContext context) {
    if (intents.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final intent in intents)
            _ChatQuickChip(
              label: intent.label,
              accented: true,
              onTap: enabled ? () => onSelectIntent(intent.prompt) : null,
            ),
        ],
      ),
    );
  }
}

class _ChatQuickChip extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool accented;

  const _ChatQuickChip({
    required this.label,
    required this.onTap,
    this.accented = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg =
        accented ? cs.primary.withValues(alpha: 0.10) : cs.surfaceContainerHigh;
    final border = accented
        ? cs.primary.withValues(alpha: 0.35)
        : cs.outlineVariant.withValues(alpha: 0.7);
    final fg = onTap == null
        ? cs.onSurfaceVariant
        : (accented ? cs.primary : cs.onSurface);

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      child: ActionChip(
        label: Text(label),
        labelStyle: TextStyle(
          color: fg,
          fontSize: 13,
          fontWeight: accented ? FontWeight.w600 : FontWeight.w500,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        backgroundColor: bg,
        disabledColor: bg.withValues(alpha: 0.6),
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onPressed: onTap,
      ),
    );
  }
}

/// A one-line "still working" strip under the conversation.
///
/// Deliberately in the same slot as the confirm card and never at the same
/// time as one: the card is the better answer to "what is happening", so the
/// presenter reports no status while a proposal is waiting.
class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.label});

  /// Null when nothing is in flight — the strip then takes no height at all.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = label;
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      alignment: Alignment.bottomCenter,
      child: text == null
          ? const SizedBox(width: double.infinity)
          : Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cs.outlineVariant, width: 0.5),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Floating "back to the newest message" button. Fades and drops out of the
/// way whenever the tail is already on screen, so it costs nothing while the
/// user is reading the live conversation.
class _JumpToBottomButton extends StatelessWidget {
  final bool visible;
  final VoidCallback onTap;

  const _JumpToBottomButton({required this.visible, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        offset: visible ? Offset.zero : const Offset(0, 0.35),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          opacity: visible ? 1 : 0,
          child: Material(
            color: cs.surfaceContainerHigh,
            shape: CircleBorder(
              side: BorderSide(
                color: cs.primary.withValues(alpha: 0.35),
                width: 0.5,
              ),
            ),
            elevation: 3,
            shadowColor: Colors.black.withValues(alpha: 0.3),
            child: Tooltip(
              message: 'Jump to newest',
              child: InkWell(
                onTap: onTap,
                customBorder: const CircleBorder(),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: Icon(
                      Icons.arrow_downward_rounded,
                      size: 20,
                      color: cs.primary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final AiChatMessage message;

  /// Opens the editor for this question. Null when it is not an editable
  /// prompt, or while a turn is in flight.
  final VoidCallback? onEdit;

  const _MessageBubble({required this.message, this.onEdit});

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == AiChatRole.user;
    final bubble = _bubble(context, isUser);
    if (onEdit == null) return bubble;

    // An explicit button rather than a long-press: the whole list sits inside a
    // SelectionArea, where long-press already means "start selecting text", and
    // overloading it would make copying a figure feel like a misfire.
    //
    // It sits to the LEFT of the bubble because user messages are right-aligned
    // against the edge, and there is nowhere else for it to go.
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        IconButton(
          onPressed: onEdit,
          iconSize: 16,
          // 44x44 minimum, per the touch-target rule, even though the glyph is
          // small and quiet.
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          tooltip: 'Edit and ask again',
          icon: const Icon(Icons.edit_outlined),
        ),
        Flexible(child: bubble),
      ],
    );
  }

  Widget _bubble(BuildContext context, bool isUser) {
    return AnimatedOpacity(
      opacity: 1,
      duration: const Duration(milliseconds: 200),
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.78,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: isUser
                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.18)
                : Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(isUser ? 16 : 4),
              bottomRight: Radius.circular(isUser ? 4 : 16),
            ),
            border: Border.all(
              color: isUser
                  ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)
                  : Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.4),
              width: 0.5,
            ),
            boxShadow: isUser
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: Theme.of(context).brightness == Brightness.dark
                            ? 0.10
                            : 0.05,
                      ),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ],
          ),
          child: message.isStreaming && message.text.isEmpty
              ? const _ThinkingLabel()
              : Column(
                  crossAxisAlignment: isUser
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (message.images.isNotEmpty) ...[
                      MessageImages(images: message.images),
                      if (message.text.isNotEmpty) const SizedBox(height: 8),
                    ],
                    if (message.text.isNotEmpty)
                      isUser
                          // The user typed plain text — render verbatim.
                          ? Text(
                              message.text,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.primary,
                                fontSize: 14,
                                height: 1.45,
                              ),
                            )
                          // Coach replies carry light Markdown — render it so
                          // '##', '**', and '-' don't leak into the bubble.
                          : ChatMarkdown(
                              message.text,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// A "thinking" status that cycles through playful words while the coach works
/// (the advisor replies in one shot, so a word cycler reads better than dots).
/// A small dot pulses beside the word; both settle to a static state when the
/// platform requests reduced motion.
class _ThinkingLabel extends StatefulWidget {
  const _ThinkingLabel();

  @override
  State<_ThinkingLabel> createState() => _ThinkingLabelState();
}

class _ThinkingLabelState extends State<_ThinkingLabel>
    with SingleTickerProviderStateMixin {
  static const _words = [
    'Thinking…',
    'Pondering…',
    'Crunching the numbers…',
    'Reading your finances…',
    'Weighing the options…',
    'Doing the math…',
  ];

  late final AnimationController _ctrl;
  int _wordIndex = 0;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..addStatusListener((status) {
        // Advance the word each time the pulse completes a cycle.
        if (status == AnimationStatus.completed) {
          if (!mounted) return;
          setState(() => _wordIndex = (_wordIndex + 1) % _words.length);
          _ctrl.forward(from: 0);
        }
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.of(context).disableAnimations;
    if (_reduceMotion) {
      _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = _reduceMotion ? 'Thinking…' : _words[_wordIndex];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FadeTransition(
          opacity: _reduceMotion
              ? const AlwaysStoppedAnimation(0.6)
              : Tween(begin: 0.35, end: 1.0).animate(
                  CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
                ),
          child: Container(
            width: 6,
            height: 6,
            margin: const EdgeInsets.only(right: 8),
            decoration:
                BoxDecoration(color: cs.primary, shape: BoxShape.circle),
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: Text(
            label,
            key: ValueKey(label),
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 13,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      ],
    );
  }
}

class _InputBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoiceInputPresenter voice;
  final bool enabled;
  final VoidCallback onSend;

  /// True while Nudgy works: the send button is a stop button.
  final bool working;

  /// False once a stop was asked for, while the turn unwinds.
  final bool canStop;
  final VoidCallback? onStop;

  /// While Nudgy's batch waits, typed text answers it, so the button sends
  /// whenever there is a draft and stops only when the field is empty.
  final bool draftAnswersBatch;

  /// Placeholder text, decided by the presenter — the bar is disabled for
  /// several different reasons and the user is owed the right one.
  final String hint;

  /// When non-null, shows a camera button that attaches a photo (advisor only).
  final VoidCallback? onAttach;

  /// False once the message holds as many images as it may; the camera
  /// button greys out.
  final bool canAttach;

  /// When non-null, the field accepts images from the keyboard (Android's
  /// content insertion: a screenshot from Gboard's clipboard, a sticker).
  final ValueChanged<List<Uint8List>>? onImagesInserted;

  const _InputBar({
    required this.controller,
    required this.focusNode,
    required this.voice,
    required this.enabled,
    required this.hint,
    required this.onSend,
    this.working = false,
    this.canStop = false,
    this.onStop,
    this.draftAnswersBatch = false,
    this.onAttach,
    this.canAttach = true,
    this.onImagesInserted,
  });

  void _onContentInserted(KeyboardInsertedContent content) {
    final data = content.data;
    if (data == null || data.isEmpty) return;
    onImagesInserted?.call([data]);
  }

  /// True where a physical keyboard is the norm. Desktop and web get
  /// Enter-to-send; phones and tablets keep the return key as a newline.
  static bool get _hasPhysicalKeyboard =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// Sends on a bare Enter, leaving Shift+Enter (and every other combination)
  /// to the field so a multi-line message is still possible.
  ///
  /// Runs on key-down only: handling both down and up would send twice, and
  /// swallowing the up event without the down one lets the newline through
  /// first.
  KeyEventResult _sendOnEnter(FocusNode node, KeyEvent event) {
    if (!_hasPhysicalKeyboard || !enabled) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed) return KeyEventResult.ignored;
    if (controller.text.trim().isEmpty) return KeyEventResult.ignored;
    onSend();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: cs.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (onAttach != null) ...[
            _AttachButton(enabled: enabled && canAttach, onTap: onAttach!),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Focus(
              // Enter sends where there is a physical keyboard; Shift+Enter
              // still breaks the line. On a touch keyboard the return key
              // stays a newline — it is the only way to get one there, and
              // reaching for a send button is the expected gesture anyway.
              onKeyEvent: _sendOnEnter,
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                enabled: enabled,
                maxLines: 4,
                minLines: 1,
                textInputAction: TextInputAction.newline,
                // Only Android acts on this; elsewhere it is ignored. The
                // default MIME list is images only.
                contentInsertionConfiguration: onImagesInserted == null
                    ? null
                    : ContentInsertionConfiguration(
                        onContentInserted: _onContentInserted,
                      ),
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 14,
                ),
                decoration: InputDecoration(
                  hintText: hint,
                  hintMaxLines: 1,
                  hintStyle: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 14,
                  ),
                  filled: true,
                  fillColor: cs.surfaceContainerHighest,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: cs.outlineVariant,
                      width: 1,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: cs.primary,
                      width: 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          VoiceMicButton(
            presenter: voice,
            controller: controller,
            enabled: enabled,
            variant: VoiceMicVariant.filledBox,
          ),
          const SizedBox(width: 8),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, value, __) => _SendButton(
              enabled: enabled,
              onSend: onSend,
              working: working &&
                  !(draftAnswersBatch && value.text.trim().isNotEmpty),
              canStop: canStop,
              onStop: onStop,
            ),
          ),
        ],
      ),
    );
  }
}

/// ChatGPT-style history browser: lists saved conversations with a "New chat"
/// action; tap to reopen, trash to delete.
class _ConversationsSheet extends StatelessWidget {
  final AiCoachPresenter presenter;
  const _ConversationsSheet({required this.presenter});

  static Future<void> show(BuildContext context, AiCoachPresenter presenter) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      builder: (_) => _ConversationsSheet(presenter: presenter),
    );
  }

  static String _relativeTime(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    if (d.inDays < 7) return '${d.inDays}d ago';
    return '${t.month}/${t.day}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: ListenableBuilder(
          listenable: presenter,
          builder: (context, _) {
            final convos = presenter.conversations;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 12, 6),
                  child: Row(
                    children: [
                      Text(
                        'Conversations',
                        style: TextStyle(
                          color: cs.onSurface,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () {
                          presenter.startNewConversation();
                          Navigator.of(context).pop();
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('New chat'),
                      ),
                    ],
                  ),
                ),
                if (convos.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No saved conversations yet.',
                      style:
                          TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                    ),
                  ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: convos.length,
                    itemBuilder: (_, i) {
                      final c = convos[i];
                      final isCurrent = c.id == presenter.currentConversationId;
                      final preview = c.messages.isNotEmpty
                          ? c.messages.last.text
                          : 'Empty';
                      return _ConversationTile(
                        title: c.title,
                        subtitle:
                            '${_relativeTime(c.updatedAt)} · ${c.messages.length} msgs',
                        preview: preview,
                        isCurrent: isCurrent,
                        isArchive: c.isArchive,
                        onTap: () {
                          presenter.openConversation(c.id);
                          Navigator.of(context).pop();
                        },
                        onDelete: () => presenter.deleteConversation(c.id),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final String preview;
  final bool isCurrent;
  final bool isArchive;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _ConversationTile({
    required this.title,
    required this.subtitle,
    required this.preview,
    required this.isCurrent,
    required this.isArchive,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: isCurrent
            ? cs.primary.withValues(alpha: 0.10)
            : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color:
              isCurrent ? cs.primary.withValues(alpha: 0.4) : cs.outlineVariant,
          width: 0.5,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            children: [
              Icon(
                isArchive
                    ? Icons.inventory_2_outlined
                    : Icons.chat_bubble_outline,
                size: 16,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.delete_outline,
                    size: 18, color: cs.onSurfaceVariant),
                tooltip: 'Delete',
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AttachButton extends StatelessWidget {
  final bool enabled;
  final VoidCallback onTap;
  const _AttachButton({required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant, width: 1),
        ),
        child: Icon(
          Icons.add_a_photo_outlined,
          size: 20,
          color: enabled
              ? cs.onSurfaceVariant
              : cs.onSurfaceVariant.withValues(alpha: 0.4),
        ),
      ),
    );
  }
}

/// The staged (not-yet-sent) images shown just above the input bar, each with
/// a remove button. Draws nothing when [images] is empty.
class StagedImagesRow extends StatelessWidget {
  final List<Uint8List> images;
  final ValueChanged<int> onRemove;

  const StagedImagesRow({
    super.key,
    required this.images,
    required this.onRemove,
  });

  static const double thumbSize = 64;

  /// How far the remove button's 44px target overhangs the thumbnail's
  /// top-right corner, so the whole target sits inside the tile.
  static const double _overhang = 18;

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: thumbSize + _overhang + 4,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        itemCount: images.length,
        separatorBuilder: (_, __) => const SizedBox(width: 4),
        itemBuilder: (_, i) => _StagedImageTile(
          bytes: images[i],
          index: i,
          count: images.length,
          onRemove: () => onRemove(i),
        ),
      ),
    );
  }
}

class _StagedImageTile extends StatelessWidget {
  final Uint8List bytes;
  final int index;
  final int count;
  final VoidCallback onRemove;

  const _StagedImageTile({
    required this.bytes,
    required this.index,
    required this.count,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const thumb = StagedImagesRow.thumbSize;
    const overhang = StagedImagesRow._overhang;
    return SizedBox(
      width: thumb + overhang,
      height: thumb + overhang,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            bottom: 0,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                bytes,
                width: thumb,
                height: thumb,
                fit: BoxFit.cover,
                semanticLabel: 'Attached image ${index + 1} of $count',
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: Semantics(
              button: true,
              label: 'Remove image ${index + 1}',
              excludeSemantics: true,
              child: InkResponse(
                key: ValueKey('nudgy.removeImage.$index'),
                onTap: onRemove,
                radius: 22,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: cs.surface,
                        shape: BoxShape.circle,
                        border: Border.all(color: cs.outlineVariant),
                      ),
                      child: Icon(
                        Icons.close,
                        size: 14,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The images on a sent message. One image shows large, as before; several
/// show as a wrap of square thumbnails.
class MessageImages extends StatelessWidget {
  final List<Uint8List> images;

  const MessageImages({super.key, required this.images});

  @override
  Widget build(BuildContext context) {
    if (images.length == 1) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: Image.memory(images.first, fit: BoxFit.cover),
        ),
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.end,
      children: [
        for (var i = 0; i < images.length; i++)
          ClipRRect(
            key: ValueKey('nudgy.messageImage.$i'),
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              images[i],
              width: 88,
              height: 88,
              fit: BoxFit.cover,
              semanticLabel: 'Image ${i + 1} of ${images.length}',
            ),
          ),
      ],
    );
  }
}

/// Camera-or-gallery chooser for attaching a photo to the advisor chat.
class _PhotoSourceSheet extends StatelessWidget {
  const _PhotoSourceSheet();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Attach a photo',
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'A bill, receipt, statement, or credit offer',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
            const SizedBox(height: 16),
            _PhotoSourceTile(
              icon: Icons.photo_camera_outlined,
              label: 'Take photo',
              onTap: () => Navigator.of(context).pop(ImageSource.camera),
            ),
            const SizedBox(height: 9),
            _PhotoSourceTile(
              icon: Icons.image_outlined,
              label: 'Choose from gallery',
              onTap: () => Navigator.of(context).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhotoSourceTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _PhotoSourceTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(icon, color: cs.primary, size: 22),
              const SizedBox(width: 14),
              Text(
                label,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sends a message, or stops Nudgy while it works. One 44×44 slot, so the
/// control the user needs is always where their thumb already is.
class _SendButton extends StatefulWidget {
  final bool enabled;
  final VoidCallback onSend;
  final bool working;
  final bool canStop;
  final VoidCallback? onStop;

  const _SendButton({
    required this.enabled,
    required this.onSend,
    this.working = false,
    this.canStop = false,
    this.onStop,
  });

  @override
  State<_SendButton> createState() => _SendButtonState();
}

class _SendButtonState extends State<_SendButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _scale = Tween(begin: 1.0, end: 0.92).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// Whether a tap does anything, in whichever mode the button is in.
  bool get _active => widget.working ? widget.canStop : widget.enabled;

  VoidCallback? get _action => widget.working ? widget.onStop : widget.onSend;

  IconData get _icon =>
      widget.working ? Icons.stop_rounded : Icons.send_rounded;

  String get _label => widget.working ? 'Stop' : 'Send';

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: _active,
        label: _label,
        excludeSemantics: true,
        child: GestureDetector(
          onTapDown: _active ? (_) => _ctrl.forward() : null,
          onTapUp: _active
              ? (_) {
                  _ctrl.reverse();
                  _action?.call();
                }
              : null,
          onTapCancel: () => _ctrl.reverse(),
          child: ScaleTransition(
            scale: _scale,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: _active
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context)
                        .colorScheme
                        .onSurfaceVariant
                        .withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  _icon,
                  key: ValueKey(_icon),
                  color: _active
                      ? Theme.of(context).colorScheme.onPrimary
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                  size: 20,
                ),
              ),
            ),
          ),
        ),
      );
}

class _DownloadPrompt extends StatelessWidget {
  final AiCoachPresenter presenter;
  const _DownloadPrompt({required this.presenter});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.psychology_outlined, color: cs.primary, size: 44),
          const SizedBox(height: 16),
          Text(
            'AI Coach',
            style: TextStyle(
              color: cs.onSurface,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Download the on-device model to unlock\ncoaching, food analysis, and insights.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 13,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          OnDeviceModelPicker(presenter: presenter),
        ],
      ),
    );
  }
}

class _DownloadProgress extends StatelessWidget {
  final AiCoachPresenter presenter;
  const _DownloadProgress({required this.presenter});

  @override
  Widget build(BuildContext context) {
    final progress = presenter.downloadProgress ?? 0;
    final isInitializing = progress >= 100;
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.download_outlined, color: cs.onSurfaceVariant, size: 40),
          const SizedBox(height: 20),
          Text(
            isInitializing
                ? 'Initializing AI model…'
                : 'Downloading AI Coach… $progress%',
            style: TextStyle(
              color: cs.onSurface,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: isInitializing
                ? LinearProgressIndicator(
                    backgroundColor: cs.surfaceContainerHigh,
                    valueColor: AlwaysStoppedAnimation(cs.primary),
                    minHeight: 8,
                  )
                : LinearProgressIndicator(
                    value: progress / 100.0,
                    backgroundColor: cs.surfaceContainerLow,
                    valueColor: AlwaysStoppedAnimation(cs.primary),
                    minHeight: 8,
                  ),
          ),
          const SizedBox(height: 12),
          Text(
            isInitializing
                ? 'Loading model into memory — this takes a moment.'
                : 'Keep the app open during download.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// Editor for a question already sent.
///
/// Stateful purely to own its [TextEditingController]. Building the field
/// inline and disposing the controller once `showDialog` returned tripped
/// `_dependents.isEmpty` — the route's field is still mounted at that moment,
/// so the controller was pulled out from under a live widget. Owning it here
/// ties its lifetime to the field's instead of to the await.
class _EditQuestionDialog extends StatefulWidget {
  const _EditQuestionDialog({
    required this.initialText,
    required this.droppedBelow,
  });

  final String initialText;

  /// How many messages below this one will be replaced. Zero when the edited
  /// question is the last thing in the conversation.
  final int droppedBelow;

  @override
  State<_EditQuestionDialog> createState() => _EditQuestionDialogState();
}

class _EditQuestionDialogState extends State<_EditQuestionDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Edit question'),
      // Width-pinned and scrollable: an AlertDialog gives its content loose
      // constraints, so a multi-line field overflows on a short screen (or with
      // the keyboard up) rather than shrinking.
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _controller,
                autofocus: true,
                minLines: 1,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'Ask something else…',
                ),
                onSubmitted: (_) => _submit(),
              ),
              if (widget.droppedBelow > 0) ...[
                const SizedBox(height: 12),
                Text(
                  widget.droppedBelow == 1
                      ? 'The reply below this will be replaced.'
                      : 'The ${widget.droppedBelow} messages below this will '
                          'be replaced.',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Ask again'),
        ),
      ],
    );
  }
}

class _ErrorChip extends StatelessWidget {
  final String message;
  final VoidCallback onDismiss;

  /// Replays the failed turn. Null when the failure was not the kind retrying
  /// fixes — an expired session, a spent daily cap — in which case no retry
  /// action is offered at all.
  final Future<void> Function()? onRetry;

  const _ErrorChip({
    required this.message,
    required this.onDismiss,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: errorColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: errorColor.withValues(alpha: 0.3),
          width: 0.5,
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: errorColor, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: errorColor,
                fontSize: 12,
              ),
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: 8),
            // A real button, not an icon: after three silent attempts have
            // already failed, "Retry" should say what it does.
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: errorColor,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              child: const Text('Retry'),
            ),
          ],
          GestureDetector(
            onTap: onDismiss,
            child: Icon(Icons.close, color: errorColor, size: 16),
          ),
        ],
      ),
    );
  }
}

/// Terminal unavailable state for platforms with no on-device tier (web).
/// Offering the download flow there would be a dead end, so this names the two
/// things that actually gate the cloud tier instead.
class _CloudUnavailable extends StatelessWidget {
  const _CloudUnavailable();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined,
                size: 40, color: cs.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              'Nudgy is unavailable',
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'The advisor runs in the cloud. Make sure you are signed in and '
              'that this build has an AI endpoint configured.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
