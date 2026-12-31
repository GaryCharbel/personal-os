import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/services/ai_errors.dart';
import '../../domain/services/chat_request.dart';
import '../logger.dart';
import 'message_stream.dart';
import 'sse_parser.dart';

/// What a connection test found.
sealed class ConnectionResult {
  const ConnectionResult();
}

/// The key works: Anthropic answered the test.
class ConnectionOk extends ConnectionResult {
  const ConnectionOk();
}

class ConnectionFailed extends ConnectionResult {
  const ConnectionFailed(this.failure);
  final AiFailure failure;
}

/// A minimal client for Anthropic's API over package:http: the connection
/// test and a streamed message. It never retries and never follows a
/// redirect (the key must not be sent on to another address), and logs
/// only the status, the failure kind, the model, token counts and the time
/// taken: never the key, a header, a body or any message text.
class AnthropicClient {
  AnthropicClient(
    this._http, {
    Uri? baseUrl,
    this.timeout = const Duration(seconds: 15),
  }) : baseUrl = baseUrl ?? Uri.parse('https://api.anthropic.com');

  final http.Client _http;
  final Uri baseUrl;

  /// How long a request may take before the app gives up on it.
  final Duration timeout;

  /// The API version this client is written against (the
  /// `anthropic-version` header; see platform.claude.com/docs/en/api/
  /// versioning, read 2026-12-30).
  static const apiVersion = '2026-10-21';

  /// Checks [apiKey] by listing the models it can use (GET /v1/models,
  /// one item). That call sends no message, so it uses no tokens. Only a
  /// 200 whose body holds the `data` list counts as a pass; a redirect or
  /// any other 200 means something else answered.
  Future<ConnectionResult> testConnection(String apiKey) async {
    final watch = Stopwatch()..start();
    final uri = baseUrl.replace(
      path: '/v1/models',
      queryParameters: const {'limit': '1'},
    );
    ConnectionResult result;
    int? status;
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll({
        // The current way to send a key; x-api-key is the legacy one.
        // Only one of the two may be sent.
        'authorization': 'Bearer $apiKey',
        'anthropic-version': apiVersion,
      });
    try {
      final response = await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
      status = response.statusCode;
      if (status == 200) {
        result = _listsModels(response.body)
            ? const ConnectionOk()
            : ConnectionFailed(
                classifyAiFailure(status: status, unexpectedBody: true),
              );
      } else {
        final error = parseAiErrorBody(response.body);
        result = ConnectionFailed(
          classifyAiFailure(
            status: status,
            errorType: error.type,
            errorCode: error.code,
            limitReached: error.limitReached,
          ),
        );
      }
    } on TimeoutException {
      result = ConnectionFailed(classifyAiFailure(timedOut: true));
    } on SocketException {
      result = ConnectionFailed(classifyAiFailure(offline: true));
    } on HandshakeException {
      result = ConnectionFailed(classifyAiFailure(offline: true));
    } on http.ClientException {
      // (how package:http reports a connection that failed)
      result = ConnectionFailed(classifyAiFailure(offline: true));
    }
    watch.stop();
    log.info('ai connection test', {
      'status': status,
      'result': switch (result) {
        ConnectionOk() => 'ok',
        ConnectionFailed(:final failure) => failure.kind,
      },
      'ms': watch.elapsedMilliseconds,
    });
    return result;
  }

