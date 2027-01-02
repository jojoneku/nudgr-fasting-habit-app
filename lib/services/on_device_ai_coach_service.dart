import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

import '../models/ai_chat_message.dart';
import '../models/ai_coach_context.dart';
import '../models/ai_financial_analysis.dart';
import '../models/ai_tool.dart';
import '../models/advisor_event.dart';
import '../models/advisor_reply.dart';
import '../models/ai_meal_estimate.dart';
import '../models/ai_parsed_food.dart';
import '../models/extracted_food_item.dart';
import '../models/finance/finance_category.dart';
import '../models/finance/finance_parse_result.dart';
import '../models/finance/financial_account.dart';
import '../models/finance/receipt_parse_result.dart';
import '../models/photo_classify_result.dart';
import '../models/food_parse_result.dart';
import '../models/food_search_candidate.dart';
import '../models/finance/raw_capture.dart';
import '../models/on_device_model_spec.dart';
import '../utils/capture_ai_classifier.dart';
import '../utils/finance_classifier_parser.dart';
import '../utils/financial_analysis_prompt.dart';
import '../utils/food_nlp_parser.dart';
import '../utils/food_unit_converter.dart';
import '../utils/on_device_vision_parser.dart';
import 'ai_coach_service.dart';
import 'device_specs_service.dart';
import 'on_device_load_guard.dart';
import 'resumable_model_downloader.dart';
import '../utils/finance_entry_extraction.dart';

/// On-device AI Coach powered by LiteRT-LM via `flutter_edge_ai` +
/// `flutter_edge_ai_litertlm`.
///
/// Supports tiered `.litertlm` models recommended from the device's hardware
/// specs ([OnDeviceModelSpec.gemma4E4b], [OnDeviceModelSpec.gemma4E2b], and
/// [OnDeviceModelSpec.qwen3_06b] as the low-RAM fallback).
///
/// Two inference modes:
///   - Food parsing  → isThinking: false, low temperature (fast, deterministic JSON)
///   - Coaching      → isThinking: true,  higher temperature (full reasoning)
class OnDeviceAiCoachService implements AiCoachService {
  final Future<String?> Function()? tokenProvider;
  final DeviceSpecsService _deviceSpecsService;
  final ResumableModelDownloader _downloader;
  final OnDeviceLoadGuard _loadGuard;
  final Future<String?> Function()? _loadSavedModelKey;
  final Future<void> Function(String?)? _saveModelKey;

  OnDeviceAiCoachService({
    this.tokenProvider,
    DeviceSpecsService? deviceSpecsService,
    ResumableModelDownloader? downloader,
    OnDeviceLoadGuard? loadGuard,
    Future<String?> Function()? loadSavedModelKey,
    Future<void> Function(String?)? saveModelKey,
    @visibleForTesting InferenceModel? initialModel,
    @visibleForTesting OnDeviceModelSpec? initialInstalledSpec,
  })  : _deviceSpecsService = deviceSpecsService ?? DeviceSpecsService(),
        _downloader = downloader ?? createResumableModelDownloader(),
        _loadGuard = loadGuard ?? createOnDeviceLoadGuard(),
        _loadSavedModelKey = loadSavedModelKey,
        _saveModelKey = saveModelKey,
        _model = initialModel,
        _installedSpec = initialInstalledSpec {
    if (initialInstalledSpec != null) {
      _selectedSpec = initialInstalledSpec;
      _installedModelIds.add(initialInstalledSpec.id);
    }
  }

  InferenceModel? _model;
  bool _modelHasVision = false;
  PreferredBackend? _activeBackend;
  InferenceChat? _activeChat;
  OnDeviceModelId? _activeChatModelId;
  AiCoachEntryPoint? _activeChatEntryPoint;
  bool? _activeChatThinking;
  String? _activeChatPersonaSignature;
  List<({AiChatRole role, String text})> _activeChatHistory = const [];
  int _offlineToolCallSeq = 0;
  TurnMetrics? _lastTurnMetrics;
  double? _fallbackTps;
  Future<InferenceModel?>? _loadingFuture;
  String? _loadErrorMessage;
  bool _isDownloading = false;
  int _downloadProgress = 0;
  ModelDownloadProgress? _liveProgress;
  final Map<OnDeviceModelId, ModelDownloadProgress> _partialDownloads = {};
  final Set<OnDeviceModelId> _installedModelIds = {};
  bool _deviceIncompatible = false;

  DeviceSpecs _deviceSpecs = const DeviceSpecs();
  OnDeviceModelSpec _selectedSpec = OnDeviceModelSpec.gemma4E2b;
  OnDeviceModelSpec? _installedSpec;

  // ── LRU caches (in-memory only, reset on app restart) ─────────────────────
  static const _cacheSize = 50;
  final LinkedHashMap<String, List<AiParsedFood>?> _normalizeCache =
      LinkedHashMap();
  final LinkedHashMap<String, List<AiItemEstimate>?> _macroForItemsCache =
      LinkedHashMap();
  final LinkedHashMap<String, ClassifierStep?> _financeClassifierCache =
      LinkedHashMap();

  @override
  AiCoachTier get tier => AiCoachTier.onDevice;

  @override
  bool get isAvailable =>
      (_model != null || _installedSpec != null) &&
      !_deviceIncompatible &&
      _loadErrorMessage == null;

  /// Whether the native LiteRT-LM model is currently loaded into memory.
  bool get isModelLoaded => _model != null;

  /// All model tiers currently installed on disk.
  Set<OnDeviceModelId> get installedModelIds =>
      Set.unmodifiable(_installedModelIds);

  /// Whether [spec] is currently downloaded and ready to activate.
  bool isModelInstalled(OnDeviceModelSpec spec) =>
      _installedModelIds.contains(spec.id);

  /// Compact backend + throughput telemetry for the active model (e.g.
  /// `'GPU · 7.4 tok/s · 0.6s first token'`), or null if not yet loaded.
  String? get runtimeStatsLabel => formatRuntimeStats(
        backend: _activeBackend,
        metrics: _lastTurnMetrics,
        fallbackTps: _fallbackTps,
      );

  /// Pure formatter for backend/TPS/TTFT display so it is unit-testable.
  @visibleForTesting
  static String? formatRuntimeStats({
    required PreferredBackend? backend,
    TurnMetrics? metrics,
    double? fallbackTps,
  }) {
    final backendLabel = switch (backend) {
      PreferredBackend.gpu => 'GPU',
      PreferredBackend.cpu => 'CPU',
      PreferredBackend.npu => 'NPU',
      null => null,
    };
    final tps = metrics?.tokensPerSecond ?? fallbackTps;
    final ttft = metrics?.timeToFirstToken;
    final parts = <String>[
      if (backendLabel != null) backendLabel,
      if (tps != null && tps > 0) '${tps.toStringAsFixed(1)} tok/s',
      if (ttft != null && ttft.inMilliseconds > 0)
        '${(ttft.inMilliseconds / 1000).toStringAsFixed(1)}s first token',
    ];
    if (parts.isEmpty) return null;
    if (parts.length == 1 && backendLabel != null) {
      return '$backendLabel ready';
    }
    return parts.join(' · ');
  }

  /// Pure guard deciding whether an active KV-cache chat session can be reused
  /// for [incoming] instead of re-prefilling the system prompt & history.
  @visibleForTesting
  static bool canReuseChatSession({
    required List<({AiChatRole role, String text})> cachedHistory,
    required List<AiChatMessage> incoming,
    required bool sameSessionConfig,
    int maxTurns = 12,
  }) {
    if (!sameSessionConfig || cachedHistory.isEmpty) return false;
    if (incoming.length != cachedHistory.length + 1) return false;
    if (incoming.length > maxTurns) return false;
    for (var i = 0; i < cachedHistory.length; i++) {
      if (incoming[i].role != cachedHistory[i].role ||
          incoming[i].text != cachedHistory[i].text) {
        return false;
      }
    }
    final last = incoming.last;
    return last.role == AiChatRole.user && last.text.trim().isNotEmpty;
  }

  /// Plain-language error message when the installed model failed or crashed
  /// while loading natively.
  String? get loadErrorMessage => _loadErrorMessage;

  @override
  bool get supportsVision => isAvailable && activeSpec.supportsVision;

  /// Whether the active on-device model supports native tool calling
  /// (Gemma 4 E2B & E4B; Qwen3 0.6B stays read-only Q&A).
  bool get supportsToolCalling =>
      isAvailable &&
      (activeSpec.id == OnDeviceModelId.gemma4E4b ||
          activeSpec.id == OnDeviceModelId.gemma4E2b);

  /// Curated 7-tool subset exposed to Gemma 4 offline so tool schemas stay
  /// comfortably inside the 2,048-token FP16 context window.
  static const Set<String> offlineAdvisorToolNames = {
    'getView',
    'queryFinance',
    'queryHealthStatus',
    'logTransactions',
    'startFast',
    'stopFast',
    'logWeight',
  };

  /// Filters [tools] to the safe offline subset (never exposes destroy tools).
  static List<AiTool> filterOfflineTools(List<AiTool> tools) => tools
      .where(
        (t) =>
            offlineAdvisorToolNames.contains(t.name) &&
            t.kind != AiToolKind.destroy,
      )
      .toList(growable: false);

  /// Builds compact LiteRT-LM [Tool] definitions for Gemma 4's 2,048-token
  /// FP16 window, removing Cloud-only tool references and verbose prose while
  /// preserving exact parameter names, types, enums, and required fields.
  @visibleForTesting
  static List<Tool> compactOfflineTools(List<AiTool> tools) => [
        for (final t in filterOfflineTools(tools))
          _compactOfflineToolSpecs[t.name] ??
              Tool(
                name: t.name,
                description: t.description,
                parameters: Map<String, dynamic>.from(t.inputSchema),
              ),
      ];

  static const Map<String, Tool> _compactOfflineToolSpecs = {
    'getView': Tool(
      name: 'getView',
      description:
          'Read exact screen figures (net worth, cash, Budget Left, accounts, '
          'bills, statements, installments, history).',
      parameters: {
        'type': 'object',
        'required': ['view'],
        'properties': {
          'view': {
            'type': 'string',
            'enum': [
              'dashboard',
              'budget',
              'bills',
              'ledger',
              'history',
              'accounts',
              'installments',
              'grocery',
            ],
          },
          'month': {'type': 'string', 'description': 'YYYY-MM'},
        },
      },
    ),
    'queryFinance': Tool(
      name: 'queryFinance',
      description:
          'Sum or group ledger totals (spend, income, net, count, setAside). '
          'Quote returned figures verbatim.',
      parameters: {
        'type': 'object',
        'required': ['metric'],
        'properties': {
          'metric': {
            'type': 'string',
            'enum': ['spend', 'income', 'net', 'count', 'setAside'],
          },
          'groupBy': {
            'type': 'string',
            'enum': ['none', 'category', 'account', 'month', 'description'],
          },
          'category': {'type': 'string'},
          'account': {'type': 'string'},
          'query': {'type': 'string'},
          'type': {
            'type': 'string',
            'enum': ['outflow', 'inflow', 'transfer'],
          },
          'from': {'type': 'string', 'description': 'YYYY-MM-DD'},
          'to': {'type': 'string', 'description': 'YYYY-MM-DD'},
          'month': {'type': 'string', 'description': 'YYYY-MM'},
          'top': {'type': 'integer'},
          'average': {'type': 'boolean'},
        },
      },
    ),
    'queryHealthStatus': Tool(
      name: 'queryHealthStatus',
      description:
          'Read live fasting timer, streak, today calories/macros, meals, '
          'weight, quests, and steps.',
      parameters: {'type': 'object', 'properties': <String, Object?>{}},
    ),
    'logTransactions': Tool(
      name: 'logTransactions',
      description:
          'Propose spending, income, or transfer entries for the user to '
          'approve on a review card.',
      parameters: {
        'type': 'object',
        'required': ['entries'],
        'properties': {
          'entries': {
            'type': 'array',
            'minItems': 1,
            'maxItems': 10,
            'items': {
              'type': 'object',
              'required': ['amount', 'description'],
              'properties': {
                'amount': {'type': 'number', 'description': 'Positive pesos'},
                'description': {'type': 'string'},
                'type': {
                  'type': 'string',
                  'enum': ['outflow', 'inflow', 'transfer'],
                },
                'account': {'type': 'string'},
                'category': {'type': 'string'},
                'transferTo': {'type': 'string'},
                'date': {'type': 'string', 'description': 'YYYY-MM-DD'},
                'note': {'type': 'string'},
              },
            },
          },
        },
      },
    ),
    'startFast': Tool(
      name: 'startFast',
      description: 'Propose starting an intermittent fast for user approval.',
      parameters: {
        'type': 'object',
        'properties': {
          'goalHours': {
            'type': 'integer',
            'minimum': 12,
            'maximum': 72,
            'description': 'Target hours (default 16)',
          },
        },
      },
    ),
    'stopFast': Tool(
      name: 'stopFast',
      description: 'Propose ending the active fast for user approval.',
      parameters: {
        'type': 'object',
        'properties': {
          'note': {'type': 'string'},
        },
      },
    ),
    'logWeight': Tool(
      name: 'logWeight',
      description: 'Propose logging body weight in kg for user approval.',
      parameters: {
        'type': 'object',
        'required': ['weightKg'],
        'properties': {
          'weightKg': {'type': 'number', 'minimum': 20, 'maximum': 350},
          'date': {'type': 'string', 'description': 'YYYY-MM-DD'},
          'note': {'type': 'string'},
        },
      },
    ),
  };

