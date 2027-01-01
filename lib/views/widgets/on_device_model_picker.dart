import 'package:flutter/material.dart';

import '../../app_colors.dart';
import '../../models/on_device_model_spec.dart';
import '../../presenters/ai_coach_presenter.dart';
import '../../services/resumable_model_downloader.dart';
import 'system/system.dart';

/// Spec-aware selector for the on-device LiteRT-LM model (Gemma 4 E4B / E2B /
/// Qwen3 0.6B). Reusable across Settings and the AI Coach download prompt.
class OnDeviceModelPicker extends StatelessWidget {
  final AiCoachPresenter presenter;

  const OnDeviceModelPicker({
    super.key,
    required this.presenter,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final selected = presenter.selectedModel;
    final recommended = presenter.recommendedModel;
    final installed = presenter.installedModel;
    final downloading = presenter.isDownloading;
    final progress = presenter.downloadProgress ?? 0;
    final liveProgress = presenter.liveDownloadProgress;
    final partial = presenter.partialDownloadFor(selected);
    final warning = presenter.modelWarning(selected);
    final canDownload = presenter.canDownloadModel(selected);
    final isSelectedInstalled = presenter.isModelInstalled(selected);
    final isSelectedActive = presenter.isActiveInstalledModel(selected);
    final displayError = presenter.errorMessage ?? presenter.onDeviceLoadError;
    final deviceSummary = presenter.deviceSpecs.summaryLabel;
    final runtimeStats = presenter.onDeviceRuntimeStatsLabel;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (deviceSummary != null) ...[
          Row(
            children: [
              Icon(
                Icons.memory_outlined,
                size: 14,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'This phone: $deviceSummary',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (runtimeStats != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  Icons.speed_outlined,
                  size: 14,
                  color: cs.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Active: ${activeModelName(presenter)} · $runtimeStats',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.primary,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
        ] else if (runtimeStats != null) ...[
          Row(
            children: [
              Icon(
                Icons.speed_outlined,
                size: 14,
                color: cs.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Active: ${activeModelName(presenter)} · $runtimeStats',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.primary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        for (final spec in presenter.availableModels) ...[
          _ModelOptionTile(
            spec: spec,
            isSelected: selected.id == spec.id,
            isRecommended: recommended.id == spec.id,
            isActive: installed?.id == spec.id,
            isInstalled: presenter.isModelInstalled(spec),
            hasLoadError:
                installed?.id == spec.id && presenter.onDeviceLoadError != null,
            partialProgress: presenter.partialDownloadFor(spec),
            enabled: !downloading,
            onTap: () => presenter.selectOnDeviceModel(spec),
          ),
          const SizedBox(height: 8),
        ],
        if (warning != null) ...[
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                canDownload ? Icons.info_outline : Icons.warning_amber_rounded,
                size: 15,
                color: canDownload ? cs.onSurfaceVariant : cs.error,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  warning,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: canDownload ? cs.onSurfaceVariant : cs.error,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (displayError != null) ...[
          Text(
            displayError,
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.error,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (downloading) ...[
          const SizedBox(height: 4),
          AppLinearProgress(
            value: progress / 100.0,
            height: 6,
            color: cs.primary,
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  progress >= 100
                      ? 'Loading ${selected.displayName}…'
                      : liveProgress != null
                          ? 'Downloading ${selected.displayName} · ${liveProgress.formattedProgress}'
                          : 'Downloading ${selected.displayName}…',
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$progress%',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (progress < 100) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: OutlinedButton.icon(
                onPressed: presenter.pauseModelDownload,
                icon: const Icon(Icons.pause_outlined, size: 18),
                label: const Text('Pause download'),
              ),
            ),
          ],
        ] else if (isSelectedInstalled && !isSelectedActive) ...[
          const SizedBox(height: 4),
          AppPrimaryButton(
            label: 'Use ${selected.displayName}',
            leading: Icons.check_circle_outline,
            onPressed: () => presenter.activateOnDeviceModel(selected),
            height: 46,
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: () => presenter.deleteOnDeviceModel(selected),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: Text(
                  'Remove ${selected.displayName} (${selected.sizeLabel})'),
            ),
          ),
        ] else if (isSelectedInstalled) ...[
          const SizedBox(height: 4),
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: () => presenter.deleteOnDeviceModel(selected),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: Text(
                  'Remove ${selected.displayName} (${selected.sizeLabel})'),
            ),
          ),
        ] else if (partial != null) ...[
          const SizedBox(height: 4),
          AppPrimaryButton(
            label:
                'Resume ${selected.displayName} (${partial.formattedProgress})',
            leading: Icons.play_arrow_outlined,
            onPressed: canDownload ? presenter.downloadModel : null,
            height: 46,
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 44,
            child: TextButton.icon(
              onPressed: () => presenter.discardPartialDownload(selected),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Discard partial download'),
            ),
          ),
        ] else ...[
          const SizedBox(height: 4),
          AppPrimaryButton(
            label: 'Download ${selected.displayName} (${selected.sizeLabel})',
            leading: Icons.download_outlined,
            onPressed: canDownload ? presenter.downloadModel : null,
            height: 46,
          ),
        ],
      ],
    );
  }

  static String activeModelName(AiCoachPresenter presenter) =>
      presenter.activeModel.displayName;
}

class _ModelOptionTile extends StatelessWidget {
  final OnDeviceModelSpec spec;
  final bool isSelected;
  final bool isRecommended;
  final bool isActive;
  final bool isInstalled;
  final bool hasLoadError;
  final ModelDownloadProgress? partialProgress;
  final bool enabled;
  final VoidCallback onTap;

  const _ModelOptionTile({
    required this.spec,
    required this.isSelected,
    required this.isRecommended,
    required this.isActive,
    required this.isInstalled,
    this.hasLoadError = false,
    this.partialProgress,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Material(
      color: isSelected
          ? cs.primary.withValues(alpha: 0.10)
          : cs.surfaceContainerHighest.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isSelected
              ? cs.primary
              : cs.outlineVariant.withValues(alpha: 0.5),
          width: isSelected ? 1.5 : 1,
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
                  isSelected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 18,
                  color: isSelected ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            spec.displayName,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                          Text(
                            spec.sizeLabel,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          if (isRecommended)
                            AppBadge(
                              text: 'Recommended',
                              color: cs.primary,
                              variant: AppBadgeVariant.tonal,
                            ),
                          if (isActive && hasLoadError)
                            AppBadge(
                              text: 'Load failed',
                              color: cs.error,
                              variant: AppBadgeVariant.tonal,
                            )
                          else if (isActive)
                            AppBadge(
                              text: 'Active',
                              color: context.appColors.success,
                              variant: AppBadgeVariant.tonal,
                            )
                          else if (isInstalled)
                            AppBadge(
                              text: 'Downloaded',
                              color: cs.primary,
                              variant: AppBadgeVariant.tonal,
                            )
                          else if (partialProgress != null)
                            AppBadge(
                              text: partialProgress!.totalBytes != null
                                  ? 'Paused · ${partialProgress!.percent}%'
                                  : 'Paused · ${partialProgress!.formattedProgress}',
                              color: cs.secondary,
                              variant: AppBadgeVariant.tonal,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        spec.tagline,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
