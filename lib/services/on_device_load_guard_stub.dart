import 'on_device_load_guard.dart';

/// No-op [OnDeviceLoadGuard] for Flutter Web (no native LiteRT-LM FFI).
class StubOnDeviceLoadGuard implements OnDeviceLoadGuard {
  OnDeviceLoadGuardState _state = const OnDeviceLoadGuardState.clean();

  @override
  Future<OnDeviceLoadGuardState> reconcile(String modelFile) async =>
      _state.modelFile == modelFile
          ? _state
          : OnDeviceLoadGuardState.clean(modelFile);

  @override
  Future<void> markAttemptStart(String modelFile, String backend) async {
    _state = OnDeviceLoadGuardState(
      modelFile: modelFile,
      inProgressBackend: backend,
      gpuCrashed: _state.modelFile == modelFile && _state.gpuCrashed,
      cpuCrashed: _state.modelFile == modelFile && _state.cpuCrashed,
    );
  }

  @override
  Future<void> markSucceeded(String modelFile) async {
    _state = OnDeviceLoadGuardState(
      modelFile: modelFile,
      inProgressBackend: null,
      gpuCrashed: _state.modelFile == modelFile && _state.gpuCrashed,
      cpuCrashed: false,
    );
  }

  @override
  Future<void> markFailed(String modelFile, String backend) async {
    _state = OnDeviceLoadGuardState(
      modelFile: modelFile,
      inProgressBackend: null,
      gpuCrashed: (_state.modelFile == modelFile && _state.gpuCrashed) ||
          backend == 'gpu',
      cpuCrashed: (_state.modelFile == modelFile && _state.cpuCrashed) ||
          backend == 'cpu',
    );
  }

  @override
  Future<void> clear() async {
    _state = const OnDeviceLoadGuardState.clean();
  }
}

OnDeviceLoadGuard createOnDeviceLoadGuard() => StubOnDeviceLoadGuard();
