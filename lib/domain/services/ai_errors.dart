/// What a failed request to Anthropic means for the person using the app.
/// Pure: the HTTP status and the error body's type and code go in, an
/// actionable message comes out.
///
/// The statuses and error types follow Anthropic's error reference
/// (platform.claude.com/docs/en/api/errors, read 2026-12-30). The error
/// type wins over the status when both are known, because the API also
/// sends some types (timeout_error) with other statuses; a type this file
/// doesn't know falls back to the status.
library;

import 'dart:convert';

/// The kinds of failure the app tells apart.
enum AiFailureKind {
  invalidKey,
  forbidden,
  badRequest,
  rateLimited,
  billing,
  overloaded,
  serverError,
  timeout,
  offline,
  unknown,
}

/// A classified failure: its kind, the HTTP status when there was one, and
/// a message that says what happened and what to do.
class AiFailure {
  const AiFailure(this.kind, this.message, {this.status});

  final AiFailureKind kind;
  final String message;
  final int? status;

  /// A billing stop: nothing may be retried until the person fixes it
  /// (Anthropic's spend cap keeps failing until access resumes).
  bool get stopsSpending => kind == AiFailureKind.billing;
}

/// The error code Anthropic adds to a 429 when the monthly spend cap was
/// reached rather than a rate limit.
const spendLimitErrorCode = 'enforced_spend_limit_reached';

/// [status] (null when no answer came), the error body's [errorType] and
/// [errorCode] (see [parseAiErrorBody]), whether the app gave up waiting
/// ([timedOut]) or never reached the server ([offline]), as a failure.
AiFailure classifyAiFailure({
  int? status,
  String? errorType,
  String? errorCode,
  bool timedOut = false,
  bool offline = false,
}) {
  final kind = offline
      ? AiFailureKind.offline
      : timedOut
      ? AiFailureKind.timeout
      : errorCode == spendLimitErrorCode
      ? AiFailureKind.billing
      : _byType(errorType) ?? _byStatus(status);
  return AiFailure(kind, _message(kind, status), status: status);
}

AiFailureKind? _byType(String? type) => switch (type) {
  'authentication_error' => AiFailureKind.invalidKey,
  'permission_error' => AiFailureKind.forbidden,
  'billing_error' => AiFailureKind.billing,
  'rate_limit_error' => AiFailureKind.rateLimited,
  'overloaded_error' => AiFailureKind.overloaded,
  'timeout_error' => AiFailureKind.timeout,
  'api_error' => AiFailureKind.serverError,
  'invalid_request_error' ||
  'not_found_error' ||
  'request_too_large' ||
  'conflict_error' => AiFailureKind.badRequest,
  _ => null,
};

AiFailureKind _byStatus(int? status) => switch (status) {
  401 => AiFailureKind.invalidKey,
  403 => AiFailureKind.forbidden,
  402 => AiFailureKind.billing,
  429 => AiFailureKind.rateLimited,
  529 => AiFailureKind.overloaded,
  504 => AiFailureKind.timeout,
  400 || 404 || 409 || 413 => AiFailureKind.badRequest,
  final s? when s >= 500 && s < 600 => AiFailureKind.serverError,
  _ => AiFailureKind.unknown,
};

String _message(AiFailureKind kind, int? status) => switch (kind) {
  AiFailureKind.invalidKey =>
    'Anthropic did not accept this API key. It may be mistyped, disabled, '
        'deleted or expired. Check it in the Claude Console, then replace it here.',
  AiFailureKind.forbidden =>
    'This API key is not allowed to do this. Check the key\'s workspace and '
        'your role in the Claude Console, or create a new key and replace it here.',
  AiFailureKind.badRequest =>
    'Anthropic refused the request. If you set a spend limit in the Claude '
        'Console it may have been reached; check it there, then try again.',
  AiFailureKind.rateLimited =>
    'Anthropic is limiting how often this key can be used right now. Wait a '
        'minute, then try again.',
  AiFailureKind.billing =>
    'Anthropic stopped the request because of billing: no credit left or the '
        'spending limit was reached. Check Billing in the Claude Console, then try again.',
  AiFailureKind.overloaded =>
    'Anthropic is overloaded at the moment. Try again in a few minutes.',
  AiFailureKind.serverError =>
    'Anthropic had a problem on its side. Try again in a few minutes; if it '
        'keeps happening, check Anthropic\'s status page.',
  AiFailureKind.timeout =>
    'Anthropic took too long to answer. Check your internet connection, then try again.',
  AiFailureKind.offline =>
    'Could not reach Anthropic. Check that this computer is online (and that '
        'a firewall or proxy allows api.anthropic.com), then try again.',
  AiFailureKind.unknown =>
    'Anthropic answered in a way the app did not expect'
        '${status == null ? '' : ' (HTTP $status)'}. Try again; if it keeps '
        'failing, check the key in the Claude Console.',
};

/// The error type and code in an Anthropic error body
/// (`{"type":"error","error":{"type":…,"details":{"error_code":…}}}`), as
/// far as [body] has them. Anything else (an HTML page from a proxy, an
/// empty body) gives nulls; the message is never read.
({String? type, String? code}) parseAiErrorBody(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return (type: null, code: null);
    final error = json['error'];
    if (error is! Map) return (type: null, code: null);
    final type = error['type'];
    final details = error['details'];
    final code = details is Map ? details['error_code'] : null;
    return (
      type: type is String ? type : null,
      code: code is String ? code : null,
    );
  } on FormatException {
    return (type: null, code: null);
  }
}
