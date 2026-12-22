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

  test('@mentions and numbers stay in the text; #words are its tags', () {
    final c = parser.parse('Note: ask @sam about issue #42 #followup');
    expect(captureNote(c).title, 'ask @sam about issue #42');
    expect(c.tags, ['followup']);
  });

  test('its side comes from what it says, not from a tag’s name', () {
    // ("code" is a Work word: as a tag's name it decides nothing)
    final tagged = parser.parse('note: the blue teapot #code-names');
    final said = parser.parse('note: review the code');
    expect(tagged.environment, isNot(said.environment));
    // A side marker still decides.
    expect(
      parser.parse('note: the blue teapot #work').environment,
      parser.parse('task: x #work').environment,
    );
  });
}