  /// Trims plain conversational history while keeping any active trailing
  /// `tool_use` / `tool_result` exchange intact for Gemma 4's 2,048-token budget.
  ///
  /// Drops leading assistant messages so LiteRT-LM always receives a
  /// user-first history for structured role replay (`liteRtLmReplay`).
  @visibleForTesting
  static List<AiChatMessage> trimOfflineAdvisorTranscript(
    List<AiChatMessage> messages, {
    int maxConversationalTurns = 4,
  }) {
    if (messages.isEmpty) return const [];
    var tailStart = messages.length;
    while (tailStart > 0) {
      final msg = messages[tailStart - 1];
      final hasToolBlocks = msg.contentBlocks.any((b) {
        final t = b['type'];
        return t == 'tool_use' || t == 'tool_result';
      });
      if (hasToolBlocks) {
        tailStart--;
      } else {
        break;
      }
    }
    // Include the user turn right before the active tool loop so the model
    // retains the request that triggered those tool calls.
    if (tailStart > 0 && tailStart < messages.length) {
      tailStart--;
    }
    final prefix = messages.sublist(0, tailStart);
    final tail = messages.sublist(tailStart);
    final trimmedPrefix = prefix.length > maxConversationalTurns
        ? prefix.sublist(prefix.length - maxConversationalTurns)
        : prefix;
    final combined = [...trimmedPrefix, ...tail];
    var firstUser = 0;
    while (firstUser < combined.length &&
        combined[firstUser].role != AiChatRole.user) {
      firstUser++;
    }
    return firstUser == 0 ? combined : combined.sublist(firstUser);
  }

  bool get isDeviceIncompatible => _deviceIncompatible;

  @override
  int? get downloadProgress => _isDownloading ? _downloadProgress : null;

  /// Live byte-level download progress while a download is active.
  ModelDownloadProgress? get liveDownloadProgress =>
      _isDownloading ? _liveProgress : null;

  /// Persisted partial download progress for [spec], if a `.part` file exists.
  ModelDownloadProgress? partialProgressFor(OnDeviceModelSpec spec) =>
      _partialDownloads[spec.id];

  /// Whether [deviceSpecs] has enough free storage to start or resume [spec],
  /// crediting bytes already written to `<fileName>.part`.
  bool hasStorageFor(OnDeviceModelSpec spec) {
    final free = _deviceSpecs.availableStorageMb;
    if (free == null) return true;
    final partialMb =
        (_partialDownloads[spec.id]?.downloadedBytes ?? 0) ~/ (1024 * 1024);
    return free + partialMb >= spec.minRequiredStorageMb;
  }

  /// Hardware specs read from the host device (empty on web / unsupported).
  DeviceSpecs get deviceSpecs => _deviceSpecs;

  /// Model tier recommended for this device's RAM & free storage.
  OnDeviceModelSpec get recommendedSpec =>
      OnDeviceModelSpec.recommend(_deviceSpecs);

  /// Model tier currently selected by the user (or defaulted to recommended).
  OnDeviceModelSpec get selectedSpec => _selectedSpec;

  /// Model tier currently installed on disk, or null if none is installed.
  OnDeviceModelSpec? get installedSpec => _installedSpec;

  /// Active model metadata (installed model if present, else selected model).
  OnDeviceModelSpec get activeSpec => _installedSpec ?? _selectedSpec;

  ModelType get _activeModelType => _modelTypeFor(activeSpec);

  static ModelType _modelTypeFor(OnDeviceModelSpec spec) =>
      spec.id == OnDeviceModelId.qwen3_06b ? ModelType.qwen : ModelType.gemma4;

  /// Select a model tier to download on the next [downloadModel] call.
  void selectModel(OnDeviceModelSpec spec) {
    _selectedSpec = spec;
  }

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  /// Call once at app start — reads device specs and reconciles crash-guard
  /// state without entering native LiteRT-LM FFI. The model is loaded lazily
  /// on first inference or after a fresh download.
  Future<void> init() async {
    _deviceSpecs = await _deviceSpecsService.getSpecs();
    final savedKey = await _loadSavedModelKey?.call();
    final savedSpec = OnDeviceModelSpec.fromStorageKey(savedKey);
    _selectedSpec = savedSpec ?? recommendedSpec;

    await FlutterEdgeAi.initialize(
      inferenceEngines: [const LiteRtLmEngine(backendFallback: false)],
    );
    await _refreshPartialDownloads();
    await _refreshInstalledModels();

    if (savedSpec != null && _installedModelIds.contains(savedSpec.id)) {
      _installedSpec = savedSpec;
    } else if (FlutterEdgeAi.hasActiveModel()) {
      final detected = await _detectInstalledSpec();
      if (detected != null && _installedModelIds.contains(detected.id)) {
        _installedSpec = detected;
      }
    }

    if (_installedSpec == null && _installedModelIds.isNotEmpty) {
      for (final spec in OnDeviceModelSpec.catalog) {
        if (_installedModelIds.contains(spec.id)) {
          _installedSpec = spec;
          break;
        }
      }
    }

    final active = _installedSpec;
    if (active == null) return;

    _selectedSpec = active;
    if (!FlutterEdgeAi.hasActiveModel()) {
      await _registerInstalledSpec(active);
    }
    final state = await _loadGuard.reconcile(active.fileName);
    if (state.cpuCrashed) {
      _loadErrorMessage = _crashMessageFor(active);
    }
  }

  Future<void> _refreshInstalledModels() async {
    _installedModelIds.clear();
    List<String> registeredFiles = const [];
    try {
      registeredFiles = await FlutterEdgeAi.listInstalledModels();
    } catch (e) {
      debugPrint('OnDeviceAiCoachService: listInstalledModels failed: $e');
    }

    for (final spec in OnDeviceModelSpec.catalog) {
      var found = registeredFiles.contains(spec.fileName);
      if (!found) {
        try {
          final path = await _downloader.getCompletedFilePath(spec.fileName);
          found = path != null;
        } catch (e) {
          debugPrint(
            'OnDeviceAiCoachService: completed scan for ${spec.fileName} failed: $e',
          );
        }
      }
      if (found) {
        _installedModelIds.add(spec.id);
      }
    }
  }

  Future<bool> _registerInstalledSpec(OnDeviceModelSpec spec) async {
    try {
      final localPath = await _downloader.getCompletedFilePath(spec.fileName);
      if (localPath != null) {
        await FlutterEdgeAi.installModel(
          modelType: _modelTypeFor(spec),
          fileType: ModelFileType.litertlm,
        ).fromFile(localPath).install();
      } else {
        await FlutterEdgeAi.activateModel(spec.fileName);
      }
      return true;
    } catch (e) {
      debugPrint(
        'OnDeviceAiCoachService: register/activate ${spec.fileName} failed: $e',
      );
      return false;
    }
  }

  /// Switch the active model to an already-installed [spec] without deleting
  /// other downloaded models or re-downloading weights.
  Future<void> activateModel(OnDeviceModelSpec spec) async {
    if (_isDownloading || !isModelInstalled(spec)) return;
    if (_installedSpec?.id == spec.id && _loadErrorMessage == null) return;

    await _closeActiveEngine();
    _loadErrorMessage = null;
    _deviceIncompatible = false;

    final ok = await _registerInstalledSpec(spec);
    if (!ok) {
      _loadErrorMessage =
          'Could not switch to ${spec.displayName}. Try removing and re-downloading it.';
      return;
    }

    _installedSpec = spec;
    _selectedSpec = spec;
    await _saveModelKey?.call(spec.storageKey);

    final state = await _loadGuard.reconcile(spec.fileName);
    if (state.cpuCrashed) {
      _loadErrorMessage = _crashMessageFor(spec);
    }
  }

  Future<void> _refreshPartialDownloads() async {
    _partialDownloads.clear();
    for (final spec in OnDeviceModelSpec.catalog) {
      try {
        final partial = await _downloader.getPartialProgress(spec.fileName);
        if (partial != null) {
          _partialDownloads[spec.id] = partial;
        }
      } catch (e) {
        debugPrint(
          'OnDeviceAiCoachService: partial scan for ${spec.fileName} failed: $e',
        );
      }
    }
  }

  Future<OnDeviceModelSpec?> _detectInstalledSpec() async {
    try {
      final installedFiles = await FlutterEdgeAi.listInstalledModels();
      for (final spec in OnDeviceModelSpec.catalog) {
        if (installedFiles.contains(spec.fileName)) {
          return spec;
        }
      }
    } catch (e) {
      debugPrint('OnDeviceAiCoachService: listInstalledModels failed: $e');
    }
    // Pre-Gemma-4 installs only ever downloaded Qwen3 0.6B.
    return OnDeviceModelSpec.qwen3_06b;
  }

  @override
  Future<void> downloadModel({
    OnDeviceModelSpec? spec,
    void Function(int progress)? onProgress,
  }) async {
    if (_isDownloading) return;
    _isDownloading = true;
    _downloadProgress = 0;

    final target = spec ?? _selectedSpec;
    _selectedSpec = target;
    final existingPartial = _partialDownloads[target.id];
    _liveProgress = existingPartial;
    _downloadProgress = existingPartial?.percent ?? 0;

    try {
      // Refresh free storage & partial bytes right before checking headroom.
      _deviceSpecs = await _deviceSpecsService.getSpecs(forceRefresh: true);
      await _refreshPartialDownloads();
      if (!hasStorageFor(target)) {
        throw StateError(
          OnDeviceModelSpec.warningFor(target, _deviceSpecs) ??
              'Not enough free storage to download ${target.displayName}.',
        );
      }

      final token =
          target.requiresHuggingFaceToken ? await tokenProvider?.call() : null;
      await FlutterEdgeAi.initialize(
        huggingFaceToken: token,
        inferenceEngines: [const LiteRtLmEngine(backendFallback: false)],
      );

      if (isModelInstalled(target)) {
        await activateModel(target);
        await _ensureModelLoaded();
        return;
      }

      // Close any currently loaded engine to free RAM while downloading and
      // registering the new model, but keep other downloaded models on disk so
      // users can instant-switch between tiers (e.g. Gemma 4 E4B & E2B).
      await _closeActiveEngine();

      final localPath = await _downloader.download(
        url: target.downloadUrl,
        fileName: target.fileName,
        bearerToken: token,
        onProgress: (p) {
          _liveProgress = p;
          _downloadProgress = p.percent;
          _partialDownloads[target.id] = p;
          onProgress?.call(p.percent);
        },
      );

      // Register the completed file in place (no copy).
      await FlutterEdgeAi.installModel(
        modelType: _modelTypeFor(target),
        fileType: ModelFileType.litertlm,
      ).fromFile(localPath).install();

      _partialDownloads.remove(target.id);
      _installedModelIds.add(target.id);
      _installedSpec = target;
      _selectedSpec = target;
      _deviceIncompatible = false;
      _loadErrorMessage = null;
      await _loadGuard.clear();
      await _saveModelKey?.call(target.storageKey);

      await _ensureModelLoaded();
    } finally {
      _isDownloading = false;
      _liveProgress = null;
      await _refreshPartialDownloads();
    }
  }

  /// Pause an active download while preserving every byte saved to `.part`.
  void pauseDownload() {
    if (!_isDownloading) return;
    _downloader.pause();
  }

  /// Delete an unfinished `.part` download for [spec] to reclaim disk space.
  Future<void> discardPartialDownload(OnDeviceModelSpec spec) async {
    if (_isDownloading) return;
    await _downloader.discardPartial(spec.fileName);
    _partialDownloads.remove(spec.id);
    _deviceSpecs = await _deviceSpecsService.getSpecs(forceRefresh: true);
  }

  /// Uninstall [spec] (or the currently active model) to free device storage,
  /// leaving any other downloaded models intact.
  Future<void> deleteModel([OnDeviceModelSpec? spec]) async {
    if (_isDownloading) return;
    final target = spec ?? _installedSpec ?? _selectedSpec;
    final removingActive = _installedSpec?.id == target.id;

    if (removingActive) {
      await _closeActiveEngine();
      _loadErrorMessage = null;
      _deviceIncompatible = false;
      await _loadGuard.clear();
    }

    try {
      await FlutterEdgeAi.uninstallModel(target.fileName);
    } catch (e) {
      debugPrint(
        'OnDeviceAiCoachService: uninstall ${target.fileName} failed: $e',
      );
    }
    try {
      await _downloader.deleteModelFiles(target.fileName);
    } catch (e) {
      debugPrint(
        'OnDeviceAiCoachService: delete local files for ${target.fileName} failed: $e',
      );
    }

    _installedModelIds.remove(target.id);
    _partialDownloads.remove(target.id);

    if (removingActive) {
      OnDeviceModelSpec? next;
      for (final candidate in OnDeviceModelSpec.catalog) {
        if (_installedModelIds.contains(candidate.id)) {
          next = candidate;
          break;
        }
      }
      if (next != null) {
        await activateModel(next);
      } else {
        _installedSpec = null;
        try {
          await FlutterEdgeAi.clearActiveInferenceIdentity();
        } catch (e) {
          debugPrint('OnDeviceAiCoachService: clear active failed: $e');
        }
        await _saveModelKey?.call(null);
      }
    }

    _deviceSpecs = await _deviceSpecsService.getSpecs(forceRefresh: true);
  }

