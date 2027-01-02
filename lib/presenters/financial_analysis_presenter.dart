import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/ai_financial_analysis.dart';
import '../services/ai_coach_service.dart';
import '../services/on_device_ai_coach_service.dart';
import '../services/storage_service.dart';
import '../services/summary_batch_service.dart';
import '../utils/analysis_grounding_validator.dart';
import '../utils/deterministic_analysis_builder.dart';
import '../utils/finance_format.dart';
import '../utils/financial_period_aggregator.dart';
import '../utils/safe_notifier.dart';
import 'bills_receivables_presenter.dart';
import 'budget_presenter.dart';
import 'ledger_presenter.dart';

/// Owns generated Daily / Weekly / Monthly / Quarterly / Yearly financial
/// summaries, Hub headline priority selection, period navigation, and
/// offline-first + Cloud fallback routing.
///
/// Subscribes to [LedgerPresenter], [BudgetPresenter], and
/// [BillsReceivablesPresenter] (single source of truth).
class FinancialAnalysisPresenter extends ChangeNotifier with SafeNotifier {
  FinancialAnalysisPresenter({
    required StorageService storage,
    required LedgerPresenter ledger,
    required BudgetPresenter budget,
    required BillsReceivablesPresenter bills,
    AiCoachService? onDeviceAi,
    AiCoachService? cloudAi,
    SummaryBatchBridge? batchBridge,
    DateTime Function()? clock,
  })  : _storage = storage,
        _ledger = ledger,
        _budget = budget,
        _bills = bills,
        _onDeviceAi = onDeviceAi,
        _cloudAi = cloudAi,
        _batchBridge = batchBridge ?? const NullSummaryBatchBridge(),
        _clock = clock ?? DateTime.now {
    _ledger.addListener(_onFinanceChanged);
    _budget.addListener(_onFinanceChanged);
    _bills.addListener(_onFinanceChanged);
    final initialWindow = FinancialPeriodAggregator.completedPeriodFor(
      SummaryCadence.daily,
      _clock(),
    );
    _selectedPeriodKey = initialWindow.periodKey;
  }

  final StorageService _storage;
  final LedgerPresenter _ledger;
  final BudgetPresenter _budget;
  final BillsReceivablesPresenter _bills;
  final AiCoachService? _onDeviceAi;
  final AiCoachService? _cloudAi;
  final SummaryBatchBridge _batchBridge;
  final DateTime Function() _clock;

  final Map<String, AiFinancialAnalysis> _analysesByKey = {};
  SummaryCadence _selectedCadence = SummaryCadence.daily;
  late String _selectedPeriodKey;
  SummaryEnginePreference _enginePreference =
      SummaryEnginePreference.offlineFirst;
  bool _batchEnabled = true;
  int _batchHour = 5;
  int _batchMinute = 0;

  bool _isLoaded = false;
  bool _isGenerating = false;
  bool _batchInFlight = false;
  String? _lastError;

  // ── Public getters ────────────────────────────────────────────────────────

  bool get isLoaded => _isLoaded;
  bool get isGenerating => _isGenerating;
  String? get lastError => _lastError;

  SummaryCadence get selectedCadence => _selectedCadence;
  String get selectedPeriodKey => _selectedPeriodKey;
  SummaryEnginePreference get enginePreference => _enginePreference;
  bool get batchEnabled => _batchEnabled;
  int get batchHour => _batchHour;
  int get batchMinute => _batchMinute;

  bool get hasCloudAvailable => _cloudAi?.isAvailable ?? false;

  /// All stored analyses ordered newest first.
  List<AiFinancialAnalysis> get allAnalyses {
    final list = _analysesByKey.values.toList()
      ..sort((a, b) => b.generatedAt.compareTo(a.generatedAt));
    return List.unmodifiable(list);
  }

  /// Analyses matching today's due cadences, sorted highest cadence first
  /// (`yearly > quarterly > monthly > weekly > daily`).
  List<AiFinancialAnalysis> get todaysDueAnalyses {
    final now = _clock();
    final due = FinancialPeriodAggregator.cadencesDueOn(now);
    final result = <AiFinancialAnalysis>[];
    for (final cadence in due) {
      final w = FinancialPeriodAggregator.completedPeriodFor(cadence, now);
      final found = _analysesByKey['${cadence.name}:${w.periodKey}'];
      if (found != null) result.add(found);
    }
    return result;
  }

