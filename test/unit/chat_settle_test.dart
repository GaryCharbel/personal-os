import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/repositories/assistant_repository.dart';
import 'package:personal_os/domain/models/ai_model_defaults.dart';
import 'package:personal_os/domain/services/ai_cost.dart';
import 'package:personal_os/domain/services/ai_errors.dart';
import 'package:personal_os/features/assistant/application/chat_controller.dart';
import 'package:personal_os/services/ai/message_stream.dart';

void main() {
  const model = AiModelDefaults.defaultModel;

  test('how an answer ended becomes its status', () {
    expect(answerStatusOf(AnswerEnd.complete), AiMessageStatus.sent);
    expect(answerStatusOf(AnswerEnd.lengthLimit), AiMessageStatus.cutShort);
    expect(answerStatusOf(AnswerEnd.refused), AiMessageStatus.refused);
  });

  test('requests refused before an answer were not billed', () {
    expect(billedNothing(classifyAiFailure(offline: true)), isTrue);
    expect(billedNothing(classifyAiFailure(status: 402)), isTrue);
    expect(billedNothing(classifyAiFailure(status: 529)), isTrue);
    expect(billedNothing(classifyAiFailure(status: 302)), isTrue);
    expect(
      billedNothing(classifyAiFailure(status: 200, unexpectedBody: true)),
      isTrue,
    );
    // It may have been: Anthropic may have started on it.
    expect(billedNothing(classifyAiFailure(timedOut: true)), isFalse);
    expect(billedNothing(classifyAiFailure(cutOff: true)), isFalse);
    expect(
      billedNothing(classifyAiFailure(errorType: 'overloaded_error')),
      isFalse,
    );
  });

  test('the real usage sets the cost when there is one', () {
    const usage = AiTokenUsage(input: 1000, output: 500);
    expect(
      settledCostMicros(
        usage: usage,
        nothingBilled: false,
        reservedMicros: 999999,
        model: model,
      ),
      responseCostMicros(usage, model),
    );
  });

  test(
    'without usage: nothing when nothing was billed, else the worst case',
    () {
      expect(
        settledCostMicros(
          usage: null,
          nothingBilled: true,
          reservedMicros: 5000,
          model: model,
        ),
        0,
      );
      expect(
        settledCostMicros(
          usage: null,
          nothingBilled: false,
          reservedMicros: 5000,
          model: model,
        ),
        5000,
      );
    },
  );
}
