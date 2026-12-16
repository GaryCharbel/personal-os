import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/notes/application/note_draft.dart';
import 'package:personal_os/features/notes/application/notes.dart';

Note note(
  String id, {
  String title = '',
  String body = '',
  bool pinned = false,
  DateTime? updatedAt,
  DateTime? deletedAt,
}) {
  final at = updatedAt ?? DateTime(2026, 3, 10, 9);
  return Note(
    id: id,
    createdAt: at,
    updatedAt: at,
    deletedAt: deletedAt,
    title: title,
    body: body,
    environment: LifeEnvironment.work,
    pinned: pinned,
  );
}

void main() {
  group('notesPageOf', () {
    test('pinned apart, each most recently edited first', () {
      final page = notesPageOf([
        note('a', updatedAt: DateTime(2026, 3, 1)),
        note('b', updatedAt: DateTime(2026, 3, 5), pinned: true),
        note('c', updatedAt: DateTime(2026, 3, 9)),
        note('d', updatedAt: DateTime(2026, 3, 7), pinned: true),
      ]);
      expect(page.pinned.map((n) => n.id), ['d', 'b']);
      expect(page.others.map((n) => n.id), ['c', 'a']);
    });

    test('same time: by id, so the order holds; deleted ones are out', () {
      final at = DateTime(2026, 3, 1);
      final page = notesPageOf([
        note('z', updatedAt: at),
        note('m', updatedAt: at),
        note('gone', updatedAt: at, deletedAt: at),
      ]);
      expect(page.others.map((n) => n.id), ['m', 'z']);
      expect(page.pinned, isEmpty);
    });
  });

  group('how a note reads on its card', () {
    test('its title is its heading; the text is the preview', () {
      final n = note('a', title: ' Trip ', body: 'Book flights\nPack');
      expect(noteHeading(n), 'Trip');
      expect(notePreview(n), 'Book flights\nPack');
    });

    test('no title: the first line of text is the heading, not repeated', () {
      final n = note('a', body: '\n# Shopping\n\n- [ ] Milk\n- [x] Eggs');
      expect(noteHeading(n), 'Shopping');
      expect(notePreview(n), 'Milk\nEggs');
    });

    test('nothing at all: says so', () {
      expect(noteHeading(note('a')), 'Untitled note');
      expect(notePreview(note('a')), '');
    });

    test('Markdown marks are left out', () {
      expect(plainLine('## Plan'), 'Plan');
      expect(plainLine('> quoted'), 'quoted');
      expect(plainLine('* a **bold** `word`'), 'a bold word');
      expect(plainLine('- [X] done'), 'done');
      // (a dash inside a sentence stays)
      expect(plainLine('well - yes'), 'well - yes');
      // (unpaired marks stay too)
      expect(plainLine('call __init__ and a__b'), 'call init and a__b');
      expect(plainLine('5 ** 2'), '5 ** 2');
      // (a rule or an empty heading says nothing)
      expect(plainLine('---'), '');
      expect(plainLine('#'), '');
    });

    test('the preview stops after a few lines', () {
      final n = note('a', title: 'T', body: List.filled(20, 'line').join('\n'));
      expect(notePreview(n).split('\n'), hasLength(5));
    });
  });

  group('editedLabel', () {
    const formats = DateFormats(use24h: true);
    final today = DateTime(2026, 3, 10);
    test('today with the time, yesterday, then the date', () {
      expect(
        editedLabel(
          note('a', updatedAt: DateTime(2026, 3, 10, 15, 40)),
          formats,
          today,
        ),
        'Edited today 15:40',
      );
      expect(
        editedLabel(
          note('a', updatedAt: DateTime(2026, 3, 9, 23)),
          formats,
          today,
        ),
        'Edited yesterday',
      );
      expect(
        editedLabel(note('a', updatedAt: DateTime(2026, 2, 3)), formats, today),
        'Edited 3 Feb',
      );
      // Ahead of the clock: just the date.
      expect(
        editedLabel(
          note('a', updatedAt: DateTime(2026, 3, 11, 8)),
          formats,
          today,
        ),
        'Edited 11 Mar',
      );
    });
  });

  group('NoteDraft', () {
    const empty = NoteDraft.fresh(LifeEnvironment.personal);
    test('nothing written can’t be saved', () {
      expect(empty.problem, contains('Write something'));
      expect(empty.copyWith(title: '  ', body: '\n ').problem, isNotNull);
    });

    test('a title alone, or text alone, is a note', () {
      expect(empty.copyWith(title: 'Idea').problem, isNull);
      expect(empty.copyWith(body: 'Just this').problem, isNull);
    });

    test('too long says how long and what to do', () {
      expect(
        empty.copyWith(title: 'x' * 201).problem,
        allOf(contains('201'), contains('200')),
      );
      expect(
        empty.copyWith(body: 'x' * (NoteDraft.maxBody + 1)).problem,
        contains('split it'),
      );
    });

    test('of a note, and whether anything changed', () {
      final d = NoteDraft.of(note('a', title: 'T', body: 'B'));
      expect(d.environment, LifeEnvironment.work);
      expect(d.sameAs(d.copyWith(title: ' T ')), isTrue);
      expect(d.sameAs(d.copyWith(body: 'B ')), isFalse);
      expect(
        d.sameAs(d.copyWith(environment: LifeEnvironment.personal)),
        isFalse,
      );
    });
  });
}
