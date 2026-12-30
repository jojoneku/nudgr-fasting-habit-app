import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../models/photo_classify_result.dart';
import '../../../presenters/ledger_presenter.dart';
import '../../../services/image_compressor.dart';
import '../../../utils/app_radii.dart';
import '../design/web_breakpoints.dart';
import '../web_keys.dart';
import 'web_dialog.dart';

/// Scan a receipt into an expense, from the desktop.
///
/// The mobile `photo_log_sheet.dart` can't be reused: it imports
/// `NutritionPresenter` for its meal branch, which the finance-only web app has
/// no presenter for. This is the receipt path alone, with drag-and-drop as the
/// primary interaction — on a desktop with a folder of scans open that beats a
/// camera-first flow anyway — and a file picker as the fallback.
///
/// The scan itself is unchanged: [LedgerPresenter.logReceiptPhoto] is already
/// cloud-only and seeds the same confirm-before-commit pipeline the typed Quick
/// Add uses, so nothing is written without the user confirming.
Future<void> showWebReceiptDialog(
  BuildContext context, {
  required LedgerPresenter ledger,
  ImageCompressor compressor = const ImageCompressor(),
}) {
  return showWebDialog<void>(
    context,
    builder: (_) => _WebReceiptDialog(ledger: ledger, compressor: compressor),
  );
}

class _WebReceiptDialog extends StatefulWidget {
  final LedgerPresenter ledger;
  final ImageCompressor compressor;

  const _WebReceiptDialog({required this.ledger, required this.compressor});

  @override
  State<_WebReceiptDialog> createState() => _WebReceiptDialogState();
}

class _WebReceiptDialogState extends State<_WebReceiptDialog> {
  List<Uint8List> _images = const [];
  bool _busy = false;
  String? _error;
  bool _dragging = false;

  Future<void> _pickFile() async {
    setState(() => _error = null);
    try {
      final picked = await ImagePicker().pickMultiImage(
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 90,
        limit: 10,
      );
      if (picked.isEmpty || !mounted) return;
      final bytesList =
          await Future.wait(picked.take(10).map((f) => f.readAsBytes()));
      if (!mounted) return;
      setState(() => _images = bytesList);
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't read that file.");
    }
  }

  Future<void> _scan() async {
    if (_images.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final uploads = <PhotoUploadImage>[];
    for (final bytes in _images) {
      Uint8List payload = bytes;
      try {
        payload = await widget.compressor.compressForUpload(bytes);
      } catch (_) {
        payload = bytes;
      }
      uploads.add(PhotoUploadImage(
        bytes: payload,
        mimeType: ImageCompressor.detectMimeType(payload),
      ));
    }

    final outcome = await widget.ledger.classifyAndLogPhotos(uploads);
    if (!mounted) return;

    if (outcome.status == PhotoLogStatus.financeSeeded) {
      // The Ledger page's confirm card now holds the pending transaction(s).
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _error = _messageFor(outcome.status);
    });
  }

  String _messageFor(PhotoLogStatus status) => switch (status) {
        PhotoLogStatus.mealDetected =>
          'That looks like a meal photo — meal logging is available on the mobile app.',
        PhotoLogStatus.unrecognized =>
          "Couldn't find any transactions in that image. Try a clearer screenshot or scan.",
        PhotoLogStatus.rateLimited =>
          'Daily AI limit reached. Try again tomorrow.',
        PhotoLogStatus.networkError =>
          "Couldn't reach the scanner. Check your connection and try again.",
        PhotoLogStatus.unavailable =>
          'Photo scanning needs Cloud AI. Make sure you are signed in.',
        PhotoLogStatus.serverError ||
        PhotoLogStatus.failed =>
          "Couldn't read that image. Try again in a moment.",
        PhotoLogStatus.financeSeeded => '',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return WebDialog(
      title: 'Scan a receipt or screenshot',
      subtitle: 'Drop receipts or bank / Shopee transaction screenshots — '
          'Nudgy extracts every transaction for you to confirm.',
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DropTarget(
            key: WebKeys.ledgerReceiptDropZone,
            dragging: _dragging,
            images: _images,
            onDraggingChanged: (v) => setState(() => _dragging = v),
            onDropped: (images) => setState(() {
              _images = images;
              _error = null;
            }),
            onBrowse: _pickFile,
          ),
          if (_error != null) ...[
            const SizedBox(height: WebInsets.md),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          ],
        ],
      ),
      secondary: TextButton(
        key: WebKeys.ledgerReceiptCancel,
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      primary: FilledButton(
        key: WebKeys.ledgerReceiptScan,
        onPressed: _images.isEmpty || _busy ? null : _scan,
        child: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(_images.length > 1 ? 'Scan ${_images.length}' : 'Scan'),
      ),
    );
  }
}

/// The dashed drop zone. Shows a thumbnail once image(s) are staged.
class _DropTarget extends StatelessWidget {
  final bool dragging;
  final List<Uint8List> images;
  final ValueChanged<bool> onDraggingChanged;
  final ValueChanged<List<Uint8List>> onDropped;
  final VoidCallback onBrowse;

  const _DropTarget({
    super.key,
    required this.dragging,
    required this.images,
    required this.onDraggingChanged,
    required this.onDropped,
    required this.onBrowse,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return DropTarget(
      onDragEntered: (_) => onDraggingChanged(true),
      onDragExited: (_) => onDraggingChanged(false),
      onDragDone: (detail) async {
        onDraggingChanged(false);
        if (detail.files.isEmpty) return;
        final loaded = await Future.wait(
          detail.files.take(10).map((f) => f.readAsBytes()),
        );
        if (loaded.isNotEmpty) onDropped(loaded);
      },
      // Self-heal the highlight. desktop_drop's web handler does
      // `item.webkitGetAsEntry()!` and only logs on failure, so dragging
      // anything that is not a file entry — a text selection, a link — throws
      // inside the plugin: no drop, and no `onDragExited` either, which would
      // otherwise strand this target in its highlighted state. Leaving the
      // pointer clears it.
      child: MouseRegion(
        onExit: (_) {
          if (dragging) onDraggingChanged(false);
        },
        child: InkWell(
          onTap: onBrowse,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: Container(
            height: 180,
            decoration: BoxDecoration(
              color: dragging
                  ? cs.primary.withValues(alpha: 0.08)
                  : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: dragging ? cs.primary : cs.outline,
                width: 1.5,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: images.isNotEmpty
                ? images.length == 1
                    ? Image.memory(images.first, fit: BoxFit.contain)
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(images.first, fit: BoxFit.contain),
                          Positioned(
                            right: 10,
                            bottom: 10,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${images.length} photos selected',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                : Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.upload_rounded, size: 28, color: cs.primary),
                        const SizedBox(height: WebInsets.sm),
                        Text(
                          'Drop up to 10 photos here',
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: WebInsets.xs),
                        Text(
                          'or click to choose files · JPG, PNG, WebP',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
