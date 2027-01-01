import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'on_device_load_guard.dart';

/// Disk-backed [OnDeviceLoadGuard] that flushes state synchronously before
/// native FFI calls so even an uncatchable `SIGSEGV` is detected next launch.
class IoOnDeviceLoadGuard implements OnDeviceLoadGuard {
  static const _modelsSubdir = 'on_device_models';
  static const _sentinelFileName = '.load_guard.json';

  final Future<Directory> Function() _baseDirProvider;

  IoOnDeviceLoadGuard({
    Future<Directory> Function()? baseDirProvider,
  }) : _baseDirProvider = baseDirProvider ?? getApplicationSupportDirectory;

  Future<File> _sentinelFile() async {
    final baseDir = await _baseDirProvider();
    final dir =
        Directory('${baseDir.path}${Platform.pathSeparator}$_modelsSubdir');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}$_sentinelFileName');
  }

  OnDeviceLoadGuardState? _readSync(File file) {
    if (!file.existsSync()) return null;
    try {
      final raw = file.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return OnDeviceLoadGuardState.fromJson(decoded);
      }
    } catch (e) {
      debugPrint('IoOnDeviceLoadGuard: corrupt sentinel ignored: $e');
    }
    return null;
  }

  void _writeSync(File file, OnDeviceLoadGuardState state) {
    try {
      file.writeAsStringSync(jsonEncode(state.toJson()), flush: true);
    } catch (e) {
      debugPrint('IoOnDeviceLoadGuard: write failed: $e');
    }
  }

  @override
  Future<OnDeviceLoadGuardState> reconcile(String modelFile) async {
    final file = await _sentinelFile();
    final existing = _readSync(file);
    if (existing == null || existing.modelFile != modelFile) {
      return OnDeviceLoadGuardState.clean(modelFile);
    }

    if (existing.inProgressBackend == 'gpu') {
      final updated = OnDeviceLoadGuardState(
        modelFile: modelFile,
        inProgressBackend: null,
        gpuCrashed: true,
        cpuCrashed: existing.cpuCrashed,
      );
      _writeSync(file, updated);
      return updated;
    }

    if (existing.inProgressBackend == 'cpu') {
      final updated = OnDeviceLoadGuardState(
        modelFile: modelFile,
        inProgressBackend: null,
        gpuCrashed: existing.gpuCrashed,
        cpuCrashed: true,
      );
      _writeSync(file, updated);
      return updated;
    }

    return existing;
  }

  @override
  Future<void> markAttemptStart(String modelFile, String backend) async {
    final file = await _sentinelFile();
    final existing = _readSync(file);
    final sameModel = existing != null && existing.modelFile == modelFile;
    _writeSync(
      file,
      OnDeviceLoadGuardState(
        modelFile: modelFile,
        inProgressBackend: backend,
        gpuCrashed: sameModel && existing.gpuCrashed,
        cpuCrashed: sameModel && existing.cpuCrashed,
      ),
    );
  }

  @override
  Future<void> markSucceeded(String modelFile) async {
    final file = await _sentinelFile();
    final existing = _readSync(file);
    final sameModel = existing != null && existing.modelFile == modelFile;
    _writeSync(
      file,
      OnDeviceLoadGuardState(
        modelFile: modelFile,
        inProgressBackend: null,
        gpuCrashed: sameModel && existing.gpuCrashed,
        cpuCrashed: false,
      ),
    );
  }

  @override
  Future<void> markFailed(String modelFile, String backend) async {
    final file = await _sentinelFile();
    final existing = _readSync(file);
    final sameModel = existing != null && existing.modelFile == modelFile;
    _writeSync(
      file,
      OnDeviceLoadGuardState(
        modelFile: modelFile,
        inProgressBackend: null,
        gpuCrashed: (sameModel && existing.gpuCrashed) || backend == 'gpu',
        cpuCrashed: (sameModel && existing.cpuCrashed) || backend == 'cpu',
      ),
    );
  }

  @override
  Future<void> clear() async {
    final file = await _sentinelFile();
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (e) {
      debugPrint('IoOnDeviceLoadGuard: clear failed: $e');
    }
  }
}

OnDeviceLoadGuard createOnDeviceLoadGuard() => IoOnDeviceLoadGuard();
