import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../app_colors.dart';
import '../../../models/photo_classify_result.dart';
import '../../../presenters/ledger_presenter.dart';
import '../../../presenters/nutrition_presenter.dart';
import '../../../services/image_compressor.dart';
import '../../app_lock/app_lock_exemption.dart';
import '../../widgets/system/system.dart';

/// Maximum number of photos uploaded in one batch (matches backend cap).
const int kMaxPhotoLogBatch = 10;

/// Unified "log from photo" entry point shared by the ledger and the hub
/// quick-log bar.
///
/// No upfront "Receipt or Meal?" question: the user simply takes a photo or
/// multi-selects up to [kMaxPhotoLogBatch] photos from the gallery (receipts,
/// digital bank / Shopee transaction histories, or meals). The backend vision
/// model classifies and extracts in a single pass:
///
/// - **Receipt / transaction history** → binds every transaction onto the
///   ledger's confirm-before-commit review card (`EntryReviewCard`).
/// - **Meal** (when [nutrition] is provided) → stages the detected food items
///   in-sheet for review and logging without a second API call.
Future<void> showPhotoLogSheet(
  BuildContext context, {
  required LedgerPresenter ledger,
  NutritionPresenter? nutrition,
  ImageCompressor compressor = const ImageCompressor(),
}) async {
  while (true) {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (_) => _SourcePicker(allowMeal: nutrition != null),
    );
    if (source == null || !context.mounted) return;

    // Exempt from the app lock: the picker backgrounds the app on purpose.
    final result = await AppLockExemption.run(context, () => _pick(source));
    if (!context.mounted) return;
    if (result.error != null) {
      AppToast.error(context, result.error!);
      return;
    }
    if (result.files.isEmpty || !context.mounted) return; // user cancelled

    final images = await Future.wait(
      result.files.take(kMaxPhotoLogBatch).map((f) => f.readAsBytes()),
    );
    if (!context.mounted || images.isEmpty) return;

    final outcome = await showModalBottomSheet<_PhotoFlowOutcome>(
      context: context,
      isScrollControlled: true,
      isDismissible: true,
      useSafeArea: true,
      builder: (_) => _PhotoPreviewSheet(
        initialImages: images,
        ledger: ledger,
        nutrition: nutrition,
        compressor: compressor,
      ),
    );
    if (outcome != _PhotoFlowOutcome.retake) return;
    if (!context.mounted) return;
  }
}

enum _PhotoFlowOutcome { retake, done }

/// Picked files, or the reason there aren't any. `files.isEmpty` with no
/// [error] means the user simply backed out.
typedef _PickResult = ({List<XFile> files, String? error});

Future<_PickResult> _pick(
  ImageSource source, {
  int limit = kMaxPhotoLogBatch,
}) async {
  try {
    final picker = ImagePicker();
    if (source == ImageSource.gallery && limit > 1) {
      final files = await picker.pickMultiImage(
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 90,
        limit: limit,
      );
      return (files: files, error: null);
    }
    final file = await picker.pickImage(
      source: source,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 90,
    );
    return (files: [if (file != null) file], error: null);
  } on MissingPluginException {
    return (
      files: const <XFile>[],
      error: source == ImageSource.camera
          ? "This browser can't open the camera. Try uploading the photo instead."
          : "This browser can't open the file picker."
    );
  } catch (_) {
    return (
      files: const <XFile>[],
      error: source == ImageSource.camera
          ? 'Could not open the camera. Check the app has camera permission.'
          : 'Could not open your photos. Check the app has photo permission.'
    );
  }
}

class _SourcePicker extends StatelessWidget {
  const _SourcePicker({required this.allowMeal});

