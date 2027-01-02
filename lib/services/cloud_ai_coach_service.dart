import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/ai_chat_message.dart';
import '../models/ai_coach_context.dart';
import '../models/ai_financial_analysis.dart';
import '../models/ai_tool.dart';
import '../models/advisor_event.dart';
import '../utils/advisor_frame_parser.dart';
import '../models/advisor_reply.dart';
import '../models/ai_meal_estimate.dart';
import '../models/ai_parsed_food.dart';
import '../models/extracted_food_item.dart';
import '../models/finance/finance_category.dart';
import '../models/finance/finance_parse_result.dart';
import '../models/finance/financial_account.dart';
import '../models/finance/receipt_parse_result.dart';
import '../models/photo_classify_result.dart';
import 'image_compressor.dart';
import '../models/food_parse_result.dart';
import '../models/food_search_candidate.dart';
import '../models/nudgy_persona.dart';
import '../models/finance/raw_capture.dart';
import '../models/finance/transaction_record.dart';
import '../utils/capture_ai_classifier.dart';
import '../utils/finance_classifier_parser.dart';
import 'advisor_telemetry.dart';
import 'ai_coach_service.dart';
import 'message_router.dart';
import '../utils/finance_entry_extraction.dart';

/// Message for a transport-level failure — the request never came back with a
/// status, so there is nothing on the response to read.
///
/// On native, that really is connectivity. In a browser it usually is not: a
/// blocked CORS preflight is indistinguishable from an outage at this layer,
/// and the endpoint's API Gateway needs `Access-Control-Allow-Origin` +
/// `Authorization` in `AllowHeaders` for the app's origin. Saying "check your
/// connection" to someone whose connection is fine sends them hunting in the
/// wrong place — this cost a full debugging session once already.
String _unreachableMessage(String subject) => kIsWeb
    ? '$subject unreachable. Your connection looks fine? Then the endpoint is '
        'likely refusing the browser (CORS) — check the API config.'
    : '$subject unreachable. Check your connection and try again.';

