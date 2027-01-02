import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../models/ai_financial_analysis.dart';
import '../models/on_device_model_spec.dart';
import '../utils/analysis_grounding_validator.dart';
import '../utils/deterministic_analysis_builder.dart';
import '../utils/financial_period_aggregator.dart';
import 'local_storage_service.dart';
import 'on_device_ai_coach_service.dart';

/// Platform bridge for scheduling the daily screen-off morning financial brief
/// batch alarm on Android (defaults to 05:00 local time).
abstract class SummaryBatchBridge {
  const SummaryBatchBridge();

  bool get isSupported;

  Future<void> schedule({required int hour, required int minute});

  Future<void> cancel();
}

class NullSummaryBatchBridge extends SummaryBatchBridge {
  const NullSummaryBatchBridge();

  @override
  bool get isSupported => false;

  @override
  Future<void> schedule({required int hour, required int minute}) async {}

  @override
  Future<void> cancel() async {}
}

class MethodChannelSummaryBatchBridge extends SummaryBatchBridge {
  const MethodChannelSummaryBatchBridge();

  static const MethodChannel _channel =
      MethodChannel('com.nudgr.app/summary_batch');

  @override
  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> schedule({required int hour, required int minute}) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('schedule', {
        'hour': hour,
        'minute': minute,
      });
    } catch (e) {
      debugPrint('SummaryBatchBridge.schedule failed: $e');
    }
  }

  @override
  Future<void> cancel() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('cancel');
    } catch (e) {
      debugPrint('SummaryBatchBridge.cancel failed: $e');
    }
  }
}

/// Headless Dart entrypoint invoked by Android's `SummaryBatchService` at
/// 05:00 AM (screen off, short-lived foreground `dataSync` service).
///
/// Generates every due financial cadence (`yearly > quarterly > monthly >
/// weekly > daily`) offline-first using the active LiteRT-LM model (Gemma 4 /
/// Qwen3), validates every figure with [AnalysisGroundingValidator], falls back
/// to [DeterministicAnalysisBuilder] if unavailable or ungrounded, persists to
/// local storage, and signals the native service with the notification payload.
@pragma('vm:entry-point')
Future<void> summaryBatchMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const runnerChannel = MethodChannel('com.nudgr.app/summary_batch_runner');

  String? title;
  String? body;
  String? payload;
  var generatedCount = 0;

  OnDeviceAiCoachService? onDeviceAi;
  try {
    final storage = LocalStorageService();
    final lastUserId = await storage.loadWidgetLastUserId();
    if (lastUserId != null && lastUserId.isNotEmpty) {
      storage.setUserId(lastUserId);
    }

    final enabled = await storage.loadSummaryBatchEnabled();
    if (!enabled) {
      await runnerChannel.invokeMethod('complete', {
        'generatedCount': 0,
      });
      return;
    }

    final now = DateTime.now();
    final dueCadences = FinancialPeriodAggregator.cadencesDueOn(now);
    final existing = await storage.loadFinancialAnalyses();
    final byKey = <String, AiFinancialAnalysis>{
      for (final a in existing) a.storageKey: a,
    };

    final missing = <({SummaryCadence cadence, PeriodWindow window})>[];
    for (final cadence in dueCadences) {
      final window = FinancialPeriodAggregator.completedPeriodFor(cadence, now);
      final key = '${cadence.name}:${window.periodKey}';
      if (!byKey.containsKey(key)) {
        missing.add((cadence: cadence, window: window));
      }
    }

    if (missing.isEmpty) {
      await runnerChannel.invokeMethod('complete', {
        'generatedCount': 0,
      });
      return;
    }

    final transactions = await storage.loadTransactions();
    final categories = await storage.loadFinanceCategories();
    final accounts = await storage.loadAccounts();
    final budgets = await storage.loadBudgets();
    final bills = await storage.loadBills();

    // Initialize on-device AI if a model is installed and there is at least one
    // non-quiet period to analyze.
    final builtFacts = <({
      SummaryCadence cadence,
      PeriodWindow window,
      FinancialPeriodFacts facts,
    })>[
      for (final item in missing)
        (
          cadence: item.cadence,
          window: item.window,
          facts: FinancialPeriodAggregator.aggregate(
            cadence: item.cadence,
            window: item.window,
            transactions: transactions,
            categories: categories,
            accounts: accounts,
            budgets: budgets,
            bills: bills,
            now: now,
          ),
        ),
    ];

    final needsModel = builtFacts.any((e) => !e.facts.isQuietPeriod);
    if (needsModel) {
      try {
        onDeviceAi = OnDeviceAiCoachService(
          loadSavedModelKey: storage.loadOnDeviceModelId,
          saveModelKey: storage.saveOnDeviceModelId,
        );
        await onDeviceAi.init().timeout(const Duration(seconds: 25));
      } catch (e) {
        debugPrint('summaryBatchMain: on-device init failed: $e');
        onDeviceAi?.dispose();
        onDeviceAi = null;
      }
    }

    final activeModelId = onDeviceAi != null && onDeviceAi.isAvailable
        ? onDeviceAi.activeSpec.storageKey
        : null;

    AiFinancialAnalysis? topAnalysis;
    for (final entry in builtFacts) {
      final facts = entry.facts;
      AiFinancialNarrative narrative;
      var source = AnalysisSource.deterministic;
      String? modelId;

      if (!facts.isQuietPeriod &&
          onDeviceAi != null &&
          onDeviceAi.isAvailable) {
        String? raw;
        try {
          raw = await onDeviceAi
              .generateFinancialAnalysis(facts: facts)
              .timeout(const Duration(seconds: 45));
        } on TimeoutException {
          raw = null;
        } catch (_) {
          raw = null;
        }
        final check = AnalysisGroundingValidator.validate(raw, facts);
        if (check.isValid && check.narrative != null) {
          narrative = check.narrative!;
          source = AnalysisSource.onDevice;
          modelId = activeModelId ?? OnDeviceModelSpec.gemma4E2b.storageKey;
        } else {
          narrative = DeterministicAnalysisBuilder.build(facts);
        }
      } else {
        narrative = DeterministicAnalysisBuilder.build(facts);
      }

      final analysis = AiFinancialAnalysis(
        cadence: entry.cadence,
        periodKey: entry.window.periodKey,
        generatedAt: DateTime.now(),
        source: source,
        modelId: modelId,
        facts: facts,
        narrative: narrative,
      );
      byKey[analysis.storageKey] = analysis;
      generatedCount++;
      topAnalysis ??= analysis;
    }

    await storage.saveFinancialAnalyses(byKey.values.toList());

    if (topAnalysis != null) {
      title = '${topAnalysis.cadence.displayLabel} Ready';
      body = topAnalysis.narrative.headline;
      payload =
          'ai_analysis:${topAnalysis.cadence.name}:${topAnalysis.periodKey}';
    }
  } catch (e) {
    debugPrint('summaryBatchMain failed: $e');
  } finally {
    onDeviceAi?.dispose();
    try {
      await runnerChannel.invokeMethod('complete', {
        'generatedCount': generatedCount,
        if (title != null) 'title': title,
        if (body != null) 'body': body,
        if (payload != null) 'payload': payload,
      });
    } catch (e) {
      debugPrint('summaryBatchMain: complete callback failed: $e');
    }
  }
}