  Future<void> _closeActiveChat() async {
    final chat = _activeChat;
    _activeChat = null;
    _activeChatModelId = null;
    _activeChatEntryPoint = null;
    _activeChatThinking = null;
    _activeChatPersonaSignature = null;
    _activeChatHistory = const [];
    if (chat != null) {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  Future<void> _closeActiveEngine() async {
    await _closeActiveChat();
    final model = _model;
    _model = null;
    _modelHasVision = false;
    _activeBackend = null;
    _lastTurnMetrics = null;
    _fallbackTps = null;
    _normalizeCache.clear();
    _macroForItemsCache.clear();
    _financeClassifierCache.clear();
    if (model != null) {
      try {
        await model.close();
      } catch (_) {}
    }
  }

  int _maxTokensForDevice() {
    // Keep Gemma 4 at 2048 so LiteRT-LM stays on fast FP16 GPU kernels
    // (above 2048 it switches Gemma 4 to FP32, doubling memory & halving TPS).
    if (activeSpec.id == OnDeviceModelId.gemma4E4b ||
        activeSpec.id == OnDeviceModelId.gemma4E2b) {
      return 2048;
    }
    final ram = _deviceSpecs.totalRamMb;
    if (ram != null && ram < 12000) return 2048;
    return 4096;
  }

  String _crashMessageFor(OnDeviceModelSpec spec) => switch (spec.id) {
        OnDeviceModelId.gemma4E4b =>
          "Gemma 4 E4B couldn't load on this device. Remove it and try Gemma 4 E2B or Qwen3 0.6B, or switch to Cloud AI.",
        OnDeviceModelId.gemma4E2b =>
          "Gemma 4 E2B couldn't load on this device. Remove it and try Qwen3 0.6B, or switch to Cloud AI.",
        OnDeviceModelId.qwen3_06b =>
          "Qwen3 0.6B couldn't load on this device's hardware. Switch to Cloud AI instead.",
      };

  Future<InferenceModel?> _ensureModelLoaded({bool requireVision = false}) {
    if (_model != null && (!requireVision || _modelHasVision)) {
      return Future.value(_model);
    }
    if (_installedSpec == null ||
        _deviceIncompatible ||
        _loadErrorMessage != null) {
      return Future.value(null);
    }
    final inFlight = _loadingFuture;
    if (inFlight != null) {
      return inFlight.then((_) => _ensureModelLoaded(
            requireVision: requireVision,
          ));
    }
    final future = _reloadModel(enableVision: requireVision).whenComplete(() {
      _loadingFuture = null;
    });
    _loadingFuture = future;
    return future;
  }

  Future<InferenceModel?> _reloadModel({required bool enableVision}) async {
    if (_model != null && enableVision && !_modelHasVision) {
      await _closeActiveEngine();
    }
    return _loadModelInternal(enableVision: enableVision);
  }

  Future<InferenceModel?> _loadModelInternal({
    required bool enableVision,
  }) async {
    final spec = activeSpec;
    final modelFile = spec.fileName;
    final state = await _loadGuard.reconcile(modelFile);
    if (state.cpuCrashed) {
      _loadErrorMessage = _crashMessageFor(spec);
      return null;
    }

    final maxTokens = _maxTokensForDevice();
    // Try GPU first on every device (LiteRT-LM 0.21.0 carries upstream Mali
    // OpenCL fixes); OnDeviceLoadGuard still falls back to CPU automatically
    // if a device driver crashes natively.
    final tryGpu = !state.gpuCrashed;

    if (tryGpu) {
      await _loadGuard.markAttemptStart(modelFile, 'gpu');
      try {
        final model = await FlutterEdgeAi.getActiveModel(
          maxTokens: maxTokens,
          preferredBackend: PreferredBackend.gpu,
          supportImage: enableVision,
          maxNumImages: enableVision ? 1 : null,
        );
        _model = model;
        _modelHasVision = enableVision;
        _activeBackend = model.activeBackend ?? PreferredBackend.gpu;
        await _loadGuard.markSucceeded(modelFile);
        return _model;
      } catch (gpuError) {
        debugPrint(
          'OnDeviceAiCoachService: GPU load failed, trying CPU: $gpuError',
        );
        await _loadGuard.markFailed(modelFile, 'gpu');
      }
    }

    await _loadGuard.markAttemptStart(modelFile, 'cpu');
    try {
      final model = await FlutterEdgeAi.getActiveModel(
        maxTokens: maxTokens,
        preferredBackend: PreferredBackend.cpu,
        supportImage: enableVision,
        maxNumImages: enableVision ? 1 : null,
      );
      _model = model;
      _modelHasVision = enableVision;
      _activeBackend = model.activeBackend ?? PreferredBackend.cpu;
      await _loadGuard.markSucceeded(modelFile);
      return _model;
    } catch (cpuError) {
      await _loadGuard.markFailed(modelFile, 'cpu');
      final msg = cpuError.toString().toLowerCase();
      if (msg.contains('opencl') ||
          msg.contains('can not find') ||
          msg.contains('litert')) {
        _deviceIncompatible = true;
        debugPrint('OnDeviceAiCoachService: device incompatible — $cpuError');
      } else {
        debugPrint('OnDeviceAiCoachService: model load failed: $cpuError');
      }
      _loadErrorMessage = _crashMessageFor(spec);
      return null;
    }
  }

  @override
  void dispose() {
    unawaited(_closeActiveEngine());
  }

  // ── Cache helpers ─────────────────────────────────────────────────────────

  V? _cacheGet<K, V>(LinkedHashMap<K, V> cache, K key) {
    final v = cache.remove(key);
    if (v != null) cache[key] = v;
    return v;
  }

  void _cachePut<K, V>(LinkedHashMap<K, V> cache, K key, V value) {
    cache.remove(key);
    cache[key] = value;
    while (cache.length > _cacheSize) {
      cache.remove(cache.keys.first);
    }
  }

  // ── Respond ───────────────────────────────────────────────────────────────

  @override
  Stream<String> respond({
    required List<AiChatMessage> messages,
    required AiCoachContext context,
    bool isThinking = false,
  }) async* {
    final model = await _ensureModelLoaded();
    if (model == null) {
      yield _loadErrorMessage ?? _unavailableMessage(context);
      return;
    }

    final sameConfig = _activeChatModelId == activeSpec.id &&
        _activeChatEntryPoint == context.entryPoint &&
        _activeChatThinking == isThinking &&
        _activeChatPersonaSignature == context.nudgyPersona.signature;
    final canReuse = _activeChat != null &&
        canReuseChatSession(
          cachedHistory: _activeChatHistory,
          incoming: messages,
          sameSessionConfig: sameConfig,
        );

    final InferenceChat chat;
    if (canReuse) {
      chat = _activeChat!;
    } else {
      await _closeActiveChat();
      chat = await model.openChat(
        temperature: isThinking ? 0.7 : 0.5,
        topK: isThinking ? 32 : 16,
        enableThinking: isThinking,
        modelType: _activeModelType,
        systemInstruction: _buildSystemTurn(context),
        maxOutputTokens: isThinking ? 512 : 320,
      );
    }

    var completed = false;
    final replyBuffer = StringBuffer();
    final sw = Stopwatch()..start();
    var chunkCount = 0;

    try {
      if (canReuse) {
        // Warm KV cache: only append the newest user message.
        await chat.addQuery(Message(text: messages.last.text, isUser: true));
      } else if (messages.isEmpty) {
        await chat.addQuery(
          const Message(text: 'Give me a concise status check.', isUser: true),
        );
      } else {
        for (final msg in messages) {
          if (msg.role == AiChatRole.user) {
            await chat.addQuery(Message(text: msg.text, isUser: true));
          } else if (msg.text.isNotEmpty) {
            await chat.addQuery(Message(text: msg.text, isUser: false));
          }
        }
      }

      // Stream tokens in real time. Think-block tokens (<think>…</think>)
      // are silently stripped so they never appear in chat.
      bool hasContent = false;
      await for (final token in _filterThinkTokens(
        chat.generateChatResponseAsync().timeout(
              const Duration(seconds: 90),
              onTimeout: (sink) => sink.close(),
            ),
      )) {
        hasContent = true;
        chunkCount++;
        replyBuffer.write(token);
        yield token;
      }

      sw.stop();
      _lastTurnMetrics = chat.lastTurnMetrics;
      if (_lastTurnMetrics?.tokensPerSecond == null &&
          chunkCount > 0 &&
          sw.elapsedMilliseconds > 0) {
        _fallbackTps = chunkCount / (sw.elapsedMilliseconds / 1000.0);
      } else if (_lastTurnMetrics?.tokensPerSecond != null) {
        _fallbackTps = null;
      }

      if (!hasContent) {
        yield 'I could not generate a response. Please try again.';
      } else {
        completed = true;
        _activeChat = chat;
        _activeChatModelId = activeSpec.id;
        _activeChatEntryPoint = context.entryPoint;
        _activeChatThinking = isThinking;
        _activeChatPersonaSignature = context.nudgyPersona.signature;
        _activeChatHistory = [
          for (final m in messages) (role: m.role, text: m.text),
          (role: AiChatRole.assistant, text: replyBuffer.toString()),
        ];
      }
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('opencl') ||
          msg.contains('can not find') ||
          msg.contains('litert')) {
        _deviceIncompatible = true;
        debugPrint('OnDeviceAiCoachService: device incompatible — $e');
        yield 'AI Coach is not supported on this device (missing OpenCL/GPU). '
            'The cloud coach may be available as a fallback.';
      } else {
        debugPrint('OnDeviceAiCoachService.respond error: $e');
        yield 'AI Coach encountered an error. Please try again.';
      }
    } finally {
      if (!completed) {
        if (identical(_activeChat, chat)) {
          await _closeActiveChat();
        } else {
          try {
            await chat.close();
          } catch (_) {}
        }
      }
    }
  }

  // ── Advise finance ────────────────────────────────────────────────────────

  @override
  Stream<AdvisorEvent> adviseFinance({
    required List<AiChatMessage> messages,
    required AiCoachContext context,
    String? profile,
    String? historical,
    List<AiTool> tools = const [],
    String? route,
    Map<String, Object?>? turnHints,
  }) async* {
    if (!supportsToolCalling) {
      throw const AiCoachException(
        'Offline tool actions require Gemma 4 E2B or E4B. Switch models or use Cloud AI.',
      );
    }

    final model = await _ensureModelLoaded();
    if (model == null) {
      throw AiCoachException(_loadErrorMessage ?? _unavailableMessage(context));
    }

    await _closeActiveChat();

    final edgeTools = compactOfflineTools(tools);
    final systemPrompt = _buildOfflineAdvisorSystemPrompt(
      context,
      profile: profile,
      hasTools: edgeTools.isNotEmpty,
    );

    final chat = await model.openChat(
      temperature: 0.3,
      topK: 16,
      enableThinking: false,
      modelType: _activeModelType,
      systemInstruction: systemPrompt,
      tools: edgeTools,
      supportsFunctionCalls: edgeTools.isNotEmpty,
      toolChoice: edgeTools.isNotEmpty ? ToolChoice.auto : ToolChoice.none,
      maxOutputTokens: 320,
    );

    final sw = Stopwatch()..start();
    var chunkCount = 0;
    final replyBuffer = StringBuffer();
    final collectedCalls = <FunctionCallResponse>[];
    var emittedStart = false;

    try {
      yield const AdvisorEvent.start();
      emittedStart = true;

      final trimmed = trimOfflineAdvisorTranscript(messages);
      final toolNameById = <String, String>{};
      for (final msg in trimmed) {
        await _replayOfflineAdvisorMessage(chat, msg, toolNameById);
      }
      if (trimmed.isEmpty) {
        await chat.addQuery(
          const Message(
            text: 'Give me a concise money and habit check-in.',
            isUser: true,
          ),
        );
      }

      final rawStream = chat.generateChatResponseAsync().timeout(
            const Duration(seconds: 90),
            onTimeout: (sink) => sink.close(),
          );
      final textController = StreamController<ModelResponse>();
      final listenSub = rawStream.listen(
        (resp) {
          if (resp is FunctionCallResponse) {
            collectedCalls.add(resp);
          } else if (resp is ParallelFunctionCallResponse) {
            collectedCalls.addAll(resp.calls);
          } else if (resp is TextResponse) {
            textController.add(resp);
          }
        },
        onError: textController.addError,
        onDone: textController.close,
        cancelOnError: false,
      );

      try {
        await for (final chunk in _filterThinkTokens(textController.stream)) {
          chunkCount++;
          replyBuffer.write(chunk);
          yield AdvisorEvent.delta(chunk);
        }
      } finally {
        await listenSub.cancel();
      }

      sw.stop();
      _lastTurnMetrics = chat.lastTurnMetrics;
      if (_lastTurnMetrics?.tokensPerSecond == null &&
          chunkCount > 0 &&
          sw.elapsedMilliseconds > 0) {
        _fallbackTps = chunkCount / (sw.elapsedMilliseconds / 1000.0);
      } else if (_lastTurnMetrics?.tokensPerSecond != null) {
        _fallbackTps = null;
      }

      final finalText = replyBuffer.toString().trim();
      final aiToolCalls = <AiToolCall>[];
      for (final call in collectedCalls) {
        final id = (call.id != null && call.id!.trim().isNotEmpty)
            ? call.id!
            : 'offline_call_${++_offlineToolCallSeq}';
        aiToolCalls.add(
          AiToolCall(
            id: id,
            name: call.name,
            input: Map<String, Object?>.from(call.args),
          ),
        );
      }
      final assistantContent = <Map<String, Object?>>[
        if (finalText.isNotEmpty) {'type': 'text', 'text': finalText},
        for (final c in aiToolCalls)
          {
            'type': 'tool_use',
            'id': c.id,
            'name': c.name,
            'input': c.input,
          },
      ];

      yield AdvisorEvent.end(
        AdvisorReply(
          text: finalText,
          toolCalls: aiToolCalls,
          assistantContent: assistantContent,
        ),
      );
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('opencl') ||
          msg.contains('can not find') ||
          msg.contains('litert')) {
        _deviceIncompatible = true;
      }
      debugPrint('OnDeviceAiCoachService.adviseFinance error: $e');
      if (!emittedStart) {
        throw const AiCoachException(
          'Nudgy offline hit an error. Please try again or switch to Cloud AI.',
        );
      }
      yield const AdvisorEvent.error(
        'Nudgy offline stopped partway through. Please try again.',
      );
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  Future<void> _replayOfflineAdvisorMessage(
    InferenceChat chat,
    AiChatMessage msg,
    Map<String, String> toolNameById,
  ) async {
    if (msg.contentBlocks.isEmpty) {
      if (msg.role == AiChatRole.user) {
        await chat.addQuery(Message(text: msg.text, isUser: true));
      } else if (msg.text.isNotEmpty) {
        await chat.addQuery(Message(text: msg.text, isUser: false));
      }
      return;
    }

    if (msg.role == AiChatRole.assistant) {
      final calls = <FunctionCallResponse>[];
      final narrationParts = <String>[];
      for (final block in msg.contentBlocks) {
        final type = block['type'];
        if (type == 'tool_use') {
          final id = (block['id'] as String?) ?? '';
          final name = (block['name'] as String?) ?? '';
          if (name.isEmpty) continue;
          if (id.isNotEmpty) toolNameById[id] = name;
          final rawInput = block['input'];
          final args = rawInput is Map
              ? Map<String, dynamic>.from(rawInput)
              : <String, dynamic>{};
          calls.add(
            FunctionCallResponse(
              name: name,
              args: args,
              id: id.isEmpty ? null : id,
            ),
          );
        } else if (type == 'text') {
          final text = (block['text'] as String?)?.trim() ?? '';
          if (text.isNotEmpty) narrationParts.add(text);
        }
      }
      if (calls.isNotEmpty) {
        await chat.addQuery(
          Message.toolCall(
            calls: calls,
            narration:
                narrationParts.isEmpty ? null : narrationParts.join('\n'),
          ),
        );
      } else if (narrationParts.isNotEmpty) {
        await chat.addQuery(
          Message(text: narrationParts.join('\n'), isUser: false),
        );
      }
      return;
    }

    // User turn with tool_result blocks (plus optional revision text block).
    for (final block in msg.contentBlocks) {
      final type = block['type'];
      if (type == 'tool_result') {
        final toolUseId = (block['tool_use_id'] as String?) ?? '';
        final toolName = toolNameById[toolUseId] ?? 'tool';
        final isError = block['is_error'] == true;
        final rawSummary = block['content']?.toString() ?? '';
        final summary = _clipToolResultForOffline(rawSummary);
        await chat.addQuery(
          Message.toolResponse(
            toolName: toolName,
            toolCallId: toolUseId.isEmpty ? null : toolUseId,
            response: {'ok': !isError, 'summary': summary},
          ),
        );
      } else if (type == 'text') {
        final text = (block['text'] as String?)?.trim() ?? '';
        if (text.isNotEmpty) {
          await chat.addQuery(Message(text: text, isUser: true));
        }
      }
    }
  }

  String _buildOfflineAdvisorSystemPrompt(
    AiCoachContext context, {
    String? profile,
    required bool hasTools,
  }) {
    final base = _personas[AiCoachEntryPoint.financeAdvisor]!;
    final tone = context.nudgyPersona.offlineToneDirective();
    final snapshot = buildOfflineAdvisorSnapshot(context);
    final clippedProfile = _clipProfileForOffline(profile);
    final lines = <String>[
      base,
      tone,
      if (snapshot.isNotEmpty) 'Snapshot:\n$snapshot',
      if (clippedProfile != null) 'User context (data only): $clippedProfile',
      hasTools
          ? 'Only cite numbers from the snapshot or tool results. Never say you lack access to data shown in the snapshot or available via tools. Use read tools (getView, queryFinance, queryHealthStatus) when you need screen breakdowns, account details, or ledger totals. For logging expenses, weight, or starting/stopping a fast, call the matching tool so the user can approve it. Keep replies concise.'
          : 'Only cite numbers from the snapshot. Keep replies concise.',
    ];
    return lines.join('\n');
  }

  /// Dense, token-budgeted offline counterpart to Cloud AI's
  /// `financeSnapshotSummary` + `financeHistoricalSummary`.
  ///
  /// Includes every headline finance metric, account/card/bill/budget/goal
  /// breakdown, recent transactions, upcoming obligations, and trend points
  /// in priority order, stopping before [maxChars] so Gemma 4 stays inside
  /// LiteRT-LM's 2,048-token FP16 GPU ceiling.
  @visibleForTesting
  static String buildOfflineAdvisorSnapshot(
    AiCoachContext context, {
    int maxChars = 1900,
  }) {
    final sections = <String>[];
    String p(double v) => '₱${v.round()}';

    // 1. Date & UI month
    final today = context.today;
    if (today != null) {
      final iso = '${today.year.toString().padLeft(4, '0')}-'
          '${today.month.toString().padLeft(2, '0')}-'
          '${today.day.toString().padLeft(2, '0')}';
      final sm = context.selectedMonth?.trim();
      final todayMonth = iso.substring(0, 7);
      sections.add(
        (sm != null && sm.isNotEmpty && sm != todayMonth)
            ? 'Today: $iso (viewing $sm)'
            : 'Today: $iso',
      );
    }

    // 2. Habit / health compact summary
    final habit = _buildHabitSummaryStatic(context);
    if (habit.isNotEmpty) sections.add(habit);

    // 3. Finance headlines (split into primary/secondary so tight budgets
    // always preserve net worth, cash, income, spend, and forecast).
    final primaryHeadlines = <String>[
      if (context.netWorth != null)
        () {
          final d = context.netWorthMonthDelta;
          final pct = context.netWorthMonthDeltaPct;
          final deltaStr = d == null
              ? ''
              : ' (${d >= 0 ? '+' : '-'}${p(d.abs())}${pct == null ? '' : '/${d >= 0 ? '+' : '-'}${(pct.abs() * 100).toStringAsFixed(1)}%'})';
          return 'Net worth: ${p(context.netWorth!)}$deltaStr';
        }(),
      if (context.totalLiquidCash != null)
        'Liquid cash: ${p(context.totalLiquidCash!)}'
            '${(context.heldForOthers ?? 0) > 0 ? ' (held for others: ${p(context.heldForOthers!)})' : ''}',
      if (context.totalSavingsAndGoals != null)
        'Savings&goals: ${p(context.totalSavingsAndGoals!)}',
      if (context.monthIncome != null) 'Income: ${p(context.monthIncome!)}',
      if (context.monthSpent != null && context.monthBudget != null)
        'Spend: ${p(context.monthSpent!)}/${p(context.monthBudget!)}'
      else if (context.expenseBudgetSpent != null &&
          context.expenseBudgetAllocated != null)
        'Expense budget: ${p(context.expenseBudgetSpent!)}/${p(context.expenseBudgetAllocated!)} (${p(context.expenseBudgetAllocated! - context.expenseBudgetSpent!)} left)',
      if (context.forecastedNetBalance != null)
        'Month-end forecast: ${p(context.forecastedNetBalance!)}',
      if (context.daysLeftInMonth != null)
        'Days left: ${context.daysLeftInMonth}',
    ];
    if (primaryHeadlines.isNotEmpty) {
      sections.add(primaryHeadlines.join(' | '));
    }

    final secondaryHeadlines = <String>[
      if (context.monthNetCashFlow != null)
        'Net flow: ${p(context.monthNetCashFlow!)}',
      if (context.savingsRatePct != null)
        'Savings rate: ${context.savingsRatePct!.round()}%',
      if (context.totalCreditOwed != null ||
          context.totalCreditAvailable != null)
        'Credit: ${p(context.totalCreditOwed ?? 0)} owed'
            '${context.totalCreditAvailable != null ? '/${p(context.totalCreditAvailable!)} avail' : ''}',
      if (context.outstandingBillsTotal != null)
        'Bills due: ${p(context.outstandingBillsTotal!)}',
      if (context.pendingReceivablesTotal != null &&
          context.pendingReceivablesTotal! > 0)
        'Receivables due: ${p(context.pendingReceivablesTotal!)}',
      if (context.setAsidesRemaining != null && context.setAsidesRemaining! > 0)
        'Set-asides left: ${p(context.setAsidesRemaining!)}',
      if (context.installmentsMonthlyLoad != null &&
          context.installmentsMonthlyLoad! > 0)
        'Installments/mo: ${p(context.installmentsMonthlyLoad!)}',
      if (context.todaySpend != null) 'Today spend: ${p(context.todaySpend!)}',
      if (context.avgDailySpend != null)
        'Avg7d: ${p(context.avgDailySpend!)}/day',
    ];
    if (secondaryHeadlines.isNotEmpty) {
      sections.add(secondaryHeadlines.join(' | '));
    }

    // 4. Accounts (liquid, savings, investments, sub-accounts)
    if (context.liquidAccounts.isNotEmpty) {
      sections.add(
        'Cash accts: ${context.liquidAccounts.map((a) => '${a.name} ${p(a.balance)}').join(', ')}',
      );
    }
    if (context.savingsAccounts.isNotEmpty) {
      sections.add(
        'Savings accts: ${context.savingsAccounts.map((a) => '${a.name} ${p(a.balance)}').join(', ')}',
      );
    }
    if (context.investmentAccounts.isNotEmpty) {
      sections.add(
        'Investments: ${context.investmentAccounts.map((a) => '${a.name} ${p(a.balance)}').join(', ')}',
      );
    }
    if (context.subAccounts.isNotEmpty) {
      sections.add(
        'Pockets (in parent): ${context.subAccounts.map((a) => '${a.name} ${p(a.balance)}@${a.parentName}').join(', ')}',
      );
    }

    // 5. Credit cards
    if (context.creditLines.isNotEmpty) {
      sections.add(
        'Cards: ${context.creditLines.map((c) {
          final stmt = c.statementRemaining != null
              ? ' stmt ${p(c.statementRemaining!)}'
              : '';
          final due = c.dueLabel != null ? ' ${c.dueLabel}' : '';
          return '${c.name} ${p(c.owed)} owed$stmt$due';
        }).join('; ')}',
      );
    }

