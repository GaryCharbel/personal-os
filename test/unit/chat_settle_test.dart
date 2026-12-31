import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/repositories/assistant_repository.dart';
import 'package:personal_os/domain/models/ai_limits.dart';
import 'package:personal_os/domain/models/ai_model_defaults.dart';
import 'package:personal_os/domain/services/ai_cost.dart';
import 'package:personal_os/domain/services/ai_errors.dart';
import 'package:personal_os/features/assistant/application/chat_controller.dart';
import 'package:personal_os/services/ai/message_stream.dart';

void main() {
  const model = AiModelDefaults.defaultModel;
  const estimate = 900;
  const maxOut = 4000;

  /// What [last] is settled at, for a request estimated at [estimate]
  /// input tokens with [maxOut] output tokens allowed.
  SettledUsage settle(
    StreamUpdate last, {
    Map<String, ModelPrices> overrides = const {},
  }) => settledUsageOf(
    last,
    estimatedInputTokens: estimate,
    maxOutputTokens: maxOut,
    model: model,
    overrides: overrides,
  );

  /// The worst case for the output side, with the real input when known.
  int maximum(
    StreamUsage? u, {
    Map<String, ModelPrices> overrides = const {},
  }) => u == null
      ? worstCaseCostMicros(
          inputTokens: estimate,
          maxOutputTokens: maxOut,
          model: model,
          overrides: overrides,
        )
      : responseCostMicros(
          AiTokenUsage(
            input: u.input,
            output: maxOut,
            cacheRead: u.cacheRead,
            cacheWrite: u.cacheWrite,
          ),
          model,
          overrides: overrides,
        );

  const early = StreamUsage(input: 300, output: 1, cacheRead: 20);

  test('how an answer ended becomes its status', () {
    expect(answerStatusOf(AnswerEnd.complete), AiMessageStatus.sent);
    expect(answerStatusOf(AnswerEnd.lengthLimit), AiMessageStatus.cutShort);
    expect(answerStatusOf(AnswerEnd.refused), AiMessageStatus.refused);
  });

  group('a complete answer', () {
    test('is settled at the usage Anthropic reported at the end', () {
      const usage = StreamUsage(input: 1000, output: 500, cacheWrite: 7);
      final s = settle(
        const StreamDone(
          stopReason: 'end_turn',
          usage: usage,
          usageFinal: true,
        ),
      );
      expect(s.basis, SettleBasis.reported);
      expect(
        s.costMicros,
        responseCostMicros(
          const AiTokenUsage(input: 1000, output: 500, cacheWrite: 7),
          model,
        ),
      );
      expect(s.tokens!.output, 500);
    });

    test('without the final usage counts at its maximum output', () {
      final s = settle(const StreamDone(stopReason: 'end_turn', usage: early));
      expect(s.basis, SettleBasis.maximumOutput);
      expect(s.costMicros, maximum(early));
      expect(s.tokens!.output, maxOut);
    });

    test('with no input count reported counts at the estimate', () {
      final s = settle(const StreamDone(stopReason: 'end_turn'));
      expect(s.basis, SettleBasis.maximumOutput);
      expect(s.costMicros, maximum(null));
      expect(s.tokens, isNull);
    });
  });

  group('an answer that did not finish counts at its maximum output', () {
    test('Stop, with the input known: the real input', () {
      final s = settle(const StreamCancelled(usage: early));
      expect(s.basis, SettleBasis.maximumOutput);
      expect(s.costMicros, maximum(early));
      expect(
        s.costMicros,
        greaterThan(
          responseCostMicros(
            const AiTokenUsage(input: 300, output: 1, cacheRead: 20),
            model,
          ),
        ),
        reason: 'never the one output token message_start reports',
      );
      expect(s.tokens!.input, 300);
      expect(s.tokens!.cacheRead, 20);
      expect(s.tokens!.output, maxOut);
    });

    test('Stop before anything was reported: the estimate', () {
      final s = settle(const StreamCancelled());
      expect(s.basis, SettleBasis.maximumOutput);
      expect(s.costMicros, maximum(null));
      expect(s.tokens, isNull);
    });

    for (final (name, failure) in [
      ('timed out', classifyAiFailure(timedOut: true)),
      ('cut off', classifyAiFailure(cutOff: true)),
      ('error mid-stream', classifyAiFailure(errorType: 'overloaded_error')),
      (
        'a 200 that was not a stream',
        classifyAiFailure(status: 200, unexpectedBody: true),
      ),
      ('lost after it may have been sent', classifyAiFailure(offline: true)),
    ]) {
      test('$name, with and without usage', () {
        final withUsage = settle(StreamFailed(failure, usage: early));
        expect(withUsage.basis, SettleBasis.maximumOutput);
        expect(withUsage.costMicros, maximum(early));
        final without = settle(StreamFailed(failure));
        expect(without.basis, SettleBasis.maximumOutput);
        expect(without.costMicros, maximum(null));
      });
    }

    test('a price correction raises it', () {
      final dear = {
        model.id: model.prices.copyWith(output: model.prices.output * 3),
      };
      final s = settle(const StreamCancelled(usage: early), overrides: dear);
      expect(s.costMicros, maximum(early, overrides: dear));
      expect(s.costMicros, greaterThan(maximum(early)));
    });
  });

  group('nothing billed', () {
    test('when the request never left this computer', () {
      final s = settle(
        StreamFailed(
          classifyAiFailure(offline: true),
          reach: RequestReach.notSent,
        ),
      );
      expect(s.basis, SettleBasis.nothing);
      expect(s.costMicros, 0);
    });

    test('when an error status came back with no stream', () {
      for (final f in [
        classifyAiFailure(status: 529),
        classifyAiFailure(status: 302),
        classifyAiFailure(status: 401, errorType: 'authentication_error'),
        classifyAiFailure(status: 429, errorType: 'rate_limit_error'),
      ]) {
        final s = settle(StreamFailed(f, reach: RequestReach.refused));
        expect(s.basis, SettleBasis.nothing, reason: '${f.status}');
        expect(s.costMicros, 0);
      }
    });

    test('when a billing refusal came back as a status, with no stream', () {
      for (final f in [
        classifyAiFailure(status: 402),
        classifyAiFailure(
          status: 429,
          errorType: 'rate_limit_error',
          errorCode: spendLimitErrorCode,
        ),
      ]) {
        expect(f.stopsSpending, isTrue);
        final s = settle(StreamFailed(f, reach: RequestReach.refused));
        expect(s.basis, SettleBasis.nothing, reason: '${f.status}');
        expect(s.costMicros, 0);
      }
    });
  });

  test('a billing error inside a stream counts at its maximum output', () {
    final f = classifyAiFailure(errorType: 'billing_error');
    expect(f.stopsSpending, isTrue);
    final withUsage = settle(StreamFailed(f, usage: early));
    expect(withUsage.basis, SettleBasis.maximumOutput);
    expect(withUsage.costMicros, maximum(early));
    final without = settle(StreamFailed(f));
    expect(without.basis, SettleBasis.maximumOutput);
    expect(without.costMicros, maximum(null));
  });

  group('neverFitsMessage', () {
    final limits = AiLimits.of(warnAtCents: 50, stopAtCents: 100);

    test('says so when one request could cost more than the limit', () {
      final m = neverFitsMessage(worstMicros: 1000001, limits: limits);
      expect(m, isNotNull);
      expect(m, contains(r'$1.00'));
      expect(m, contains(r'$1.01'));
      expect(m, contains('New'));
      expect(m, contains('Settings › AI'));
    });

    test('nothing to say when it fits, even exactly', () {
      expect(neverFitsMessage(worstMicros: 1000000, limits: limits), isNull);
      expect(neverFitsMessage(worstMicros: 1, limits: limits), isNull);
    });
  });
}
