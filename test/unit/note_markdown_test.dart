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

    test(
      'a longer fence, or one with words after it, doesn’t close a block',
      () {
        final body = lines([
          '````',
          '```',
          '- [ ] example',
          '````',
          '- [ ] real',
        ]);
        expect(taskMarks(body).map((m) => m.text), ['real']);
        final info = lines([
          '```',
          '``` js',
          '- [ ] code',
          '```',
          '- [ ] real',
        ]);
        expect(taskMarks(info).map((m) => m.text), ['real']);
        // Inline code at the start of a line isn't a block.
        final inline = lines(['```x``` then', '- [ ] real']);
        expect(taskMarks(inline).map((m) => m.text), ['real']);
      },
    );

    test('an empty box line isn’t a checklist line', () {
      expect(taskMarks(lines(['- [ ]', '- [ ] ', '- [x] ok'])), hasLength(1));
    });
  });

  group('tasksLineUp', () {
    bool linedUp(String body) => tasksLineUp(parseNote(body), body);

    test('ordinary checklists line up', () {
      for (final body in [
        lines(['- [ ] a', '- [x] b', '', 'text', '', '1. [ ] c']),
        lines(['- item', '  - [ ] nested', '  - [x] done']),
        lines(['- [ ] parent', '  - [ ] child']),
        lines(['> - [ ] quoted']),
        lines(['```', '- [ ] code', '```', '- [ ] real']),
        lines(['- [ ] one', '', '- [ ] loose']),
        lines(['- [ ] **Milk** and `eggs`', '- [x] see [site](https://x.y)']),
        lines(['- [ ]', '- [x] ok']),
        lines(['````', '```', '- [ ] example', '````', '- [ ] real']),
        'no lists at all',
      ]) {
        expect(linedUp(body), isTrue, reason: body);
        expect(
          taskItems(parseNote(body)).map((t) => t.checked),
          taskMarks(body).map((m) => m.checked),
          reason: body,
        );
      }
    });

    test('a line only one side sees: nothing is tickable', () {
      for (final body in [
        // (four spaces under a paragraph: code to the parser)
        lines(['text', '', '    - [ ] indented code', '', '- [ ] real one']),
        lines(['- - [ ] doubled']),
      ]) {
        final items = taskItems(parseNote(body)), marks = taskMarks(body);
        if (items.length == marks.length) {
          // Same count: then they must be the same lines, or it says no.
          final same = [
            for (var i = 0; i < items.length; i++)
              items[i].text == marks[i].text,
          ].every((x) => x);
          expect(linedUp(body), same, reason: body);
        } else {
          expect(linedUp(body), isFalse, reason: body);
        }
      }
    });

    test('same count but other lines: says no', () {
      final nodes = parseNote(lines(['- [ ] real']));
      expect(tasksLineUp(nodes, lines(['- [ ] example'])), isFalse);
      expect(tasksLineUp(nodes, lines(['- [x] real'])), isFalse);
      expect(tasksLineUp(nodes, lines(['- [ ] real'])), isTrue);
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
