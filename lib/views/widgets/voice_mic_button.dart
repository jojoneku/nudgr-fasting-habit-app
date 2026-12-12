import 'package:flutter/material.dart';

import '../../presenters/voice_input_presenter.dart';
import '../app_lock/app_lock_exemption.dart';
import 'system/system.dart';

/// Visual chrome for [VoiceMicButton] across Nudgr's input surfaces.
enum VoiceMicVariant {
  /// Compact 44×44 circular button for inline placement inside or beside pill inputs.
  inline,

  /// 44×44 rounded-square button matching Nudgy's attachment button in [AiChatBody].
  filledBox,
}

/// Theme-aware 44×44 microphone toggle button driving a [VoiceInputPresenter].
///
/// Streams recognized speech directly into [controller] with the caret pinned
/// to the end so the user can review or edit before tapping Send.
class VoiceMicButton extends StatefulWidget {
  const VoiceMicButton({
    super.key,
    required this.presenter,
    required this.controller,
    this.enabled = true,
    this.variant = VoiceMicVariant.inline,
    this.idleColor,
  });

  final VoiceInputPresenter presenter;
  final TextEditingController controller;
  final bool enabled;
  final VoiceMicVariant variant;

  /// Optional theme-resolved icon color when idle (defaults to
  /// `Theme.of(context).colorScheme.onSurfaceVariant`).
  final Color? idleColor;

  @override
  State<VoiceMicButton> createState() => _VoiceMicButtonState();
}

class _VoiceMicButtonState extends State<VoiceMicButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    widget.presenter.addListener(_onPresenterChanged);
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant VoiceMicButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.presenter != widget.presenter) {
      oldWidget.presenter.removeListener(_onPresenterChanged);
      widget.presenter.addListener(_onPresenterChanged);
      _syncPulse();
    }
  }

  @override
  void dispose() {
    widget.presenter.removeListener(_onPresenterChanged);
    _pulseCtrl.dispose();
    super.dispose();
  }

  void _onPresenterChanged() {
    if (!mounted) return;
    _syncPulse();
    final error = widget.presenter.errorMessage;
    if (error != null) {
      widget.presenter.clearError();
      AppToast.show(context, error);
    }
  }

  void _syncPulse() {
    if (widget.presenter.isListening) {
      if (!_pulseCtrl.isAnimating) {
        _pulseCtrl.repeat(reverse: true);
      }
    } else if (_pulseCtrl.isAnimating || _pulseCtrl.value != 0) {
      _pulseCtrl.stop();
      _pulseCtrl.value = 0;
    }
  }

  void _applyDraft(String text) {
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _onTap() async {
    await widget.presenter.toggle(
      currentText: widget.controller.text,
      onTextChanged: _applyDraft,
      runExempt: (action) => AppLockExemption.run<bool>(context, action),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return ListenableBuilder(
      listenable: widget.presenter,
      builder: (context, _) {
        final listening = widget.presenter.isListening;
        final initializing = widget.presenter.isInitializing;
        final canTap =
            widget.presenter.canInteract(inputEnabled: widget.enabled);
        final tooltip = widget.presenter.buttonTooltip;

        return Semantics(
          button: true,
          toggled: listening,
          enabled: canTap,
          label: tooltip,
          child: Tooltip(
            message: tooltip,
            child: GestureDetector(
              onTap: canTap ? _onTap : null,
              behavior: HitTestBehavior.opaque,
              child: switch (widget.variant) {
                VoiceMicVariant.filledBox => _FilledBoxChrome(
                    presenter: widget.presenter,
                    cs: cs,
                    listening: listening,
                    initializing: initializing,
                    canTap: canTap,
                    idleColor: widget.idleColor,
                    pulse: _pulseCtrl,
                    reduceMotion: reduceMotion,
                  ),
                VoiceMicVariant.inline => _InlineChrome(
                    presenter: widget.presenter,
                    cs: cs,
                    listening: listening,
                    initializing: initializing,
                    canTap: canTap,
                    idleColor: widget.idleColor,
                    pulse: _pulseCtrl,
                    reduceMotion: reduceMotion,
                  ),
              },
            ),
          ),
        );
      },
    );
  }
}

class _FilledBoxChrome extends StatelessWidget {
  const _FilledBoxChrome({
    required this.presenter,
    required this.cs,
    required this.listening,
    required this.initializing,
    required this.canTap,
    required this.idleColor,
    required this.pulse,
    required this.reduceMotion,
  });

  final VoiceInputPresenter presenter;
  final ColorScheme cs;
  final bool listening;
  final bool initializing;
  final bool canTap;
  final Color? idleColor;
  final Animation<double> pulse;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final baseIdle = idleColor ?? cs.onSurfaceVariant;
    final fg = listening
        ? cs.error
        : (canTap ? baseIdle : baseIdle.withValues(alpha: 0.4));

    return AnimatedBuilder(
      animation: pulse,
      builder: (context, child) {
        final glowAlpha =
            presenter.pulseAlpha(pulse.value, reduceMotion: reduceMotion);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: listening
                ? cs.error.withValues(alpha: glowAlpha)
                : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: listening ? cs.error : cs.outlineVariant,
              width: listening ? 1.2 : 1.0,
            ),
          ),
          child: child,
        );
      },
      child: _MicGlyph(
        listening: listening,
        initializing: initializing,
        color: fg,
      ),
    );
  }
}

class _InlineChrome extends StatelessWidget {
  const _InlineChrome({
    required this.presenter,
    required this.cs,
    required this.listening,
    required this.initializing,
    required this.canTap,
    required this.idleColor,
    required this.pulse,
    required this.reduceMotion,
  });

  final VoiceInputPresenter presenter;
  final ColorScheme cs;
  final bool listening;
  final bool initializing;
  final bool canTap;
  final Color? idleColor;
  final Animation<double> pulse;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final baseIdle = idleColor ?? cs.onSurfaceVariant;
    final fg = listening
        ? cs.error
        : (canTap ? baseIdle : baseIdle.withValues(alpha: 0.4));

    return SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: AnimatedBuilder(
          animation: pulse,
          builder: (context, child) {
            final bgAlpha =
                presenter.pulseAlpha(pulse.value, reduceMotion: reduceMotion);
            return AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: listening
                    ? cs.error.withValues(alpha: bgAlpha)
                    : Colors.transparent,
                shape: BoxShape.circle,
              ),
              child: child,
            );
          },
          child: _MicGlyph(
            listening: listening,
            initializing: initializing,
            color: fg,
          ),
        ),
      ),
    );
  }
}

class _MicGlyph extends StatelessWidget {
  const _MicGlyph({
    required this.listening,
    required this.initializing,
    required this.color,
  });

  final bool listening;
  final bool initializing;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (initializing) {
      return Center(
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: color,
          ),
        ),
      );
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: Icon(
        listening ? Icons.stop_rounded : Icons.mic_none_rounded,
        key: ValueKey<bool>(listening),
        size: 20,
        color: color,
      ),
    );
  }
}
