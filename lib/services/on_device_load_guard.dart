import 'on_device_load_guard_stub.dart'
    if (dart.library.io) 'on_device_load_guard_io.dart' as impl;

/// Persisted crash-sentinel state for native LiteRT-LM model loading.
///
/// Native `SIGSEGV` crashes cannot be caught by Dart `try/catch`, so writing
/// `inProgressBackend` synchronously before calling FFI lets the next launch
/// detect a crash and fall back from GPU to CPU (or disable loading cleanly
/// instead of trapping the user in a startup crash loop).
class OnDeviceLoadGuardState {
  /// Identifier for the bundled LiteRT-LM native runtime.
  ///
  /// Bump whenever the runtime ships GPU/driver fixes so devices that crashed
  /// on an older runtime automatically retry GPU after upgrading.
  static const String currentEngineVersion = 'litertlm-0.21.0';

  final String? modelFile;
  final String? engineVersion;
  final String? inProgressBackend;
  final bool gpuCrashed;
  final bool cpuCrashed;

  const OnDeviceLoadGuardState({
    this.modelFile,
    this.engineVersion,
    this.inProgressBackend,
    this.gpuCrashed = false,
    this.cpuCrashed = false,
  });

  const OnDeviceLoadGuardState.clean([this.modelFile])
      : engineVersion = currentEngineVersion,
        inProgressBackend = null,
        gpuCrashed = false,
        cpuCrashed = false;

  factory OnDeviceLoadGuardState.fromJson(Map<String, dynamic> json) =>
      OnDeviceLoadGuardState(
        modelFile: json['modelFile'] as String?,
        engineVersion: json['engineVersion'] as String?,
        inProgressBackend: json['inProgressBackend'] as String?,
        gpuCrashed: json['gpuCrashed'] == true,
        cpuCrashed: json['cpuCrashed'] == true,
      );

  Map<String, dynamic> toJson() => {
        'modelFile': modelFile,
        'engineVersion': engineVersion,
        'inProgressBackend': inProgressBackend,
        'gpuCrashed': gpuCrashed,
        'cpuCrashed': cpuCrashed,
      };
}

/// Platform-agnostic sentinel guard around native on-device model loading.
abstract class OnDeviceLoadGuard {
  /// Reconcile any interrupted previous load attempt for [modelFile].
  Future<OnDeviceLoadGuardState> reconcile(String modelFile);

  /// Synchronously persist that a native load attempt on [backend] (`'gpu'` or
  /// `'cpu'`) is about to begin for [modelFile].
  Future<void> markAttemptStart(String modelFile, String backend);

  /// Clear `inProgressBackend` after a load succeeded, preserving `gpuCrashed`
  /// so future launches keep skipping a crashing GPU backend.
  Future<void> markSucceeded(String modelFile);

  /// Clear `inProgressBackend` and mark [backend] as having failed for
  /// [modelFile].
  Future<void> markFailed(String modelFile, String backend);

  /// Delete persisted sentinel state (e.g. when switching or removing a model).
  Future<void> clear();
}

/// Create the platform-appropriate [OnDeviceLoadGuard].
OnDeviceLoadGuard createOnDeviceLoadGuard() => impl.createOnDeviceLoadGuard();
