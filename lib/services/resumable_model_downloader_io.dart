import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'resumable_model_downloader.dart';

/// Persistent, exact-byte HTTP `Range` downloader for multi-GB `.litertlm`
/// model files.
///
/// Why this exists instead of `flutter_gemma`'s built-in `fromNetwork()`:
/// `background_downloader` / WorkManager wipes its temporary partial bytes
/// whenever its 90s resume watchdog or retry cap trips, forcing a 3.7 GB model
/// to restart from 0%. Writing directly to `<appSupport>/on_device_models/
/// <fileName>.part` and re-resolving Hugging Face's redirect URL with
/// `Range: bytes=<offset>-` on every retry guarantees zero lost progress across
/// Wi-Fi drops, expired CDN URLs, pauses, or app restarts.
class IoResumableModelDownloader implements ResumableModelDownloader {
  static const _modelsSubdir = 'on_device_models';
  static const _maxRedirects = 8;

  final Future<Directory> Function() _baseDirProvider;
  final bool _useDefaultDirs;
  final HttpClient Function() _httpClientFactory;
  final int maxAutoRetries;
  final Duration stallTimeout;
  final Duration retryBaseDelay;

  bool _pauseRequested = false;
  HttpClient? _activeClient;

  IoResumableModelDownloader({
    Future<Directory> Function()? baseDirProvider,
    HttpClient Function()? httpClientFactory,
    this.maxAutoRetries = 6,
    this.stallTimeout = const Duration(seconds: 45),
    this.retryBaseDelay = const Duration(seconds: 2),
  })  : _useDefaultDirs = baseDirProvider == null,
        _baseDirProvider = baseDirProvider ?? _defaultBaseDir,
        _httpClientFactory = httpClientFactory ?? HttpClient.new;

