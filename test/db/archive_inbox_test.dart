import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/domain/models/purge_impact.dart';

import '../helpers/test_db.dart';

/// Deleted Inbox items in the Archive: restored as waiting, deleted forever
/// alone, emptied by side (an item with no side belongs to both). Processed
/// items are not deleted ones and are never touched.
void main() {
  late AppDatabase db;
  late InboxRepository inbox;
  late ArchivePurgeRepository purge;

  setUp(() {
    db = newTestDatabase();
    inbox = InboxRepository(db);
    purge = ArchivePurgeRepository(
      db,
      AttachmentRepository(db, () async => Directory.systemTemp),
    );
  });
  tearDown(() => db.close());

  const work = LifeEnvironment.work;
  const home = LifeEnvironment.personal;

  Future<String> deleted(String text, {LifeEnvironment? env}) async {
    final id = await inbox.add(text, env: env);
    await inbox.softDelete(id);
    return id;
  }

  /// Marks [id] organised (turned into a task, say).
  Future<void> processed(String id) =>
      (db.update(db.inboxItems)..where((i) => i.id.equals(id))).write(
        InboxItemsCompanion(processedAt: Value(DateTime(2030, 3, 1))),
      );

  group('restore', () {
    test('back as waiting; says whether it came back', () async {
      final id = await inbox.add('Call the plumber');
      expect(await inbox.restore(id), isFalse, reason: 'never deleted');
      await inbox.softDelete(id);
      expect(await inbox.restore(id), isTrue);
      expect(await inbox.watchOpen().first, hasLength(1));
      expect(await inbox.restore(id), isFalse, reason: 'already back');
    });

    test('a second restore writes nothing', () async {
      final id = await deleted('Call the plumber');
      expect(await inbox.restore(id), isTrue);
      // Any write now fails: the second restore must not try one.
      await db.customStatement(
        'CREATE TRIGGER no_write BEFORE UPDATE ON inbox_items '
        "BEGIN SELECT RAISE(ABORT, 'written again'); END",
      );
      expect(await inbox.restore(id), isFalse);
    });

    test('the deleted list leaves processed items out', () async {
      final a = await deleted('Call the plumber');
      final b = await deleted('Buy stamps');
      await processed(b);
      final list = await inbox.watchDeleted().first;
      expect(list.map((i) => i.id), [a]);
    });
  });

  group('delete forever', () {
    test('a waiting item: nothing to delete forever', () async {
      final id = await inbox.add('Call the plumber');
      expect(await purge.impactOf(EntityType.inbox, id), isNull);
      expect(await purge.purge(EntityType.inbox, id), isNull);
      expect(await inbox.getItem(id), isNotNull);
    });

    test('nothing goes with it, and only it goes', () async {
      final id = await deleted('Call the plumber');
      final other = await deleted('Buy stamps');
      final impact = await purge.impactOf(EntityType.inbox, id);
      expect(impact, const PurgeImpact());
      expect(await purge.purge(EntityType.inbox, id, shown: impact), isNotNull);
      expect(await inbox.getItem(id), isNull);
      expect(await inbox.getItem(other), isNotNull);
    });

    test('a processed item is not in the Archive', () async {
      final id = await deleted('Call the plumber');
      await processed(id);
      expect(await purge.impactOf(EntityType.inbox, id), isNull);
      expect(await purge.purge(EntityType.inbox, id), isNull);
      expect(await inbox.getItem(id), isNotNull);
    });
  });

  group('empty', () {
    test('counts and takes them; processed and waiting ones stay', () async {
      final a = await deleted('Call the plumber', env: work);
      final b = await deleted('Buy stamps');
      final done = await deleted('Book a table', env: home);
      await processed(done);
      final waiting = await inbox.add('Water the plants');

      final impact = await purge.emptyImpactOf();
      expect(impact.items, {EntityType.inbox: 2});
      expect(impact.keys, {'inbox:$a', 'inbox:$b'});
      expect((await purge.empty(shown: impact)).changed, isFalse);
      expect(await inbox.getItem(a), isNull);
      expect(await inbox.getItem(b), isNull);
      expect(await inbox.getItem(done), isNotNull);
      expect(await inbox.getItem(waiting), isNotNull);
    });

    test('in one view: that side’s and the ones with no side', () async {
      final mine = await deleted('Call the plumber', env: work);
      final none = await deleted('Buy stamps');
      final theirs = await deleted('Water the plants', env: home);

      final impact = await purge.emptyImpactOf(env: work);
      expect(impact.items, {EntityType.inbox: 2});
      expect(impact.noSide, 1, reason: 'said in the question');
      expect((await purge.emptyImpactOf()).noSide, 0, reason: 'All view');
      await purge.empty(env: work, shown: impact);
      expect(await inbox.getItem(mine), isNull);
      expect(await inbox.getItem(none), isNull);
      expect((await inbox.getItem(theirs))!.deletedAt, isNotNull);
    });

    test('one restored meanwhile: changed, nothing deleted', () async {
      final id = await deleted('Call the plumber');
      final shown = await purge.emptyImpactOf();
      await inbox.restore(id);
      expect((await purge.empty(shown: shown)).changed, isTrue);
      expect(await inbox.getItem(id), isNotNull);
    });
  });
}
