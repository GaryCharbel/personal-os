import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late InboxRepository inbox;

  setUp(() {
    db = newTestDatabase();
    inbox = InboxRepository(db);
  });
  tearDown(() => db.close());

  Future<List<String>> open({LifeEnvironment? env}) async => [
    for (final i in await inbox.watchOpen(env: env).first) i.content,
  ];

  test('an item is kept trimmed, with its kind and side', () async {
    final id = await inbox.add(
      '  Call the plumber  ',
      kind: InboxKind.idea,
      env: LifeEnvironment.personal,
    );
    final i = (await inbox.getItem(id))!;
    expect(i.content, 'Call the plumber');
    expect(i.kind, InboxKind.idea);
    expect(i.environment, LifeEnvironment.personal);
    expect(i.processedAt, isNull);
    expect(i.deletedAt, isNull);
  });

  test('nothing typed is refused, saying what to do', () async {
    await expectLater(
      inbox.add('   '),
      throwsA(
        isA<InboxException>().having(
          (e) => e.message,
          'message',
          contains('type what you want to remember'),
        ),
      ),
    );
    expect(await open(), isEmpty);
  });

  test('up to 4000 characters is kept; more is refused with how to fix '
      'it', () async {
    await inbox.add('a' * InboxRepository.maxLength);
    await expectLater(
      inbox.add('b' * (InboxRepository.maxLength + 1)),
      throwsA(
        isA<InboxException>().having(
          (e) => e.message,
          'message',
          allOf(contains('4001'), contains('Shorten it')),
        ),
      ),
    );
    expect(await open(), hasLength(1));
  });

  test('newest first; a side shows its own items and those without a '
      'side', () async {
    final a = await inbox.add('Work thing', env: LifeEnvironment.work);
    final b = await inbox.add('Home thing', env: LifeEnvironment.personal);
    final c = await inbox.add('Either');
    for (final (id, day) in [(a, 3), (b, 2), (c, 1)]) {
      await (db.update(db.inboxItems)..where((i) => i.id.equals(id))).write(
        InboxItemsCompanion(createdAt: Value(DateTime(2026, 3, day, 9))),
      );
    }
    expect(await open(), ['Work thing', 'Home thing', 'Either']);
    expect(await open(env: LifeEnvironment.work), ['Work thing', 'Either']);
    expect(await open(env: LifeEnvironment.personal), ['Home thing', 'Either']);
  });

  test('captures in the same second: the later one first', () async {
    await inbox.add('First');
    await inbox.add('Second');
    final same = DateTime(2026, 3, 1, 9);
    await db
        .update(db.inboxItems)
        .write(InboxItemsCompanion(createdAt: Value(same)));
    expect(await open(), ['Second', 'First']);
  });

  test('processed items are no longer waiting', () async {
    final id = await inbox.add('Done with');
    await inbox.add('Still here');
    await (db.update(db.inboxItems)..where((i) => i.id.equals(id))).write(
      InboxItemsCompanion(processedAt: Value(DateTime(2026, 3, 1))),
    );
    expect(await open(), ['Still here']);
    expect(await inbox.watchOpenCount().first, 1);
  });

  test(
    'delete, restore and delete forever; deleted ones newest-deleted first',
    () async {
      final a = await inbox.add('A');
      final b = await inbox.add('B');
      expect(await inbox.softDelete(a), isTrue);
      expect(await inbox.softDelete(a), isFalse, reason: 'already deleted');
      expect(await open(), ['B']);
      expect(await inbox.softDelete(b), isTrue);
      await (db.update(db.inboxItems)..where((i) => i.id.equals(a))).write(
        InboxItemsCompanion(deletedAt: Value(DateTime(2026, 3, 1))),
      );
      expect(
        [for (final i in await inbox.watchDeleted().first) i.content],
        ['B', 'A'],
      );

      expect(await inbox.restore(a), isTrue);
      expect(await open(), ['A']);
      // (Delete forever is the Archive's)
      await inbox.softDelete(a);
      await ArchivePurgeRepository(
        db,
        AttachmentRepository(db, () async => Directory.systemTemp),
      ).purge(EntityType.inbox, a);
      expect(await inbox.getItem(a), isNull);
      expect(await inbox.restore(a), isFalse, reason: 'gone for good');
      expect(await inbox.softDelete('no-such-id'), isFalse);
    },
  );

  test('the count follows adds and deletes, on both sides', () async {
    expect(await inbox.watchOpenCount().first, 0);
    final a = await inbox.add('A', env: LifeEnvironment.work);
    await inbox.add('B', env: LifeEnvironment.personal);
    await inbox.add('C');
    expect(await inbox.watchOpenCount().first, 3);
    await inbox.softDelete(a);
    expect(await inbox.watchOpenCount().first, 2);
  });

  test('the count by side: that side and the items without one', () async {
    await inbox.add('W', env: LifeEnvironment.work);
    await inbox.add('P', env: LifeEnvironment.personal);
    await inbox.add('Both');
    expect(await inbox.watchOpenCount(env: LifeEnvironment.work).first, 2);
    expect(await inbox.watchOpenCount(env: LifeEnvironment.personal).first, 2);
    expect(await inbox.watchOpenCount().first, 3);
    // The same rule as the list.
    for (final env in [null, ...LifeEnvironment.values]) {
      expect(
        await inbox.watchOpenCount(env: env).first,
        (await inbox.watchOpen(env: env).first).length,
      );
    }
  });

  test('the length is counted as the database counts it (an emoji is '
      'two)', () async {
    expect(InboxRepository.lengthOf('  ab  '), 2);
    expect(InboxRepository.lengthOf('👍'), 2);
    final emoji = '👍' * 2000; // 4000 by that count
    await inbox.add(emoji);
    await expectLater(
      inbox.add('$emoji!'),
      throwsA(
        isA<InboxException>().having(
          (e) => e.message,
          'message',
          contains('4001'),
        ),
      ),
    );
  });

  group('organising an item', () {
    late NoteRepository notes;
    setUp(() => notes = NoteRepository(db, ActivityRepository(db)));

    Future<List<Note>> liveNotes() =>
        (db.select(db.notes)..where((n) => n.deletedAt.isNull())).get();

    test('creates what it becomes and marks the item processed, linked '
        'to it', () async {
      final id = await inbox.add('Plan the offsite');
      final made = await inbox.organise(
        id,
        EntityType.note,
        () => notes.create(
          environment: LifeEnvironment.work,
          title: 'Plan the offsite',
        ),
      );
      expect(made, isNotNull);
      final item = (await inbox.getItem(id))!;
      expect(item.processedAt, isNotNull);
      expect(item.resultType, EntityType.note);
      expect(item.resultId, made);
      expect((await liveNotes()).single.id, made);
      expect(await open(), isEmpty);
      expect(await inbox.watchOpenCount().first, 0);
    });

    test('when creating fails, nothing is created and the item still '
        'waits', () async {
      final id = await inbox.add('Plan the offsite');
      await expectLater(
        inbox.organise(id, EntityType.note, () async {
          await notes.create(environment: LifeEnvironment.work, title: 'x');
          throw StateError('disk full');
        }),
        throwsA(isA<StateError>()),
      );
      expect(await liveNotes(), isEmpty);
      final item = (await inbox.getItem(id))!;
      expect(item.processedAt, isNull);
      expect(item.resultId, isNull);
      expect(await open(), ['Plan the offsite']);
    });

    test('an item already organised or deleted makes nothing: null', () async {
      final done = await inbox.add('Done once');
      await inbox.organise(
        done,
        EntityType.note,
        () => notes.create(environment: LifeEnvironment.work, title: 'A'),
      );
      final gone = await inbox.add('Deleted');
      await inbox.softDelete(gone);
      var calls = 0;
      Future<String> create() async {
        calls++;
        return notes.create(environment: LifeEnvironment.work, title: 'B');
      }

      expect(await inbox.organise(done, EntityType.note, create), isNull);
      expect(await inbox.organise(gone, EntityType.note, create), isNull);
      expect(await inbox.organise('nope', EntityType.note, create), isNull);
      expect(calls, 0);
      expect((await liveNotes()).single.title, 'A');
    });

    test('undo puts the item back and removes what it became, '
        'together', () async {
      final id = await inbox.add('Plan the offsite');
      final made = (await inbox.organise(
        id,
        EntityType.note,
        () => notes.create(environment: LifeEnvironment.work, title: 'P'),
      ))!;
      final removed = <(EntityType, String)>[];
      final back = await inbox.unorganise(id, (type, resultId) async {
        removed.add((type, resultId));
        await notes.softDelete(resultId);
      });
      expect(back, isTrue);
      expect(removed, [(EntityType.note, made)]);
      expect(await liveNotes(), isEmpty);
      final item = (await inbox.getItem(id))!;
      expect(item.processedAt, isNull);
      expect(item.resultType, isNull);
      expect(item.resultId, isNull);
      expect(await open(), ['Plan the offsite']);
    });

    test('when removing fails, undo changes nothing', () async {
      final id = await inbox.add('Plan the offsite');
      await inbox.organise(
        id,
        EntityType.note,
        () => notes.create(environment: LifeEnvironment.work, title: 'P'),
      );
      await expectLater(
        inbox.unorganise(id, (type, resultId) async {
          await notes.softDelete(resultId);
          throw StateError('locked');
        }),
        throwsA(isA<StateError>()),
      );
      expect(await liveNotes(), hasLength(1));
      expect((await inbox.getItem(id))!.processedAt, isNotNull);
      expect(await open(), isEmpty);
    });

    test('undo on an item that is not organised does nothing: false', () async {
      final id = await inbox.add('Waiting');
      var calls = 0;
      Future<void> remove(EntityType t, String r) async => calls++;
      expect(await inbox.unorganise(id, remove), isFalse);
      expect(await inbox.unorganise('nope', remove), isFalse);
      expect(calls, 0);
      expect(await open(), ['Waiting']);
    });
  });
}
