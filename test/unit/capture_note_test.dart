import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/capture_parser.dart';
import 'package:personal_os/features/capture/application/capture.dart';

void main() {
  final nl = String.fromCharCode(10);
  final parser = CaptureParser();
  ({String title, String body}) note(String text) =>
      captureNote(parser.parse(text));

  test('one line: it is the title', () {
    expect(note('note: buy flowers for mum'), (
      title: 'buy flowers for mum',
      body: '',
    ));
  });

  test('several lines: the first is the title, the rest the text', () {
    final n = note(['note: groceries', '- eggs', '- milk'].join(nl));
    expect(n.title, 'groceries');
    expect(n.body, ['- eggs', '- milk'].join(nl));
  });

  test('a first line too long for a title: all of it is text', () {
    final long = 'x' * 201;
    expect(note('n: $long'), (title: '', body: long));
  });

  test('a date in a note stays text, and its tags are taken out', () {
    final c = parser.parse('note: ideas for tomorrow at 3pm #brainstorm');
    expect(captureNote(c).title, 'ideas for tomorrow at 3pm');
    expect(c.tags, ['brainstorm']);
  });
}
