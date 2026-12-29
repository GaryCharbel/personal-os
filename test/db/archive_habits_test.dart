import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/purge_impact.dart';

import '../helpers/test_db.dart';

/// Deleted habits in the Archive: restore brings one back with its logged
/// days and as archived as it was; delete forever and Empty take the habit
/// with its logged days and nothing else.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late HabitRepository habits;
  late TaskRepository tasks;
  late ArchivePurgeRepository purge;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_habit_archive_test');
    habits = HabitRepository(db);
    tasks = TaskRepository(db, ActivityRepository(db));
    purge = ArchivePurgeRepository(
      db,
      AttachmentRepository(
        db,
        () async => Directory(p.join(tmp.path, 'attachments')),
      ),
    );
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  const work = LifeEnvironment.work;
  const home = LifeEnvironment.personal;
  final today = DateTime(2030, 3, 10);

  Future<int> count(String table, [String where = '1 = 1']) async {
    final row = await db
        .customSelect('SELECT COUNT(*) AS c FROM $table WHERE $where')
        .getSingle();
    return row.read<int>('c');
  }

  /// A habit with [days] logged days, the last one [today].
  Future<String> habit(
    String name, {
    int days = 3,
    LifeEnvironment env = work,
  }) async {
    final id = await habits.create(name: name, environment: env);
    for (var i = 0; i < days; i++) {
      await habits.setDone(
        id,
        today.subtract(Duration(days: i)),
        true,
        today: today,
      );
    }
    return id;
  }

  group('restore', () {
    test('brings it back with all its logged days', () async {
      final id = await habit('Read 20 pages', days: 4);
      await habits.softDelete(id);
      expect(await habits.restore(id), isTrue);
      final back = (await habits.getHabit(id))!;
      expect(back.deletedAt, isNull);
      expect(back.archivedAt, isNull);
      expect(await count('habit_logs', "habit_id = '$id'"), 4);
    });

    test('an archived one comes back archived', () async {
      final id = await habit('Stretch');
      await habits.setArchived(id, archived: true);
      final archivedAt = (await habits.getHabit(id))!.archivedAt;
      await habits.softDelete(id);
      expect(await habits.restore(id), isTrue);
      final back = (await habits.getHabit(id))!;
      expect(back.deletedAt, isNull);
      expect(back.archivedAt, archivedAt);
    });

    test('says whether it came back', () async {
      final id = await habit('Stretch');
      expect(await habits.restore(id), isFalse, reason: 'never deleted');
      await habits.softDelete(id);
      expect(await habits.restore(id), isTrue);
      expect(await habits.restore(id), isFalse, reason: 'already back');
      await habits.softDelete(id);
      await purge.purge(EntityType.habit, id);
      expect(await habits.restore(id), isFalse, reason: 'deleted for good');
    });

    test('a second restore writes nothing', () async {
      final id = await habit('Stretch');
      await habits.softDelete(id);
      expect(await habits.restore(id), isTrue);
      // Any write now fails: the second restore must not try one.
      await db.customStatement(
        'CREATE TRIGGER no_write BEFORE UPDATE ON habits '
        "BEGIN SELECT RAISE(ABORT, 'written again'); END",
      );
      expect(await habits.restore(id), isFalse);
    });

    test('deleted ones, live, with how many days each logged', () async {
      final a = await habit('Read 20 pages', days: 4);
      final b = await habit('Stretch', days: 0);
      await habit('Walk', days: 2);
      await habits.softDelete(a);
      await habits.softDelete(b);
      final deleted = await habits.watchDeletedWithLogs().first;
      expect({for (final d in deleted) d.habit.id: d.loggedDays}, {a: 4, b: 0});
    });
  });

  group('delete forever', () {
    test('a live habit: no impact, nothing purged', () async {
      final id = await habit('Read 20 pages');
      expect(await purge.impactOf(EntityType.habit, id), isNull);
      expect(await purge.purge(EntityType.habit, id), isNull);
      expect(await habits.getHabit(id), isNotNull);
      expect(await count('habit_logs'), 3);
    });

    test('says how many logged days go with it', () async {
      final id = await habit('Read 20 pages', days: 5);
      await habits.softDelete(id);
      final impact = await purge.impactOf(EntityType.habit, id);
      expect(impact!.goes, {PurgePart.habitLog: 5});
      expect(impact.kept, isEmpty);
    });

    test('takes the habit and its logged days, nothing else', () async {
      final id = await habit('Read 20 pages', days: 5);
      final other = await habit('Walk', days: 2);
      final otherDeleted = await habit('Stretch', days: 1);
      await habits.softDelete(otherDeleted);
      final task = await tasks.create(
        title: 'Book the venue',
        environment: work,
      );
      await habits.softDelete(id);

      final out = await purge.purge(EntityType.habit, id);
      expect(out, isNotNull);
      expect(out!.leftFiles, isEmpty);
      expect(await habits.getHabit(id), isNull);
      expect(await count('habit_logs', "habit_id = '$id'"), 0);
      expect(await count('habit_logs', "habit_id = '$other'"), 2);
      expect(await count('habit_logs', "habit_id = '$otherDeleted'"), 1);
      expect((await habits.getHabit(otherDeleted))!.deletedAt, isNotNull);
      expect(await tasks.getTask(task), isNotNull);
    });

    test('changed since it was shown: nothing deleted', () async {
      final id = await habit('Read 20 pages', days: 2);
      await habits.softDelete(id);
      final shown = (await purge.impactOf(EntityType.habit, id))!;
      // A day logged meanwhile (an older version, a restore and delete).
      await db
          .into(db.habitLogs)
          .insert(HabitLogsCompanion.insert(habitId: id, day: '2030-03-01'));
      final out = await purge.purge(EntityType.habit, id, shown: shown);
      expect(out!.changed, isTrue);
      expect(await habits.getHabit(id), isNotNull);
      expect(await count('habit_logs'), 3);
      final now = (await purge.impactOf(EntityType.habit, id))!;
      expect(
        (await purge.purge(EntityType.habit, id, shown: now))!.changed,
        isFalse,
      );
      expect(await habits.getHabit(id), isNull);
    });

    test('without the database’s cascades, nothing is left behind', () async {
      await db.customStatement('PRAGMA foreign_keys = OFF');
      final id = await habit('Read 20 pages', days: 3);
      await habits.softDelete(id);
      await purge.purge(EntityType.habit, id);
      expect(await habits.getHabit(id), isNull);
      expect(await count('habit_logs'), 0);
    });

    test('a failure part-way changes nothing', () async {
      final id = await habit('Read 20 pages', days: 3);
      await habits.softDelete(id);
      await db.customStatement(
        'CREATE TRIGGER no_delete BEFORE DELETE ON habits '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await expectLater(purge.purge(EntityType.habit, id), throwsA(anything));
      expect(await habits.getHabit(id), isNotNull);
      expect(await count('habit_logs'), 3);
    });
  });

  group('empty', () {
    test(
      'counts deleted habits and their logged days, and takes them',
      () async {
        final a = await habit('Read 20 pages', days: 4);
        final b = await habit('Stretch', days: 2);
        final live = await habit('Walk', days: 1);
        await habits.softDelete(a);
        await habits.softDelete(b);
        final t = await tasks.create(
          title: 'Book the venue',
          environment: work,
        );
        await tasks.softDelete([t]);

        final impact = await purge.emptyImpactOf();
        expect(impact.items, {EntityType.habit: 2, EntityType.task: 1});
        expect(impact.goes[PurgePart.habitLog], 6);
        expect(impact.keys, containsAll(['habit:$a', 'habit:$b']));

        final out = await purge.empty(shown: impact);
        expect(out.changed, isFalse);
        expect(await habits.getHabit(a), isNull);
        expect(await habits.getHabit(b), isNull);
        expect(await count('habit_logs', "habit_id IN ('$a', '$b')"), 0);
        expect(await habits.getHabit(live), isNotNull);
        expect(await count('habit_logs', "habit_id = '$live'"), 1);
      },
    );

    test('in one view, the other side’s habits stay', () async {
      final mine = await habit('Read 20 pages', days: 4);
      final theirs = await habit('Water the plants', days: 2, env: home);
      await habits.softDelete(mine);
      await habits.softDelete(theirs);

      final impact = await purge.emptyImpactOf(env: work);
      expect(impact.items, {EntityType.habit: 1});
      expect(impact.goes, {PurgePart.habitLog: 4});
      await purge.empty(env: work, shown: impact);
      expect(await habits.getHabit(mine), isNull);
      final kept = (await habits.getHabit(theirs))!;
      expect(kept.deletedAt, isNotNull);
      expect(await count('habit_logs', "habit_id = '$theirs'"), 2);
    });

    test('a habit restored meanwhile: changed, nothing deleted', () async {
      final id = await habit('Read 20 pages');
      await habits.softDelete(id);
      final shown = await purge.emptyImpactOf();
      await habits.restore(id);
      final out = await purge.empty(shown: shown);
      expect(out.changed, isTrue);
      expect(await habits.getHabit(id), isNotNull);
    });
  });
}
