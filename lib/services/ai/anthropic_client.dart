import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/services/ai_errors.dart';
import '../logger.dart';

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

/// A minimal client for Anthropic's API over package:http. For now it has
/// one call, the connection test. It never retries and never follows a
/// redirect (the key must not be sent on to another address), and logs
/// only the status, the failure kind and the time taken: never the key, a
/// header or a body.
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
