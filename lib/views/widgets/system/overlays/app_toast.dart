import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app_colors.dart';
import '../../../../utils/app_radii.dart';

/// Floating SnackBar helper — plain, success, error, action, and undo variants.
///
/// All variants share one elevated, rounded, single-at-a-time presentation
/// with crisp `onSurface` typography, semantic icon badges, high-contrast pill
/// action buttons (avoiding Material 3's `inversePrimary` contrast mismatch on
/// surface-colored snackbars), horizontal swipe-to-dismiss, and a desktop width
/// cap on wide viewports.
class AppToast {
  static void show(BuildContext context, String message, {Duration? duration}) {
    _show(context, message: message, duration: duration);
  }

  static void success(
    BuildContext context,
    String message, {
    Duration? duration,
  }) {
    _show(
      context,
      message: message,
      icon: Icons.check_circle_rounded,
      color: context.appColors.success,
      duration: duration,
    );
  }

  static void error(
    BuildContext context,
    String message, {
    Duration? duration,
  }) {
    _show(
      context,
      message: message,
      icon: Icons.error_outline_rounded,
      color: Theme.of(context).colorScheme.error,
      duration: duration ?? const Duration(seconds: 5),
    );
  }

  static void action(
    BuildContext context, {
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
    IconData? icon,
    Color? color,
    Duration? duration,
  }) {
    _show(
      context,
      message: message,
      actionLabel: actionLabel,
      onAction: onAction,
      icon: icon,
      color: color,
      duration: duration ?? const Duration(seconds: 5),
    );
  }

  /// Convenience variant for reversible deletes/removals: 6 s dwell, subtle
  /// trash glyph, and a high-contrast pill Undo button with haptic feedback.
  static void undo(
    BuildContext context, {
    required String message,
    required VoidCallback onUndo,
    String actionLabel = 'Undo',
    Duration? duration,
  }) {
    _show(
      context,
      message: message,
      actionLabel: actionLabel,
      onAction: onUndo,
      icon: Icons.delete_outline_rounded,
      duration: duration ?? const Duration(seconds: 6),
    );
  }

  static void _show(
    BuildContext context, {
    required String message,
    IconData? icon,
    Color? color,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final surface =
        isDark ? cs.surfaceContainerHighest : theme.scaffoldBackgroundColor;
    final bg = color != null
        ? Color.alphaBlend(
            color.withValues(alpha: isDark ? 0.14 : 0.08), surface)
        : surface;
    final borderColor = color != null
        ? color.withValues(alpha: isDark ? 0.38 : 0.32)
        : cs.outline.withValues(alpha: isDark ? 0.75 : 0.9);
    final iconColor = color ?? cs.onSurfaceVariant;
    final actionAccent = color ?? cs.primary;
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    final messenger = ScaffoldMessenger.of(context);
    // Replace any in-flight snackbar instead of queueing — repeated deletes
    // shouldn't pile up.
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: bg,
        elevation: 6,
        duration: duration ?? const Duration(seconds: 4),
        dismissDirection: DismissDirection.horizontal,
        behavior: SnackBarBehavior.floating,
        width: isWide ? 440 : null,
        margin: isWide ? null : const EdgeInsets.fromLTRB(16, 0, 16, 16),
        padding: EdgeInsets.fromLTRB(
          14,
          actionLabel != null ? 8 : 12,
          actionLabel != null ? 10 : 14,
          actionLabel != null ? 8 : 12,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdBorder,
          side: BorderSide(color: borderColor, width: 1),
        ),
        content: Row(
          children: [
            if (icon != null) ...[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.14),
                  borderRadius: AppRadii.smBorder,
                ),
                alignment: Alignment.center,
                child: Icon(icon, color: iconColor, size: 18),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: cs.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(width: 10),
              TextButton(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  messenger.hideCurrentSnackBar();
                  onAction();
                },
                style: TextButton.styleFrom(
                  foregroundColor: actionAccent,
                  backgroundColor: actionAccent.withValues(alpha: 0.14),
                  minimumSize: const Size(56, 36),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                  textStyle: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: Text(actionLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
