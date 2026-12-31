import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/ai_errors.dart';
import 'package:personal_os/services/ai/message_stream.dart';
import 'package:personal_os/services/ai/sse_parser.dart';

SseEvent ev(String name, Map<String, Object?> data) =>
    SseEvent(name, jsonEncode({'type': name, ...data}));

SseEvent start({Map<String, Object?>? usage}) => ev('message_start', {
  'message': {
    'id': 'msg_sample',
    'type': 'message',
    'role': 'assistant',
    'content': <Object>[],
    'model': 'sample-model',
    'stop_reason': null,
    'usage': usage ?? {'input_tokens': 25, 'output_tokens': 1},
  },
});

SseEvent blockStart(int index, [String type = 'text']) =>
    ev('content_block_start', {
      'index': index,
      'content_block': type == 'text'
          ? {'type': 'text', 'text': ''}
          : {'type': type, 'thinking': ''},
    });

SseEvent text(String t, {int index = 0}) => ev('content_block_delta', {
  'index': index,
  'delta': {'type': 'text_delta', 'text': t},
});

SseEvent messageDelta(String? stop, Map<String, Object?> usage) =>
    ev('message_delta', {
      'delta': {'stop_reason': stop, 'stop_sequence': null},
      'usage': usage,
    });

final stop = ev('message_stop', {});
const ping = SseEvent('ping', '{"type": "ping"}');

/// Feeds [events] to a new decoder and returns every update, then the end.
List<StreamUpdate> decode(List<SseEvent> events, {bool end = true}) {
  final d = MessageStreamDecoder();
  return [for (final e in events) ...d.add(e), if (end) ?d.end()];
}

