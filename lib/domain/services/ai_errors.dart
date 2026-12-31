/// What a failed request to Anthropic means for the person using the app.
/// Pure: the HTTP status and the error body's type and code go in, an
/// actionable message comes out.
///
/// The statuses and error types follow Anthropic's error reference
/// (platform.claude.com/docs/en/api/errors, read 2026-12-30). The error
/// type wins over the status when both are known, because the API also
/// sends some types (timeout_error) with other statuses; a type this file
/// doesn't know falls back to the status.
///
/// A spend limit or an empty credit balance can come back as a plain 400
/// (invalid_request_error) that says so only in its message, so
/// [parseAiErrorBody] looks at the message for that one thing
/// (`limitReached`) and keeps nothing else of it.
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

  /// Anthropic answered that it ran out of time (504, timeout_error).
  serverTimeout,

  /// The answer didn't come from Anthropic: a redirect, or a 200 without
  /// the expected body (a proxy or a Wi-Fi sign-in page).
  intercepted,

  /// No answer came before the app gave up waiting.
  timeout,

  /// A streamed answer stopped part way: the connection dropped before
  /// Anthropic said the answer was complete.
  cutOff,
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

/// [status] (null when no answer came), the error body's [errorType],
/// [errorCode] and [limitReached] (see [parseAiErrorBody]), whether a 200
/// came without the body Anthropic sends ([unexpectedBody]), whether the
/// app gave up waiting ([timedOut]), never reached the server ([offline])
/// or lost a streamed answer part way ([cutOff]), as a failure. A 402 is a
/// billing stop whatever its body says.
AiFailure classifyAiFailure({
  int? status,
  String? errorType,
  String? errorCode,
  bool limitReached = false,
  bool unexpectedBody = false,
  bool timedOut = false,
  bool offline = false,
  bool cutOff = false,
}) {
  final kind = offline
      ? AiFailureKind.offline
      : cutOff
      ? AiFailureKind.cutOff
      : timedOut
      ? AiFailureKind.timeout
      : unexpectedBody
      ? AiFailureKind.intercepted
      : status == 402 || errorCode == spendLimitErrorCode || limitReached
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
  'timeout_error' => AiFailureKind.serverTimeout,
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
  504 => AiFailureKind.serverTimeout,
  400 || 404 || 409 || 413 => AiFailureKind.badRequest,
  final s? when s >= 300 && s < 400 => AiFailureKind.intercepted,
  final s? when s >= 500 && s < 600 => AiFailureKind.serverError,
  _ => AiFailureKind.unknown,
};

String _message(AiFailureKind kind, int? status) => switch (kind) {
  AiFailureKind.invalidKey =>
    'Anthropic did not accept this API key. It may be mistyped, disabled, '
        'deleted or expired. Check it in the Claude Console, then delete it here and paste a working key.',
  AiFailureKind.forbidden =>
    'This API key is not allowed to do this. Check the key\'s workspace and '
        'your role in the Claude Console, or create a new key, delete the saved one here and paste the new key.',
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
  AiFailureKind.serverTimeout =>
    'Anthropic took too long to answer. Try again in a minute.',
  AiFailureKind.intercepted =>
    'The answer did not come from Anthropic: a proxy or a Wi-Fi sign-in page '
        'may be in the way. Sign in to the network or check the proxy settings, '
        'then try again.',
  AiFailureKind.timeout =>
    'Anthropic took too long to answer. Check your internet connection, then try again.',
  AiFailureKind.cutOff =>
    'The answer stopped before it finished: the connection to Anthropic '
        'dropped. What arrived is kept. Check your connection, then Retry.',
  AiFailureKind.offline =>
    'Could not reach Anthropic. Check that this computer is online (and that '
        'a firewall or proxy allows api.anthropic.com), then try again.',
  AiFailureKind.unknown =>
    'Anthropic answered in a way the app did not expect'
        '${status == null ? '' : ' (HTTP $status)'}. Try again; if it keeps '
        'failing, check the key in the Claude Console.',
};

/// What [parseAiErrorBody] keeps of an error body: its type, its code, and
/// whether its message says a spend limit or the credit ran out.
typedef AiErrorBody = ({String? type, String? code, bool limitReached});

const AiErrorBody _nothing = (type: null, code: null, limitReached: false);

/// The wording Anthropic uses when a spend limit was reached or the credit
/// balance ran out ("You have reached your specified API usage limits",
/// "Your credit balance is too low").
final _limitWords = RegExp(
  r'usage limit|spend(ing)? limit|credit balance is too low',
  caseSensitive: false,
);

/// Whether an error [message] says a spend limit was reached or the credit
/// ran out. The message is only matched, never kept.
bool namesSpendLimit(String message) => _limitWords.hasMatch(message);

/// The error type and code in an Anthropic error body
/// (`{"type":"error","error":{"type":…,"details":{"error_code":…}}}`), as
/// far as [body] has them, and whether its message names a spend limit.
/// Anything else (an HTML page from a proxy, an empty body) gives nulls.
/// The message is only matched against [_limitWords], never kept.
AiErrorBody parseAiErrorBody(String body) {
  try {
    final json = jsonDecode(body);
    if (json is! Map) return _nothing;
    final error = json['error'];
    if (error is! Map) return _nothing;
    final type = error['type'];
    final details = error['details'];
    final code = details is Map ? details['error_code'] : null;
    final message = error['message'];
    return (
      type: type is String ? type : null,
      code: code is String ? code : null,
      limitReached: message is String && namesSpendLimit(message),
    );
  } on FormatException {
    return _nothing;
  }
}

/// What a chat answer says when Anthropic refused it over billing: AI is
/// turned off by then, so the way back is to turn it on again.
const billingLockedMessage =
    'Anthropic stopped the request because of billing: no credit left or the '
    'spending limit was reached, so AI is now off. Check Billing in the Claude '
    'Console, then turn AI back on in Settings › AI.';