  /// The primary analysis featured on the Hub brief card:
  /// highest-priority due analysis generated for today, else the most recent
  /// stored analysis, else null.
  AiFinancialAnalysis? get hubHeadlineAnalysis {
    final due = todaysDueAnalyses;
    if (due.isNotEmpty) return due.first;
    final all = allAnalyses;
    return all.isEmpty ? null : all.first;
  }

  /// Secondary analyses due today beyond [hubHeadlineAnalysis] (e.g. on a
  /// Monday the Hub shows Weekly and lists Daily as "Also ready").
  List<AiFinancialAnalysis> get alsoReadyToday {
    final due = todaysDueAnalyses;
    if (due.length <= 1) return const [];
    return due.skip(1).toList();
  }

  bool get hasUnread => _analysesByKey.values.any((a) => a.isUnread);

  /// Currently selected analysis for [AiAnalysisScreen], or null if not yet
  /// generated for [selectedCadence] + [selectedPeriodKey].
  AiFinancialAnalysis? get selectedAnalysis =>
      _analysesByKey['${_selectedCadence.name}:$_selectedPeriodKey'];

  /// Live label for the currently selected period window.
  String get selectedPeriodLabel => FinancialPeriodAggregator.windowForKey(
        _selectedCadence,
        _selectedPeriodKey,
      ).label;

  /// Whether stepping forward (+1) stays at or before the latest completed
  /// period for [selectedCadence].
  bool get canStepForward {
    final latest = FinancialPeriodAggregator.completedPeriodFor(
      _selectedCadence,
      _clock(),
    );
    return _selectedPeriodKey.compareTo(latest.periodKey) < 0;
  }

  /// Live deterministic facts preview for the selected period (used by empty
  /// state or tests without invoking any model).
  FinancialPeriodFacts previewFactsFor(
    SummaryCadence cadence,
    String periodKey,
  ) {
    final window = FinancialPeriodAggregator.windowForKey(cadence, periodKey);
    return _aggregateForWindow(cadence, window);
  }

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  Future<void> load() async {
    final results = await Future.wait([
      _storage.loadFinancialAnalyses(),
      _storage.loadSummaryEnginePref(),
      _storage.loadSummaryBatchEnabled(),
      _storage.loadSummaryBatchHour(),
      _storage.loadSummaryBatchMinute(),
    ]);
    if (isDisposed) return;

    final loaded = results[0] as List<AiFinancialAnalysis>;
    _analysesByKey
      ..clear()
      ..addEntries(loaded.map((a) => MapEntry(a.storageKey, a)));
    _enginePreference = SummaryEnginePreference.fromName(results[1] as String?);
    _batchEnabled = results[2] as bool;
    _batchHour = results[3] as int;
    _batchMinute = results[4] as int;

    final top = hubHeadlineAnalysis;
    if (top != null && !_isLoaded) {
      _selectedCadence = top.cadence;
      _selectedPeriodKey = top.periodKey;
    }

    _isLoaded = true;
    await _syncScheduleToPlatform();
    safeNotify();
  }

  /// Refreshes SharedPreferences from disk (picking up entries written by the
  /// headless 5:00 AM `SummaryBatchService` isolate) and reloads state.
  Future<void> reloadFromDisk() async {
    await _storage.reloadSharedPreferences();
    await load();
  }

  @override
  void dispose() {
    _ledger.removeListener(_onFinanceChanged);
    _budget.removeListener(_onFinanceChanged);
    _bills.removeListener(_onFinanceChanged);
    super.dispose();
  }

  void _onFinanceChanged() {
    // Only notify listeners so UI chips/stats can stay fresh if needed;
    // never trigger background LLM regeneration automatically on every edit.
    safeNotify();
  }

  // ── Navigation / selection ────────────────────────────────────────────────

  void selectCadence(SummaryCadence cadence, {bool notify = true}) {
    if (_selectedCadence == cadence) return;
    _selectedCadence = cadence;
    final latest = FinancialPeriodAggregator.completedPeriodFor(
      cadence,
      _clock(),
    );
    _selectedPeriodKey = latest.periodKey;
    if (notify) safeNotify();
  }

  void selectPeriod(
    SummaryCadence cadence,
    String periodKey, {
    bool notify = true,
  }) {
    _selectedCadence = cadence;
    _selectedPeriodKey = periodKey;
    if (notify) safeNotify();
  }

