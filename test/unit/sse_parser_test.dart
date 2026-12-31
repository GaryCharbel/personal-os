import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/services/ai/sse_parser.dart';

/// Feeds [chunks] to a new parser, then closes it, and returns every event.
List<SseEvent> parseAll(List<String> chunks) {
  final parser = SseParser();
  return [for (final c in chunks) ...parser.add(c), ...parser.close()];
}

/// [text] cut at every [step] characters.
List<String> cutEvery(String text, int step) => [
  for (var i = 0; i < text.length; i += step)
    text.substring(i, i + step > text.length ? text.length : i + step),
];

const sample =
    'event: message_start\n'
    'data: {"type":"message_start"}\n'
    '\n'
    ': a comment line\n'
    'event: ping\n'
    'data: {"type": "ping"}\n'
    '\n'
    'event: content_block_delta\n'
    'data: {"type":"content_block_delta","delta":{"text":"Hé 👋"}}\n'
    '\n'
    'event: message_stop\n'
    'data: {"type":"message_stop"}\n'
    '\n';

const expected = [
  SseEvent('message_start', '{"type":"message_start"}'),
  SseEvent('ping', '{"type": "ping"}'),
  SseEvent(
    'content_block_delta',
    '{"type":"content_block_delta","delta":{"text":"Hé 👋"}}',
  ),
  SseEvent('message_stop', '{"type":"message_stop"}'),
];

void main() {
  test('reads named events with their data', () {
    expect(parseAll([sample]), expected);
  });

  test('gives the same events wherever the chunks are cut', () {
    for (var step = 1; step <= sample.length; step++) {
      expect(parseAll(cutEvery(sample, step)), expected, reason: 'step $step');
    }
  });

  test('takes CRLF and lone CR line ends, also split between chunks', () {
    final crlf = sample.replaceAll('\n', '\r\n');
    final cr = sample.replaceAll('\n', '\r');
    for (var step = 1; step <= 7; step++) {
      expect(parseAll(cutEvery(crlf, step)), expected, reason: 'CRLF $step');
      expect(parseAll(cutEvery(cr, step)), expected, reason: 'CR $step');
    }
    // A CR at the end of one chunk and its LF at the start of the next is
    // one line end, not an empty line between.
    expect(parseAll(['event: a\r', '\ndata: 1\r', '\n\r', '\n']), [
      const SseEvent('a', '1'),
    ]);
  });

  test('joins several data lines with a line break', () {
    expect(parseAll(['data: one\ndata: two\ndata:\n\n']), [
      const SseEvent('message', 'one\ntwo\n'),
    ]);
  });

  test('strips one space after the colon, no more', () {
    expect(parseAll(['data:  two spaces\n\n', 'data:none\n\n']), [
      const SseEvent('message', ' two spaces'),
      const SseEvent('message', 'none'),
    ]);
  });

  test('ignores comments, unknown fields and blank lines alone', () {
    expect(
      parseAll([': ping\n\n', 'id: 7\nretry: 100\nfoo: bar\n\n', '\n\n']),
      isEmpty,
    );
  });

  test('a line with no colon is a field with an empty value', () {
    expect(parseAll(['data\n\n']), [const SseEvent('message', '')]);
  });

  test('the event name does not carry over to the next event', () {
    expect(parseAll(['event: a\ndata: 1\n\ndata: 2\n\n']), [
      const SseEvent('a', '1'),
      const SseEvent('message', '2'),
    ]);
  });

  test('drops a byte order mark at the very start only', () {
    expect(parseAll(['\uFEFFdata: x\n\n']), [const SseEvent('message', 'x')]);
    expect(parseAll(['\uFEFF', 'data: x\n\n']), [
      const SseEvent('message', 'x'),
    ]);
  });

  test('an event cut off before its blank line is not delivered', () {
    final parser = SseParser();
    expect(parser.add('event: message_stop\ndata: {"type":"mess'), isEmpty);
    expect(parser.close(), isEmpty);
    expect(parser.hasPartialEvent, isTrue);
  });

  test('knows when nothing is half read', () {
    final parser = SseParser()..add(sample);
    parser.close();
    expect(parser.hasPartialEvent, isFalse);
  });
}
