import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/features/notes/application/note_markdown.dart';

void main() {
  final nl = String.fromCharCode(10);
  String lines(List<String> l) => l.join(nl);

  group('taskMarks', () {
    test('finds checklist lines, ticked or not, in order', () {
      final body = lines([
        'Shopping',
        '- [ ] Milk',
        '* [x] Eggs',
        '1. [X] Bread',
        '  - [ ] nested',
        '> - [ ] quoted',
      ]);
      final marks = taskMarks(body);
      expect(marks.map((m) => m.checked), [false, true, true, false, false]);
      for (final m in marks) {
        expect(body[m.offset - 1], '[');
        expect(body[m.offset + 1], ']');
      }
    });

    test('not in a code block, and not without a list mark', () {
      final body = lines([
        '```',
        '- [ ] in code',
        '```',
        '[ ] bare',
        '- [] no space',
        '- [ ]text right after',
        '- plain',
        '~~~',
        '- [x] in code too',
        '~~~',
        '- [ ] real',
      ]);
      expect(taskMarks(body), hasLength(1));
    });

    test('the lines found are the boxes the parser shows', () {
      for (final body in [
        lines(['- [ ] a', '- [x] b', '', 'text', '', '1. [ ] c']),
        lines(['- item', '  - [ ] nested', '  - [x] done']),
        lines(['> - [ ] quoted']),
        lines(['```', '- [ ] code', '```', '- [ ] real']),
        lines(['- [ ] one', '', '- [ ] loose']),
      ]) {
        expect(
          countTaskBoxes(parseNote(body)),
          taskMarks(body).length,
          reason: body,
        );
      }
    });
  });

  group('toggleTask', () {
    final body = lines(['- [ ] Milk', '- [x] Eggs', 'text']);
    test('ticks and unticks the line asked for, and only it', () {
      expect(toggleTask(body, 0), lines(['- [x] Milk', '- [x] Eggs', 'text']));
      expect(toggleTask(body, 1), lines(['- [ ] Milk', '- [ ] Eggs', 'text']));
      expect(toggleTask(toggleTask(body, 0), 0), body);
    });

    test('no such line: unchanged', () {
      expect(toggleTask(body, 2), body);
      expect(toggleTask(body, -1), body);
      expect(toggleTask('no lists', 0), 'no lists');
    });

    test('Windows line ends are kept', () {
      const crlf = '- [ ] a\r\n- [ ] b\r\n';
      expect(toggleTask(crlf, 1), '- [ ] a\r\n- [x] b\r\n');
    });
  });

  test('taskProgress: ticked of all, or nothing for a note without any', () {
    expect(taskProgress('just text'), isNull);
    expect(taskProgress(lines(['- [x] a', '- [ ] b', '- [x] c'])), (
      done: 2,
      total: 3,
    ));
  });

  test('HTML stays text', () {
    final nodes = parseNote('a <b>bold</b> <script>x</script>');
    expect(nodes.single.textContent, 'a <b>bold</b> <script>x</script>');
  });
}