  final bool allowMeal;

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
              'Log from photo',
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              allowMeal
                  ? 'Receipts, bank/Shopee history, or meals — auto-detected'
                  : 'Receipts or bank/Shopee transaction history — auto-detected',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 16),
            _Tile(
              icon: Icons.photo_camera_outlined,
              label: 'Take photo',
              onTap: () => Navigator.of(context).pop(ImageSource.camera),
            ),
            const SizedBox(height: 9),
            _Tile(
              icon: Icons.photo_library_outlined,
              label: 'Choose from gallery',
              sub: 'Select up to $kMaxPhotoLogBatch photos at once',
              onTap: () => Navigator.of(context).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.sub,
  });

  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback onTap;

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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(icon, color: cs.primary, size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (sub != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        sub!,
                        style:
                            TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoPreviewSheet extends StatefulWidget {
  const _PhotoPreviewSheet({
    required this.initialImages,
    required this.ledger,
    required this.nutrition,
    required this.compressor,
  });

  final List<Uint8List> initialImages;
  final LedgerPresenter ledger;
  final NutritionPresenter? nutrition;
  final ImageCompressor compressor;

  @override
  State<_PhotoPreviewSheet> createState() => _PhotoPreviewSheetState();
}

class _PhotoPreviewSheetState extends State<_PhotoPreviewSheet> {
  late final List<Uint8List> _images;
  final _noteCtrl = TextEditingController();
  bool _scanning = false;
  bool _showMealEstimate = false;
  bool _committingMeal = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _images = List<Uint8List>.from(widget.initialImages);
  }

  @override
  void dispose() {
    if (_showMealEstimate) {
      widget.nutrition?.discardPendingChat();
    }
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _addMorePhotos() async {
    final remaining = kMaxPhotoLogBatch - _images.length;
    if (remaining <= 0 || _scanning) return;
    final result = await AppLockExemption.run(
      context,
      () => _pick(ImageSource.gallery, limit: remaining),
    );
    if (!mounted) return;
    if (result.error != null) {
      setState(() => _error = result.error);
      return;
    }
    if (result.files.isEmpty) return;
    final added = await Future.wait(
      result.files.take(remaining).map((f) => f.readAsBytes()),
    );
    if (!mounted || added.isEmpty) return;
    setState(() {
      _images.addAll(added);
      _error = null;
    });
  }

  void _removePhotoAt(int index) {
    if (_images.length <= 1 || _scanning) return;
    setState(() {
      _images.removeAt(index);
      _error = null;
    });
  }

  Future<void> _analyze() async {
    if (_scanning || _images.isEmpty) return;
    setState(() {
      _scanning = true;
      _error = null;
    });

    final uploads = <PhotoUploadImage>[];
    for (final raw in _images) {
      Uint8List bytes = raw;
      try {
        bytes = await widget.compressor.compressForUpload(raw);
      } catch (_) {
        bytes = raw;
      }
      uploads.add(PhotoUploadImage(
        bytes: bytes,
        mimeType: ImageCompressor.detectMimeType(bytes),
      ));
    }
    if (!mounted) return;

    final note = _noteCtrl.text.trim();
    final outcome = await widget.ledger.classifyAndLogPhotos(
      uploads,
      note: note.isEmpty ? null : note,
    );
    if (!mounted) return;

    if (outcome.status == PhotoLogStatus.financeSeeded) {
      // The inline EntryReviewCard on the parent surface now shows all
      // extracted transactions for review and confirmation.
      Navigator.of(context).pop(_PhotoFlowOutcome.done);
      return;
    }

    if (outcome.status == PhotoLogStatus.mealDetected &&
        outcome.mealResult != null) {
      final nutrition = widget.nutrition;
      if (nutrition == null) {
        setState(() {
          _scanning = false;
          _error =
              "That looks like a meal photo — meal logging isn't available on this screen.";
        });
        return;
      }
      final ready = await nutrition.stagePhotoParseResult(
        outcome.mealResult!,
        _images.first,
        caption: note.isEmpty ? null : note,
      );
      if (!mounted) return;
      if (ready) {
        setState(() {
          _scanning = false;
          _showMealEstimate = true;
        });
      } else {
        setState(() {
          _scanning = false;
          _error = nutrition.photoParseError ??
              "Couldn't spot any food in that photo. Try another shot.";
        });
      }
      return;
    }

    setState(() {
      _scanning = false;
      _error = _messageFor(outcome.status);
    });
  }

  Future<void> _logMeal() async {
    final nutrition = widget.nutrition;
    if (nutrition == null || _committingMeal) return;
    final messenger = ScaffoldMessenger.of(context);
    if (nutrition.isLoggingBlockedNow) {
      AppToast.error(
        messenger.context,
        "Outside your eating window — can't log this right now.",
      );
      return;
    }
    _committingMeal = true;
    final kcal = nutrition.pendingChatTotalCalories;
    final id = await nutrition.commitPendingChat();
    if (!mounted) return;
    _showMealEstimate = false; // committed — don't discard in dispose()
    Navigator.of(context).pop(_PhotoFlowOutcome.done);
    if (id != null) {
      AppToast.action(
        messenger.context,
        message: 'Logged · $kcal kcal',
        actionLabel: 'Undo',
        onAction: () => nutrition.removeChatMessage(id),
      );
    } else {
      AppToast.error(
        messenger.context,
        "Couldn't log that — outside your eating window.",
      );
    }
  }

  void _editMealPhoto() {
    widget.nutrition?.discardPendingChat();
    setState(() => _showMealEstimate = false);
  }

  String _messageFor(PhotoLogStatus status) => switch (status) {
        PhotoLogStatus.unrecognized =>
          "Couldn't find any transactions or food in that photo. Try a clearer shot or add a note.",
        PhotoLogStatus.rateLimited =>
          'Daily AI limit reached. Try again tomorrow.',
        PhotoLogStatus.networkError =>
          "Couldn't reach the analyzer. Check your connection and try again.",
        PhotoLogStatus.unavailable =>
          'Photo scanning needs Cloud AI. Sign in and enable it in Settings.',
        PhotoLogStatus.serverError ||
        PhotoLogStatus.failed =>
          "Couldn't read that photo. Try again in a moment.",
        PhotoLogStatus.financeSeeded || PhotoLogStatus.mealDetected => '',
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nutrition = widget.nutrition;
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 12,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_showMealEstimate &&
              nutrition != null &&
              nutrition.hasPendingChat)
            ..._buildMealEstimate(cs, nutrition)
          else ...[
            _buildPhotoPreview(cs),
            const SizedBox(height: 14),
            TextField(
              controller: _noteCtrl,
              enabled: !_scanning,
              style: TextStyle(color: cs.onSurface, fontSize: 14),
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                hintText:
                    'Add a note (optional) — e.g. "GCash", "split", or "no rice"',
                hintStyle: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                filled: true,
                fillColor: cs.surfaceContainerHigh,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              onSubmitted: (_) => _analyze(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                SizedBox(
                  width: 96,
                  child: OutlinedButton(
                    onPressed: _scanning
                        ? null
                        : () =>
                            Navigator.of(context).pop(_PhotoFlowOutcome.retake),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                    ),
                    child: const Text('Retake'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _scanning ? null : _analyze,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                    ),
                    icon: _scanning
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_outlined, size: 18),
                    label: Text(_scanning
                        ? 'Analyzing…'
                        : _images.length > 1
                            ? 'Analyze ${_images.length} photos'
                            : 'Analyze photo'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPhotoPreview(ColorScheme cs) {
    if (_images.length == 1) {
      return Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: Image.memory(
                _images.first,
                fit: BoxFit.cover,
                width: double.infinity,
              ),
            ),
          ),
          Positioned(
            left: 12,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.auto_awesome, size: 11, color: Colors.white),
                  SizedBox(width: 5),
                  Text(
                    'Auto-detect',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_images.length < kMaxPhotoLogBatch && !_scanning)
            Positioned(
              right: 10,
              bottom: 8,
              child: Material(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _addMorePhotos,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_photo_alternate_outlined,
                            size: 14, color: Colors.white),
                        SizedBox(width: 4),
                        Text(
                          'Add more',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 148,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount:
                _images.length + (_images.length < kMaxPhotoLogBatch ? 1 : 0),
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              if (index == _images.length) {
                return Material(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _scanning ? null : _addMorePhotos,
                    child: Container(
                      width: 96,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: cs.outlineVariant),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_photo_alternate_outlined,
                              color: cs.primary, size: 24),
                          const SizedBox(height: 6),
                          Text(
                            'Add',
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }
              return Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.memory(
                      _images[index],
                      width: 116,
                      height: 148,
                      fit: BoxFit.cover,
                    ),
                  ),
                  if (!_scanning)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.6),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => _removePhotoAt(index),
                          child: const Padding(
                            padding: EdgeInsets.all(5),
                            child: Icon(Icons.close,
                                size: 14, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${_images.length} of $kMaxPhotoLogBatch photos selected · Auto-detect',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11.5),
        ),
      ],
    );
  }

  List<Widget> _buildMealEstimate(
    ColorScheme cs,
    NutritionPresenter nutrition,
  ) {
    final entries = nutrition.pendingChatEntries;
    final totalKcal = nutrition.pendingChatTotalCalories;
    final macros = nutrition.pendingChatMacros;
    final p = macros.protein;
    final c = macros.carbs;
    final f = macros.fat;

    return [
      Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              _images.first,
              width: 46,
              height: 46,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 11),
          Icon(Icons.auto_awesome, size: 13, color: cs.primary),
          const SizedBox(width: 6),
          Text(
            'MEAL DETECTED',
            style: TextStyle(
              color: cs.primary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: cs.outlineVariant),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final e in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            e.name,
                            style: TextStyle(
                              color: cs.onSurface,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _macroSub(e.protein, e.carbs, e.fat),
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${e.calories}',
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            Divider(height: 1, color: cs.outlineVariant),
            const SizedBox(height: 11),
            Row(
              children: [
                _dot(cs, cs.primary, '${p.round()}P'),
                const SizedBox(width: 11),
                _dot(cs, context.appColors.gold, '${c.round()}C'),
                const SizedBox(width: 11),
                _dot(cs, cs.error, '${f.round()}F'),
                const Spacer(),
                Text(
                  '$totalKcal ',
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  'kcal',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: _logMeal,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              icon: const Icon(Icons.check, size: 16),
              label: const Text(
                'Log it',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 104,
            child: OutlinedButton.icon(
              onPressed: _editMealPhoto,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              icon: const Icon(Icons.edit_outlined, size: 15),
              label: const Text('Edit'),
            ),
          ),
        ],
      ),
    ];
  }

  String _macroSub(double? p, double? c, double? f) {
    final parts = <String>[];
    if (p != null) parts.add('P${p.round()}');
    if (c != null) parts.add('C${c.round()}');
    if (f != null) parts.add('F${f.round()}');
    return parts.join(' · ');
  }

  Widget _dot(ColorScheme cs, Color color, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      );
}
