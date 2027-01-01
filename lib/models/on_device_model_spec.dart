/// Identifiers for the supported on-device LiteRT-LM models.
enum OnDeviceModelId {
  gemma4E4b,
  gemma4E2b,
  qwen3_06b,
}

/// Hardware capabilities used to recommend an on-device model.
class DeviceSpecs {
  /// Total physical RAM reported by the OS, in megabytes.
  final int? totalRamMb;

  /// Available internal storage for model files, in megabytes.
  final int? availableStorageMb;

  /// SoC manufacturer reported by Android 12+ (`Build.SOC_MANUFACTURER`).
  final String? socManufacturer;

  /// Hardware platform name reported by Android (`Build.HARDWARE`).
  final String? hardware;

  const DeviceSpecs({
    this.totalRamMb,
    this.availableStorageMb,
    this.socManufacturer,
    this.hardware,
  });

  bool get isKnown => totalRamMb != null || availableStorageMb != null;

  /// Whether LiteRT-LM should skip the OpenCL GPU delegate and go straight to
  /// CPU on this device.
  ///
  /// Mali / MediaTek / Exynos / Tensor / Unisoc / Kirin devices hit native
  /// `SIGSEGV` crashes in `libLiteRtOpenClAccelerator.so` on the bundled
  /// runtime, so skipping GPU avoids crashing the process before Dart can catch
  /// an error.
  bool get preferCpuBackend {
    final soc = socManufacturer?.toLowerCase() ?? '';
    final hw = hardware?.toLowerCase() ?? '';
    if (soc.contains('mediatek') ||
        soc.contains('samsung') ||
        soc.contains('google') ||
        soc.contains('unisoc') ||
        soc.contains('hisilicon')) {
      return true;
    }
    return hw.startsWith('mt') ||
        hw.contains('mali') ||
        hw.contains('exynos') ||
        hw.contains('tensor') ||
        hw.contains('gs101') ||
        hw.contains('gs201') ||
        hw.contains('zuma') ||
        hw.contains('kirin');
  }

  /// Human-readable RAM label (e.g. "12 GB RAM").
  ///
  /// Android reports ~11.2–11.5 GB for a 12 GB device because of reserved
  /// kernel/modem memory, so rounding to the nearest GB matches what users see
  /// in device settings.
  String? get ramLabel {
    final ram = totalRamMb;
    if (ram == null || ram <= 0) return null;
    final gb = (ram / 1024.0).round();
    return '$gb GB RAM';
  }

  /// Human-readable free storage label (e.g. "24.3 GB free").
  String? get storageLabel {
    final free = availableStorageMb;
    if (free == null || free < 0) return null;
    if (free >= 1024) {
      return '${(free / 1024.0).toStringAsFixed(1)} GB free';
    }
    return '$free MB free';
  }