  static Future<Directory> _defaultBaseDir() async {
    final support = await getApplicationSupportDirectory();
    final dir =
        Directory('${support.path}${Platform.pathSeparator}$_modelsSubdir');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> _ensureDir() async {
    final dir = await _baseDirProvider();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _finalFile(String fileName) async {
    final dir = await _ensureDir();
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  Future<File> _partFile(String fileName) async {
    final dir = await _ensureDir();
    return File('${dir.path}${Platform.pathSeparator}$fileName.part');
  }

  Future<File> _metaFile(String fileName) async {
    final dir = await _ensureDir();
    return File('${dir.path}${Platform.pathSeparator}$fileName.meta.json');
  }

  @override
  void pause() {
    _pauseRequested = true;
    // Force-close active sockets so an in-flight chunk read unblocks promptly.
    _activeClient?.close(force: true);
    _activeClient = null;
  }

  @override
  Future<ModelDownloadProgress?> getPartialProgress(String fileName) async {
    final part = await _partFile(fileName);
    if (!await part.exists()) return null;
    final downloaded = await part.length();
    if (downloaded <= 0) return null;
    final meta = await _readMeta(fileName);
    return ModelDownloadProgress(
      downloadedBytes: downloaded,
      totalBytes: meta?.totalBytes,
    );
  }

  @override
  Future<String?> getCompletedFilePath(String fileName) async {
    final file = await _finalFile(fileName);
    if (await file.exists() && await file.length() > 0) {
      return file.path;
    }
    // Check where legacy flutter_gemma fromNetwork() stored downloaded models.
    if (_useDefaultDirs) {
      try {
        final docsDir = await getApplicationDocumentsDirectory();
        final legacyFile =
            File('${docsDir.path}${Platform.pathSeparator}$fileName');
        if (await legacyFile.exists() && await legacyFile.length() > 0) {
          return legacyFile.path;
        }
      } catch (e) {
        debugPrint(
          'ResumableModelDownloader: legacy path lookup failed for $fileName: $e',
        );
      }
    }
    return null;
  }

  @override
  Future<void> discardPartial(String fileName) async {
    final part = await _partFile(fileName);
    final meta = await _metaFile(fileName);
    if (await part.exists()) await part.delete();
    if (await meta.exists()) await meta.delete();
  }

  @override
  Future<void> deleteModelFiles(String fileName) async {
    await discardPartial(fileName);
    final file = await _finalFile(fileName);
    if (await file.exists()) await file.delete();
  }

  @override
  Future<String> download({
    required String url,
    required String fileName,
    String? bearerToken,
    void Function(ModelDownloadProgress progress)? onProgress,
  }) async {
    _pauseRequested = false;

    final completed = await _finalFile(fileName);
    if (await completed.exists() && await completed.length() > 0) {
      final size = await completed.length();
      onProgress?.call(
        ModelDownloadProgress(downloadedBytes: size, totalBytes: size),
      );
      return completed.path;
    }

    final part = await _partFile(fileName);
    var attempt = 0;

    while (true) {
      if (_pauseRequested) {
        final bytes = await part.exists() ? await part.length() : 0;
        throw ModelDownloadPausedException(bytes);
      }

      try {
        final finishedPath = await _downloadOnce(
          url: url,
          fileName: fileName,
          part: part,
          completed: completed,
          bearerToken: bearerToken,
          onProgress: onProgress,
        );
        return finishedPath;
      } on ModelDownloadPausedException {
        rethrow;
      } on ModelDownloadException catch (e) {
        if (!e.retryable || attempt >= maxAutoRetries) rethrow;
        attempt++;
        debugPrint(
          'ResumableModelDownloader: retry $attempt/$maxAutoRetries after $e',
        );
      } catch (e) {
        if (_pauseRequested) {
          final bytes = await part.exists() ? await part.length() : 0;
          throw ModelDownloadPausedException(bytes);
        }
        if (attempt >= maxAutoRetries) {
          final bytes = await part.exists() ? await part.length() : 0;
          final saved = bytes > 0
              ? ' (${ModelDownloadProgress.formatBytes(bytes)} saved — tap Resume to continue)'
              : '';
          throw ModelDownloadException(
            'Download interrupted$saved.',
            retryable: true,
          );
        }
        attempt++;
        debugPrint(
          'ResumableModelDownloader: transient error (retry $attempt/$maxAutoRetries): $e',
        );
      }

      // Linear backoff capped at 16s; preserves sub-second delays for tests.
      final rawDelay = retryBaseDelay * attempt;
      const maxDelay = Duration(seconds: 16);
      final delay = rawDelay > maxDelay ? maxDelay : rawDelay;
      await Future<void>.delayed(delay);
    }
  }

  Future<String> _downloadOnce({
    required String url,
    required String fileName,
    required File part,
    required File completed,
    String? bearerToken,
    void Function(ModelDownloadProgress progress)? onProgress,
  }) async {
    var existingBytes = await part.exists() ? await part.length() : 0;
    final meta = await _readMeta(fileName);

    // Fast-path: if a previous run finished writing every byte right before
    // renaming, finalize immediately without hitting the network.
    if (meta?.totalBytes != null &&
        meta!.totalBytes! > 0 &&
        existingBytes == meta.totalBytes!) {
      return _finalize(part, completed, fileName, existingBytes, onProgress);
    }

    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 30);
    _activeClient = client;

    try {
      final response = await _openWithRedirects(
        client: client,
        initialUri: Uri.parse(url),
        offset: existingBytes,
        bearerToken: bearerToken,
      );

      final status = response.statusCode;

      if (status == HttpStatus.unauthorized || status == HttpStatus.forbidden) {
        await response.drain<void>();
        throw ModelDownloadException(
          status == HttpStatus.forbidden
              ? 'Access denied (403). Make sure your Hugging Face account has accepted Google\'s Gemma 4 license.'
              : 'Authentication failed (401). Please sign in and try again.',
          statusCode: status,
          retryable: false,
        );
      }
      if (status == HttpStatus.notFound) {
        await response.drain<void>();
        throw const ModelDownloadException(
          'Model file not found on Hugging Face (404).',
          statusCode: HttpStatus.notFound,
          retryable: false,
        );
      }
      if (status == HttpStatus.requestedRangeNotSatisfiable) {
        final rangeTotal = _parseTotalFromContentRange(
          response.headers.value(HttpHeaders.contentRangeHeader),
        );
        await response.drain<void>();
        if (rangeTotal != null &&
            rangeTotal > 0 &&
            existingBytes == rangeTotal) {
          return await _finalize(
              part, completed, fileName, existingBytes, onProgress);
        }
        // Local partial file is larger/corrupt relative to upstream — reset.
        await discardPartial(fileName);
        throw const ModelDownloadException(
          'Partial download was out of sync — restarting cleanly.',
          statusCode: HttpStatus.requestedRangeNotSatisfiable,
          retryable: true,
        );
      }
      if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
        await response.drain<void>();
        throw ModelDownloadException(
          'Server returned HTTP $status while downloading model.',
          statusCode: status,
          retryable: status >= 500 || status == HttpStatus.tooManyRequests,
        );
      }

      int? totalBytes;
      FileMode openMode;

      if (status == HttpStatus.partialContent) {
        final parsed = _parseContentRange(
          response.headers.value(HttpHeaders.contentRangeHeader),
        );
        if (parsed != null && parsed.start != existingBytes) {
          await response.drain<void>();
          await discardPartial(fileName);
          throw const ModelDownloadException(
            'Server returned unexpected byte range — restarting cleanly.',
            retryable: true,
          );
        }
        totalBytes = parsed?.total ??
            (response.contentLength > 0
                ? existingBytes + response.contentLength
                : meta?.totalBytes);
        openMode = FileMode.append;
      } else {
        // 200 OK: either offset was 0 or server ignored Range — write fresh.
        existingBytes = 0;
        totalBytes = response.contentLength > 0 ? response.contentLength : null;
        openMode = FileMode.write;
      }

      if (totalBytes != null && totalBytes > 0) {
        await _writeMeta(fileName, _DownloadMeta(totalBytes: totalBytes));
      }

      var receivedBytes = existingBytes;
      var lastReportedPercent = -1;
      var lastReportedBytes = receivedBytes;

      void emitProgress({bool force = false}) {
        final snap = ModelDownloadProgress(
          downloadedBytes: receivedBytes,
          totalBytes: totalBytes,
        );
        // Emit whenever integer % changes OR every 4 MB when total is unknown.
        final percentChanged =
            totalBytes != null && snap.percent != lastReportedPercent;
        final chunkDelta = receivedBytes - lastReportedBytes >= 4 * 1024 * 1024;
        if (force || percentChanged || chunkDelta) {
          lastReportedPercent = snap.percent;
          lastReportedBytes = receivedBytes;
          onProgress?.call(snap);
        }
      }

      emitProgress(force: true);

      final raf = await part.open(mode: openMode);
      try {
        if (openMode == FileMode.append) {
          await raf.setPosition(receivedBytes);
        }
        await for (final chunk in response.timeout(stallTimeout)) {
          if (_pauseRequested) {
            await raf.flush();
            throw ModelDownloadPausedException(receivedBytes);
          }
          if (chunk.isEmpty) continue;
          await raf.writeFrom(chunk);
          receivedBytes += chunk.length;
          emitProgress();
        }
        await raf.flush();
      } finally {
        await raf.close();
      }

      // Guard against silent mid-stream socket close (EOF before full length).
      if (totalBytes != null && totalBytes > 0 && receivedBytes < totalBytes) {
        throw ModelDownloadException(
          'Connection closed early at ${ModelDownloadProgress.formatBytes(receivedBytes)} '
          'of ${ModelDownloadProgress.formatBytes(totalBytes)}.',
          retryable: true,
        );
      }

      return await _finalize(
          part, completed, fileName, receivedBytes, onProgress);
    } finally {
      if (identical(_activeClient, client)) {
        _activeClient = null;
      }
      client.close(force: true);
    }
  }

  /// Follow HTTP redirects manually so:
  /// 1. `Authorization: Bearer <token>` is ONLY sent to the original host
  ///    (never leaked to signed third-party CDN URLs).
  /// 2. `Range: bytes=<offset>-` is preserved across every redirect hop.
  Future<HttpClientResponse> _openWithRedirects({
    required HttpClient client,
    required Uri initialUri,
    required int offset,
    String? bearerToken,
  }) async {
    var currentUri = initialUri;
    final originalHost = initialUri.host.toLowerCase();

    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final request = await client.getUrl(currentUri);
      request.followRedirects = false;
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      if (bearerToken != null &&
          bearerToken.isNotEmpty &&
          currentUri.host.toLowerCase() == originalHost) {
        request.headers
            .set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken');
      }

      final response = await request.close().timeout(stallTimeout);
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        if (location == null || location.isEmpty) {
          throw const ModelDownloadException(
            'Redirect missing Location header.',
            retryable: true,
          );
        }
        currentUri = currentUri.resolve(location);
        continue;
      }
      return response;
    }

