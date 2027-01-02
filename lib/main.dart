import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'services/notification_service.dart';
import 'services/summary_batch_service.dart' as summary_batch;
import 'views/fasting_app.dart';
import 'widget_overlay_main.dart';

/// Direct root-library entrypoint for Android's translucent
/// `WidgetOverlayActivity`. Must be declared directly in `main.dart` (not
/// re-exported) so Flutter's AOT release runtime resolves it cleanly.
@pragma('vm:entry-point')
Future<void> widgetOverlayMain() => runWidgetOverlay();

/// Direct root-library entrypoint for Android's `SummaryBatchService`.
/// Must be declared directly in `main.dart` (not re-exported) so Flutter's
/// AOT release runtime resolves it cleanly.
@pragma('vm:entry-point')
Future<void> summaryBatchMain() => summary_batch.summaryBatchMain();

void main() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();

    await dotenv.load(fileName: '.env');

    try {
      await NotificationService().init();
    } catch (e) {
      debugPrint('Error initializing notifications: $e');
    }

    runApp(const FastingApp());
  } catch (e, stack) {
    debugPrint('Error in main: $e');
    debugPrint(stack.toString());
    runApp(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text('Error during startup:\n$e',
                  textAlign: TextAlign.center),
            ),
          ),
        ),
      ),
    ));
  }
}
