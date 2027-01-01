import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/on_device_model_spec.dart';

void main() {
  group('DeviceSpecs formatting', () {
    test('rounds Android usable RAM to nearest GB and formats storage', () {
      const specs = DeviceSpecs(
        totalRamMb: 11500, // Typical OS-reported totalMem on a 12 GB phone
        availableStorageMb: 24883,
      );
      expect(specs.isKnown, isTrue);
      expect(specs.ramLabel, '11 GB RAM');
      expect(specs.storageLabel, '24.3 GB free');
      expect(specs.summaryLabel, '11 GB RAM · 24.3 GB free');
    });

    test('handles unknown specs cleanly', () {
      const specs = DeviceSpecs();
      expect(specs.isKnown, isFalse);
      expect(specs.ramLabel, isNull);
      expect(specs.storageLabel, isNull);
      expect(specs.summaryLabel, isNull);
    });
  });

  group('OnDeviceModelSpec.recommend', () {
    test('recommends Gemma 4 E4B on 12 GB+ phone with ample storage', () {
      const specs = DeviceSpecs(totalRamMb: 11400, availableStorageMb: 20000);
      expect(
        OnDeviceModelSpec.recommend(specs).id,
        OnDeviceModelId.gemma4E4b,
      );
    });

    test('falls back to E2B on 12 GB phone when storage is under 4.6 GB', () {
      const specs = DeviceSpecs(totalRamMb: 11400, availableStorageMb: 4000);
      expect(
        OnDeviceModelSpec.recommend(specs).id,
        OnDeviceModelId.gemma4E2b,
      );
    });

    test('recommends Gemma 4 E2B on 6–8 GB phone with ample storage', () {
      const specs6gb = DeviceSpecs(totalRamMb: 5700, availableStorageMb: 12000);
      const specs8gb = DeviceSpecs(totalRamMb: 7800, availableStorageMb: 12000);
      expect(
        OnDeviceModelSpec.recommend(specs6gb).id,
        OnDeviceModelId.gemma4E2b,
      );
      expect(
        OnDeviceModelSpec.recommend(specs8gb).id,
        OnDeviceModelId.gemma4E2b,
      );
    });

    test('recommends Qwen3 0.6B on 4 GB phone or very low storage', () {
      const specs4gb = DeviceSpecs(totalRamMb: 3800, availableStorageMb: 10000);
      const lowStorage =
          DeviceSpecs(totalRamMb: 8000, availableStorageMb: 1500);
      expect(
        OnDeviceModelSpec.recommend(specs4gb).id,
        OnDeviceModelId.qwen3_06b,
      );
      expect(
        OnDeviceModelSpec.recommend(lowStorage).id,
        OnDeviceModelId.qwen3_06b,
      );
    });

    test('defaults to Gemma 4 E2B when device specs are unavailable', () {
      expect(
        OnDeviceModelSpec.recommend(null).id,
        OnDeviceModelId.gemma4E2b,
      );
      expect(
        OnDeviceModelSpec.recommend(const DeviceSpecs()).id,
        OnDeviceModelId.gemma4E2b,
      );
    });
  });

  group('OnDeviceModelSpec warnings and storage checks', () {
    test('warns on RAM when picking E4B on an 8 GB phone', () {
      const specs = DeviceSpecs(totalRamMb: 7800, availableStorageMb: 20000);
      final warning =
          OnDeviceModelSpec.warningFor(OnDeviceModelSpec.gemma4E4b, specs);
      expect(warning, isNotNull);
      expect(warning, contains('12 GB RAM'));
      expect(
        OnDeviceModelSpec.hasEnoughStorage(OnDeviceModelSpec.gemma4E4b, specs),
        isTrue,
      );
    });

    test('blocks download when free storage is below model requirement', () {
      const specs = DeviceSpecs(totalRamMb: 12000, availableStorageMb: 2000);
      expect(
        OnDeviceModelSpec.hasEnoughStorage(OnDeviceModelSpec.gemma4E4b, specs),
        isFalse,
      );
      final warning =
          OnDeviceModelSpec.warningFor(OnDeviceModelSpec.gemma4E4b, specs);
      expect(warning, contains('free storage'));
    });

    test('returns null warning when device comfortably supports model', () {
      const specs = DeviceSpecs(totalRamMb: 12000, availableStorageMb: 20000);
      expect(
        OnDeviceModelSpec.warningFor(OnDeviceModelSpec.gemma4E4b, specs),
        isNull,
      );
    });

    test('storage keys round-trip cleanly', () {
      for (final spec in OnDeviceModelSpec.catalog) {
        expect(OnDeviceModelSpec.fromStorageKey(spec.storageKey), spec);
      }
      expect(OnDeviceModelSpec.fromStorageKey(null), isNull);
      expect(OnDeviceModelSpec.fromStorageKey('unknown'), isNull);
    });
  });

  group('DeviceSpecs.preferCpuBackend', () {
    test('prefers CPU on MediaTek, Samsung/Exynos, Google/Tensor', () {
      expect(
        const DeviceSpecs(socManufacturer: 'Mediatek', hardware: 'mt6789')
            .preferCpuBackend,
        isTrue,
      );
      expect(
        const DeviceSpecs(socManufacturer: 'Samsung', hardware: 'exynos2400')
            .preferCpuBackend,
        isTrue,
      );
      expect(
        const DeviceSpecs(socManufacturer: 'Google', hardware: 'zuma')
            .preferCpuBackend,
        isTrue,
      );
      expect(
        const DeviceSpecs(hardware: 'mt6895').preferCpuBackend,
        isTrue,
      );
    });

    test('allows GPU on Qualcomm or unknown hardware', () {
      expect(
        const DeviceSpecs(socManufacturer: 'QTI', hardware: 'qcom')
            .preferCpuBackend,
        isFalse,
      );
      expect(const DeviceSpecs().preferCpuBackend, isFalse);
    });
  });
}
