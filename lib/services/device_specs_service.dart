import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/on_device_model_spec.dart';

/// Reads basic hardware specs (RAM, available storage) from the host platform
/// so the app can recommend the right on-device LLM tier.
class DeviceSpecsService {
  static const MethodChannel _defaultChannel =
      MethodChannel('com.nudgr.app/system_settings');

  final MethodChannel _channel;
  DeviceSpecs? _cached;

  DeviceSpecsService({MethodChannel? channel})
      : _channel = channel ?? _defaultChannel;

  /// Fetch device specs once and cache for the session.
  ///
  /// Returns an empty [DeviceSpecs] on web or platforms without a handler.
  Future<DeviceSpecs> getSpecs({bool forceRefresh = false}) async {
    if (_cached != null && !forceRefresh) return _cached!;
    if (kIsWeb) {
      _cached = const DeviceSpecs();
      return _cached!;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getDeviceSpecs',
      );
      if (raw == null) {
        _cached = const DeviceSpecs();
      } else {
        _cached = DeviceSpecs(
          totalRamMb: (raw['totalRamMb'] as num?)?.toInt(),
          availableStorageMb: (raw['availableStorageMb'] as num?)?.toInt(),
          socManufacturer: raw['socManufacturer'] as String?,
          hardware: raw['hardware'] as String?,
        );
      }
    } on MissingPluginException {
      _cached = const DeviceSpecs();
    } on PlatformException catch (e) {
      debugPrint('DeviceSpecsService.getSpecs failed: $e');
      _cached = const DeviceSpecs();
    }
    return _cached!;
  }
}
