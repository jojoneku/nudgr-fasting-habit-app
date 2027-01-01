import 'resumable_model_downloader.dart';

class _StubResumableModelDownloader implements ResumableModelDownloader {
  @override
  Future<String> download({
    required String url,
    required String fileName,
    String? bearerToken,
    void Function(ModelDownloadProgress progress)? onProgress,
  }) async {
    throw UnsupportedError(
        'On-device model downloads are not supported on web.');
  }

  @override
  void pause() {}

  @override
  Future<ModelDownloadProgress?> getPartialProgress(String fileName) async =>
      null;

  @override
  Future<String?> getCompletedFilePath(String fileName) async => null;

  @override
  Future<void> discardPartial(String fileName) async {}

  @override
  Future<void> deleteModelFiles(String fileName) async {}
}

ResumableModelDownloader createPlatformResumableModelDownloader() =>
    _StubResumableModelDownloader();