  void stepPeriod(int delta) {
    if (delta > 0 && !canStepForward) return;
    _selectedPeriodKey = FinancialPeriodAggregator.stepPeriodKey(
      _selectedCadence,
      _selectedPeriodKey,
      delta,
    );
    safeNotify();
  }

  Future<void> markRead(String storageKey) async {
    final existing = _analysesByKey[storageKey];
    if (existing == null || !existing.isUnread) return;
    _analysesByKey[storageKey] = existing.copyWith(readAt: _clock());
    await _storage.saveFinancialAnalyses(_analysesByKey.values.toList());
    safeNotify();
  }

  // ── Preferences ───────────────────────────────────────────────────────────

  Future<void> setEnginePreference(SummaryEnginePreference pref) async {
    if (_enginePreference == pref) return;
    _enginePreference = pref;
    await _storage.saveSummaryEnginePref(pref.name);
    safeNotify();
  }

  Future<void> setBatchSchedule({
    required bool enabled,
    required int hour,
    required int minute,
  }) async {
    _batchEnabled = enabled;
    _batchHour = hour.clamp(0, 23);
    _batchMinute = minute.clamp(0, 59);
    await Future.wait([
      _storage.saveSummaryBatchEnabled(_batchEnabled),
      _storage.saveSummaryBatchHour(_batchHour),
      _storage.saveSummaryBatchMinute(_batchMinute),
    ]);
    await _syncScheduleToPlatform();
    safeNotify();
  }

  Future<void> _syncScheduleToPlatform() async {
    if (!_batchBridge.isSupported) return;
    if (_batchEnabled) {
      await _batchBridge.schedule(hour: _batchHour, minute: _batchMinute);
    } else {
      await _batchBridge.cancel();
    }
  }

  // ── Generation ────────────────────────────────────────────────────────────

  /// Idempotently generates every cadence due on [now] that is not yet stored.
  /// Safe to call on app start and resume — skips existing keys with zero LLM
  /// calls.
  Future<void> generateDueSummariesIfNeeded({DateTime? now}) async {
    if (!_isLoaded || _batchInFlight) return;
    final ref = now ?? _clock();
    final due = FinancialPeriodAggregator.cadencesDueOn(ref);
    final missing = <({SummaryCadence cadence, PeriodWindow window})>[];
    for (final cadence in due) {
      final w = FinancialPeriodAggregator.completedPeriodFor(cadence, ref);
      if (!_analysesByKey.containsKey('${cadence.name}:${w.periodKey}')) {
        missing.add((cadence: cadence, window: w));
      }
    }
    if (missing.isEmpty) return;

    _batchInFlight = true;
    _isGenerating = true;
    _lastError = null;
    safeNotify();
    try {
      for (final item in missing) {
        if (isDisposed) return;
        final generated = await _generateSingle(
          cadence: item.cadence,
          window: item.window,
          pref: _enginePreference,
          now: ref,
        );
        _analysesByKey[generated.storageKey] = generated;
      }
      await _storage.saveFinancialAnalyses(_analysesByKey.values.toList());
    } catch (e) {
      _lastError = 'Could not refresh summaries.';
      debugPrint('FinancialAnalysisPresenter.generateDueSummaries failed: $e');
    } finally {
      _batchInFlight = false;
      _isGenerating = false;
      safeNotify();
    }
  }

  /// Generates (or regenerates when [force] is true) one specific period.
  Future<AiFinancialAnalysis?> generateForPeriod(
    SummaryCadence cadence,
    String periodKey, {
    SummaryEnginePreference? overridePreference,
    bool force = true,
  }) async {
    final key = '${cadence.name}:$periodKey';
    if (!force && _analysesByKey.containsKey(key)) {
      return _analysesByKey[key];
    }

    _isGenerating = true;
    _lastError = null;
    safeNotify();
    try {
      final window = FinancialPeriodAggregator.windowForKey(cadence, periodKey);
      final analysis = await _generateSingle(
        cadence: cadence,
        window: window,
        pref: overridePreference ?? _enginePreference,
        now: _clock(),
      );
      if (isDisposed) return null;
      _analysesByKey[analysis.storageKey] = analysis;
      await _storage.saveFinancialAnalyses(_analysesByKey.values.toList());
      return analysis;
    } catch (e) {
      _lastError = 'Could not generate this analysis.';
      debugPrint('FinancialAnalysisPresenter.generateForPeriod failed: $e');
      return null;
    } finally {
      _isGenerating = false;
      safeNotify();
    }
  }

