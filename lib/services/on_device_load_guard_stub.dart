import 'on_device_load_guard.dart';

/// No-op [OnDeviceLoadGuard] for Flutter Web (no native LiteRT-LM FFI).
class StubOnDeviceLoadGuard implements OnDeviceLoadGuard {
  OnDeviceLoadGuardState _state = const OnDeviceLoadGuardState.clean();

  bool _matches(String modelFile) =>
      _state.modelFile == modelFile &&
      _state.engineVersion == OnDeviceLoadGuardState.currentEngineVersion;

  @override
  Future<OnDeviceLoadGuardState> reconcile(String modelFile) async =>
      _matches(modelFile) ? _state : OnDeviceLoadGuardState.clean(modelFile);

  @override
  Future<void> markAttemptStart(String modelFile, String backend) async {
    _state = OnDeviceLoadGuardState(
      modelFile: modelFile,
      engineVersion: OnDeviceLoadGuardState.currentEngineVersion,
      inProgressBackend: backend,
      gpuCrashed: _matches(modelFile) && _state.gpuCrashed,
      cpuCrashed: _matches(modelFile) && _state.cpuCrashed,
    );
  }

  @override
  Future<void> markSucceeded(String modelFile) async {
    _state = OnDeviceLoadGuardState(
      modelFile: modelFile,
      engineVersion: OnDeviceLoadGuardState.currentEngineVersion,
      inProgressBackend: null,
      gpuCrashed: _matches(modelFile) && _state.gpuCrashed,
      cpuCrashed: false,
    );
  }

  @override
  Future<void> markFailed(String modelFile, String backend) async {
    _state = OnDeviceLoadGuardState(
      modelFile: modelFile,
      engineVersion: OnDeviceLoadGuardState.currentEngineVersion,
      inProgressBackend: null,
      gpuCrashed:
          (_matches(modelFile) && _state.gpuCrashed) || backend == 'gpu',
      cpuCrashed:
          (_matches(modelFile) && _state.cpuCrashed) || backend == 'cpu',
    );
  }

  @override
  Future<void> clear() async {
    _state = const OnDeviceLoadGuardState.clean();
  }
}

OnDeviceLoadGuard createOnDeviceLoadGuard() => StubOnDeviceLoadGuard();