void main() {
  test('text deltas arrive in order and the end has the usage', () {
    final out = decode([
      start(
        usage: {
          'input_tokens': 25,
          'cache_creation_input_tokens': 7,
          'cache_read_input_tokens': 3,
          'output_tokens': 1,
        },
      ),
      blockStart(0),
      ping,
      text('Hello'),
      text(', Alex.'),
      ev('content_block_stop', {'index': 0}),
      messageDelta('end_turn', {'output_tokens': 15}),
      stop,
    ]);
    expect(out.whereType<StreamText>().map((t) => t.text), [
      'Hello',
      ', Alex.',
    ]);
    final done = out.last as StreamDone;
    expect(done.stopReason, 'end_turn');
    expect(done.end, AnswerEnd.complete);
    expect(done.usage!.input, 25);
    expect(done.usage!.cacheWrite, 7);
    expect(done.usage!.cacheRead, 3);
    expect(done.usage!.output, 15);
    expect(done.usageFinal, isTrue, reason: 'message_delta brought it');
    expect(done.model, 'sample-model');
  });

  test('message_delta usage is cumulative: the latest count wins', () {
    final out = decode([
      start(),
      text('a'),
      messageDelta(null, {'output_tokens': 4}),
      messageDelta('max_tokens', {
        'input_tokens': 30,
        'cache_read_input_tokens': 2,
        'output_tokens': 9,
      }),
      stop,
    ]);
    final done = out.last as StreamDone;
    expect(done.usage!.input, 30);
    expect(done.usage!.cacheRead, 2);
    expect(done.usage!.output, 9);
    expect(done.end, AnswerEnd.lengthLimit);
  });

  test('stop reasons map to how the answer ended', () {
    expect(answerEndOf('end_turn'), AnswerEnd.complete);
    expect(answerEndOf('stop_sequence'), AnswerEnd.complete);
    expect(answerEndOf('max_tokens'), AnswerEnd.lengthLimit);
    expect(answerEndOf('model_context_window_exceeded'), AnswerEnd.lengthLimit);
    expect(answerEndOf('refusal'), AnswerEnd.refused);
    // Kinds this app doesn't ask for (no tools yet) or doesn't know: the
    // text that came is the answer.
    expect(answerEndOf('tool_use'), AnswerEnd.complete);
    expect(answerEndOf('something_new'), AnswerEnd.complete);
  });

  test('thinking and other deltas are not shown as text', () {
    final out = decode([
      start(),
      blockStart(0, 'thinking'),
      ev('content_block_delta', {
        'index': 0,
        'delta': {'type': 'thinking_delta', 'thinking': 'secret'},
      }),
      ev('content_block_delta', {
        'index': 0,
        'delta': {'type': 'signature_delta', 'signature': 'sig'},
      }),
      blockStart(1),
      text('Shown', index: 1),
      messageDelta('end_turn', {'output_tokens': 40}),
      stop,
    ]);
    expect(out.whereType<StreamText>().map((t) => t.text), ['Shown']);
  });

  test('unknown event types are ignored', () {
    final out = decode([
      start(),
      const SseEvent('brand_new_event', '{"type":"brand_new_event"}'),
      const SseEvent('message', 'not even json'),
      text('Still here'),
      messageDelta('end_turn', {'output_tokens': 3}),
      stop,
    ]);
    expect(out.whereType<StreamText>().single.text, 'Still here');
    expect(out.last, isA<StreamDone>());
  });

  test('an error event mid-stream fails with its kind, keeping usage', () {
    final out = decode([
      start(),
      text('Part'),
      ev('error', {
        'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
      }),
      // Nothing after the error counts.
      text('ignored'),
    ]);
    expect(out.whereType<StreamText>().map((t) => t.text), ['Part']);
    final failed = out.last as StreamFailed;
    expect(failed.failure.kind, AiFailureKind.overloaded);
    expect(failed.usage!.input, 25);
  });

  test('a billing error in the stream stops spending', () {
    final out = decode([
      start(),
      ev('error', {
        'error': {'type': 'billing_error', 'message': 'Sample.'},
      }),
    ]);
    expect((out.last as StreamFailed).failure.stopsSpending, isTrue);
  });

  test('a stream that ends before message_stop was cut off', () {
    final out = decode([start(), text('Half an ans')]);
    final failed = out.last as StreamFailed;
    expect(failed.failure.kind, AiFailureKind.cutOff);
    expect(failed.usage!.input, 25);
  });

  test('a stream with no usage at all reports none', () {
    final out = decode([const SseEvent('ping', '{}')]);
    final failed = out.last as StreamFailed;
    expect(failed.failure.kind, AiFailureKind.cutOff);
    expect(failed.usage, isNull);
  });

  test('a known event with broken data fails as unexpected', () {
    final out = decode([
      start(),
      const SseEvent('content_block_delta', '{"type":'),
    ], end: false);
    expect((out.last as StreamFailed).failure.kind, AiFailureKind.unknown);
  });

  test('end after the stop gives nothing more', () {
    final d = MessageStreamDecoder();
    for (final e in [start(), messageDelta('end_turn', {}), stop]) {
      d.add(e);
    }
    expect(d.finished, isTrue);
    expect(d.end(), isNull);
  });

  test('the cut-off message says what happened and what to do', () {
    final f = classifyAiFailure(cutOff: true);
    expect(f.kind, AiFailureKind.cutOff);
    expect(f.message, contains('kept'));
    expect(f.message, contains('Retry'));
  });

  test('an end without a message_delta usage is not a final count', () {
    final out = decode([
      start(),
      blockStart(0),
      text('Hi'),
      messageDelta('end_turn', const {}),
      stop,
    ]);
    final done = out.last as StreamDone;
    expect(done.usage!.output, 1, reason: 'only what message_start said');
    expect(done.usageFinal, isFalse);
  });

  test('a message_delta usage without the output count is not final', () {
    final out = decode([
      start(),
      messageDelta('end_turn', {'input_tokens': 30}),
      stop,
    ]);
    expect((out.last as StreamDone).usageFinal, isFalse);
  });

  test('a final output count without an input count is not final', () {
    for (final first in [
      start(usage: {'output_tokens': 1}),
      ev('message_start', {
        'message': {'id': 'msg_sample', 'model': 'sample-model'},
      }),
    ]) {
      final out = decode([
        first,
        text('Hi'),
        messageDelta('end_turn', {'output_tokens': 15}),
        stop,
      ]);
      final done = out.last as StreamDone;
      expect(done.usageFinal, isFalse, reason: 'no input count was seen');
      expect(done.usage, isNull, reason: 'an input of 0 is not a count');
    }
  });

  test('an input count of zero is no count: the usage is not final', () {
    final out = decode([
      start(usage: {'input_tokens': 0, 'output_tokens': 1}),
      text('Hi'),
      messageDelta('end_turn', {'output_tokens': 15}),
      stop,
    ]);
    final done = out.last as StreamDone;
    expect(done.usageFinal, isFalse);
    expect(done.usage, isNull);
  });

  test('a final output count of zero is no count', () {
    final out = decode([
      start(usage: {'input_tokens': 30, 'output_tokens': 1}),
      text('Hi'),
      messageDelta('end_turn', {'output_tokens': 0}),
      stop,
    ]);
    expect((out.last as StreamDone).usageFinal, isFalse);
  });

  test('an input count in message_delta makes the usage final', () {
    final out = decode([
      start(usage: {'output_tokens': 1}),
      messageDelta('end_turn', {'input_tokens': 30, 'output_tokens': 15}),
      stop,
    ]);
    final done = out.last as StreamDone;
    expect(done.usageFinal, isTrue);
    expect(done.usage!.input, 30);
    expect(done.usage!.output, 15);
  });

  test('a failure with no input count reported carries no usage', () {
    final out = decode([
      start(usage: {'output_tokens': 1}),
      text('Half'),
      messageDelta(null, {'output_tokens': 9}),
    ]);
    final failed = out.last as StreamFailed;
    expect(failed.failure.kind, AiFailureKind.cutOff);
    expect(failed.usage, isNull);
  });
}