  Future<AiFinancialAnalysis> _generateSingle({
    required SummaryCadence cadence,
    required PeriodWindow window,
    required SummaryEnginePreference pref,
    required DateTime now,
  }) async {
    final facts = _aggregateForWindow(cadence, window, now: now);

    // Zero-data quiet periods short-circuit immediately — zero LLM cost and
    // zero chance of hallucinating on empty data.
    if (facts.isQuietPeriod) {
      return AiFinancialAnalysis(
        cadence: cadence,
        periodKey: window.periodKey,
        generatedAt: now,
        source: AnalysisSource.deterministic,
        facts: facts,
        narrative: DeterministicAnalysisBuilder.build(facts),
      );
    }

    final attempts = switch (pref) {
      SummaryEnginePreference.offlineFirst => const [
          AnalysisSource.onDevice,
          AnalysisSource.cloud,
        ],
      SummaryEnginePreference.cloudFirst => const [
          AnalysisSource.cloud,
          AnalysisSource.onDevice,
        ],
      SummaryEnginePreference.offlineOnly => const [
          AnalysisSource.onDevice,
        ],
    };

    for (final tier in attempts) {
      final service = tier == AnalysisSource.onDevice ? _onDeviceAi : _cloudAi;
      if (service == null || !service.isAvailable) continue;
      final raw = await _safeGenerate(service, facts);
      final validation = AnalysisGroundingValidator.validate(raw, facts);
      if (validation.isValid && validation.narrative != null) {
        String? modelId;
        if (service is OnDeviceAiCoachService) {
          modelId = service.activeSpec.storageKey;
        } else if (tier == AnalysisSource.cloud) {
          modelId = cadence == SummaryCadence.daily ||
                  cadence == SummaryCadence.weekly
              ? 'claude-haiku'
              : 'claude-sonnet';
        }
        return AiFinancialAnalysis(
          cadence: cadence,
          periodKey: window.periodKey,
          generatedAt: now,
          source: tier,
          modelId: modelId,
          facts: facts,
          narrative: validation.narrative!,
        );
      }
      debugPrint(
        'FinancialAnalysisPresenter: ${tier.name} failed grounding '
        '(${validation.reason}) — trying next tier',
      );
    }

    return AiFinancialAnalysis(
      cadence: cadence,
      periodKey: window.periodKey,
      generatedAt: now,
      source: AnalysisSource.deterministic,
      facts: facts,
      narrative: DeterministicAnalysisBuilder.build(facts),
    );
  }

  Future<String?> _safeGenerate(
    AiCoachService service,
    FinancialPeriodFacts facts,
  ) async {
    try {
      return await service
          .generateFinancialAnalysis(facts: facts)
          .timeout(const Duration(seconds: 50));
    } on TimeoutException {
      return null;
    } catch (e) {
      debugPrint('FinancialAnalysisPresenter._safeGenerate failed: $e');
      return null;
    }
  }

  FinancialPeriodFacts _aggregateForWindow(
    SummaryCadence cadence,
    PeriodWindow window, {
    DateTime? now,
  }) =>
      FinancialPeriodAggregator.aggregate(
        cadence: cadence,
        window: window,
        transactions: _ledger.allTransactions,
        categories: _ledger.categories,
        accounts: _ledger.accounts,
        budgets: _budget.allBudgets,
        bills: _bills.allBills,
        now: now ?? _clock(),
      );

  /// Context-seeded prompt when the user taps "Ask Nudgy about this report".
  String buildAdvisorFollowUpPrompt(AiFinancialAnalysis analysis) {
    final f = analysis.facts;
    final buf = StringBuffer()
      ..write(
        'Looking at my ${f.cadence.displayLabel} for ${f.periodLabel}: '
        'spent ${formatPesoCompact(f.totalSpent)} across '
        '${f.spendingTxCount} transactions',
      );
    if (f.totalIncome > 0) {
      buf.write(
        ', income ${formatPesoCompact(f.totalIncome)}, '
        'net ${formatPesoCompact(f.netCashFlow)}',
      );
    }
    if (f.categories.isNotEmpty) {
      final top = f.categories.first;
      buf.write(
        '. Top category was ${top.name} (${formatPesoCompact(top.amount)})',
      );
    }
    buf.write('. What should I focus on improving next?');
    return buf.toString();
  }
}