    throw const ModelDownloadException(
      'Too many redirects while downloading model.',
      retryable: false,
    );
  }

  Future<String> _finalize(
    File part,
    File completed,
    String fileName,
    int finalBytes,
    void Function(ModelDownloadProgress progress)? onProgress,
  ) async {
    if (await completed.exists()) {
      await completed.delete();
    }
    await part.rename(completed.path);
    final meta = await _metaFile(fileName);
    if (await meta.exists()) {
      await meta.delete();
    }
    onProgress?.call(
      ModelDownloadProgress(
        downloadedBytes: finalBytes,
        totalBytes: finalBytes,
      ),
    );
    return completed.path;
  }

  Future<_DownloadMeta?> _readMeta(String fileName) async {
    try {
      final file = await _metaFile(fileName);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return _DownloadMeta(
        totalBytes: (decoded['totalBytes'] as num?)?.toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeMeta(String fileName, _DownloadMeta meta) async {
    try {
      final file = await _metaFile(fileName);
      await file.writeAsString(jsonEncode({'totalBytes': meta.totalBytes}));
    } catch (_) {
      // Metadata sidecar is advisory; download still works without it.
    }
  }

  static ({int start, int end, int? total})? _parseContentRange(
      String? header) {
    if (header == null) return null;
    final match = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(header);
    if (match == null) return null;
    final start = int.tryParse(match.group(1)!);
    final end = int.tryParse(match.group(2)!);
    final totalStr = match.group(3)!;
    final total = totalStr == '*' ? null : int.tryParse(totalStr);
    if (start == null || end == null) return null;
    return (start: start, end: end, total: total);
  }

  static int? _parseTotalFromContentRange(String? header) {
    if (header == null) return null;
    final match = RegExp(r'bytes\s+\*/(\d+)').firstMatch(header);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }
}

class _DownloadMeta {
  final int? totalBytes;
  const _DownloadMeta({this.totalBytes});
}

ResumableModelDownloader createPlatformResumableModelDownloader() =>
    IoResumableModelDownloader();
