import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/presenters/update_presenter.dart';
import 'package:intermittent_fasting/services/local_storage_service.dart';
import 'package:intermittent_fasting/services/update_service.dart';
import 'package:intermittent_fasting/views/widgets/update_prompt.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUpdateService extends UpdateService {
  final UpdateManifest manifest;
  final File cachedFile;
  final Completer<String?> installCompleter;

  _FakeUpdateService({
    required this.manifest,
    required this.cachedFile,
    required this.installCompleter,
  }) : super(manifestUrl: 'https://example.com/version.json');

  @override
  bool get supportsInAppInstall => true;

  @override
  Future<UpdateManifest?> fetchLatestManifest() async => manifest;

  @override
  Future<File?> cachedApk(UpdateManifest manifest) async => cachedFile;

  @override
  Future<String?> openApkInstaller(String apkPath) => installCompleter.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<UpdatePresenter> readyPresenter(Completer<String?> completer) async {
    SharedPreferences.setMockInitialValues({});
    final presenter = UpdatePresenter(
      updateService: _FakeUpdateService(
        manifest: UpdateManifest(
          version: '1.2.0',
          buildNumber: 20,
          apkUrl: 'https://example.com/app.apk',
          releaseNotes: '',
          releasedAt: DateTime(2026, 12, 31),
          apkSha256: 'abc',
        ),
        cachedFile: File('dummy.apk'),
        installCompleter: completer,
      ),
      storage: LocalStorageService(),
      currentVersion: '1.1.0',
    );
    await presenter.checkForUpdates();
    return presenter;
  }

  testWidgets(
    'shows inline Opening installer state and auto-dismisses on success',
    (tester) async {
      final completer = Completer<String?>();
      final presenter = await readyPresenter(completer);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const SizedBox.expand(),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: UpdatePrompt(presenter: presenter),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Update Ready'), findsOneWidget);
      expect(find.text('Install'), findsOneWidget);

      await tester.tap(find.text('Install'));
      await tester.pump();

      // Inline feedback inside the card (no hidden SnackBar behind the banner).
      expect(find.text('Opening installer…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      // Handing off to the installer succeeds -> banner auto-dismisses.
      completer.complete(null);
      await tester.pumpAndSettle();

      expect(presenter.updateAvailable, isFalse);
      expect(find.text('Update Ready'), findsNothing);
    },
  );

  testWidgets(
    'shows install error inline on the card and keeps Install retryable',
    (tester) async {
      final completer = Completer<String?>();
      final presenter = await readyPresenter(completer);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdatePrompt(presenter: presenter),
          ),
        ),
      );

      await tester.tap(find.text('Install'));
      await tester.pump();

      completer.complete('Allow unknown apps, then tap Install again.');
      await tester.pumpAndSettle();

      expect(presenter.updateAvailable, isTrue);
      expect(
        find.text('Allow unknown apps, then tap Install again.'),
        findsOneWidget,
      );
      expect(find.text('Install'), findsOneWidget);
    },
  );
}