/// Cloud AI Coach — calls the AWS Lambda → Bedrock Claude Haiku endpoint.
///
/// Endpoint configured at build time via:
///   flutter run --dart-define=AI_COACH_ENDPOINT=https://xxxx.execute-api.amazonaws.com/v1/coach
///
/// [tokenProvider] must return the current Supabase JWT (may be null when
/// signed out). The API Gateway JWT authorizer rejects unauthenticated calls
/// with 401, so all ops become no-ops when the token is absent.
class CloudAiCoachService
    implements AiCoachService, AdvisorTelemetry, MessageRouter {
  static const _endpoint = String.fromEnvironment('AI_COACH_ENDPOINT');

  /// The streaming advisor's own endpoint — a Lambda Function URL, not a route
  /// on [_endpoint].
  ///
  /// The advisor needs a transport that can deliver a reply while it is still
  /// being written, and the HTTP API behind [_endpoint] cannot: its maximum
  /// integration timeout is 30 seconds and AWS does not allow that to be
  /// raised. An advisor turn that took 43 seconds therefore finished in Lambda,
  /// was billed in full by Bedrock, and was then thrown away as a 504 — which
  /// this class reported as "the advisor had a hiccup on our end", for a
  /// working answer.
  ///
  /// Empty when a build does not set it, in which case the advisor falls back
  /// to [_adviseFinanceBuffered] and behaves exactly as it did before. That is
  /// what makes this safe to ship dark and what makes rollback a rebuild.
  static const _advisorEndpoint = String.fromEnvironment('AI_ADVISOR_ENDPOINT');

  /// Transport timeout for the short ops (classify, food parse, receipt scan).
  /// These are small single-shot calls; a hang here should surface fast rather
  /// than leave the user watching a spinner.
  static const _timeoutSeconds = 30;

  /// Transport timeout for the advisor, which generates far more tokens than
  /// any other op and so legitimately takes longer.
  ///
  /// **This must stay ABOVE the API Gateway integration timeout.** The gateway
  /// is what actually bounds the request; if the client gives up first, the
  /// user sees a connection error while the backend is still working happily,
  /// and the gateway's own 504 never arrives to say what really went wrong.
  ///
  /// It is deliberately not the same constant as [_timeoutSeconds]: raising
  /// that one globally would make a failed food parse hang for two minutes.
  ///
  /// Being in code rather than config, this ships with an app release. Server
  /// limits can therefore be raised at any time, but installs on an older
  /// build stay capped here until they update — so raise this FIRST, ship it,
  /// and only then raise the gateway.
  static const advisorTimeoutSeconds = 120;

  /// Returns the current Supabase access token, or null when signed out.
  final String? Function() tokenProvider;

  bool _enabled = false;

  /// Set to true when the user enables Cloud AI in Settings.
  set enabled(bool value) => _enabled = value;

  CloudAiCoachService({required this.tokenProvider});

  @override
  AiCoachTier get tier => AiCoachTier.cloud;

  /// Transport readiness: endpoint compiled in + a signed-in user. Independent
  /// of the [enabled] opt-in toggle — the finance Quick Add classifier uses
  /// this so Bedrock is the default ledger parser even when Cloud AI is off.
  bool get _hasTransport => _endpoint.isNotEmpty && tokenProvider() != null;

  @override
  bool get isAvailable => _hasTransport && _enabled;

  @override
  bool get supportsVision => isAvailable;

  @override
  int? get downloadProgress => null;

  @override
  Future<void> downloadModel({void Function(int progress)? onProgress}) async {}

  @override
  void dispose() {}

  // ── HTTP helpers ──────────────────────────────────────────────────────────

  Map<String, String> get _headers {
    final token = tokenProvider();
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<Map<String, dynamic>?> _call(
    String op,
    Map<String, dynamic> payload,
  ) async {
    // Respect the user's Cloud vs On-device (Offline) preference everywhere.
    if (!isAvailable) return null;
    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: _headers,
            body: jsonEncode({'op': op, 'payload': payload}),
          )
          .timeout(const Duration(seconds: _timeoutSeconds));

      if (response.statusCode != 200) {
        debugPrint(
            'CloudAiCoachService[$op] HTTP ${response.statusCode}: ${response.body}');
        return null;
      }
      return jsonDecode(response.body) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('CloudAiCoachService[$op] error: $e');
      return null;
    }
  }

  /// Returns a raw diagnostic string: HTTP status + first 200 chars of body.
  /// Only used by [NutritionPresenter.debugTestCloudAi].
  Future<String> debugPing(String op, Map<String, dynamic> payload) async {
    if (!isAvailable) {
      return 'isAvailable=false  token=${tokenProvider() != null}';
    }
    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: _headers,
            body: jsonEncode({'op': op, 'payload': payload}),
          )
          .timeout(const Duration(seconds: _timeoutSeconds));
      final body = response.body.length > 200
          ? '${response.body.substring(0, 200)}…'
          : response.body;
      return 'HTTP ${response.statusCode}: $body';
    } catch (e) {
      return 'error: $e';
    }
  }

  /// Transport timeout for `op=routeMessage`. Kept tight so semantic routing
  /// never stalls chat; on timeout the caller falls back to its local router.
  static const _routeTimeout = Duration(milliseconds: 2500);

  @override
  Future<MessageRouteDecision?> routeMessage(
    String text, {
    List<String> accounts = const [],
    List<String> categories = const [],
  }) async {
    if (!isAvailable) return null;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: _headers,
            body: jsonEncode({
              'op': 'routeMessage',
              'payload': {
                'text': trimmed,
                if (accounts.isNotEmpty) 'accounts': accounts,
                if (categories.isNotEmpty) 'categories': categories,
              },
            }),
          )
          .timeout(_routeTimeout);
      if (response.statusCode != 200) {
        debugPrint(
            'CloudAiCoachService[routeMessage] HTTP ${response.statusCode}');
        return null;
      }
      final body = jsonDecode(response.body);
      if (body is! Map<String, dynamic> || body['enabled'] != true) {
        return null;
      }
      final route = MessageRoute.fromWire(body['route']);
      if (route == null) return null;
      final confidence = (body['confidence'] as num?)?.toDouble() ?? 0.0;
      String? readStr(String key) {
        final v = body[key];
        return v is String && v.trim().isNotEmpty ? v.trim() : null;
      }

      return MessageRouteDecision(
        route: route,
        confidence: confidence,
        effort: readStr('effort'),
        responseDepth: readStr('response_depth'),
        suggestedAccount: readStr('suggested_account'),
        suggestedCategory: readStr('suggested_category'),
        suggestedType: readStr('suggested_type'),
      );
    } catch (e) {
      debugPrint('CloudAiCoachService[routeMessage] error: $e');
      return null;
    }
  }

  @override
  Future<ImageTriageDecision?> triageImage(
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    String? caption,
    List<String> categories = const [],
  }) async {
    if (!isAvailable || imageBytes.isEmpty) return null;
    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: _headers,
            body: jsonEncode({
              'op': 'triageImage',
              'payload': {
                'image_base64': base64Encode(imageBytes),
                'mime_type': mimeType,
                if (caption != null && caption.trim().isNotEmpty)
                  'caption': caption.trim(),
                if (categories.isNotEmpty) 'categories': categories,
              },
            }),
          )
          .timeout(_routeTimeout);
      if (response.statusCode != 200) {
        debugPrint(
            'CloudAiCoachService[triageImage] HTTP ${response.statusCode}');
        return null;
      }
      final body = jsonDecode(response.body);
      if (body is! Map<String, dynamic> || body['enabled'] != true) {
        return null;
      }
      final kind = body['image_kind'];
      if (kind is! String || kind.isEmpty) return null;
      final cat = body['suggested_category'];
      return ImageTriageDecision(
        imageKind: kind,
        confidence: (body['confidence'] as num?)?.toDouble() ?? 0.0,
        promptInjectionRisk:
            (body['prompt_injection_risk'] as num?)?.toDouble() ?? 0.0,
        isPromptInjection: body['is_prompt_injection'] == true,
        suggestedCategory:
            cat is String && cat.trim().isNotEmpty ? cat.trim() : null,
      );
    } catch (e) {
      debugPrint('CloudAiCoachService[triageImage] error: $e');
      return null;
    }
  }

  // ── Client events (Plan 065, phase 5) ─────────────────────────────────────

  /// Transport timeout for a client event. Short: nobody waits for it.
  static const _eventTimeoutSeconds = 10;

  /// The request body of one client event. Static so a test can check it
  /// without a network.
  static Map<String, Object?> eventBody(
    String event, {
    String? traceId,
    Map<String, Object> fields = const {},
  }) =>
      {
        'op': 'logEvent',
        'payload': {
          'event': event,
          if (traceId != null) 'trace_id': traceId,
          if (fields.isNotEmpty) 'fields': fields,
        },
      };

  /// Sends one client event to the HTTP API (op=logEvent) and returns at
  /// once. It does not count against the daily AI cap. A failure is printed
  /// in debug builds and otherwise dropped: an event is never worth an error
  /// on screen.
  ///
  /// Gated on transport only, like the advisor itself.
  @override
  void record(
    String event, {
    String? traceId,
    Map<String, Object> fields = const {},
  }) {
    if (!_hasTransport) return;
    final body = jsonEncode(eventBody(event, traceId: traceId, fields: fields));
    unawaited(_postEvent(event, body));
  }

  Future<void> _postEvent(String event, String body) async {
    try {
      final response = await http
          .post(Uri.parse(_endpoint), headers: _headers, body: body)
          .timeout(const Duration(seconds: _eventTimeoutSeconds));
      if (response.statusCode != 200) {
        debugPrint('CloudAiCoachService[logEvent $event] '
            'HTTP ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('CloudAiCoachService[logEvent $event] error: $e');
    }
  }

  // ── Respond (chat) ────────────────────────────────────────────────────────

  @override
  Stream<String> respond({
    required List<AiChatMessage> messages,
    required AiCoachContext context,
    bool isThinking = false,
  }) async* {
    if (!isAvailable) {
      yield 'Cloud AI Coach is not configured. '
          'Sign in and enable Cloud AI in Settings.';
      return;
    }

    final body = jsonEncode({
      'op': 'respond',
      'payload': respondPayload(
        messages: messages,
        context: context,
        isThinking: isThinking,
      ),
    });

    http.Response response;
    try {
      response = await http
          .post(Uri.parse(_endpoint), headers: _headers, body: body)
          .timeout(const Duration(seconds: _timeoutSeconds));
    } catch (e) {
      // Transport-level failure: no connection, DNS, or the request timed out
      // before any response. The only case where "check your connection" is
      // the honest diagnosis.
      debugPrint('CloudAiCoachService[respond] network error: $e');
      throw AiCoachException(_unreachableMessage('Cloud coach'));
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const AiCoachException(
          'Your session has expired. Sign in again to use the cloud coach.');
    }
    if (response.statusCode == 429) {
      throw const AiCoachException(
          'The cloud coach hit its daily limit. Try again tomorrow.');
    }
    if (response.statusCode != 200) {
      // Reached the backend, but it errored (5xx, unhandled op, …). The
      // connection is fine — do NOT tell the user to check it.
      debugPrint('CloudAiCoachService[respond] '
          'server error HTTP ${response.statusCode}: ${response.body}');
      throw const AiCoachException(
          'The cloud coach had a hiccup on our end. Try again in a moment.');
    }

    final String text;
    try {
      final result = jsonDecode(response.body) as Map<String, dynamic>;
      text = (result['response'] as String?) ?? '';
    } catch (e) {
      // 200 OK but the body wasn't the JSON shape we expected.
      debugPrint('CloudAiCoachService[respond] parse error: $e');
      throw const AiCoachException(
          'The cloud coach sent back something unreadable. Try again.');
    }
    yield text;
  }

  // ── Advise finance (financial advisor) ────────────────────────────────────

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
    // Advisor gates on the Cloud AI opt-in (unlike the classifier) — it's an
    // explicit conversational feature the user opted into.
    if (!isAvailable) {
      throw const AiCoachException(
          'The financial advisor needs Cloud AI. Sign in and enable it in Settings.');
    }

    final body = jsonEncode({
      'op': 'adviseFinance',
      'payload': advisorPayload(
        messages: messages,
        context: context,
        profile: profile,
        historical: historical,
        tools: tools,
        route: route,
        turnHints: turnHints,
      ),
    });

    // Lambda refuses a request over 6 MB before the handler runs, with an
    // error that says nothing about images. Saying so here lets the user
    // remove one and try again.
    if (context.images.isNotEmpty && exceedsAdvisorRequestLimit(body)) {
      throw const AiCoachException(
          'Those images are too large to send together. Remove one and try again.');
    }

    if (_advisorEndpoint.isEmpty) {
      yield* _adviseFinanceBuffered(body);
      return;
    }
    yield* _adviseFinanceStreamed(body);
  }

  /// The `payload` of an `adviseFinance` request. Pure, so a test can check
  /// what the backend receives without a network.
  @visibleForTesting
  static Map<String, Object?> advisorPayload({
    required List<AiChatMessage> messages,
    required AiCoachContext context,
    String? profile,
    String? historical,
    List<AiTool> tools = const [],
    String? route,
    Map<String, Object?>? turnHints,
  }) {
    final fallbackMime = context.imageMimeType ?? 'image/jpeg';
    final imagePairs = [
      for (final img in context.images)
        (
          base64: base64Encode(img),
          mime: ImageCompressor.detectMimeType(img, fallback: fallbackMime),
        ),
    ];
    return {
      'context': {
        // Read hints point at the tools, so only a request that sends them
        // gets them (Plan 066).
        'summary': context.financeSnapshotSummary(readHints: tools.isNotEmpty),
        if (profile != null && profile.trim().isNotEmpty)
          'profile': profile.trim(),
        if (historical != null && historical.trim().isNotEmpty)
          'historical': historical.trim(),
        if (context.nudgyPersona != NudgyPersona.defaultPersona) ...{
          'persona_preset': context.nudgyPersona.preset.storageKey,
          if (context.nudgyPersona.hasCustomStyle)
            'custom_persona': context.nudgyPersona.customStyle,
        },
      },
      if (imagePairs.isNotEmpty)
        'images': [
          for (final p in imagePairs) {'base64': p.base64, 'mime_type': p.mime},
        ],
      // The single-image fields a Lambda from before multi-image send reads.
      // Mirrors the first image so an app that updates before the backend
      // deploys still sends a photo; a current backend ignores these whenever
      // `images` is present. Drop once that deploy is out.
      if (imagePairs.isNotEmpty) 'image_base64': imagePairs.first.base64,
      if (imagePairs.isNotEmpty) 'mime_type': imagePairs.first.mime,
      // Groups the server's cost lines for one user message: every hop and
      // retry of it sends the same id. An older Lambda ignores it.
      if (context.traceId != null) 'trace_id': context.traceId,
      // The conversation's model route (Plan 065, phase 5). The Lambda reads it
      // only while ADVISOR_HAIKU_ROUTING is on; an older Lambda ignores it.
      if (route != null) 'route': route,
      if (turnHints != null && turnHints.isNotEmpty) 'turn_hints': turnHints,
      if (tools.isNotEmpty) 'tools': [for (final t in tools) t.toRequestJson()],
      // This client asks again for a tool call the server's time budget cut
      // off mid-input, so the server may report it instead of ending the turn
      // with a "stopped early" notice. See AdvisorReply.interruptedTools.
      if (tools.isNotEmpty) 'resume_cut_tools': true,
      // A turn is sent when it has text OR content blocks. The blocks path is
      // the tool loop: an assistant turn holding a tool_use usually carries no
      // text, and dropping it would orphan the tool_result answering it, which
      // Bedrock rejects.
      'messages': messages
          .where((m) =>
              m.role != AiChatRole.assistant ||
              m.text.isNotEmpty ||
              m.contentBlocks.isNotEmpty)
          .map((m) => {
                'role': m.role == AiChatRole.user ? 'user' : 'assistant',
                'text': m.text,
                if (m.contentBlocks.isNotEmpty)
                  'content_blocks': m.contentBlocks,
              })
          .toList(),
    };
  }

  /// Whether [body] is past [maxAdvisorRequestBytes] once UTF-8 encoded.
  static bool exceedsAdvisorRequestLimit(String body) =>
      utf8.encode(body).length > maxAdvisorRequestBytes;

  /// Largest advisor request body sent, in bytes: the 6 MB Lambda invocation
  /// limit (both the HTTP API and the Function URL invoke synchronously), less
  /// headroom for headers and the event envelope.
  static const int maxAdvisorRequestBytes = 5800000;

  /// Lowercase hex SHA-256 of the exact request body, for
  /// `x-amz-content-sha256`.
  ///
  /// Must hash the bytes actually sent. Hashing a re-encoded or re-serialised
  /// copy produces a valid-looking hash that fails signature validation at the
  /// edge, and the resulting 403 says nothing about hashing.
  static String payloadHash(String body) =>
      sha256.convert(utf8.encode(body)).toString();

  /// Reads an NDJSON stream of [AdvisorEvent]s from the Function URL.
  ///
  /// Uses `Client.send` rather than `post` because `post` waits for the whole
  /// body. On both platforms that matters: `IOClient` gives a chunked
  /// `ByteStream`, and on web `BrowserClient` reads `fetch`'s response through
  /// a `ReadableStream` reader, so a single code path streams natively on each.
  Stream<AdvisorEvent> _adviseFinanceStreamed(String body) async* {
    final client = http.Client();
    try {
      final request = http.Request('POST', Uri.parse(_advisorEndpoint))
        ..headers.addAll(_headers)
        // The advisor is reached through CloudFront, which SigV4-signs to the
        // Lambda behind it on our behalf (the account refuses public Function
        // URLs, so the Lambda only accepts signed calls). CloudFront can sign
        // the headers but not the body, so the caller has to supply the body's
        // hash: "If you use PUT or POST methods with your Lambda function URL,
        // your users must compute the SHA256 of the body and include the
        // payload hash value in the x-amz-content-sha256 header. Lambda doesn't
        // support unsigned payloads."
        //
        // Without it every request dies at the edge with a signature mismatch,
        // which arrives as a 403 and looks nothing like a hashing problem.
        // Harmless if the endpoint is ever pointed straight at a Function URL —
        // it is then just an unread header.
        ..headers['x-amz-content-sha256'] = payloadHash(body)
        // The Supabase token rides in its OWN header, not Authorization.
        // CloudFront's OAC signs origin requests by writing Authorization, so a
        // token placed there is overwritten at the edge and the advisor sees no
        // token at all — which surfaces as "your session has expired" on a
        // perfectly good session. _headers still sets Authorization for the
        // direct paths; this is the copy that survives the signing.
        ..headers['x-nudgr-authorization'] = _headers['Authorization'] ?? ''
        ..body = body;

      final response = await client
          .send(request)
          .timeout(const Duration(seconds: advisorTimeoutSeconds));

      if (response.statusCode != 200) {
        // A non-200 still has its whole body available, because the server only
        // commits to streaming once it has decided the turn is valid.
        final text = await response.stream.bytesToString();
        throw _advisorHttpFailure(response.statusCode, text);
      }

      // Framing lives in parseAdvisorFrames, which is where the
      // chunk-boundary rules are stated and tested.
      yield* parseAdvisorFrames(response.stream
          .timeout(const Duration(seconds: advisorTimeoutSeconds)));
    } on AdvisorFrameException catch (e) {
      switch (e.reason) {
        case AdvisorFrameFailure.unreadableFrame:
          throw const AiCoachException(
              'The advisor sent back something unreadable. Try again.');
        case AdvisorFrameFailure.noTerminator:
          throw const AiCoachException(
              'The advisor was cut off mid-answer. Try again.',
              retryable: true);
      }
    } on AiCoachException {
      rethrow;
    } catch (e) {
      debugPrint('CloudAiCoachService[adviseFinance] stream error: $e');
      throw AiCoachException(_unreachableMessage('Advisor'), retryable: true);
    } finally {
      client.close();
    }
  }

  /// The pre-streaming path, kept for builds without [_advisorEndpoint].
  ///
  /// Emits the same event sequence as the streamed path so callers need only
  /// one code path: the whole reply arrives as a single delta followed by
  /// `end`. It is still bounded by the gateway's 30s ceiling.
  Stream<AdvisorEvent> _adviseFinanceBuffered(String body) async* {
    http.Response response;
    try {
      response = await http
          .post(Uri.parse(_endpoint), headers: _headers, body: body)
          .timeout(const Duration(seconds: advisorTimeoutSeconds));
    } catch (e) {
      debugPrint('CloudAiCoachService[adviseFinance] network error: $e');
      throw AiCoachException(_unreachableMessage('Advisor'), retryable: true);
    }

    if (response.statusCode != 200) {
      debugPrint('CloudAiCoachService[adviseFinance] '
          'server error HTTP ${response.statusCode}: ${response.body}');
      throw _advisorHttpFailure(response.statusCode, response.body);
    }

    final AdvisorReply reply;
    try {
      reply = AdvisorReply.fromJson(
          jsonDecode(response.body) as Map<String, Object?>);
    } catch (e) {
      debugPrint('CloudAiCoachService[adviseFinance] parse error: $e');
      throw const AiCoachException(
          'The advisor sent back something unreadable. Try again.');
    }

    yield const AdvisorEvent.start();
    if (reply.text.isNotEmpty) yield AdvisorEvent.delta(reply.text);
    yield AdvisorEvent.end(reply);
  }

  /// Maps an advisor HTTP status onto the message the user should read.
  ///
  /// Shared by both transports so a 429 does not read as an outage on one and a
  /// limit on the other.
  AiCoachException _advisorHttpFailure(int status, String body) {
    // 401 is the advisor's own answer: it read the token and refused it.
    if (status == 401) {
      return const AiCoachException(
          'Your session has expired. Sign in again to use the advisor.');
    }
    // 403 is NOT. Nothing in the advisor returns 403 — it answers a bad token
    // with 401 — so a 403 came from the platform in front of it refusing the
    // request before it arrived. Telling the user to sign in would send them to
    // re-authenticate a session that is perfectly good, which is exactly the
    // wrong place to look: the endpoint is misconfigured, not their account.
    if (status == 403) {
      debugPrint('CloudAiCoachService[adviseFinance] '
          'endpoint refused the request (403): $body');
      return const AiCoachException(
          'The advisor endpoint is refusing requests. This is a '
          'configuration problem on our side, not your account.');
    }
    if (status == 429) {
      return const AiCoachException(
          'The advisor hit its daily limit. Try again tomorrow.');
    }
    if (status == 503) {
      return const AiCoachException(
          'The advisor is temporarily unavailable. Try again in a moment.',
          retryable: true);
    }
    debugPrint('CloudAiCoachService[adviseFinance] HTTP $status: $body');
    return const AiCoachException(
        'The advisor had a hiccup on our end. Try again in a moment.',
        retryable: true);
  }

  // ── Parse food ────────────────────────────────────────────────────────────

  @override
  Future<FoodParseResult?> parseFood(String description) async => null;

  // ── Extract food items ────────────────────────────────────────────────────
  // Cloud path always uses parseFoodWithCandidates — this op is unreachable.

  @override
  Future<List<ExtractedFoodItem>?> extractFoodItems(String text) async => null;

  // ── Parse food with candidates (Plan 026) ────────────────────────────────

  @override
  Future<ParseFoodResult?> parseFoodWithCandidates(
    String text,
    List<FoodSearchCandidate> candidates,
  ) async {
    final result = await _call('parseFoodWithCandidates', {
      'text': text,
      'candidates': candidates
          .take(15)
          .map((c) => {
                'food_id': c.entry.id,
                'name': c.entry.name,
                'cal_per_100g': c.entry.caloriesPer100g,
                if (c.entry.proteinPer100g != null)
                  'protein_per_100g': c.entry.proteinPer100g,
                if (c.entry.carbsPer100g != null)
                  'carbs_per_100g': c.entry.carbsPer100g,
                if (c.entry.fatPer100g != null)
                  'fat_per_100g': c.entry.fatPer100g,
              })
          .toList(),
    });
    if (result == null) return null;
    try {
      final rawItems = result['items'] as List<dynamic>;
      final parsed = <ExtractedFoodItem>[];
      for (final raw in rawItems.cast<Map<String, dynamic>>()) {
        final name = (raw['name'] as String?) ?? '';
        if (name.isEmpty) continue;
        final macrosJson = raw['estimated_macros'] as Map<String, dynamic>?;
        final macros = macrosJson == null
            ? null
            : EstimatedMacros(
                calories: (macrosJson['calories'] as num?)?.toDouble() ?? 0,
                proteinG: (macrosJson['protein_g'] as num?)?.toDouble() ?? 0,
                carbsG: (macrosJson['carbs_g'] as num?)?.toDouble() ?? 0,
                fatG: (macrosJson['fat_g'] as num?)?.toDouble() ?? 0,
              );
        // For single-item parses, preserve the user's original phrasing
        // (e.g. "100g plain fried chicken") as the chip label. For multi-item
        // parses we have no per-item source span, so the AI-normalized name is
        // the best we can do.
        final rawText = rawItems.length == 1 ? text : name;
        parsed.add(ExtractedFoodItem(
          name: name,
          grams: (raw['grams'] as num?)?.toDouble() ?? 100,
          hydeDescription: (raw['hyde'] as String?) ?? '',
          rawText: rawText,
          resolvedFoodId: raw['food_id'] as String?,
          resolverConfidence: (raw['confidence'] as num?)?.toDouble() ?? 0.0,
          estimatedMacros: macros,
          macroFallback: raw['macro_fallback'] as bool? ?? false,
        ));
      }
      return ParseFoodResult(
        items: parsed,
        intent: ParseFoodResult.intentFromJson(result['intent'] as String?),
      );
    } catch (e) {
      debugPrint('CloudAiCoachService.parseFoodWithCandidates parse error: $e');
      return null;
    }
  }

  // ── Parse food from image (Plan 029) ──────────────────────────────────────

  @override
  Future<PhotoParseResult> parseFoodFromImage(
    Uint8List imageBytes,
    String mimeType,
    String? caption,
  ) async {
    if (!isAvailable) {
      return const PhotoParseResult(PhotoParseStatus.unavailable);
    }

    final payload = <String, dynamic>{
      'image_base64': base64Encode(imageBytes),
      'mime_type': mimeType,
      if (caption != null && caption.trim().isNotEmpty)
        'caption': caption.trim(),
    };

    http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(_endpoint),
            headers: _headers,
            body: jsonEncode({'op': 'parseFoodFromImage', 'payload': payload}),
          )
          .timeout(const Duration(seconds: _timeoutSeconds));
    } catch (e) {
      // Transport-level failure: no connection, DNS, or the request timed out
      // before any response. This is the genuine "check your connection" case.
      debugPrint('CloudAiCoachService[parseFoodFromImage] network error: $e');
      return PhotoParseResult(PhotoParseStatus.networkError, detail: '$e');
    }

    // The server enforces the per-user daily cap (Plan 034 SEV-1) and returns
    // 429 when it's reached — surface that distinctly so the UI can explain it.
    if (response.statusCode == 429) {
      return const PhotoParseResult(PhotoParseStatus.rateLimited);
    }
    if (response.statusCode != 200) {
      // Reached the backend, but it errored (5xx, auth, unhandled op, …). The
      // connection is fine — do NOT tell the user to check it.
      final bodySnippet = response.body.length > 300
          ? '${response.body.substring(0, 300)}…'
          : response.body;
      debugPrint('CloudAiCoachService[parseFoodFromImage] '
          'server error HTTP ${response.statusCode}: $bodySnippet');
      return PhotoParseResult(
        PhotoParseStatus.serverError,
        httpStatus: response.statusCode,
        detail: bodySnippet,
      );
    }

    try {
      final result = jsonDecode(response.body) as Map<String, dynamic>;
      final intentStr = result['intent'] as String?;
      if (intentStr == 'no_food') {
        return const PhotoParseResult(PhotoParseStatus.noFood);
      }
      final items = _photoItemsFromJson(result['items'] as List<dynamic>?);
      if (items.isEmpty) {
        return const PhotoParseResult(PhotoParseStatus.noFood);
      }
      return PhotoParseResult(
        PhotoParseStatus.ok,
        items: items,
        intent: ParseFoodResult.intentFromJson(intentStr),
      );
    } catch (e) {
      // 200 OK but the body wasn't the JSON shape we expected.
      debugPrint('CloudAiCoachService.parseFoodFromImage parse error: $e');
      return PhotoParseResult(PhotoParseStatus.failed, detail: '$e');
    }
  }

  /// Map the Lambda's `items` array into [ExtractedFoodItem]s. Photo items
  /// always carry a null `food_id` and a populated macro estimate.
  List<ExtractedFoodItem> _photoItemsFromJson(List<dynamic>? rawItems) {
    final parsed = <ExtractedFoodItem>[];
    for (final raw in (rawItems ?? const []).cast<Map<String, dynamic>>()) {
      final name = (raw['name'] as String?) ?? '';
      if (name.isEmpty) continue;
      final macrosJson = raw['estimated_macros'] as Map<String, dynamic>?;
      final macros = macrosJson == null
          ? null
          : EstimatedMacros(
              calories: (macrosJson['calories'] as num?)?.toDouble() ?? 0,
              proteinG: (macrosJson['protein_g'] as num?)?.toDouble() ?? 0,
              carbsG: (macrosJson['carbs_g'] as num?)?.toDouble() ?? 0,
              fatG: (macrosJson['fat_g'] as num?)?.toDouble() ?? 0,
            );
      parsed.add(ExtractedFoodItem(
        name: name,
        grams: (raw['grams'] as num?)?.toDouble() ?? 100,
        hydeDescription: (raw['hyde'] as String?) ?? '',
        rawText: name,
        resolvedFoodId: null, // photo items never resolve to a DB row
        resolverConfidence: (raw['confidence'] as num?)?.toDouble() ?? 0.0,
        estimatedMacros: macros,
        macroFallback: raw['macro_fallback'] as bool? ?? false,
      ));
    }
    return parsed;
  }

  // ── Parse receipt from image ──────────────────────────────────────────────

  @override
  Future<ReceiptParseResult> parseReceiptFromImage(
    Uint8List imageBytes,
    String mimeType,
    String? note,
  ) async {
    // Receipt scanning is a logging feature (like the finance classifier), so
    // it gates on transport only — no Cloud AI opt-in required. It still needs
    // the endpoint compiled in and a signed-in user.
    if (!isAvailable) {
      return const ReceiptParseResult(ReceiptParseStatus.unavailable);
    }

    final payload = <String, dynamic>{
      'image_base64': base64Encode(imageBytes),
      'mime_type': mimeType,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    };

    http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(_endpoint),
            headers: _headers,
            body:
                jsonEncode({'op': 'parseReceiptFromImage', 'payload': payload}),
          )
          .timeout(const Duration(seconds: _timeoutSeconds));
    } catch (e) {
      // Transport-level failure: no connection, DNS, or timeout before any
      // response. The genuine "check your connection" case.
      debugPrint(
          'CloudAiCoachService[parseReceiptFromImage] network error: $e');
      return ReceiptParseResult(ReceiptParseStatus.networkError, detail: '$e');
    }

    // The server enforces the per-user daily cap and returns 429 when reached.
    if (response.statusCode == 429) {
      return const ReceiptParseResult(ReceiptParseStatus.rateLimited);
    }
    if (response.statusCode != 200) {
      final bodySnippet = response.body.length > 300
          ? '${response.body.substring(0, 300)}…'
          : response.body;
      debugPrint('CloudAiCoachService[parseReceiptFromImage] '
          'server error HTTP ${response.statusCode}: $bodySnippet');
      return ReceiptParseResult(
        ReceiptParseStatus.serverError,
        httpStatus: response.statusCode,
        detail: bodySnippet,
      );
    }

    try {
      final result = jsonDecode(response.body) as Map<String, dynamic>;
      return ReceiptParseResult.fromJson(result);
    } catch (e) {
      // 200 OK but the body wasn't the shape we expected.
      debugPrint('CloudAiCoachService.parseReceiptFromImage parse error: $e');
      return ReceiptParseResult(ReceiptParseStatus.failed, detail: '$e');
    }
  }

  // ── Unified photo classifier (receipt / history / meal) ───────────────────

  @override
  Future<PhotoClassifyResult> classifyPhoto({
    required List<PhotoUploadImage> images,
    String? note,
    List<FinancialAccount> accounts = const [],
    List<FinanceCategory> categories = const [],
    DateTime? now,
  }) async {
    if (!isAvailable) {
      return const PhotoClassifyResult(PhotoClassifyStatus.unavailable);
    }
    if (images.isEmpty) {
      return const PhotoClassifyResult(PhotoClassifyStatus.unrecognized);
    }

    final clock = now ?? DateTime.now();
    final today =
        '${clock.year.toString().padLeft(4, '0')}-${clock.month.toString().padLeft(2, '0')}-${clock.day.toString().padLeft(2, '0')}';

    final payload = <String, dynamic>{
      'images': [
        for (final img in images)
          {
            'image_base64': base64Encode(img.bytes),
            'mime_type': ImageCompressor.detectMimeType(
              img.bytes,
              fallback: img.mimeType,
            ),
          },
      ],
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      if (accounts.isNotEmpty)
        'accounts': [
          for (final a in accounts.where((a) => a.isActive))
            {
              'name': a.name,
              'kind': a.category.name,
              if (a.isLiability) 'liability': true,
            },
        ],
      if (categories.isNotEmpty)
        'categories': [
          for (final c
              in categories.where((c) => c.type != CategoryType.transfer))
            {'name': c.name, 'type': c.type.name},
        ],
      'today': today,
    };

    http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(_endpoint),
            headers: _headers,
            body: jsonEncode({'op': 'classifyPhoto', 'payload': payload}),
          )
          .timeout(const Duration(seconds: 45));
    } catch (e) {
      debugPrint('CloudAiCoachService[classifyPhoto] network error: $e');
      return PhotoClassifyResult(PhotoClassifyStatus.networkError,
          detail: '$e');
    }

    if (response.statusCode == 429) {
      return const PhotoClassifyResult(PhotoClassifyStatus.rateLimited);
    }
    if (response.statusCode != 200) {
      final bodySnippet = response.body.length > 300
          ? '${response.body.substring(0, 300)}…'
          : response.body;
      debugPrint('CloudAiCoachService[classifyPhoto] '
          'server error HTTP ${response.statusCode}: $bodySnippet');
      return PhotoClassifyResult(
        PhotoClassifyStatus.serverError,
        httpStatus: response.statusCode,
        detail: bodySnippet,
      );
    }

    try {
      final result = jsonDecode(response.body) as Map<String, dynamic>;
      return PhotoClassifyResult.fromJson(result);
    } catch (e) {
      debugPrint('CloudAiCoachService.classifyPhoto parse error: $e');
      return PhotoClassifyResult(PhotoClassifyStatus.failed, detail: '$e');
    }
  }

  // ── Estimate macros ───────────────────────────────────────────────────────

  @override
  Future<AiMealEstimate?> estimateMacros(String description) async {
    final result = await _call('estimateMacros', {'description': description});
    if (result == null) return null;
    try {
      final calories = (result['calories'] as num?)?.toInt() ?? 0;
      return AiMealEstimate(
        totalCalories: calories,
        confidence: 0.8,
        items: [
          AiItemEstimate(
            name: description,
            calories: calories,
            protein: (result['protein_g'] as num?)?.toDouble(),
            carbs: (result['carbs_g'] as num?)?.toDouble(),
            fat: (result['fat_g'] as num?)?.toDouble(),
          ),
        ],
      );
    } catch (e) {
      debugPrint('CloudAiCoachService.estimateMacros parse error: $e');
      return null;
    }
  }

  @override
  Future<List<AiItemEstimate>?> estimateMacrosForItems(
          List<AiParsedFood> items) async =>
      null;

  @override
  Future<List<AiParsedFood>?> normalizeFoodInput(
          List<String> fragments) async =>
      null;

  // ── Disambiguate food ─────────────────────────────────────────────────────

  @override
  Future<FoodDisambiguation?> disambiguateFood(
    String userQuery,
    List<FoodSearchCandidate> candidates,
  ) async {
    if (candidates.isEmpty) return null;
    final result = await _call('disambiguateFood', {
      'query': userQuery,
      'candidates': candidates
          .take(5)
          .map((c) => {'food_id': c.entry.id, 'name': c.entry.name})
          .toList(),
    });
    if (result == null) return null;
    final foodId = result['foodId'] as String?;
    final confidence = (result['confidence'] as num?)?.toDouble() ?? 0.0;
    if (foodId == null) return null;
    return FoodDisambiguation(foodId: foodId, confidence: confidence);
  }

  // ── Finance classifier (Bedrock Haiku via the `classifyFinance` op) ───────

  @override
  Future<ClassifierStep?> runFinanceClassifierStep({
    required List<LedgerChatTurn> conversation,
    required PreparseResult preparse,
    required List<FinanceCategory> categories,
    required List<FinancialAccount> accounts,
    required Map<String, String> learnedMappings,
    required int turnCount,
  }) async {
    // Bedrock is the default Quick Add classifier regardless of the Cloud AI
    // opt-in toggle, but it still needs the endpoint + a signed-in user. Bail
    // to the next tier (on-device, then the form) when transport is missing.
    if (!isAvailable) return null;

    // Hard turn budget — mirror the on-device tier so the clarify loop can't
    // burn the daily Bedrock cap.
    if (turnCount >= kMaxFinanceClarifyTurns) {
      return StepGiveUp(
        reason: 'Took too many tries — opening the form.',
        partialDraft: preparse.toDraft(),
      );
    }

    // Only top-level, active accounts are loggable via chat (Plan 026 §4) —
    // same filter the on-device tier and parser use.
    final activeAccounts = accounts
        .where((a) => a.isActive && !a.isSubAccount && !a.isCustodian)
        .toList();

    final prompt = buildFinanceClassifierPrompt(
      conversation: conversation,
      preparse: preparse,
      categories: categories,
      accounts: activeAccounts,
      learnedMappings: learnedMappings,
    );

    // Returns null on any transport/Bedrock error → the presenter falls back to
    // the on-device model, then the form. requireOptIn:false → runs without the
    // Cloud AI toggle.
    final result = await _call('classifyFinance', {'prompt': prompt});
    final text = result?['text'] as String?;
    if (text == null || text.isEmpty) return null;

    return parseFinanceClassifierResponse(
      text: text,
      accounts: activeAccounts,
      categories: categories,
      preparse: preparse,
    );
  }

  // ── Finance extraction (Plan 058) ─────────────────────────────────────────

  /// One call over the whole message. This is the primary logging path; the
  /// per-fragment classifier above is kept for the clarify loop and for the
  /// regex fallback that runs when this tier has no transport.
  @override
  Future<ExtractionResult?> extractFinanceEntries({
    required String message,
    required List<FinanceCategory> categories,
    required List<FinancialAccount> accounts,
    required Map<String, String> learnedMappings,
    required String Function(String categoryId) categoryNameFor,
    DateTime? now,
  }) async {
    if (!isAvailable) return null;

    // Same pool the rest of chat logging uses: sub-accounts (savings pockets)
    // and custodian holdings are not loggable by chat (Plan 026 §4).
    final activeAccounts = accounts
        .where((a) => a.isActive && !a.isSubAccount && !a.isCustodian)
        .toList();
    if (activeAccounts.isEmpty) return null;

    final clock = now ?? DateTime.now();
    final prompt = buildFinanceExtractionPrompt(
      message: message,
      categories: categories,
      accounts: activeAccounts,
      learnedMappings: learnedMappings,
      now: clock,
      categoryNameFor: categoryNameFor,
    );

    // requireOptIn:false — logging is the default Quick Add path and does not
    // wait on the Cloud AI toggle, matching runFinanceClassifierStep.
    final result = await _call('classifyFinance', {'prompt': prompt});
    final text = result?['text'] as String?;
    if (text == null || text.isEmpty) return null;

    return parseFinanceExtractionResponse(
      text: text,
      accounts: activeAccounts,
      categories: categories,
      now: clock,
    );
  }

  /// Nudgy's Gemini Decision triage for a captured Android notification.
  /// Uses `op: triageNotification` (`gemini-decision-1`, 0 output tokens,
  /// outside the Bedrock daily cap) to decide real transaction vs. marketing
  /// noise and suggest flow type, account (using `accountLast4`), and category.
  Future<CaptureAiDecision?> classifyCapturedNotification({
    required RawCapture raw,
    required List<FinancialAccount> accounts,
    required List<FinanceCategory> categories,
  }) async {
    if (!isAvailable) return null;
    final activeAccounts = accounts
        .where((a) => a.isActive && !a.isCustodian)
        .toList(growable: false);
    final labelToAccountId = <String, String>{};
    final accountLabels = <String>[];
    for (final a in activeAccounts) {
      final label = a.accountLast4 != null
          ? '${a.name} (ending ${a.accountLast4})'
          : a.name;
      accountLabels.add(label);
      labelToAccountId[label.toLowerCase()] = a.id;
      labelToAccountId[a.name.toLowerCase()] = a.id;
    }
    final activeCategories = categories
        .where((c) => c.type != CategoryType.transfer)
        .toList(growable: false);
    final catNameToId = <String, String>{
      for (final c in activeCategories) c.name.toLowerCase(): c.id,
    };

    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: _headers,
            body: jsonEncode({
              'op': 'triageNotification',
              'payload': {
                'app': raw.appLabel.isNotEmpty ? raw.appLabel : raw.packageName,
                'title': raw.title,
                'text': raw.text,
                if (accountLabels.isNotEmpty) 'accounts': accountLabels,
                if (activeCategories.isNotEmpty)
                  'categories': [for (final c in activeCategories) c.name],
              },
            }),
          )
          .timeout(_routeTimeout);
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is! Map<String, dynamic> || body['enabled'] != true) {
        return null;
      }
      final isTxn = body['is_transaction'];
      if (isTxn is! bool) return null;
      if (!isTxn) return const CaptureAiDecision(isTransaction: false);

      TransactionType? flowType;
      final rawFlow = (body['flow_type'] as String?)?.toLowerCase().trim();
      if (rawFlow == 'outflow') {
        flowType = TransactionType.outflow;
      } else if (rawFlow == 'inflow') {
        flowType = TransactionType.inflow;
      } else if (rawFlow == 'transfer') {
        flowType = TransactionType.transfer;
      }

      final rawAcc =
          (body['suggested_account'] as String?)?.toLowerCase().trim();
      final accountId = rawAcc != null ? labelToAccountId[rawAcc] : null;

      final rawCat =
          (body['suggested_category'] as String?)?.toLowerCase().trim();
      final categoryId = flowType == TransactionType.transfer
          ? FinanceCategory.transferCategoryId
          : (rawCat != null ? catNameToId[rawCat] : null);

      return CaptureAiDecision(
        isTransaction: true,
        type: flowType,
        accountId: accountId,
        categoryId: categoryId,
      );
    } catch (e) {
      debugPrint('CloudAiCoachService[triageNotification] error: $e');
      return null;
    }
  }

  // ── Internals ─────────────────────────────────────────────────────────────

  /// Builds the `payload` of a `respond` request. Pure, so tests can verify
  /// serialization without a live endpoint.
  @visibleForTesting
  static Map<String, Object?> respondPayload({
    required List<AiChatMessage> messages,
    required AiCoachContext context,
    bool isThinking = false,
  }) =>
      {
        'isThinking': isThinking,
        'context': contextToJson(context),
        'messages': messages
            .where((m) => m.role != AiChatRole.assistant || m.text.isNotEmpty)
            .map((m) => {
                  'role': m.role == AiChatRole.user ? 'user' : 'assistant',
                  'text': m.text,
                })
            .toList(),
      };

  /// Serializes [AiCoachContext] for the cloud `respond` op, omitting unset
  /// optional fields.
  @visibleForTesting
  static Map<String, dynamic> contextToJson(AiCoachContext ctx) => {
        'entryPoint': ctx.entryPoint.name,
        'isFasting': ctx.isFasting,
        'fastingStreak': ctx.fastingStreak,
        'playerLevel': ctx.playerLevel,
        'playerXp': ctx.playerXp,
        'playerHp': ctx.playerHp,
        if (ctx.elapsedFastMinutes != null)
          'elapsedFastMinutes': ctx.elapsedFastMinutes,
        if (ctx.fastingGoalHours != null)
          'fastingGoalHours': ctx.fastingGoalHours,
        if (ctx.todayCalories != null) 'todayCalories': ctx.todayCalories,
        if (ctx.calorieGoal != null) 'calorieGoal': ctx.calorieGoal,
        if (ctx.todayProtein != null) 'todayProtein': ctx.todayProtein,
        if (ctx.todayCarbs != null) 'todayCarbs': ctx.todayCarbs,
        if (ctx.todayFat != null) 'todayFat': ctx.todayFat,
        if (ctx.proteinGoal != null) 'proteinGoal': ctx.proteinGoal,
        if (ctx.carbsGoal != null) 'carbsGoal': ctx.carbsGoal,
        if (ctx.fatGoal != null) 'fatGoal': ctx.fatGoal,
        if (ctx.tdeeCalories != null) 'tdeeCalories': ctx.tdeeCalories,
        if (ctx.latestWeightKg != null) 'latestWeightKg': ctx.latestWeightKg,
        if (ctx.todayMealsSummary != null)
          'todayMealsSummary': ctx.todayMealsSummary,
        if (ctx.questsSummary != null) 'questsSummary': ctx.questsSummary,
        if (ctx.todaySteps != null) 'todaySteps': ctx.todaySteps,
        if (ctx.latestInsight != null) 'latestInsight': ctx.latestInsight,
        if (ctx.monthBudget != null) 'monthBudget': ctx.monthBudget,
        if (ctx.monthSpent != null) 'monthSpent': ctx.monthSpent,
        if (ctx.selectedMonth != null) 'selectedMonth': ctx.selectedMonth,
        'personaPreset': ctx.nudgyPersona.preset.storageKey,
        if (ctx.nudgyPersona.hasCustomStyle)
          'customPersona': ctx.nudgyPersona.customStyle,
      };

  @override
  Future<String?> generateFinancialAnalysis({
    required FinancialPeriodFacts facts,
  }) async {
    final result = await _call(
      'summarizeFinance',
      {
        'facts': facts.toCompactPromptJson(),
        'cadence': facts.cadence.name,
        'periodKey': facts.periodKey,
      },
    );
    final raw = result?['analysisJson'] as String?;
    return (raw == null || raw.trim().isEmpty) ? null : raw.trim();
  }
}
