import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/purge_impact.dart';

import '../helpers/test_db.dart';

/// Archived (not deleted) tasks on the Archive page: listed, unarchived to
/// the status they had, and never deleted for good from there.
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late ArchivePurgeRepository purge;

  setUp(() {
    db = newTestDatabase();
    tasks = TaskRepository(db, ActivityRepository(db));
    purge = ArchivePurgeRepository(
      db,
      AttachmentRepository(db, () async => Directory.systemTemp),
    );
  });
  tearDown(() => db.close());

  const work = LifeEnvironment.work;
  const home = LifeEnvironment.personal;

  Future<String> archived(
    String title, {
    TaskStatus from = TaskStatus.todo,
    LifeEnvironment env = work,
    DateTime? at,
  }) async {
    final id = await tasks.create(title: title, environment: env);
    if (from != TaskStatus.todo) await tasks.setStatus(id, from);
    await tasks.archive([id]);
    if (at != null) {
      await db.customUpdate(
        'UPDATE tasks SET archived_at = ? WHERE id = ?',
        variables: [Variable.withDateTime(at), Variable.withString(id)],
      );
    }
    return id;
  }

  test('archived, not deleted, newest archived first', () async {
    final old = await archived('Old idea', at: DateTime(2030, 3, 1));
    final fresh = await archived('Pick a font', at: DateTime(2030, 3, 9));
    final gone = await archived('Deleted too');
    await tasks.softDelete([gone]);
    await tasks.create(title: 'Live', environment: work);
    final list = await tasks.watchArchived().first;
    expect(list.map((t) => t.id), [fresh, old]);
  });

  group('unarchive', () {
    test('back to the status it had, and says so', () async {
      final id = await archived('Pick a font', from: TaskStatus.inProgress);
      expect(await tasks.unarchive([id]), isTrue);
      final back = (await tasks.getTask(id))!;
      expect(back.status, TaskStatus.inProgress);
      expect(back.archivedAt, isNull);
      expect(await tasks.unarchive([id]), isFalse, reason: 'already back');
    });

    test('a deleted one is left alone (it is in the Tasks group)', () async {
      final id = await archived('Pick a font');
      await tasks.softDelete([id]);
      expect(await tasks.unarchive([id]), isFalse);
      expect((await tasks.getTask(id))!.status, TaskStatus.archived);
    });

    test('where it goes back to, without the database', () {
      Task t(TaskStatus? from, {DateTime? completedAt}) => Task(
        id: 't',
        createdAt: DateTime(2030),
        updatedAt: DateTime(2030),
        title: 'T',
        description: '',
        environment: work,
        priority: Priority.none,
        status: TaskStatus.archived,
        hasDueTime: false,
        notes: '',
        sortOrder: 0,
        archivedFrom: from,
        completedAt: completedAt,
      );
      expect(
        TaskRepository.unarchivedStatusOf(t(TaskStatus.waiting)),
        TaskStatus.waiting,
      );
      // Archived before the status was recorded.
      expect(TaskRepository.unarchivedStatusOf(t(null)), TaskStatus.todo);
      expect(
        TaskRepository.unarchivedStatusOf(t(null, completedAt: DateTime(2030))),
        TaskStatus.completed,
      );
    });
  });

  group('never deleted for good from the Archive', () {
    test('no Delete forever for an archived task', () async {
      final id = await archived('Pick a font');
      expect(await purge.impactOf(EntityType.task, id), isNull);
      expect(await purge.purge(EntityType.task, id), isNull);
      expect(await tasks.getTask(id), isNotNull);
    });

    test('Empty leaves them, and counts them among what stays', () async {
      final mine = await archived('Pick a font');
      final theirs = await archived('Fix the tap', env: home);
      final gone = await tasks.create(title: 'Gone', environment: work);
      await tasks.softDelete([gone]);

      final all = await purge.emptyImpactOf();
      expect(all.items, {EntityType.task: 1});
      expect(all.kept[PurgePart.archivedTask], 2);
      final workOnly = await purge.emptyImpactOf(env: work);
      expect(workOnly.kept[PurgePart.archivedTask], 1);

      await purge.empty(shown: all);
      expect(await tasks.getTask(gone), isNull);
      expect((await tasks.getTask(mine))!.status, TaskStatus.archived);
      expect((await tasks.getTask(theirs))!.status, TaskStatus.archived);
    });
  });
}