  /// Compact summary for settings subtitles (e.g. "12 GB RAM · 24.3 GB free").
  String? get summaryLabel {
    final parts = <String>[
      if (ramLabel != null) ramLabel!,
      if (storageLabel != null) storageLabel!,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// Metadata for a downloadable on-device `.litertlm` model.
class OnDeviceModelSpec {
  final OnDeviceModelId id;

  /// Stable key persisted in [StorageService].
  final String storageKey;

  final String displayName;
  final String tagline;
  final String downloadUrl;

  /// Exact filename inside `flutter_gemma`'s model store (used for uninstall).
  final String fileName;

  /// Approximate download size in MB.
  final int sizeMb;
  final String sizeLabel;

  /// Minimum OS-reported RAM (MB) for a smooth experience.
  ///
  /// Android reserves ~0.5–0.8 GB for kernel/modem, so a "12 GB" phone reports
  /// ~11,200–11,500 MB and a "6 GB" phone reports ~5,600–5,800 MB.
  final int minRecommendedRamMb;

  /// Minimum free storage (MB) required before starting download (file + buffer).
  final int minRequiredStorageMb;

  /// Whether the model weights include an on-device vision encoder.
  final bool supportsVision;

  /// Whether the HuggingFace repository is gated and requires an auth token.
  final bool requiresHuggingFaceToken;

  const OnDeviceModelSpec({
    required this.id,
    required this.storageKey,
    required this.displayName,
    required this.tagline,
    required this.downloadUrl,
    required this.fileName,
    required this.sizeMb,
    required this.sizeLabel,
    required this.minRecommendedRamMb,
    required this.minRequiredStorageMb,
    required this.supportsVision,
    required this.requiresHuggingFaceToken,
  });

  static const gemma4E4b = OnDeviceModelSpec(
    id: OnDeviceModelId.gemma4E4b,
    storageKey: 'gemma4_e4b',
    displayName: 'Gemma 4 E4B',
    tagline: 'Highest quality · Best for 12 GB+ RAM',
    downloadUrl:
        'https://huggingface.co/litert-community/gemma-4-E4B-it-litert-lm/resolve/main/gemma-4-E4B-it.litertlm',
    fileName: 'gemma-4-E4B-it.litertlm',
    sizeMb: 3750,
    sizeLabel: '~3.7 GB',
    minRecommendedRamMb: 10500,
    minRequiredStorageMb: 4600,
    supportsVision: true,
    requiresHuggingFaceToken: true,
  );

  static const gemma4E2b = OnDeviceModelSpec(
    id: OnDeviceModelId.gemma4E2b,
    storageKey: 'gemma4_e2b',
    displayName: 'Gemma 4 E2B',
    tagline: 'Balanced speed & quality · 6–8 GB+ RAM',
    downloadUrl:
        'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/main/gemma-4-E2B-it.litertlm',
    fileName: 'gemma-4-E2B-it.litertlm',
    sizeMb: 2640,
    sizeLabel: '~2.6 GB',
    minRecommendedRamMb: 5500,
    minRequiredStorageMb: 3400,
    supportsVision: true,
    requiresHuggingFaceToken: true,
  );

  static const qwen3_06b = OnDeviceModelSpec(
    id: OnDeviceModelId.qwen3_06b,
    storageKey: 'qwen3_06b',
    displayName: 'Qwen3 0.6B',
    tagline: 'Lightweight · Works on 4 GB RAM',
    downloadUrl:
        'https://huggingface.co/litert-community/Qwen3-0.6B/resolve/main/Qwen3-0.6B.litertlm',
    fileName: 'Qwen3-0.6B.litertlm',
    sizeMb: 586,
    sizeLabel: '~586 MB',
    minRecommendedRamMb: 0,
    minRequiredStorageMb: 900,
    supportsVision: false,
    requiresHuggingFaceToken: false,
  );

  /// Ordered from highest capability to lightest fallback.
  static const List<OnDeviceModelSpec> catalog = [
    gemma4E4b,
    gemma4E2b,
    qwen3_06b,
  ];

  static OnDeviceModelSpec byId(OnDeviceModelId id) => switch (id) {
        OnDeviceModelId.gemma4E4b => gemma4E4b,
        OnDeviceModelId.gemma4E2b => gemma4E2b,
        OnDeviceModelId.qwen3_06b => qwen3_06b,
      };

  static OnDeviceModelSpec? fromStorageKey(String? key) {
    if (key == null || key.isEmpty) return null;
    for (final spec in catalog) {
      if (spec.storageKey == key) return spec;
    }
    return null;
  }

  /// Recommend the best model for [specs].
  ///
  /// When device specs cannot be read (e.g. non-Android or test), defaults to
  /// [gemma4E2b] as the balanced modern baseline.
  static OnDeviceModelSpec recommend(DeviceSpecs? specs) {
    if (specs == null || specs.totalRamMb == null) {
      return gemma4E2b;
    }
    final ram = specs.totalRamMb!;
    final storage = specs.availableStorageMb;
    for (final spec in catalog) {
      final fitsRam = ram >= spec.minRecommendedRamMb;
      final fitsStorage =
          storage == null || storage >= spec.minRequiredStorageMb;
      if (fitsRam && fitsStorage) return spec;
    }
    return qwen3_06b;
  }

  /// Whether [specs] has enough free space to download [spec].
  static bool hasEnoughStorage(OnDeviceModelSpec spec, DeviceSpecs? specs) {
    final free = specs?.availableStorageMb;
    if (free == null) return true;
    return free >= spec.minRequiredStorageMb;
  }

  /// Advisory warning when the user picks a model that exceeds [specs], or null
  /// when the device comfortably supports it.
  static String? warningFor(OnDeviceModelSpec spec, DeviceSpecs? specs) {
    if (specs == null) return null;
    final free = specs.availableStorageMb;
    if (free != null && free < spec.minRequiredStorageMb) {
      final neededGb = (spec.minRequiredStorageMb / 1024.0).toStringAsFixed(1);
      return 'Needs at least $neededGb GB free storage (${specs.storageLabel} available).';
    }
    final ram = specs.totalRamMb;
    if (ram != null && ram < spec.minRecommendedRamMb) {
      final minGb = spec.id == OnDeviceModelId.gemma4E4b ? 12 : 6;
      return 'May be slow or close on devices with under $minGb GB RAM.';
    }
    return null;
  }
}
