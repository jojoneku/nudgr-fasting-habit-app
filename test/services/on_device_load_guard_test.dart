import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/services/on_device_load_guard.dart';
import 'package:intermittent_fasting/services/on_device_load_guard_io.dart';

void main() {
  late Directory tempDir;
  late IoOnDeviceLoadGuard guard;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('load_guard_test_');
    guard = IoOnDeviceLoadGuard(baseDirProvider: () async => tempDir);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('clean initial reconcile returns clean state', () async {
    final state = await guard.reconcile('gemma-4-E4B-it.litertlm');
    expect(state.modelFile, 'gemma-4-E4B-it.litertlm');
    expect(state.inProgressBackend, isNull);
    expect(state.gpuCrashed, isFalse);
    expect(state.cpuCrashed, isFalse);
  });

  test('reconcile promotes interrupted gpu attempt to gpuCrashed', () async {
    await guard.markAttemptStart('gemma-4-E4B-it.litertlm', 'gpu');
    final state = await guard.reconcile('gemma-4-E4B-it.litertlm');
    expect(state.inProgressBackend, isNull);
    expect(state.gpuCrashed, isTrue);
    expect(state.cpuCrashed, isFalse);
  });

  test('reconcile promotes interrupted cpu attempt to cpuCrashed', () async {
    await guard.markAttemptStart('gemma-4-E4B-it.litertlm', 'cpu');
    final state = await guard.reconcile('gemma-4-E4B-it.litertlm');
    expect(state.inProgressBackend, isNull);
    expect(state.gpuCrashed, isFalse);
    expect(state.cpuCrashed, isTrue);
  });

  test('markSucceeded clears inProgressBackend while preserving gpuCrashed',
      () async {
    await guard.markFailed('gemma-4-E4B-it.litertlm', 'gpu');
    await guard.markAttemptStart('gemma-4-E4B-it.litertlm', 'cpu');
    await guard.markSucceeded('gemma-4-E4B-it.litertlm');

    final state = await guard.reconcile('gemma-4-E4B-it.litertlm');
    expect(state.inProgressBackend, isNull);
    expect(state.gpuCrashed, isTrue);
    expect(state.cpuCrashed, isFalse);
  });

  test('reconcile resets stale flags when modelFile changes', () async {
    await guard.markFailed('gemma-4-E4B-it.litertlm', 'gpu');
    await guard.markFailed('gemma-4-E4B-it.litertlm', 'cpu');

    final state = await guard.reconcile('gemma-4-E2B-it.litertlm');
    expect(state.modelFile, 'gemma-4-E2B-it.litertlm');
    expect(state.gpuCrashed, isFalse);
    expect(state.cpuCrashed, isFalse);
  });

  test('corrupt sentinel json recovers cleanly', () async {
    final modelsDir = Directory('${tempDir.path}/on_device_models')
      ..createSync(recursive: true);
    File('${modelsDir.path}/.load_guard.json').writeAsStringSync('{not-json');

    final state = await guard.reconcile('gemma-4-E4B-it.litertlm');
    expect(state.inProgressBackend, isNull);
    expect(state.gpuCrashed, isFalse);
    expect(state.cpuCrashed, isFalse);
  });

  test('clear removes persisted state', () async {
    await guard.markFailed('gemma-4-E4B-it.litertlm', 'cpu');
    await guard.clear();

    final state = await guard.reconcile('gemma-4-E4B-it.litertlm');
    expect(state.inProgressBackend, isNull);
    expect(state.gpuCrashed, isFalse);
    expect(state.cpuCrashed, isFalse);
  });

  test('reconcile resets stale crash flags when engineVersion changes',
      () async {
    final modelsDir = Directory('${tempDir.path}/on_device_models')
      ..createSync(recursive: true);
    File('${modelsDir.path}/.load_guard.json').writeAsStringSync(
      jsonEncode({
        'modelFile': 'gemma-4-E4B-it.litertlm',
        'engineVersion': 'litertlm-0.15.0',
        'inProgressBackend': null,
        'gpuCrashed': true,
        'cpuCrashed': false,
      }),
    );

    final state = await guard.reconcile('gemma-4-E4B-it.litertlm');
    expect(state.engineVersion, OnDeviceLoadGuardState.currentEngineVersion);
    expect(state.gpuCrashed, isFalse);
    expect(state.cpuCrashed, isFalse);
  });
}