  /// Sends [request] to the Messages API (POST /v1/messages with
  /// `"stream": true`) using [apiKey], and streams the answer as it is
  /// written: [StreamText] pieces, then exactly one last update
  /// ([StreamDone], [StreamFailed] or [StreamCancelled]), then the stream
  /// closes.
  ///
  /// When [cancel] completes (Stop), or the listener cancels, the request
  /// is aborted: the connection is closed, nothing more is read, and the
  /// last update is a [StreamCancelled] with the usage reported so far.
  /// [timeout] (the client's own when null) bounds the wait for the answer
  /// to start and each wait between two pieces of it. Nothing is retried.
  Stream<StreamUpdate> streamMessage(
    String apiKey,
    ChatRequest request, {
    Future<void>? cancel,
    Duration? timeout,
  }) {
    final wait = timeout ?? this.timeout;
    final abort = Completer<void>();
    final decoder = MessageStreamDecoder();
    final out = StreamController<StreamUpdate>();
    final watch = Stopwatch();
    int? status;
    var done = false;

    void finish(StreamUpdate last) {
      if (done) return;
      done = true;
      if (!abort.isCompleted) abort.complete();
      watch.stop();
      final usage = switch (last) {
        StreamDone(:final usage) => usage,
        StreamFailed(:final usage) => usage,
        StreamCancelled(:final usage) => usage,
        StreamText() => null,
      };
      log.info('ai message', {
        'status': status,
        'result': switch (last) {
          StreamDone(:final stopReason) => stopReason,
          StreamFailed(:final failure) => failure.kind,
          StreamCancelled() => 'stopped',
          StreamText() => null,
        },
        'model': request.model,
        'inputTokens': usage?.input,
        'outputTokens': usage?.output,
        'cacheReadTokens': usage?.cacheRead,
        'cacheWriteTokens': usage?.cacheWrite,
        'ms': watch.elapsedMilliseconds,
      });
      if (!out.isClosed) {
        out.add(last);
        out.close();
      }
    }

    void stop() => finish(StreamCancelled(usage: decoder.usage));

    Future<void> run() async {
      watch.start();
      final uri = baseUrl.replace(path: '/v1/messages');
      final http.BaseRequest req =
          http.AbortableRequest('POST', uri, abortTrigger: abort.future)
            ..followRedirects = false
            ..headers.addAll({
              'authorization': 'Bearer $apiKey',
              'anthropic-version': apiVersion,
              'content-type': 'application/json',
              'accept': 'text/event-stream',
            })
            ..body = jsonEncode(_messageBody(request));
      try {
        final response = await _http.send(req).timeout(wait);
        if (done) return;
        status = response.statusCode;
        if (response.statusCode != 200) {
          final String body;
          try {
            body = await response.stream.bytesToString().timeout(wait);
          } on Object {
            // A 402 is a billing refusal whatever its body would have said,
            // so a body that can't be read must not hide it.
            if (response.statusCode != 402) rethrow;
            if (done) return;
            finish(
              StreamFailed(
                classifyAiFailure(status: 402),
                reach: RequestReach.refused,
              ),
            );
            return;
          }
          final error = parseAiErrorBody(body);
          finish(
            StreamFailed(
              classifyAiFailure(
                status: response.statusCode,
                errorType: error.type,
                errorCode: error.code,
                limitReached: error.limitReached,
              ),
              reach: RequestReach.refused,
            ),
          );
          return;
        }
        final type = response.headers['content-type'] ?? '';
        if (!type.contains('text/event-stream')) {
          finish(
            StreamFailed(classifyAiFailure(status: 200, unexpectedBody: true)),
          );
          return;
        }
        final parser = SseParser();
        await for (final chunk
            in response.stream
                .transform(const Utf8Decoder(allowMalformed: true))
                .timeout(wait)) {
          if (done) return;
          for (final event in parser.add(chunk)) {
            for (final update in decoder.add(event)) {
              if (decoder.finished) {
                finish(update);
                return;
              }
              out.add(update);
            }
          }
        }
        parser.close();
        // (The stream ended without the message's end: cut off.)
        final last = decoder.end();
        if (last != null) finish(last);
      } on http.RequestAbortedException {
        stop();
      } on TimeoutException {
        finish(
          StreamFailed(classifyAiFailure(timedOut: true), usage: decoder.usage),
        );
      } on Object catch (e) {
        if (done) return;
        final lostConnection =
            e is SocketException ||
            e is HandshakeException ||
            e is http.ClientException;
        if (!lostConnection) log.error('ai message failed unexpectedly', e);
        // A connection that failed before the answer began is offline; one
        // lost part way through is a cut-off answer. Only a failure that
        // proves nothing went out counts as never sent.
        final failure = lostConnection
            ? classifyAiFailure(offline: status == null, cutOff: status != null)
            : classifyAiFailure();
        finish(
          StreamFailed(
            failure,
            usage: decoder.usage,
            reach: status == null && provesNotSent(e)
                ? RequestReach.notSent
                : RequestReach.maybeProcessed,
          ),
        );
      }
    }

    unawaited(cancel?.whenComplete(stop));
    out
      ..onListen = (() => unawaited(run()))
      ..onCancel = stop;
    return out.stream;
  }

  /// The JSON body of a streamed Messages request for [request].
  static Map<String, Object?> _messageBody(ChatRequest request) => {
    'model': request.model,
    'max_tokens': request.maxTokens,
    'stream': true,
    'system': request.system,
    'messages': [
      for (final t in request.turns) {'role': t.role.name, 'content': t.text},
    ],
  };

  /// Whether [body] is a model list: a JSON object with a `data` list.
  static bool _listsModels(String body) {
    try {
      final json = jsonDecode(body);
      return json is Map && json['data'] is List;
    } on FormatException {
      return false;
    }
  }
}

/// The OS error codes that prove a connection was refused, per system:
/// Windows reports WSAECONNREFUSED or ERROR_CONNECTION_REFUSED, Linux and
/// macOS their ECONNREFUSED (which differ: 61 is something else on Linux).
const _refusedCodes = {
  'windows': {10061, 1225},
  'linux': {111},
  'android': {111},
  'macos': {61},
  'ios': {61},
};

/// The OS error codes that prove a host name wasn't found (Windows:
/// WSAHOST_NOT_FOUND, WSATRY_AGAIN, WSANO_DATA). Elsewhere the wording
/// says so ("Failed host lookup", which dart:io writes on every system).
const _lookupCodes = {
  'windows': {11001, 11002, 11004},
};

/// Whether [error], thrown before any answer came, proves the request
/// never left this computer, so it can't have been billed: the host
/// wasn't found, the connection was refused, or the TLS handshake failed.
/// Anything else (a reset, a closed connection, a broken pipe) may have
/// come after the request was sent. [os] is the running system
/// (`Platform.operatingSystem`), since error codes differ.
bool provesNotSent(Object error, {String? os}) {
  if (error is HandshakeException) return true;
  if (error is! SocketException) return false;
  final system = os ?? Platform.operatingSystem;
  final message = error.message.toLowerCase();
  if (message.contains('failed host lookup') ||
      message.contains('connection refused')) {
    return true;
  }
  final code = error.osError?.errorCode;
  if (code == null) return false;
  return (_refusedCodes[system]?.contains(code) ?? false) ||
      (_lookupCodes[system]?.contains(code) ?? false);
}
