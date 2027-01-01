import 'resumable_model_downloader_stub.dart'
    if (dart.library.io) 'resumable_model_downloader_io.dart' as impl;

/// Live or persisted progress snapshot for a resumable model download.
class ModelDownloadProgress {
  final int downloadedBytes;

  /// Total file size in bytes when known from the server or sidecar metadata;
  /// null if the server didn't provide a length yet.
  final int? totalBytes;

  const ModelDownloadProgress({
    required this.downloadedBytes,
    this.totalBytes,
  });

  /// Integer percentage 0–100 (falls back to 0 when [totalBytes] is unknown).
  int get percent {
    final total = totalBytes;
    if (total == null || total <= 0) return 0;
    return ((downloadedBytes * 100) ~/ total).clamp(0, 100);
  }

  /// Human-readable progress (e.g. "1.4 / 3.7 GB" or "420 MB").
  String get formattedProgress {
    final dl = formatBytes(downloadedBytes);
    final total = totalBytes;
    if (total == null || total <= 0) return dl;
    return '$dl / ${formatBytes(total)}';
  }

  static String formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).round()} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).round()} KB';
    }
    return '$bytes B';
  }
}

/// Typed download error carrying a plain-language message safe to show in UI.
class ModelDownloadException implements Exception {
  final String userMessage;
  final int? statusCode;
  final bool retryable;

  const ModelDownloadException(
    this.userMessage, {
    this.statusCode,
    this.retryable = true,
  });

  @override
  String toString() => 'ModelDownloadException($statusCode): $userMessage';
}

/// Thrown when the user explicitly pauses an in-flight download.
///
/// The `.part` file is intentionally preserved on disk so the next Download /
/// Resume tap picks up from the exact byte offset.
class ModelDownloadPausedException implements Exception {
  final int downloadedBytes;
  const ModelDownloadPausedException(this.downloadedBytes);

  @override
  String toString() =>
      'ModelDownloadPausedException(downloadedBytes: $downloadedBytes)';
}

/// Platform-agnostic interface for persistent, byte-range resumable model
/// downloads.
abstract class ResumableModelDownloader {
  /// Download [url] into a persistent file named [fileName], resuming from any
  /// existing `<fileName>.part` via HTTP `Range: bytes=<offset>-`.
  ///
  /// Returns the absolute path of the completed local file.
  Future<String> download({
    required String url,
    required String fileName,
    String? bearerToken,
    void Function(ModelDownloadProgress progress)? onProgress,
  });

  /// Pause the currently active download while preserving all bytes already
  /// written to `.part`.
  void pause();

  /// Inspect any unfinished `.part` file for [fileName] (returns null if no
  /// partial download exists on disk).
  Future<ModelDownloadProgress?> getPartialProgress(String fileName);

  /// Absolute path of a completed local file for [fileName] if it exists on
  /// disk, or null otherwise.
  Future<String?> getCompletedFilePath(String fileName);

  /// Delete the `.part` file and metadata sidecar for [fileName] (reclaims
  /// storage when the user discards a partial download).
  Future<void> discardPartial(String fileName);

  /// Delete the completed file, `.part` file, and metadata sidecar for
  /// [fileName].
  Future<void> deleteModelFiles(String fileName);
}

/// Create the default platform implementation of [ResumableModelDownloader].
ResumableModelDownloader createResumableModelDownloader() =>
    impl.createPlatformResumableModelDownloader();