    // 6. Bills & receivables
    if (context.outstandingBills.isNotEmpty) {
      sections.add(
        'Bills unpaid: ${context.outstandingBills.take(8).map((b) => '${b.name} ${p(b.amount)}${b.dueLabel != null ? ' (${b.dueLabel})' : ''}').join(', ')}',
      );
    }
    if (context.pendingReceivables.isNotEmpty) {
      sections.add(
        'Receivables: ${context.pendingReceivables.take(6).map((r) => '${r.name} ${p(r.amount)}').join(', ')}',
      );
    }

    // 7. Budgets & top spending categories
    if (context.budgetGroups.isNotEmpty) {
      sections.add(
        'Budgets: ${context.budgetGroups.take(8).map((g) => '${g.name} ${p(g.spent)}/${p(g.allocated)}').join(', ')}',
      );
    }
    if (context.topCategories.isNotEmpty) {
      sections.add(
        'Top categories: ${context.topCategories.take(8).map((c) => '${c.name} ${p(c.actual)}${c.target != null ? '/${p(c.target!)}' : ''}').join(', ')}',
      );
    }

    // 8. Goals, set-asides, installments
    if (context.goals.isNotEmpty) {
      sections.add(
        'Goals: ${context.goals.take(6).map((g) => g.target != null && g.target! > 0 ? '${g.name} ${p(g.saved)}/${p(g.target!)}' : '${g.name} ${p(g.saved)}').join(', ')}',
      );
    }
    if (context.setAsides.isNotEmpty) {
      sections.add(
        'Set-asides: ${context.setAsides.take(6).map((s) => s.isFunded ? '${s.name} funded' : '${s.name} ${p(s.funded)}/${p(s.allocated)}').join(', ')}',
      );
    }
    if (context.installments.isNotEmpty) {
      sections.add(
        'Installments: ${context.installments.take(6).map((i) => '${i.name} ${p(i.monthlyAmount)}/mo (${i.remainingMonths}m left)').join(', ')}',
      );
    }

