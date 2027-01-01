import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/services/resumable_model_downloader.dart';
import 'package:intermittent_fasting/services/resumable_model_downloader_io.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('resumable_dl_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Uint8List makePayload(int length) {
    final data = Uint8List(length);
    for (var i = 0; i < length; i++) {
      data[i] = i % 251;
    }
    return data;
  }

  IoResumableModelDownloader makeDownloader({int maxAutoRetries = 4}) =>
      IoResumableModelDownloader(
        baseDirProvider: () async => tempDir,
        maxAutoRetries: maxAutoRetries,
        stallTimeout: const Duration(seconds: 5),
        retryBaseDelay: const Duration(milliseconds: 20),
      );

  group('ModelDownloadProgress formatting', () {
    test('computes percent and formats byte units', () {
      const p = ModelDownloadProgress(
        downloadedBytes: 1500 * 1024 * 1024,
        totalBytes: 3750 * 1024 * 1024,
      );
      expect(p.percent, 40);
      expect(p.formattedProgress, '1.5 GB / 3.7 GB');
      expect(ModelDownloadProgress.formatBytes(512), '512 B');
      expect(ModelDownloadProgress.formatBytes(2048), '2 KB');
      expect(ModelDownloadProgress.formatBytes(5 * 1024 * 1024), '5 MB');
    });

    test('handles unknown total bytes safely', () {
      const p = ModelDownloadProgress(downloadedBytes: 10 * 1024 * 1024);
      expect(p.percent, 0);
      expect(p.formattedProgress, '10 MB');
    });
  });

  group('IoResumableModelDownloader', () {
    test('fresh 200 OK download completes and cleans up sidecar files',
        () async {
      final payload = makePayload(64 * 1024);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final downloader = makeDownloader();
      final reported = <int>[];
      final path = await downloader.download(
        url: 'http://127.0.0.1:${server.port}/model.litertlm',
        fileName: 'model.litertlm',
        onProgress: (p) => reported.add(p.percent),
      );

      final resultBytes = await File(path).readAsBytes();
      expect(resultBytes, equals(payload));
      expect(reported.last, 100);
      expect(
          await File('${tempDir.path}/model.litertlm.part').exists(), isFalse);
      expect(await File('${tempDir.path}/model.litertlm.meta.json').exists(),
          isFalse);
      expect(await downloader.getPartialProgress('model.litertlm'), isNull);
    });

    test('automatically resumes with Range header after early connection drop',
        () async {
      final payload = makePayload(100 * 1024);
      const split = 40 * 1024;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      final seenRanges = <String?>[];
      var requestCount = 0;

      server.listen((req) async {
        requestCount++;
        final range = req.headers.value(HttpHeaders.rangeHeader);
        seenRanges.add(range);

        if (requestCount == 1) {
          // Detach the raw socket so we can send valid HTTP headers with a
          // larger Content-Length, write only the first chunk, and abruptly
          // close the TCP socket mid-stream.
          final socket = await req.response.detachSocket(writeHeaders: false);
          socket.write(
            'HTTP/1.1 200 OK\r\n'
            'Content-Length: ${payload.length}\r\n'
            'Connection: close\r\n'
            '\r\n',
          );
          socket.add(payload.sublist(0, split));
          await socket.flush();
          await socket.close();
          socket.destroy();
          return;
        }

        // Subsequent request must carry Range: bytes=<split>-
        expect(range, 'bytes=$split-');
        final rest = payload.sublist(split);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $split-${payload.length - 1}/${payload.length}',
        );
        req.response.contentLength = rest.length;
        req.response.add(rest);
        await req.response.close();
      });

      final downloader = makeDownloader();
      final path = await downloader.download(
        url: 'http://127.0.0.1:${server.port}/model.litertlm',
        fileName: 'model.litertlm',
      );

      expect(requestCount, 2);
      expect(seenRanges, [null, 'bytes=$split-']);
      expect(await File(path).readAsBytes(), equals(payload));
    });

    test('pause preserves .part + meta and subsequent download resumes cleanly',
        () async {
      final payload = makePayload(128 * 1024);
      const chunkSize = 16 * 1024;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      final allowSecondHalf = Completer<void>();
      final seenRanges = <String?>[];

      server.listen((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        seenRanges.add(range);
        if (range == null) {
          req.response.statusCode = HttpStatus.ok;
          req.response.contentLength = payload.length;
          req.response.add(payload.sublist(0, chunkSize));
          await req.response.flush();
          // Hold stream open so pause() triggers mid-download.
          await allowSecondHalf.future;
          try {
            req.response.add(payload.sublist(chunkSize));
            await req.response.close();
          } catch (_) {
            // Client closed socket on pause.
          }
          return;
        }

        final match = RegExp(r'bytes=(\d+)-').firstMatch(range)!;
        final offset = int.parse(match.group(1)!);
        final rest = payload.sublist(offset);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $offset-${payload.length - 1}/${payload.length}',
        );
        req.response.contentLength = rest.length;
        req.response.add(rest);
        await req.response.close();
      });

      final downloader = makeDownloader();
      final pausedAfterWrite = Completer<void>();
      final firstRun = downloader.download(
        url: 'http://127.0.0.1:${server.port}/model.litertlm',
        fileName: 'model.litertlm',
        onProgress: (p) {
          if (p.downloadedBytes >= chunkSize && !pausedAfterWrite.isCompleted) {
            pausedAfterWrite.complete();
            downloader.pause();
          }
        },
      );

      await expectLater(firstRun, throwsA(isA<ModelDownloadPausedException>()));
      allowSecondHalf.complete();

      final partial = await downloader.getPartialProgress('model.litertlm');
      expect(partial, isNotNull);
      expect(partial!.downloadedBytes, greaterThanOrEqualTo(chunkSize));
      expect(partial.totalBytes, payload.length);

      // Resume from persisted .part file.
      final path = await downloader.download(
        url: 'http://127.0.0.1:${server.port}/model.litertlm',
        fileName: 'model.litertlm',
      );
      expect(await File(path).readAsBytes(), equals(payload));
      expect(seenRanges.last, 'bytes=${partial.downloadedBytes}-');
    });

    test('cross-host redirect preserves Range and strips Authorization header',
        () async {
      final payload = makePayload(32 * 1024);
      const preloaded = 8 * 1024;
      await File('${tempDir.path}/model.litertlm.part')
          .writeAsBytes(payload.sublist(0, preloaded));

      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(origin.close);
      addTearDown(cdn.close);

      String? originAuth;
      String? cdnAuth;
      String? cdnRange;

      origin.listen((req) async {
        originAuth = req.headers.value(HttpHeaders.authorizationHeader);
        req.response.statusCode = HttpStatus.found;
        // Distinct hostname ("localhost" vs "127.0.0.1") triggers cross-host check.
        req.response.headers.set(
          HttpHeaders.locationHeader,
          'http://localhost:${cdn.port}/signed-model.litertlm',
        );
        await req.response.close();
      });

      cdn.listen((req) async {
        cdnAuth = req.headers.value(HttpHeaders.authorizationHeader);
        cdnRange = req.headers.value(HttpHeaders.rangeHeader);
        final rest = payload.sublist(preloaded);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $preloaded-${payload.length - 1}/${payload.length}',
        );
        req.response.contentLength = rest.length;
        req.response.add(rest);
        await req.response.close();
      });

      final downloader = makeDownloader();
      final path = await downloader.download(
        url: 'http://127.0.0.1:${origin.port}/resolve/main/model.litertlm',
        fileName: 'model.litertlm',
        bearerToken: 'hf_secret_token',
      );

      expect(originAuth, 'Bearer hf_secret_token');
      expect(cdnAuth, isNull);
      expect(cdnRange, 'bytes=$preloaded-');
      expect(await File(path).readAsBytes(), equals(payload));
    });

    test('403 Forbidden fails immediately without retry and mentions license',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      var hits = 0;
      server.listen((req) async {
        hits++;
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
      });

      final downloader = makeDownloader(maxAutoRetries: 5);
      await expectLater(
        downloader.download(
          url: 'http://127.0.0.1:${server.port}/model.litertlm',
          fileName: 'model.litertlm',
        ),
        throwsA(
          isA<ModelDownloadException>()
              .having((e) => e.statusCode, 'statusCode', HttpStatus.forbidden)
              .having((e) => e.retryable, 'retryable', isFalse)
              .having((e) => e.userMessage, 'userMessage', contains('license')),
        ),
      );
      expect(hits, 1);
    });

    test('416 Range Not Satisfiable finalizes when .part matches server total',
        () async {
      final payload = makePayload(16 * 1024);
      await File('${tempDir.path}/model.litertlm.part').writeAsBytes(payload);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((req) async {
        req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */${payload.length}',
        );
        await req.response.close();
      });

      final downloader = makeDownloader();
      final path = await downloader.download(
        url: 'http://127.0.0.1:${server.port}/model.litertlm',
        fileName: 'model.litertlm',
      );
      expect(await File(path).readAsBytes(), equals(payload));
    });

    test('discardPartial removes .part and .meta.json', () async {
      final part = File('${tempDir.path}/model.litertlm.part');
      final meta = File('${tempDir.path}/model.litertlm.meta.json');
      await part.writeAsBytes([1, 2, 3, 4]);
      await meta.writeAsString('{"totalBytes": 100}');

      final downloader = makeDownloader();
      expect(await downloader.getPartialProgress('model.litertlm'), isNotNull);

      await downloader.discardPartial('model.litertlm');
      expect(await part.exists(), isFalse);
      expect(await meta.exists(), isFalse);
      expect(await downloader.getPartialProgress('model.litertlm'), isNull);
    });
  });
}
