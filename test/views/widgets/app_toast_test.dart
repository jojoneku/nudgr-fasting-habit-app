import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/views/app_theme.dart';
import 'package:intermittent_fasting/views/widgets/system/system.dart';

void main() {
  Widget _host({
    required ThemeData theme,
    required void Function(BuildContext) onPress,
  }) {
    return MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => onPress(ctx),
              child: const Text('Trigger'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('AppToast.undo renders pill Undo button and invokes callback',
      (tester) async {
    var undone = false;
    await tester.pumpWidget(_host(
      theme: buildDarkTheme(),
      onPress: (ctx) => AppToast.undo(
        ctx,
        message: 'Deleted "Coffee"',
        onUndo: () => undone = true,
      ),
    ));

    await tester.tap(find.text('Trigger'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Deleted "Coffee"'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(undone, isTrue);
  });

  testWidgets('AppToast.success renders cleanly in light theme',
      (tester) async {
    await tester.pumpWidget(_host(
      theme: buildLightTheme(),
      onPress: (ctx) => AppToast.success(ctx, 'Saved changes'),
    ));

    await tester.tap(find.text('Trigger'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Saved changes'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  testWidgets('AppToast.error renders cleanly in light theme', (tester) async {
    await tester.pumpWidget(_host(
      theme: buildLightTheme(),
      onPress: (ctx) => AppToast.error(ctx, 'Something failed'),
    ));

    await tester.tap(find.text('Trigger'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Something failed'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
  });

  testWidgets('AppToast caps width on wide desktop viewport', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_host(
      theme: buildDarkTheme(),
      onPress: (ctx) => AppToast.show(ctx, 'Desktop toast'),
    ));

    await tester.tap(find.text('Trigger'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final snack = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snack.width, 440);
    expect(snack.margin, isNull);
  });
}
