import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';

/// Resizes food photos for upload and builds tiny thumbnails for the chat feed.
///
/// Uses the native `flutter_image_compress` codec, which runs off the UI thread
/// (Plan 029 §0.4) — a pure-Dart `package:image` decode of a 12 MP photo would
/// jank the timer animations for 1–3 s.
///
/// Injected into [NutritionPresenter] so unit tests can substitute a fake that
/// skips the platform channel.
class ImageCompressor {
  const ImageCompressor();

  /// Longest-side cap for the uploaded image. Bedrock downsamples anyway, so
  /// 1024px keeps the base64 payload comfortably under ~500 KB.
  static const int uploadMaxDimension = 1024;
  static const int uploadQuality = 80;

  /// Thumbnail cap — persisted next to the chat row, ~5–10 KB on disk.
  static const int thumbnailMaxDimension = 96;
  static const int thumbnailQuality = 70;

  /// Resize + re-encode [bytes] to a JPEG suitable for the vision endpoint.
  Future<Uint8List> compressForUpload(Uint8List bytes) =>
      FlutterImageCompress.compressWithList(
        bytes,
        minWidth: uploadMaxDimension,
        minHeight: uploadMaxDimension,
        quality: uploadQuality,
        format: CompressFormat.jpeg,
      );

  /// Build a small JPEG thumbnail for the chat feed indicator.
  Future<Uint8List> makeThumbnail(Uint8List bytes) =>
      FlutterImageCompress.compressWithList(
        bytes,
        minWidth: thumbnailMaxDimension,
        minHeight: thumbnailMaxDimension,
        quality: thumbnailQuality,
        format: CompressFormat.jpeg,
      );

  /// Sniffs the real MIME type from the image's magic bytes.
  ///
  /// When [compressForUpload] falls back to original bytes (e.g. a PNG
  /// screenshot dropped on web), hardcoding `image/jpeg` causes Bedrock to
  /// reject the request with `ValidationException`.
  static String detectMimeType(Uint8List bytes,
      {String fallback = 'image/jpeg'}) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 && // R
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x46 && // F
        bytes[8] == 0x57 && // W
        bytes[9] == 0x45 && // E
        bytes[10] == 0x42 && // B
        bytes[11] == 0x50) {
      // P
      return 'image/webp';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 && // G
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x38) {
      // 8
      return 'image/gif';
    }
    return fallback;
  }
}