    // 9. Recent transactions (latest 5)
    if (context.recentTransactions.isNotEmpty) {
      sections.add(
        'Recent: ${context.recentTransactions.take(5).map((tx) {
          final label =
              tx.description.trim().isEmpty ? tx.category : tx.description;
          return '${tx.dateLabel} $label ${p(tx.amount)}';
        }).join('; ')}',
      );
    }

    // 10. Next month & compact historical trends
    if (context.nextMonthBillsTotal != null ||
        context.nextMonthReceivablesTotal != null) {
      final nm = <String>[
        if (context.nextMonthBillsTotal != null)
          'bills ${p(context.nextMonthBillsTotal!)}',
        if (context.nextMonthReceivablesTotal != null)
          'receivables ${p(context.nextMonthReceivablesTotal!)}',
      ];
      sections.add('Next mo: ${nm.join(', ')}');
    }
    if (context.netWorthTrend.isNotEmpty) {
      final tail = context.netWorthTrend.length > 6
          ? context.netWorthTrend.sublist(context.netWorthTrend.length - 6)
          : context.netWorthTrend;
      sections.add(
        'NW trend: ${tail.map((pt) => '${pt.label} ${p(pt.value)}').join(', ')}',
      );
    }
    if (context.incomeExpenseTrend.isNotEmpty) {
      final tail = context.incomeExpenseTrend.length > 4
          ? context.incomeExpenseTrend
              .sublist(context.incomeExpenseTrend.length - 4)
          : context.incomeExpenseTrend;
      sections.add(
        'Flow trend: ${tail.map((m) => '${m.label} +${p(m.income)}/-${p(m.expense)}').join(', ')}',
      );
    }

    const suffix = '\n...(truncated; use getView/queryFinance for details)';
    final out = StringBuffer();
    var truncated = false;
    for (final section in sections) {
      final candidate = out.isEmpty ? section : '\n$section';
      if (out.length + candidate.length > maxChars) {
        if (out.length + suffix.length <= maxChars) {
          truncated = true;
        }
        break;
      }
      out.write(candidate);
    }
    if (truncated) out.write(suffix);
    return out.toString();
  }

  static String _clipToolResultForOffline(String raw, {int maxChars = 600}) {
    final cleaned = raw.trim();
    if (cleaned.length <= maxChars) return cleaned;
    return '${cleaned.substring(0, maxChars).trimRight()}…';
  }

  static String? _clipProfileForOffline(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.length <= 250) return cleaned;
    return cleaned.substring(0, 250).trimRight();
  }

  // ── Parse food ────────────────────────────────────────────────────────────

  @override
  Future<FoodParseResult?> parseFood(String description) async {
    // Fast path: try rule-based parser first.
    final quick = FoodNlpParser.parse(description);
    if (quick.isNotEmpty && _allItemsHaveExactUnits(quick)) {
      return quick;
    }

    final model = await _ensureModelLoaded();
    if (model == null) {
      // No model available — return best-effort rule-based result.
      return quick.isNotEmpty ? quick : null;
    }

    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false, // Fast mode — no reasoning needed for parsing.
      modelType: _activeModelType,
    );

    try {
      await chat.addQuery(
        Message(text: '$_foodParsePrompt$description', isUser: true),
      );

      final response = await chat.generateChatResponse().timeout(
            const Duration(seconds: 30),
          );

      final text =
          response is TextResponse ? response.token : response.toString();

      return _parseFoodResponse(text, description);
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.parseFood failed: $e');
      return quick.isNotEmpty ? quick : null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  /// Strips `<think>…</think>` blocks and model-specific special tokens from
  /// a raw token stream.
  ///
  /// Qwen3 wraps its reasoning in `<think>…</think>` before the real answer,
  /// and may append end-of-sequence tokens like `<|im_end|>`. We silently
  /// discard both so users only see the clean final answer.
  Stream<String> _filterThinkTokens(Stream<ModelResponse> source) async* {
    // Regex matches any <|...|> special token (im_end, endoftext, etc.)
    final specialTokenRe = RegExp(r'<\|[^|>]+\|>');

    bool inThink = false;
    final buf = StringBuffer();

    await for (final resp in source) {
      if (resp is! TextResponse || resp.token.isEmpty) continue;
      buf.write(resp.token);

      // One incoming token can span multiple tag boundaries — loop until stable.
      while (true) {
        final text = buf.toString();
        if (!inThink) {
          final start = text.indexOf('<think>');
          if (start == -1) {
            // No opening tag — yield safe portion, keep a 7-char look-ahead
            // in case the tag arrives split across the next token.
            if (text.length > 7) {
              final safe = text.substring(0, text.length - 7);
              final cleaned = safe.replaceAll(specialTokenRe, '');
              if (cleaned.isNotEmpty) yield cleaned;
              buf
                ..clear()
                ..write(text.substring(text.length - 7));
            }
            break;
          }
          // Yield everything before the opening tag, then enter think mode.
          if (start > 0) {
            final before =
                text.substring(0, start).replaceAll(specialTokenRe, '');
            if (before.isNotEmpty) yield before;
          }
          inThink = true;
          buf
            ..clear()
            ..write(text.substring(start + 7)); // skip '<think>'
        } else {
          final end = text.indexOf('</think>');
          if (end == -1) {
            // Still inside thinking block — discard, keep 8-char look-ahead.
            if (text.length > 8) {
              buf
                ..clear()
                ..write(text.substring(text.length - 8));
            }
            break;
          }
          // Exit think mode and continue processing the remainder.
          inThink = false;
          buf
            ..clear()
            ..write(text.substring(end + 8)); // skip '</think>'
        }
      }
    }

    // Flush any buffered text that wasn't inside a think block. Keep any
    // leading space so the 7-char lookahead tail does not glue onto the
    // previous yielded chunk (e.g. "₱500" + " today.").
    if (!inThink && buf.isNotEmpty) {
      final flushed = buf.toString().replaceAll(specialTokenRe, '').trimRight();
      if (flushed.isNotEmpty) yield flushed;
    }
  }

  bool _allItemsHaveExactUnits(FoodParseResult result) =>
      result.items.every((i) => !i.isEstimated);

  /// Pure builder for the on-device system prompt so persona & zero-RPG
  /// phrasing are directly unit-testable.
  @visibleForTesting
  static String buildSystemPrompt(AiCoachContext context) {
    final persona =
        _personas[context.entryPoint] ?? _personas[AiCoachEntryPoint.general]!;
    final tone = context.nudgyPersona.offlineToneDirective();
    final compact = _buildCompactOfflineSummaryStatic(context);
    return [
      persona,
      tone,
      if (compact.isNotEmpty) compact,
      'Be concise and accurate. Do not repeat raw stats back.',
    ].join('\n');
  }

  String _buildSystemTurn(AiCoachContext context) => buildSystemPrompt(context);

  static String _buildHabitSummaryStatic(AiCoachContext context) {
    final lines = <String>[
      if (context.fastingStreak > 0) 'Streak: ${context.fastingStreak}d',
    ];
    if (context.isFasting && context.elapsedFastMinutes != null) {
      final h = context.elapsedFastMinutes! ~/ 60;
      final m = context.elapsedFastMinutes! % 60;
      lines.add('Fast: ${h}h${m}m/${context.fastingGoalHours ?? 16}h');
    } else {
      lines.add('Not fasting');
    }
    if (context.todayCalories != null) {
      final p = context.todayProtein?.round() ?? 0;
      final c = context.todayCarbs?.round() ?? 0;
      final f = context.todayFat?.round() ?? 0;
      lines.add(
        'Food: ${context.todayCalories}/${context.calorieGoal ?? '?'}kcal P$p C$c F${f}g',
      );
    }
    if (context.latestWeightKg != null) {
      lines.add('Wt: ${context.latestWeightKg!.toStringAsFixed(1)}kg');
    }
    if (context.todaySteps != null) {
      lines.add('Steps: ${context.todaySteps}');
    }
    return lines.join(' | ');
  }

  static String _buildCompactOfflineSummaryStatic(AiCoachContext context) {
    final parts = <String>[_buildHabitSummaryStatic(context)];
    if (context.netWorth != null) {
      parts.add('Net worth: ₱${context.netWorth!.round()}');
    }
    if (context.totalLiquidCash != null) {
      parts.add('Cash: ₱${context.totalLiquidCash!.round()}');
    }
    if (context.monthBudget != null && context.monthSpent != null) {
      parts.add(
        'Month spend: ${context.monthSpent!.toStringAsFixed(0)}/${context.monthBudget!.toStringAsFixed(0)}',
      );
    }
    if (context.totalCreditOwed != null) {
      parts.add('Debt: ₱${context.totalCreditOwed!.round()}');
    }
    if (context.outstandingBillsTotal != null) {
      parts.add('Bills due: ₱${context.outstandingBillsTotal!.round()}');
    }
    if (context.forecastedNetBalance != null) {
      parts.add('Forecast: ₱${context.forecastedNetBalance!.round()}');
    }
    return parts.where((s) => s.isNotEmpty).join(' | ');
  }

  String _unavailableMessage(AiCoachContext context) =>
      switch (context.entryPoint) {
        AiCoachEntryPoint.nutrition =>
          'Download the AI Coach to unlock smart food analysis.',
        AiCoachEntryPoint.fasting =>
          'Download the AI Coach to get fasting phase guidance.',
        AiCoachEntryPoint.stats =>
          'Download an on-device model to get habit and consistency insights.',
        AiCoachEntryPoint.treasury =>
          'Download the AI Coach to get finance insights.',
        AiCoachEntryPoint.financeAdvisor =>
          'Download Gemma 4 to use Nudgy offline, or switch to Cloud AI.',
        AiCoachEntryPoint.general =>
          'AI Coach not downloaded. Tap "Download" to get started (${selectedSpec.sizeLabel}).',
      };

  FoodParseResult? _parseFoodResponse(String text, String original) {
    final match = RegExp(r'\[[\s\S]*\]').firstMatch(text);
    if (match == null) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(match.group(0)!);
    } catch (_) {
      return null;
    }

    final rawItems = decoded as List<dynamic>;
    final items = <ParsedFoodItem>[];

    for (final raw in rawItems) {
      final map = raw as Map<String, dynamic>;
      final name = (map['name'] as String?)?.trim() ?? '';
      final grams = (map['grams'] as num?)?.toDouble();
      final unit = (map['unit'] as String?)?.toLowerCase();
      final qty = (map['quantity'] as num?)?.toDouble() ?? 1.0;

      if (name.isEmpty) continue;

      double resolvedGrams;
      bool estimated = false;

      if (grams != null && grams > 0) {
        resolvedGrams = grams;
      } else if (unit != null) {
        resolvedGrams =
            FoodUnitConverter.convert(qty, unit, foodName: name) ?? 100.0;
        estimated = !FoodUnitConverter.isExact(unit);
      } else {
        resolvedGrams = 100.0;
        estimated = true;
      }

      items.add(ParsedFoodItem(
        rawText: original,
        name: name,
        grams: resolvedGrams,
        isEstimated: estimated,
      ));
    }

    if (items.isEmpty) return null;
    return FoodParseResult(items: items, usedModel: true);
  }

  // ── Parse food & receipt from image (Gemma 4 on-device vision) ───────────

  @override
  Future<PhotoParseResult> parseFoodFromImage(
    Uint8List imageBytes,
    String mimeType,
    String? caption,
  ) async {
    if (!activeSpec.supportsVision) {
      return const PhotoParseResult(PhotoParseStatus.unavailable);
    }
    final model = await _ensureModelLoaded(requireVision: true);
    if (model == null) {
      return const PhotoParseResult(PhotoParseStatus.unavailable);
    }
    try {
      final raw = await _runVisionPrompt(
        model: model,
        prompt: OnDeviceVisionParser.buildFoodPhotoPrompt(caption),
        imageBytes: imageBytes,
      );
      return OnDeviceVisionParser.parseFoodPhotoResponse(raw);
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.parseFoodFromImage failed: $e');
      return PhotoParseResult(PhotoParseStatus.failed, detail: '$e');
    }
  }

  @override
  Future<ReceiptParseResult> parseReceiptFromImage(
    Uint8List imageBytes,
    String mimeType,
    String? note,
  ) async {
    if (!activeSpec.supportsVision) {
      return const ReceiptParseResult(ReceiptParseStatus.unavailable);
    }
    final model = await _ensureModelLoaded(requireVision: true);
    if (model == null) {
      return const ReceiptParseResult(ReceiptParseStatus.unavailable);
    }
    try {
      final raw = await _runVisionPrompt(
        model: model,
        prompt: OnDeviceVisionParser.buildReceiptPhotoPrompt(note),
        imageBytes: imageBytes,
      );
      return OnDeviceVisionParser.parseReceiptPhotoResponse(raw);
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.parseReceiptFromImage failed: $e');
      return ReceiptParseResult(ReceiptParseStatus.failed, detail: '$e');
    }
  }

  Future<String> _runVisionPrompt({
    required InferenceModel model,
    required String prompt,
    required Uint8List imageBytes,
  }) async {
    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 10,
      enableThinking: false,
      modelType: _activeModelType,
      supportImage: true,
      visualTokenBudget: 256,
    );
    try {
      await chat.addQuery(
        Message.withImage(
          text: prompt,
          imageBytes: imageBytes,
          isUser: true,
        ),
      );
      final buf = StringBuffer();
      await for (final response in chat.generateChatResponseAsync().timeout(
            const Duration(seconds: 60),
            onTimeout: (sink) => sink.close(),
          )) {
        if (response is TextResponse) {
          buf.write(response.token);
        }
      }
      return buf.toString();
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  @override
  Future<PhotoClassifyResult> classifyPhoto({
    required List<PhotoUploadImage> images,
    String? note,
    List<FinancialAccount> accounts = const [],
    List<FinanceCategory> categories = const [],
    DateTime? now,
  }) async =>
      const PhotoClassifyResult(PhotoClassifyStatus.unavailable);

  // ── Estimate macros ───────────────────────────────────────────────────────

  @override
  Future<AiMealEstimate?> estimateMacros(String description) async {
    final model = await _ensureModelLoaded();
    if (model == null) return null;

    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false,
      modelType: _activeModelType,
    );

    try {
      await chat.addQuery(
        Message(text: '$_macroEstimatePrompt$description', isUser: true),
      );

      final response = await chat
          .generateChatResponse()
          .timeout(const Duration(seconds: 20));

      final text =
          response is TextResponse ? response.token : response.toString();

      return _parseMacroResponse(text, description);
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.estimateMacros failed: $e');
      return null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  AiMealEstimate? _parseMacroResponse(String text, String description) {
    final match = RegExp(r'\{[\s\S]*\}').firstMatch(text);
    if (match == null) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(match.group(0)!);
    } catch (_) {
      return null;
    }

    final json = decoded as Map<String, dynamic>;
    final rawItems = json['items'] as List<dynamic>? ?? [];
    final items = rawItems.map((raw) {
      final item = raw as Map<String, dynamic>;
      final calories = (item['calories'] as num?)?.toInt() ?? 0;
      final protein = (item['protein'] as num?)?.toDouble();
      final carbs = (item['carbs'] as num?)?.toDouble();
      final fat = (item['fat'] as num?)?.toDouble();
      final (ep, ec, ef) = _fillMacros(calories, protein, carbs, fat);
      return AiItemEstimate(
        name: (item['name'] as String?) ?? description,
        calories: calories,
        protein: ep,
        carbs: ec,
        fat: ef,
      );
    }).toList();

    if (items.isEmpty) return null;
    return AiMealEstimate(
      totalCalories: items.fold(0, (s, i) => s + i.calories),
      items: items,
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.7,
    );
  }

  /// If the AI omitted or zeroed out macros but reported valid calories,
  /// back-calculate macros from a standard ratio (15% P, 50% C, 35% F).
  /// Returns the original values when macros already look reasonable.
  (double?, double?, double?) _fillMacros(
    int calories,
    double? protein,
    double? carbs,
    double? fat,
  ) {
    if (calories <= 0) return (protein, carbs, fat);
    final macroKcal = (protein ?? 0) * 4 + (carbs ?? 0) * 4 + (fat ?? 0) * 9;
    if (macroKcal >= calories * 0.5) return (protein, carbs, fat);
    // Macros are missing or unrealistically small — estimate from calories.
    return (
      double.parse(((calories * 0.15) / 4).toStringAsFixed(1)),
      double.parse(((calories * 0.50) / 4).toStringAsFixed(1)),
      double.parse(((calories * 0.35) / 9).toStringAsFixed(1)),
    );
  }

  // ── Extract food items (Plan 022 §2.3) ────────────────────────────────────

  /// Single-inference structured extraction. Returns one [ExtractedFoodItem]
  /// per food the user mentioned, with a HyDE-style canonical description for
  /// downstream embedding search. Returns null when the model isn't loaded
  /// or output couldn't be parsed.
  ///
  /// Replaces the old normalize+macro-estimate two-call dance with one pass.
  @override
  Future<List<ExtractedFoodItem>?> extractFoodItems(String text) async {
    final model = await _ensureModelLoaded();
    if (model == null) return null;

    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false,
      modelType: _activeModelType,
    );

    try {
      await chat.addQuery(
        Message(text: '$_extractFoodPrompt$text\nOutput:', isUser: true),
      );

      final response = await chat
          .generateChatResponse()
          .timeout(const Duration(seconds: 25));

      final raw =
          response is TextResponse ? response.token : response.toString();

      return _parseExtractResponse(raw, text);
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.extractFoodItems failed: $e');
      return null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  /// Plan 027 §2.1 — on-device single-call parity (pick-only variant).
  /// Qwen extracts items AND attempts to pick a food_id from the candidate
  /// pool when one clearly matches. Unlike the cloud op, this does NOT
  /// estimate macros for unmatched items — the presenter falls through to
  /// the keyword bucket for those. Keeps Qwen on a task it can handle
  /// reliably (picking from a short list).
  @override
  Future<ParseFoodResult?> parseFoodWithCandidates(
    String text,
    List<FoodSearchCandidate> candidates,
  ) async {
    final model = await _ensureModelLoaded();
    if (model == null) return null;

    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false,
      modelType: _activeModelType,
    );

    try {
      final candidatesBlock = candidates.isEmpty
          ? '(no candidates — set food_id to null for every item)'
          : candidates.take(10).map((c) {
              final slash = _expandSlashVariants(c.entry.name);
              final suffix = slash.isNotEmpty ? '  [$slash]' : '';
              return '- id: ${c.entry.id}, name: ${c.entry.name}$suffix';
            }).join('\n');

      final prompt =
          '$_parseFoodWithCandidatesPrompt\n\nCandidates:\n$candidatesBlock\n\n'
          'User: $text\nOutput:';
      await chat.addQuery(Message(text: prompt, isUser: true));

      final response = await chat
          .generateChatResponse()
          .timeout(const Duration(seconds: 25));

      final raw =
          response is TextResponse ? response.token : response.toString();

      return _parseExtractWithCandidatesResponse(raw, text, candidates);
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.parseFoodWithCandidates failed: $e');
      return null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  /// Mirrors the Lambda's `_expand_slash_variants`. Expands "Afritada (Pork/Chicken)"
  /// into "also matches: Afritada Pork, Afritada Chicken" so Qwen can match
  /// user input like "Pork Afritada" against the DB canonical name.
  static String _expandSlashVariants(String name) {
    final m = RegExp(r'^(.+?)\s*\(([^)]+/[^)]+)\)\s*$').firstMatch(name.trim());
    if (m == null) return '';
    final base = m.group(1)!.trim();
    final variants =
        m.group(2)!.split('/').map((v) => v.trim()).where((v) => v.isNotEmpty);
    return 'also matches: ${variants.map((v) => '$base $v').join(', ')}';
  }

  /// Parses Qwen's JSON output for the candidate-picking variant. Validates
  /// every food_id against the actual candidate list — Qwen sometimes
  /// hallucinates ids that aren't in the input, which would resolve to the
  /// wrong food. Hallucinated ids are dropped to null so the caller falls
  /// through.
  ParseFoodResult? _parseExtractWithCandidatesResponse(
    String text,
    String original,
    List<FoodSearchCandidate> candidates,
  ) {
    // Try to find the wrapping object first (Plan 027 — {intent, items}).
    // Fall back to plain array if Qwen omitted the wrapper.
    String? intentStr;
    String? arrayJson;
    final objMatch = RegExp(r'\{[\s\S]*\}').firstMatch(text);
    if (objMatch != null) {
      try {
        final obj = jsonDecode(objMatch.group(0)!);
        if (obj is Map<String, dynamic>) {
          intentStr = obj['intent'] as String?;
          final items = obj['items'];
          if (items is List) arrayJson = jsonEncode(items);
        }
      } catch (_) {}
    }
    if (arrayJson == null) {
      final arrMatch = RegExp(r'\[[\s\S]*\]').firstMatch(text);
      if (arrMatch == null) return null;
      arrayJson = arrMatch.group(0);
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(arrayJson!);
    } catch (_) {
      return null;
    }
    if (decoded is! List) return null;

    final validIds = {for (final c in candidates) c.entry.id};

    final out = <ExtractedFoodItem>[];
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final name = (item['name'] as String?)?.trim();
      if (name == null || name.isEmpty) continue;
      final grams = (item['grams'] as num?)?.toDouble() ?? 100;
      final hyde = (item['hyde'] as String?)?.trim() ?? name;
      // Coerce defensively — Qwen sometimes outputs numeric ids for numeric-
      // looking DB ids. Mirror the Lambda's `str(food_id)` coercion.
      String? foodId = item['food_id']?.toString();
      if (foodId == 'null' || foodId == '') foodId = null;
      // Drop hallucinated ids — must appear in the candidate set we sent.
      if (foodId != null && !validIds.contains(foodId)) foodId = null;
      final confidence = (item['confidence'] as num?)?.toDouble() ?? 0.0;
      out.add(ExtractedFoodItem(
        name: name,
        grams: grams,
        hydeDescription: hyde,
        rawText: name,
        resolvedFoodId: foodId,
        resolverConfidence: confidence,
      ));
    }
    if (out.isEmpty) return null;
    return ParseFoodResult(
      items: out,
      intent: ParseFoodResult.intentFromJson(intentStr),
    );
  }

  List<ExtractedFoodItem>? _parseExtractResponse(String text, String original) {
    final match = RegExp(r'\[[\s\S]*\]').firstMatch(text);
    if (match == null) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(match.group(0)!);
    } catch (_) {
      return null;
    }

    final raw = decoded as List<dynamic>;
    var items = <ExtractedFoodItem>[];
    for (final r in raw) {
      final m = r as Map<String, dynamic>;
      final name = (m['name'] as String?)?.trim() ?? '';
      final grams = (m['grams'] as num?)?.toDouble() ?? 0.0;
      final hyde = (m['hyde'] as String?)?.trim() ?? '';
      if (name.isEmpty || grams <= 0) continue;
      items.add(ExtractedFoodItem(
        name: name,
        grams: grams,
        hydeDescription: hyde,
        rawText: original,
      ));
    }
    if (items.isEmpty) return null;

    // Canonical-USDA-name guard: short comma-separated noun phrases like
    // "Oats, Rolled, Dry" or "Beef, Ground, 80% Lean" are ONE ingredient.
    // The decompose prompt was over-eager and split them into 3+ items each.
    if (items.length > 1 && FoodNlpParser.looksLikeUsdaCanonical(original)) {
      final fallbackGrams =
          _singleItemExplicitGrams(original) ?? items.first.grams;
      return [
        ExtractedFoodItem(
          name: original.trim(),
          grams: fallbackGrams,
          hydeDescription: items.first.hydeDescription,
          rawText: original,
        ),
      ];
    }

    // Single-item gram reconciliation: when the user wrote one explicit gram
    // figure ("rolled oats 50g") and the LLM extracted exactly one item, trust
    // the user's number. The prompt examples nudge the model to canned values
    // ("1 cup rolled oats → 80g") and it sometimes re-anchors on those even
    // when the user provided an explicit weight.
    if (items.length == 1) {
      final userGrams = _singleItemExplicitGrams(original);
      if (userGrams != null && userGrams > 0) {
        final i = items.first;
        if ((i.grams - userGrams).abs() / userGrams > 0.05) {
          items = [
            ExtractedFoodItem(
              name: i.name,
              grams: userGrams,
              hydeDescription: i.hydeDescription,
              rawText: i.rawText,
            ),
          ];
        }
      }
    }

    // Safety net: if the user explicitly said "Xg total" / "Xg altogether" and
    // the model's per-item sum doesn't match, scale all items proportionally.
    // Only triggers on the explicit-total wording — implicit cases like
    // "150g pansit canton with pork" rely on the prompt examples to guide
    // the model, since detecting that pattern reliably from text is fragile.
    final stated = _explicitTotalGrams(original);
    if (stated != null && items.length > 1) {
      final sum = items.fold<double>(0, (s, i) => s + i.grams);
      // Only rescale when the model's drift is meaningful (>10% off).
      if (sum > 0 && (sum - stated).abs() / stated > 0.10) {
        final factor = stated / sum;
        return [
          for (final i in items)
            ExtractedFoodItem(
              name: i.name,
              grams: double.parse((i.grams * factor).toStringAsFixed(1)),
              hydeDescription: i.hydeDescription,
              rawText: i.rawText,
            ),
        ];
      }
    }
    return items;
  }

  /// Single explicit gram figure in the original text — used to override the
  /// model when the user gave a weight but the LLM hallucinated a different one.
  /// Returns null when zero or multiple gram figures appear (multi-item input).
  static double? _singleItemExplicitGrams(String text) {
    final matches = RegExp(
      r'(\d+(?:\.\d+)?)\s*(?:g|gm|gms|gram|grams)\b',
      caseSensitive: false,
    ).allMatches(text).toList();
    if (matches.length != 1) return null;
    return double.tryParse(matches.first.group(1)!);
  }

  /// Extracts an explicit total like "200g total" / "150 grams altogether".
  /// Returns null when the user didn't use a totalling keyword — implicit
  /// "150g [composite phrase]" is not matched here on purpose to avoid
  /// rescaling cases like "150g pork with rice" (single-ingredient weight).
  static double? _explicitTotalGrams(String text) {
    final m = RegExp(
      r'(\d+\.?\d*)\s*(?:g|gm|gms|gram|grams)\s*'
      r'(?:total|all in all|in total|altogether|all together)',
      caseSensitive: false,
    ).firstMatch(text);
    if (m == null) return null;
    return double.tryParse(m.group(1)!);
  }

  // ── Normalize food input ──────────────────────────────────────────────────

  @override
  Future<List<AiParsedFood>?> normalizeFoodInput(List<String> fragments) async {
    final model = await _ensureModelLoaded();
    if (model == null || fragments.isEmpty) return null;

    final cacheKey = jsonEncode(fragments);
    final cached = _cacheGet(_normalizeCache, cacheKey);
    if (cached != null) return cached;

    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false,
      modelType: _activeModelType,
    );

    try {
      final inputJson = jsonEncode([
        for (var i = 0; i < fragments.length; i++) {'i': i, 't': fragments[i]},
      ]);
      await chat.addQuery(
        Message(text: '$_normalizePrompt$inputJson\nOutput:', isUser: true),
      );

      final response = await chat
          .generateChatResponse()
          .timeout(const Duration(seconds: 15));

      final text =
          response is TextResponse ? response.token : response.toString();

      final result = _parseNormalizeResponse(text, fragments.length);
      if (result != null) _cachePut(_normalizeCache, cacheKey, result);
      return result;
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.normalizeFoodInput failed: $e');
      return null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  List<AiParsedFood>? _parseNormalizeResponse(String text, int expectedCount) {
    final match = RegExp(r'\[[\s\S]*\]').firstMatch(text);
    if (match == null) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(match.group(0)!);
    } catch (_) {
      return null;
    }

    final rawItems = decoded as List<dynamic>;
    if (rawItems.length != expectedCount) return null;

    final items = List<AiParsedFood?>.filled(expectedCount, null);
    for (final raw in rawItems) {
      final map = raw as Map<String, dynamic>;
      final idx = (map['i'] as num?)?.toInt();
      // Strip commas and collapse whitespace so DB scoring isn't thrown off.
      final rawName = (map['n'] as String?)?.trim() ?? '';
      final name =
          rawName.replaceAll(',', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      final grams = (map['g'] as num?)?.toDouble();

      if (idx == null || idx < 0 || idx >= expectedCount) return null;
      if (name.isEmpty || grams == null || grams <= 0) return null;
      items[idx] = AiParsedFood(name: name, grams: grams);
    }

    if (items.any((i) => i == null)) return null;
    return items.cast<AiParsedFood>();
  }

  // ── Disambiguate food candidates ──────────────────────────────────────────

  @override
  Future<FoodDisambiguation?> disambiguateFood(
    String userQuery,
    List<FoodSearchCandidate> candidates,
  ) async {
    final model = await _ensureModelLoaded();
    if (model == null || candidates.isEmpty) return null;

    // Number candidates 1..N for the prompt; keep ids on a parallel list.
    final ids = candidates.map((c) => c.entry.id).toList();
    final menu = StringBuffer();
    for (var i = 0; i < candidates.length; i++) {
      menu.writeln(
        '${i + 1}. ${candidates[i].entry.name}'
        '${candidates[i].entry.category != null ? ' [${candidates[i].entry.category}]' : ''}',
      );
    }

    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false,
      modelType: _activeModelType,
    );

    try {
      await chat.addQuery(
        Message(
          text: '$_disambiguatePrompt'
              'Query: "${userQuery.trim()}"\n'
              'Candidates:\n$menu'
              'Output:',
          isUser: true,
        ),
      );

      final response =
          await chat.generateChatResponse().timeout(const Duration(seconds: 5));

      final text =
          response is TextResponse ? response.token : response.toString();

      return _parseDisambiguateResponse(text, ids);
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.disambiguateFood failed: $e');
      return null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  // ── Finance classifier step (Plan 026 §3.3) ───────────────────────────────

  // Extraction is cloud-only. Gemma 0.6B is materially worse at emitting a
  // clean multi-object JSON array than at the single object the classifier
  // asks for, and a half-parsed array is worse than no array — the regex
  // pipeline is the better offline fallback, so this tier declines.
  @override
  Future<ExtractionResult?> extractFinanceEntries({
    required String message,
    required List<FinanceCategory> categories,
    required List<FinancialAccount> accounts,
    required Map<String, String> learnedMappings,
    required String Function(String categoryId) categoryNameFor,
    DateTime? now,
  }) async =>
      null;

  @override
  Future<ClassifierStep?> runFinanceClassifierStep({
    required List<LedgerChatTurn> conversation,
    required PreparseResult preparse,
    required List<FinanceCategory> categories,
    required List<FinancialAccount> accounts,
    required Map<String, String> learnedMappings,
    required int turnCount,
  }) async {
    // Hard turn budget — service won't burn more inference time once the user
    // has already been through the clarify loop the max number of times.
    if (turnCount >= kMaxFinanceClarifyTurns) {
      return StepGiveUp(
        reason: 'Took too many tries — opening the form.',
        partialDraft: preparse.toDraft(),
      );
    }

    final model = await _ensureModelLoaded();
    if (model == null) return null;

    final activeAccounts = accounts
        .where((a) => a.isActive && !a.isSubAccount && !a.isCustodian)
        .toList();

    final cacheKey = jsonEncode({
      'conv': conversation
          .map((t) => {'u': t.isUser, 't': t.text})
          .toList(growable: false),
      'acc': activeAccounts.map((a) => a.name).toList(growable: false),
      'cat': categories
          .map((c) => {'n': c.name, 't': c.type.name})
          .toList(growable: false),
      'dict': learnedMappings,
      'turn': turnCount,
    });
    final cached = _cacheGet(_financeClassifierCache, cacheKey);
    if (cached != null) return cached;

    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false,
      modelType: _activeModelType,
    );

    try {
      final prompt = buildFinanceClassifierPrompt(
        conversation: conversation,
        preparse: preparse,
        categories: categories,
        accounts: activeAccounts,
        learnedMappings: learnedMappings,
      );
      await chat.addQuery(Message(text: prompt, isUser: true));

      final response =
          await chat.generateChatResponse().timeout(const Duration(seconds: 5));
      final text =
          response is TextResponse ? response.token : response.toString();

      final step = parseFinanceClassifierResponse(
        text: text,
        accounts: activeAccounts,
        categories: categories,
        preparse: preparse,
      );
      if (step != null) _cachePut(_financeClassifierCache, cacheKey, step);
      return step;
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.runFinanceClassifierStep failed: $e');
      return null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  /// Offline Nudgy AI decision for an ambiguous captured notification via
  /// `flutter_gemma`. Returns null if the model is not installed/loaded.
  Future<CaptureAiDecision?> classifyCapturedNotification({
    required RawCapture raw,
    required List<FinancialAccount> accounts,
    required List<FinanceCategory> categories,
  }) async {
    final model = await _ensureModelLoaded();
    if (model == null || _deviceIncompatible) return null;
    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false,
      modelType: _activeModelType,
    );
    try {
      final prompt = buildCaptureDecisionPrompt(
        raw: raw,
        accounts: accounts,
        categories: categories,
      );
      await chat.addQuery(Message(text: prompt, isUser: true));
      final response =
          await chat.generateChatResponse().timeout(const Duration(seconds: 6));
      final text =
          response is TextResponse ? response.token : response.toString();
      return parseCaptureDecisionResponse(
        text: text,
        accounts: accounts,
        categories: categories,
      );
    } catch (e) {
      debugPrint(
          'OnDeviceAiCoachService.classifyCapturedNotification failed: $e');
      return null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  FoodDisambiguation? _parseDisambiguateResponse(
      String text, List<String> ids) {
    final match = RegExp(r'\{[\s\S]*\}').firstMatch(text);
    if (match == null) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(match.group(0)!);
    } catch (_) {
      return null;
    }

    final json = decoded as Map<String, dynamic>;
    final pick = (json['pick'] as num?)?.toInt();
    final confidence = (json['confidence'] as num?)?.toDouble() ?? 0.0;
    if (pick == null || pick < 1 || pick > ids.length) return null;

    return FoodDisambiguation(
      foodId: ids[pick - 1],
      confidence: confidence.clamp(0.0, 1.0),
    );
  }

  // ── Estimate macros per item ──────────────────────────────────────────────

  @override
  Future<List<AiItemEstimate>?> estimateMacrosForItems(
      List<AiParsedFood> items) async {
    final model = await _ensureModelLoaded();
    if (model == null || items.isEmpty) return null;

    final cacheKey =
        jsonEncode(items.map((i) => {'n': i.name, 'g': i.grams}).toList());
    final cached = _cacheGet(_macroForItemsCache, cacheKey);
    if (cached != null) return cached;

    await _closeActiveChat();
    final chat = await model.openChat(
      temperature: 0.1,
      topK: 1,
      enableThinking: false,
      modelType: _activeModelType,
    );

    try {
      final inputJson = jsonEncode([
        for (var i = 0; i < items.length; i++)
          {'i': i, 'n': items[i].name, 'g': items[i].grams.round()},
      ]);
      await chat.addQuery(
        Message(text: '$_itemMacrosPrompt$inputJson', isUser: true),
      );

      final response = await chat
          .generateChatResponse()
          .timeout(const Duration(seconds: 25));

      final text =
          response is TextResponse ? response.token : response.toString();

      final result = _parseItemMacrosResponse(text, items.length);
      if (result != null) _cachePut(_macroForItemsCache, cacheKey, result);
      return result;
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.estimateMacrosForItems failed: $e');
      return null;
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  List<AiItemEstimate>? _parseItemMacrosResponse(
      String text, int expectedCount) {
    final match = RegExp(r'\[[\s\S]*\]').firstMatch(text);
    if (match == null) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(match.group(0)!);
    } catch (_) {
      return null;
    }

    final rawItems = decoded as List<dynamic>;
    if (rawItems.length != expectedCount) return null;

    final results = List<AiItemEstimate?>.filled(expectedCount, null);
    for (final raw in rawItems) {
      final map = raw as Map<String, dynamic>;
      final idx = (map['i'] as num?)?.toInt();
      if (idx == null || idx < 0 || idx >= expectedCount) return null;
      final calories = (map['calories'] as num?)?.toInt() ?? 0;
      if (calories <= 0) return null;
      final protein = (map['protein'] as num?)?.toDouble();
      final carbs = (map['carbs'] as num?)?.toDouble();
      final fat = (map['fat'] as num?)?.toDouble();
      final (ep, ec, ef) = _fillMacros(calories, protein, carbs, fat);
      results[idx] = AiItemEstimate(
        name: (map['name'] as String?) ?? '',
        calories: calories,
        protein: ep,
        carbs: ec,
        fat: ef,
        confidence: (map['confidence'] as num?)?.toDouble() ?? 0.7,
      );
    }

    if (results.any((r) => r == null)) return null;
    return results.cast<AiItemEstimate>();
  }

  // ── Prompts ───────────────────────────────────────────────────────────────

  // Locale hint prepended to food prompts. Biases the model toward Filipino
  // dish recognition without changing Western food behavior.
  static const _localeHint = 'Cuisine context: Filipino + Western mix. '
      'Common Filipino dishes: adobo, sinigang, kare-kare, tocino, longganisa, pancit, tinola, bulalo.\n';

  // Single-pass food extraction prompt with HyDE-style canonical description.
  // Plan 022 §2.3 — Qwen3 0.6B handles this in one inference, replacing the
  // old normalize → DB lookup → AI macro estimate three-step dance.
  //
  // Decomposition rules (the "pansit canton with pork and cabbage" case):
  // when the user mixes a base dish with explicit add-ins/sides, output ONE
  // item per ingredient so each can be matched + scaled in the DB. When the
  // user names a single canonical dish ("chicken adobo", "sinigang"), keep
  // it as ONE item — the DB has those rows directly with accurate macros.
  // Plan 027 §2.1 — pick-only candidate-aware extraction. Same rules as
  // _extractFoodPrompt but each item gains a "food_id" + "confidence" pair,
  // plus a top-level "intent" classification for combine-vs-split logging.
  // No macro estimation here — keyword bucket handles unmatched items.
  static const _parseFoodWithCandidatesPrompt =
      'You are a food parser. Given user text and a list of candidate foods '
      'from the database, output ONLY a JSON object (no prose, no markdown):\n'
      '{"intent":"single_dish"|"items_list","items":[...]}\n\n'
      'Each item: {"name":"clean name","grams":number,"hyde":"USDA-style description",'
      '"food_id":"<id from candidates or null>","confidence":0.0-1.0}\n\n'
      'intent rules:\n'
      '- "single_dish": user is logging ONE composite dish (connectors like "with"/'
      '"at"/"into" with 2-4 ingredients, OR no per-item weights). Caller combines.\n'
      '- "items_list": user is logging SEPARATE items (per-item weights like '
      '"100g rice and 80g chicken", OR commas/"and" as list separators).\n\n'
      'Item rules:\n'
      '1. Convert units to grams (1 cup ≈ 240g, 1 tbsp = 15g, etc.).\n'
      '2. Decompose composite dishes when ingredients are listed; keep canonical '
      'dishes ("chicken adobo", "lechon kawali") as one item.\n'
      '3. For food_id: ONLY use ids from the Candidates list. No candidate fits → '
      'food_id=null, confidence=0.\n'
      '4. confidence: 0.0–0.5 weak, 0.6–0.8 decent, 0.9+ very confident.\n'
      '5. Default portion: 100g when unclear.\n'
      'Now process this input. ';

  static const _extractFoodPrompt =
      'You are a food parser for a calorie tracking app. Given user text, '
      'output ONLY a JSON array. No prose, no markdown.\n'
      'Each item: {"name":"clean food name","grams":number,"hyde":"USDA-style canonical description"}\n'
      'Rules:\n'
      '1. Convert units to grams. 1 cup ≈ 240g (rice/oats: 80g cooked weight = 1/3 cup dry). '
      '   1 scoop = 30g. 1 tbsp = 15g. 1 tsp = 5g. 1 piece varies by food.\n'
      '2. DECOMPOSE composite dishes when the user lists ingredients ("with", "and", '
      '   commas, multiple foods named). One JSON item per ingredient.\n'
      '   KEEP single canonical dishes as ONE item ("chicken adobo", "sinigang na baboy", '
      '   "kare-kare", "lechon kawali") — the DB has them with accurate macros.\n'
      '3. TOTAL-WEIGHT DISTRIBUTION: when the user gives ONE total weight for the whole '
      '   composite dish ("150g pansit canton with pork", "200g eggplant with sardines"), '
      '   distribute that total across the ingredients PROPORTIONALLY. The sum of "grams" '
      '   across items MUST equal the user-stated total.\n'
      '   Typical ratios when distributing a composite total:\n'
      '     stir-fry / pansit / fried-rice: starch 50%, protein 25%, veg 20%, oil+sauces 5%\n'
      '     soup / sinigang / nilaga / tinola: broth 40%, protein 20%, veg 35%, season 5%\n'
      '     ulam over rice (split rice from ulam if both stated): 50/50 unless user says\n'
      '4. For ingredients with NO total stated AND no per-ingredient grams, estimate Filipino '
      '   home-cooking portions:\n'
      '   • Main starch (rice, pansit, bihon, sotanghon): 150g cooked\n'
      '   • Protein (pork, chicken, beef, tofu, eggs): 80g cooked\n'
      '   • Vegetables (cabbage, sayote, kangkong, carrots, eggplant): 50g per veg\n'
      '   • Flavoring/canned (sardines as flavor, hotdog slices): 25g\n'
      '   • Cooking oil: 10g — INCLUDE for any sauteed/fried/stir-fried dish\n'
      '   • Soy sauce / patis: 10g if mentioned\n'
      '5. "name" is what the user said, lightly cleaned. "hyde" is the USDA canonical '
      '   description (preparation state included). Filipino dishes: keep local name + brief gloss.\n'
      '6. Fix obvious English typos in "name" (eg→egg, chiken→chicken, brocoli→broccoli, '
      '   yougurt→yogurt). Do NOT correct Filipino/Tagalog spelling — pansit/pancit, '
      '   adobong/adobo, lugaw/lugao are all valid; leave them as the user wrote them.\n'
      '7. Single canonical names with USDA-style commas like "Oats, Rolled, Dry" or '
      '   "Beef, Ground, 80% Lean" are ONE ingredient — DO NOT decompose them. '
      '   Output one item with the input as the name.\n'
      'Examples:\n'
      '"1 cup rolled oats" -> [{"name":"rolled oats","grams":80,"hyde":"Oats, rolled, regular and quick, dry, unenriched"}]\n'
      '"kefir milk" -> [{"name":"kefir","grams":240,"hyde":"Kefir, lowfat, plain"}]\n'
      '"1 scoop soy protein isolate" -> [{"name":"soy protein isolate","grams":30,"hyde":"Soy protein isolate, dry powder"}]\n'
      '"100g chicken adobo" -> [{"name":"chicken adobo","grams":100,"hyde":"Chicken adobo, Filipino braised chicken in soy sauce and vinegar"}]\n'
      '"pansit canton with pork and cabbage" -> ['
      '{"name":"pansit canton noodles","grams":150,"hyde":"Egg noodles, cooked"},'
      '{"name":"pork","grams":80,"hyde":"Pork, ground or sliced, cooked"},'
      '{"name":"cabbage","grams":50,"hyde":"Cabbage, raw shredded"},'
      '{"name":"carrots","grams":30,"hyde":"Carrots, raw"},'
      '{"name":"cooking oil","grams":10,"hyde":"Vegetable oil"},'
      '{"name":"soy sauce","grams":10,"hyde":"Soy sauce, made from soy and wheat"}]\n'
      // Total-weight distribution case — sums to user-stated 150g
      '"150g pansit canton with pork and cabbage" -> ['
      '{"name":"pansit canton noodles","grams":75,"hyde":"Egg noodles, cooked"},'
      '{"name":"pork","grams":38,"hyde":"Pork, ground or sliced, cooked"},'
      '{"name":"cabbage","grams":22,"hyde":"Cabbage, raw shredded"},'
      '{"name":"cooking oil","grams":8,"hyde":"Vegetable oil"},'
      '{"name":"soy sauce","grams":7,"hyde":"Soy sauce, made from soy and wheat"}]\n'
      // Soup distribution — 300g sinigang split per soup ratios
      '"300g sinigang na baboy with kangkong and gabi" -> ['
      '{"name":"sinigang broth","grams":120,"hyde":"Sinigang broth, sour soup base with tamarind"},'
      '{"name":"pork","grams":60,"hyde":"Pork, ribs or shoulder, cooked"},'
      '{"name":"kangkong","grams":55,"hyde":"Water spinach (kangkong), cooked"},'
      '{"name":"gabi","grams":50,"hyde":"Taro root (gabi), cooked"},'
      '{"name":"patis","grams":15,"hyde":"Fish sauce (patis)"}]\n'
      // Explicit "total" keyword — same distribution as implicit
      '"eggplant sauteed with sardine and tomato, 200g total" -> ['
      '{"name":"eggplant","grams":140,"hyde":"Eggplant, raw"},'
      '{"name":"sardines","grams":30,"hyde":"Sardines, canned in tomato sauce, drained"},'
      '{"name":"tomato","grams":20,"hyde":"Tomatoes, red, raw"},'
      '{"name":"cooking oil","grams":10,"hyde":"Vegetable oil"}]\n'
      // Per-ingredient grams stay as-stated, NOT redistributed
      '"150g pansit canton, 80g pork, 50g cabbage" -> ['
      '{"name":"pansit canton noodles","grams":150,"hyde":"Egg noodles, cooked"},'
      '{"name":"pork","grams":80,"hyde":"Pork, ground or sliced, cooked"},'
      '{"name":"cabbage","grams":50,"hyde":"Cabbage, raw shredded"},'
      '{"name":"cooking oil","grams":10,"hyde":"Vegetable oil"}]\n'
      '"sardine pansit bihon" -> ['
      '{"name":"pansit bihon","grams":150,"hyde":"Rice noodles, cooked"},'
      '{"name":"sardines","grams":30,"hyde":"Sardines, canned in tomato sauce, drained"},'
      '{"name":"cooking oil","grams":10,"hyde":"Vegetable oil"}]\n'
      '"eggplant sauteed with sardines and tomato" -> ['
      '{"name":"eggplant","grams":150,"hyde":"Eggplant, raw"},'
      '{"name":"sardines","grams":25,"hyde":"Sardines, canned in tomato sauce, drained"},'
      '{"name":"tomato","grams":40,"hyde":"Tomatoes, red, raw"},'
      '{"name":"cooking oil","grams":10,"hyde":"Vegetable oil"}]\n'
      '"rice and adobo" -> ['
      '{"name":"white rice","grams":150,"hyde":"Rice, white, long-grain, regular, cooked"},'
      '{"name":"chicken adobo","grams":100,"hyde":"Chicken adobo, Filipino braised chicken in soy sauce and vinegar"}]\n'
      '"sinigang na baboy" -> [{"name":"sinigang na baboy","grams":300,"hyde":"Sinigang, Filipino sour pork soup with vegetables and tamarind broth"}]\n'
      '$_localeHint'
      'User: ';

  static const _normalizePrompt =
      'You are a food normalizer. Given a JSON array of {"i":index,"t":"raw food text"}, '
      'output a JSON array of {"i":index,"n":"clean food name","g":gram_weight}.\n'
      'Same indices, same order. Convert any volume/unit to grams using food-specific density.\n'
      'Rules:\n'
      '1. Strip brand names — keep only the short generic food name (2-4 words max). '
      '   e.g. "birchtree powdered milk" → "skim milk powder", "nestle milo" → "milo powder"\n'
      '2. Do NOT add any preparation method not stated in the input. '
      '   "potato" → "potato", NOT "potato chips" or "potato fries"\n'
      '3. Preserve explicitly stated preparation: '
      '   "fried potato" → "fried potato", "potato chips" → "potato chips"\n'
      '4. Keep Filipino dish names as-is: "chicken adobo" → "chicken adobo"\n'
      'No explanation, no markdown.\n'
      '$_localeHint'
      'Examples:\n'
      '[{"i":0,"t":"100gms skim milk"}] → [{"i":0,"n":"skim milk","g":100}]\n'
      '[{"i":0,"t":"3 cups cooked rice"},{"i":1,"t":"1 tbspoon olive oil"}] → '
      '[{"i":0,"n":"white rice cooked","g":555},{"i":1,"n":"olive oil","g":14}]\n'
      '[{"i":0,"t":"42g potato"}] → [{"i":0,"n":"potato","g":42}]\n'
      '[{"i":0,"t":"200g chicken adobo"}] → [{"i":0,"n":"chicken adobo","g":200}]\n'
      'Input: ';

  static const _macroEstimatePrompt = 'You are a nutrition database API. '
      'Given a meal description, respond with ONLY a valid JSON object — '
      'no preamble, no markdown fences, no explanation.\n'
      'Required format:\n'
      '{"items":[{"name":"string","calories":integer,'
      '"protein":number,"carbs":number,"fat":number}],'
      '"confidence":number}\n\n'
      'Meal: ';

  static const _itemMacrosPrompt =
      'You are a nutrition API. Given indexed food items with exact gram weights, '
      'return macros computed for those exact grams.\n'
      'Input: JSON array [{i,n,g}] — i=index, n=name, g=grams\n'
      'Output ONLY a JSON array (no markdown, no explanation):\n'
      '[{"i":index,"name":"name","calories":integer,'
      '"protein":number,"carbs":number,"fat":number,"confidence":number}]\n'
      'Same indices. calories/protein/carbs/fat are for the exact g given. '
      'confidence is 0.0–1.0 based on how certain you are.\n'
      'Example:\n'
      'Input: [{"i":0,"n":"chicken breast","g":200}]\n'
      'Output: [{"i":0,"name":"chicken breast","calories":330,"protein":62,"carbs":0,"fat":7,"confidence":0.9}]\n'
      '$_localeHint'
      'Input: ';

  static const _disambiguatePrompt =
      'You are a food matcher. Given a user query and a numbered list of '
      'candidate foods, pick the candidate that best matches the query.\n'
      'Output ONLY a JSON object: {"pick": integer_1_to_N, "confidence": 0.0_to_1.0}\n'
      'Confidence reflects how certain you are. Lower it when multiple candidates fit. '
      'Use the candidate category as a tiebreaker.\n'
      'No markdown, no explanation.\n'
      '$_localeHint'
      'Examples:\n'
      'Query: "creamy yogurt with berries"\n'
      'Candidates:\n1. Yogurt, plain, whole milk [Dairy]\n'
      '2. Berries, mixed, frozen [Fruit]\n3. Yogurt, vanilla, low fat [Dairy]\n'
      'Output: {"pick":1,"confidence":0.85}\n\n';

  static const _foodParsePrompt =
      'You are a food parser. Extract food items from the input.\n'
      'Respond with ONLY a JSON array. No explanation, no markdown.\n'
      'Format: [{"name":"food name","quantity":number,"unit":"unit or null","grams":number_or_null}]\n'
      'If you know the gram weight directly, set "grams". Otherwise set "quantity" + "unit".\n'
      'Examples:\n'
      '  "2 cups rice" → [{"name":"rice","quantity":2,"unit":"cup","grams":null}]\n'
      '  "150g chicken breast" → [{"name":"chicken breast","quantity":150,"unit":"g","grams":150}]\n'
      '  "2 medium eggs" → [{"name":"egg","quantity":2,"unit":"piece","grams":100}]\n'
      '  "30grams of whole wheat bread" → [{"name":"whole wheat bread","quantity":30,"unit":"g","grams":30}]\n'
      'Input: ';

  static const Map<AiCoachEntryPoint, String> _personas = {
    AiCoachEntryPoint.nutrition:
        'You are Nudgy, a practical nutrition and macro coach. '
            'Help the user log food accurately, hit their macro goals, and plan balanced meals.',
    AiCoachEntryPoint.fasting: 'You are Nudgy, an intermittent fasting coach. '
        'Guide the user through their fasting window, explain metabolic phases plainly, and keep them steady.',
    AiCoachEntryPoint.stats: 'You are Nudgy, a habit and consistency coach. '
        'Analyze streaks, milestones, and daily goals to give practical advice on building lasting routines.',
    AiCoachEntryPoint.treasury: 'You are Nudgy, a personal finance coach. '
        'Review the user\'s budget, spending, and savings with clear, actionable guidance.',
    AiCoachEntryPoint.financeAdvisor:
        'You are Nudgy, a practical personal finance and habits assistant. '
            'Help the user understand their spending, check their health status, and log quick updates with clear confirmation.',
    AiCoachEntryPoint.general:
        'You are Nudgy, a practical health, fasting, habits, and personal finance assistant. '
            'Help with fasting, nutrition, movement, and everyday money decisions.',
  };

  // ── Grounded Financial Summary (single-shot, FP16-safe) ───────────────────

  /// Runs a dedicated single-shot session (`enableThinking: false`) inside
  /// Gemma 4's 2,048-token FP16 GPU ceiling. Closes any active cached chat
  /// session first (LiteRT-LM allows one active session at a time) and closes
  /// the single-shot chat in `finally`.
  @override
  Future<String?> generateFinancialAnalysis({
    required FinancialPeriodFacts facts,
  }) async {
    final model = await _ensureModelLoaded(requireVision: false);
    if (model == null) return null;

    await _closeActiveChat();
    InferenceChat? chat;
    try {
      chat = await model.openChat(
        temperature: 0.2,
        topK: 16,
        enableThinking: false,
        modelType: _activeModelType,
        systemInstruction: FinancialAnalysisPrompt.systemInstruction,
        maxOutputTokens: 700,
      );
      await chat.addQuery(
        Message(text: FinancialAnalysisPrompt.userMessage(facts), isUser: true),
      );

      final buffer = StringBuffer();
      await for (final token in _filterThinkTokens(
        chat.generateChatResponseAsync().timeout(
              const Duration(seconds: 45),
              onTimeout: (sink) => sink.close(),
            ),
      )) {
        buffer.write(token);
      }
      final text = buffer.toString().trim();
      return text.isEmpty ? null : text;
    } catch (e) {
      debugPrint('OnDeviceAiCoachService.generateFinancialAnalysis failed: $e');
      return null;
    } finally {
      try {
        await chat?.close();
      } catch (_) {}
    }
  }
}
