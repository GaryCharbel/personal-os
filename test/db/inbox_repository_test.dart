import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';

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
}
