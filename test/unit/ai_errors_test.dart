import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/ai_errors.dart';

void main() {
  group('classifyAiFailure', () {
    AiFailureKind kind({
      int? status,
      String? type,
      String? code,
      bool timedOut = false,
      bool offline = false,
    }) => classifyAiFailure(
      status: status,
      errorType: type,
      errorCode: code,
      timedOut: timedOut,
      offline: offline,
    ).kind;

    test('401 or authentication_error: the key is not accepted', () {
      expect(kind(status: 401), AiFailureKind.invalidKey);
      expect(
        kind(status: 401, type: 'authentication_error'),
        AiFailureKind.invalidKey,
      );
    });

    test('403: the key is not allowed', () {
      expect(
        kind(status: 403, type: 'permission_error'),
        AiFailureKind.forbidden,
      );
    });

    test('400 and other refused requests', () {
      expect(
        kind(status: 400, type: 'invalid_request_error'),
        AiFailureKind.badRequest,
      );
      expect(
        kind(status: 404, type: 'not_found_error'),
        AiFailureKind.badRequest,
      );
      expect(kind(status: 413), AiFailureKind.badRequest);
    });

    test('429: rate limited, unless it is the spend cap', () {
      expect(
        kind(status: 429, type: 'rate_limit_error'),
        AiFailureKind.rateLimited,
      );
      expect(
        kind(
          status: 429,
          type: 'rate_limit_error',
          code: 'enforced_spend_limit_reached',
        ),
        AiFailureKind.billing,
      );
    });

    test('402 or billing_error: a billing stop', () {
      expect(kind(status: 402), AiFailureKind.billing);
      expect(kind(status: 400, type: 'billing_error'), AiFailureKind.billing);
    });

    test('529 or overloaded_error: overloaded', () {
      expect(kind(status: 529), AiFailureKind.overloaded);
      expect(
        kind(status: 503, type: 'overloaded_error'),
        AiFailureKind.overloaded,
      );
    });

    test('504 or timeout_error (any status), and our own timeout', () {
      expect(kind(status: 504), AiFailureKind.timeout);
      expect(kind(status: 500, type: 'timeout_error'), AiFailureKind.timeout);
      expect(kind(timedOut: true), AiFailureKind.timeout);
    });

    test('500 and other server errors', () {
      expect(kind(status: 500, type: 'api_error'), AiFailureKind.serverError);
      expect(kind(status: 502), AiFailureKind.serverError);
    });

    test('no answer at all: offline', () {
      expect(kind(offline: true), AiFailureKind.offline);
    });

    test('an answer nobody expected: unknown, with the status', () {
      final f = classifyAiFailure(status: 418);
      expect(f.kind, AiFailureKind.unknown);
      expect(f.message, contains('418'));
      expect(kind(), AiFailureKind.unknown);
    });

    test('an error type we do not know falls back to the status', () {
      expect(
        kind(status: 401, type: 'brand_new_error'),
        AiFailureKind.invalidKey,
      );
    });

    test('only billing stops spending; only a few are worth a retry later', () {
      for (final k in AiFailureKind.values) {
        final f = classifyAiFailure(
          status: _statusFor(k),
          offline: k == AiFailureKind.offline,
          timedOut: k == AiFailureKind.timeout,
        );
        expect(f.kind, k, reason: '$k');
        expect(f.stopsSpending, k == AiFailureKind.billing, reason: '$k');
      }
    });

    test('every message says what happened and what to do', () {
      for (final k in AiFailureKind.values) {
        final m = classifyAiFailure(
          status: _statusFor(k),
          offline: k == AiFailureKind.offline,
          timedOut: k == AiFailureKind.timeout,
        ).message;
        expect(m.split('. ').length, greaterThanOrEqualTo(2), reason: m);
        expect(m.toLowerCase(), isNot(contains('something went wrong')));
      }
    });
  });

  group('parseAiErrorBody', () {
    test('reads the type and the code', () {
      final e = parseAiErrorBody(
        '{"type":"error","error":{"type":"rate_limit_error","message":"x",'
        '"details":{"error_code":"enforced_spend_limit_reached"}},'
        '"request_id":"req_sample"}',
      );
      expect(e.type, 'rate_limit_error');
      expect(e.code, 'enforced_spend_limit_reached');
    });

    test(
      'a body without a code, or not JSON at all, is read as far as it goes',
      () {
        expect(
          parseAiErrorBody(
            '{"type":"error","error":{"type":"api_error"}}',
          ).type,
          'api_error',
        );
        expect(
          parseAiErrorBody(
            '{"type":"error","error":{"type":"api_error"}}',
          ).code,
          isNull,
        );
        expect(parseAiErrorBody('<html>Bad gateway</html>').type, isNull);
        expect(parseAiErrorBody('').type, isNull);
        expect(parseAiErrorBody('[1,2]').type, isNull);
      },
    );
  });
}

int? _statusFor(AiFailureKind k) => switch (k) {
  AiFailureKind.invalidKey => 401,
  AiFailureKind.forbidden => 403,
  AiFailureKind.badRequest => 400,
  AiFailureKind.rateLimited => 429,
  AiFailureKind.billing => 402,
  AiFailureKind.overloaded => 529,
  AiFailureKind.serverError => 500,
  AiFailureKind.timeout => null,
  AiFailureKind.offline => null,
  AiFailureKind.unknown => 418,
};
