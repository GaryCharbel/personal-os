import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/tag_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/purge_impact.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/test_db.dart';

/// Empty the Archive: everything the page shows (all of it, or one view's)
/// deleted for good in one transaction, by the same rules as deleting one
/// item; the totals asked about are what goes; files only after it commits.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late Directory store;
  late ActivityRepository activity;
  late TaskRepository tasks;
  late ProjectRepository projects;
  late EventRepository events;
  late ReminderRepository reminders;
  late NoteRepository notes;
  late TagRepository tags;
  late AttachmentRepository attachments;
  late ArchivePurgeRepository purge;

  /// What the file step saw: whether [watchTaskId] was already gone from
  /// the database when it ran.
  late List<bool> goneWhenFilesRemoved;
  late String? watchTaskId;

  final clock = DateTime(2030, 3, 4, 8);

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_empty_test');
    store = Directory(p.join(tmp.path, 'attachments'));
    activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity, clock: () => clock);
    tasks = TaskRepository(db, activity);
    projects = ProjectRepository(db, activity);
    events = EventRepository(db, activity, reminders: reminders);
    notes = NoteRepository(db, activity);
    tags = TagRepository(db);
    goneWhenFilesRemoved = [];
    watchTaskId = null;
    attachments = AttachmentRepository(
      db,
      () async => store,
      deleteFolder: (dir) async {
        if (watchTaskId case final id?) {
          goneWhenFilesRemoved.add(await tasks.getTask(id) == null);
        }
        await dir.delete(recursive: true);
      },
    );
    purge = ArchivePurgeRepository(db, attachments, reminders: reminders);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  const work = LifeEnvironment.work;
  const home = LifeEnvironment.personal;
  final start = DateTime(2030, 3, 4, 10);

  /// Puts reminder [id] on the Work side, away from its Personal task.
  Future<void> leftOnOtherSide(String id) => db.customStatement(
    "UPDATE reminders SET environment = 'work' WHERE id = '$id'",
  );

  Future<File> source(String name) async =>
      File(p.join(tmp.path, name))..writeAsStringSync('x');

  Future<int> count(String table, [String where = '1 = 1']) async {
    final row = await db
        .customSelect('SELECT COUNT(*) AS c FROM $table WHERE $where')
        .getSingle();
    return row.read<int>('c');
  }

  /// Every table a purge touches, with its row count.
  Future<Map<String, int>> snapshot() async => {
    for (final t in [
      'tasks',
      'projects',
      'events',
      'reminders',
      'notes',
      'subtasks',
      'task_dependencies',
      'task_tags',
      'project_tags',
      'note_tags',
      'milestones',
      'attachments',
      'activity_logs',
      'notification_queue',
      'tags',
      'focus_sessions',
    ])
      t: await count(t),
  };

  /// An Archive with a bit of everything, in Work, and a Personal task and
  /// note; plus live things that must never go.
  Future<
    ({
      String task,
      String blocker,
      String taskReminder,
      String project,
      String projectTask,
      String liveTask,
      String series,
      String moved,
      String reminder,
      String note,
      String liveNote,
      String homeTask,
      String homeNote,
      Attachment file,
    })
  >
  archive() async {
    final task = await tasks.create(
      title: 'Send the invoice',
      environment: work,
    );
    final blocker = await tasks.create(
      title: 'Get approval',
      environment: work,
    );
    await tasks.addSubtask(task, 'Draft');
    await tasks.addSubtask(task, 'Check', kind: SubtaskKind.checklist);
    // Both ends deleted: the link is one row, counted once.
    await tasks.addDependency(task, blocker);
    final billing = await tags.getOrCreate('billing', work);
    await tasks.addTag(task, billing.id);
    final taskReminder = await reminders.create(
      title: 'Send the invoice',
      environment: work,
      remindAt: start,
      taskId: task,
    );
    final file = await attachments.add(
      EntityType.task,
      task,
      await source('invoice.pdf'),
    );
    // A note on the task, deleted too: it's an item, not "stays".
    final note = await notes.create(
      environment: work,
      title: 'Invoice notes',
      taskId: task,
    );
    final liveNote = await notes.create(
      environment: work,
      title: 'Live notes',
      taskId: task,
    );
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            environment: work,
            startedAt: start,
            taskId: Value(task),
          ),
        );

    final project = await projects.create(
      name: 'Website relaunch',
      environment: work,
    );
    await projects.addMilestone(project, 'Beta');
    final projectTask = await tasks.create(
      title: 'Pick a font',
      environment: work,
      projectId: project,
    );
    final liveTask = await tasks.create(
      title: 'Write the copy',
      environment: work,
      projectId: project,
    );

    final series = await events.create(
      title: 'Stand-up',
      environment: work,
      startAt: start,
      endAt: start.add(const Duration(minutes: 15)),
      recurrence: RecurrenceRule.daily,
      reminderMinutesBefore: 10,
    );
    await events.skipOccurrence(series, start.add(const Duration(days: 1)));
    final movedAt = start.add(const Duration(days: 2, hours: 2));
    final moved = await events.detachOccurrence(
      series,
      start.add(const Duration(days: 2)),
      EventsCompanion(
        title: const Value('Stand-up (moved)'),
        environment: const Value(work),
        startAt: Value(movedAt),
        endAt: Value(movedAt.add(const Duration(minutes: 15))),
      ),
    );

    final reminder = await reminders.create(
      title: 'Call the bank',
      environment: work,
      remindAt: start,
    );

    final homeTask = await tasks.create(
      title: 'Fix the tap',
      environment: home,
    );
    await tasks.addSubtask(homeTask, 'Buy a washer');
    final homeNote = await notes.create(environment: home, title: 'Recipes');

    await reminders.softDelete(taskReminder);
    await tasks.softDelete([task, blocker, projectTask, homeTask]);
    await projects.softDelete(project);
    await events.softDelete(series);
    await reminders.softDelete(reminder);
    await notes.softDelete(note);
    await notes.softDelete(homeNote);
    return (
      task: task,
      blocker: blocker,
      taskReminder: taskReminder,
      project: project,
      projectTask: projectTask,
      liveTask: liveTask,
      series: series,
      moved: moved,
      reminder: reminder,
      note: note,
      liveNote: liveNote,
      homeTask: homeTask,
      homeNote: homeNote,
      file: file,
    );
  }

  test('an empty Archive: nothing to empty', () async {
    await tasks.create(title: 'Live', environment: work);
    final impact = await purge.emptyImpactOf();
    expect(impact.isEmpty, isTrue);
    expect(impact.goes, isEmpty);
  });

  test('the totals per kind, each thing counted once', () async {
    final a = await archive();
    final impact = await purge.emptyImpactOf(env: work);
    expect(impact.items, {
      EntityType.task: 3,
      EntityType.project: 1,
      EntityType.event: 1,
      EntityType.reminder: 2,
      EntityType.note: 1,
    });
    expect(impact.total, 8);
    expect(impact.repeating, 1);
    expect(impact.keys, contains('task:${a.task}'));
    expect(impact.keys, isNot(contains('task:${a.homeTask}')));
    final reminderHistory = await count(
      'activity_logs',
      "entity_type = 'reminder' AND entity_id IN "
          "(SELECT id FROM reminders WHERE event_id = '${a.series}' "
          "OR id IN ('${a.taskReminder}', '${a.reminder}'))",
    );
    expect(impact.goes, {
      PurgePart.subtask: 1,
      PurgePart.checklistItem: 1,
      // The event's reminder (the task's is an item of its own).
      PurgePart.reminder: 1,
      PurgePart.attachment: 1,
      PurgePart.dependency: 1,
      PurgePart.tag: 1,
      PurgePart.milestone: 1,
      PurgePart.history:
          await count(
            'activity_logs',
            "entity_type IN ('task', 'project', 'event', 'note') AND "
                'entity_id IN '
                "('${a.task}', '${a.blocker}', '${a.projectTask}', "
                "'${a.project}', '${a.series}', '${a.note}')",
          ) +
          reminderHistory,
    });
    expect(impact.kept, {
      PurgePart.liveTask: 1,
      PurgePart.note: 1,
      PurgePart.focusSession: 1,
      PurgePart.skippedOccurrence: 2,
    });
  });

  test('in the Work view: exactly the totals go; Personal and live things '
      'stay', () async {
    final a = await archive();
    final impact = await purge.emptyImpactOf(env: work);
    final before = await snapshot();

    final out = await purge.empty(env: work, shown: impact);

    expect(out.changed, isFalse);
    expect(out.leftFiles, isEmpty);
    final after = await snapshot();
    int gone(String table) => before[table]! - after[table]!;
    final g = impact.goes;
    expect(gone('tasks'), impact.items[EntityType.task]);
    expect(gone('projects'), impact.items[EntityType.project]);
    expect(gone('events'), impact.items[EntityType.event]);
    expect(
      gone('reminders'),
      impact.items[EntityType.reminder]! + g[PurgePart.reminder]!,
    );
    expect(gone('notes'), impact.items[EntityType.note]);
    expect(
      gone('subtasks'),
      g[PurgePart.subtask]! + g[PurgePart.checklistItem]!,
    );
    expect(gone('task_dependencies'), g[PurgePart.dependency]);
    expect(
      gone('task_tags') + gone('project_tags') + gone('note_tags'),
      g[PurgePart.tag],
    );
    expect(gone('milestones'), g[PurgePart.milestone]);
    expect(gone('attachments'), g[PurgePart.attachment]);
    expect(gone('activity_logs'), g[PurgePart.history]);
    expect(gone('tags'), 0, reason: 'tags themselves stay');
    expect(gone('focus_sessions'), 0);

    // Personal stays in the Archive, whole.
    expect((await tasks.getTask(a.homeTask))!.deletedAt, isNotNull);
    expect((await notes.getNote(a.homeNote))!.deletedAt, isNotNull);
    expect(await count('subtasks', "task_id = '${a.homeTask}'"), 1);
    // Nothing live goes; what stays loses only its link.
    final live = (await tasks.getTask(a.liveTask))!;
    expect(live.deletedAt, isNull);
    expect(live.projectId, isNull);
    expect((await notes.getNote(a.liveNote))!.taskId, isNull);
    expect((await events.getEvent(a.moved))!.deletedAt, isNull);
    expect(await count('focus_sessions', 'task_id IS NULL'), 1);
    // The Work view's Archive is empty now; the other view's isn't.
    expect((await purge.emptyImpactOf(env: work)).isEmpty, isTrue);
    expect((await purge.emptyImpactOf()).items, {
      EntityType.task: 1,
      EntityType.note: 1,
    });
  });

  test('in All: every archived item goes, nothing live', () async {
    final a = await archive();
    final impact = await purge.emptyImpactOf();
    expect(impact.total, 10);
    await purge.empty(shown: impact);
    expect((await purge.emptyImpactOf()).isEmpty, isTrue);
    expect(await count('tasks'), 1, reason: 'the live task');
    expect(await count('notes'), 1, reason: 'the live note');
    expect(await count('events'), 1, reason: 'the occurrence moved alone');
    expect(await count('subtasks'), 0);
    expect(await count('reminders'), 0);
    expect(await count('notification_queue'), 0);
    expect((await tasks.getTask(a.liveTask))!.deletedAt, isNull);
  });

  test('a project’s deleted task in the other view stays in the Archive, '
      'without it', () async {
    final project = await projects.create(
      name: 'Website relaunch',
      environment: work,
    );
    final homeTask = await tasks.create(
      title: 'Pick a font',
      environment: home,
      projectId: project,
    );
    await tasks.softDelete([homeTask]);
    await projects.softDelete(project);
    final impact = await purge.emptyImpactOf(env: work);
    expect(impact.kept, {PurgePart.deletedTask: 1});
    await purge.empty(env: work, shown: impact);
    final kept = (await tasks.getTask(homeTask))!;
    expect(kept.deletedAt, isNotNull);
    expect(kept.projectId, isNull);
  });

  test('changed since it was shown: nothing deleted', () async {
    final a = await archive();
    final shown = await purge.emptyImpactOf(env: work);
    await tasks.addSubtask(a.task, 'One more');
    final before = await snapshot();
    final out = await purge.empty(env: work, shown: shown);
    expect(out.changed, isTrue);
    expect(await snapshot(), before);
    expect((await attachments.fileOf(a.file)).existsSync(), isTrue);
  });

  test(
    'one restored and another deleted (same totals): nothing deleted',
    () async {
      final first = await tasks.create(title: 'First', environment: work);
      final second = await tasks.create(title: 'Second', environment: work);
      await tasks.softDelete([first]);
      final shown = await purge.emptyImpactOf(env: work);
      await tasks.restore([first]);
      await tasks.softDelete([second]);
      final now = await purge.emptyImpactOf(env: work);
      expect(now.items, shown.items);
      final out = await purge.empty(env: work, shown: shown);
      expect(out.changed, isTrue);
      expect(await tasks.getTask(second), isNotNull);
    },
  );

  test('a failure part-way changes nothing and keeps the files', () async {
    final a = await archive();
    final shown = await purge.emptyImpactOf();
    final folder = (await attachments.fileOf(a.file)).parent;
    // Notes go last: everything before them has been deleted by then.
    await db.customStatement(
      'CREATE TRIGGER no_delete BEFORE DELETE ON notes '
      "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
    );
    final before = await snapshot();
    await expectLater(purge.empty(shown: shown), throwsA(anything));
    expect(await snapshot(), before);
    expect(folder.existsSync(), isTrue);
  });

  test(
    'files are removed only after the commit; one in use is reported',
    () async {
      final a = await archive();
      final folder = (await attachments.fileOf(a.file)).parent;
      watchTaskId = a.task;
      final out = await purge.empty(shown: await purge.emptyImpactOf());
      expect(out.leftFiles, isEmpty);
      expect(folder.existsSync(), isFalse);
      expect(goneWhenFilesRemoved, [true], reason: 'after the commit');

      final id = await tasks.create(title: 'Locked', environment: work);
      final locked = await attachments.add(
        EntityType.task,
        id,
        await source('locked.pdf'),
      );
      await tasks.softDelete([id]);
      final lockedFolder = (await attachments.fileOf(locked)).parent;
      purge = ArchivePurgeRepository(
        db,
        AttachmentRepository(
          db,
          () async => store,
          deleteFolder: (dir) async =>
              throw FileSystemException('in use', dir.path),
        ),
      );
      final left = await purge.empty(shown: await purge.emptyImpactOf());
      expect(left.leftFiles, [
        LeftFile(lockedFolder.path, LeftFileReason.inUse),
      ]);
      expect(await tasks.getTask(id), isNull);
    },
  );

  test('the scheduler is told when queued notifications go', () async {
    final id = await reminders.create(
      title: 'Call the bank',
      environment: work,
      remindAt: start,
    );
    await reminders.softDelete(id);
    // (a pending one left behind by an older version, say)
    await db
        .into(db.notificationQueue)
        .insert(
          NotificationQueueCompanion.insert(
            reminderId: id,
            fireAt: start,
            osId: 7,
          ),
        );
    var changed = 0;
    final sub = reminders.queueChanges.listen((_) => changed++);
    addTearDown(sub.cancel);
    final impact = await purge.emptyImpactOf();
    expect(impact.goes[PurgePart.queuedNotification], 1);
    await purge.empty(shown: impact);
    expect(await count('notification_queue'), 0);
    expect(changed, greaterThan(0));
  });

  test('without the database’s cascades, nothing is left behind', () async {
    await db.customStatement('PRAGMA foreign_keys = OFF');
    final a = await archive();
    await purge.empty(shown: await purge.emptyImpactOf());
    expect(await count('subtasks'), 0);
    expect(await count('task_dependencies'), 0);
    expect(await count('task_tags'), 0);
    expect(await count('reminders'), 0);
    expect(await count('notification_queue'), 0);
    expect(await count('milestones'), 0);
    expect(await count('attachments'), 0);
    expect(await count('notes', "task_id = '${a.task}'"), 0);
    expect(await count('focus_sessions', "task_id = '${a.task}'"), 0);
    expect(await count('tasks', "project_id = '${a.project}'"), 0);
    expect(
      await count(
        'activity_logs',
        "entity_id IN ('${a.task}', '${a.project}', '${a.series}', "
            "'${a.note}', '${a.reminder}')",
      ),
      0,
    );
  });

  test('in a side view, a reminder left on the other side (older data) '
      'stays, without its task', () async {
    final id = await tasks.create(title: 'Fix the tap', environment: home);
    final r = await reminders.create(
      title: 'Fix the tap',
      environment: home,
      remindAt: start,
      taskId: id,
    );
    // The app moves a task's reminders with it now: only older data
    // has one left on the other side.
    await leftOnOtherSide(r);
    await reminders.softDelete(r);
    await tasks.softDelete([id]);

    final impact = await purge.emptyImpactOf(env: home);
    expect(impact.items, {EntityType.task: 1});
    expect(impact.goes.containsKey(PurgePart.reminder), isFalse);
    expect(impact.kept, {PurgePart.otherSideReminder: 1});
    final out = await purge.empty(env: home, shown: impact);
    expect(out.changed, isFalse);
    expect(await tasks.getTask(id), isNull);
    final kept = (await reminders.getReminder(r))!;
    expect(kept.deletedAt, isNotNull, reason: 'still in the Archive');
    expect(kept.taskId, isNull);
    expect((await purge.emptyImpactOf(env: work)).items, {
      EntityType.reminder: 1,
    });

    // In All, it goes with its task as usual.
    final again = await tasks.create(title: 'Paint', environment: home);
    final r2 = await reminders.create(
      title: 'Paint',
      environment: home,
      remindAt: start,
      taskId: again,
    );
    // The app moves a task's reminders with it now: only older data
    // has one left on the other side.
    await leftOnOtherSide(r2);
    await tasks.softDelete([again]);
    await purge.empty(shown: await purge.emptyImpactOf());
    expect(await reminders.getReminder(r2), isNull);
  });

  for (final dismissed in [false, true]) {
    test(
      'in a side view, a LIVE reminder left on the other side (older '
      'data) goes with its task${dismissed ? ' (dismissed)' : ' (active)'}',
      () async {
        final id = await tasks.create(title: 'Fix the tap', environment: home);
        final r = await reminders.create(
          title: 'Fix the tap',
          environment: home,
          remindAt: start,
          taskId: id,
        );
        // The app moves a task's reminders with it now: only older data
        // has one left on the other side.
        await leftOnOtherSide(r);
        await reminders.softDelete(r);
        await tasks.softDelete([id]);
        // Restored from the Work Archive (still active or dismissed: live): live again, quiet while its task
        // is deleted.
        await reminders.restore(r);
        if (dismissed) await reminders.dismiss(r);
        final live = (await reminders.getReminder(r))!;
        expect(live.deletedAt, isNull);
        expect(live.environment, work);
        expect(
          live.status,
          dismissed ? ReminderStatus.dismissed : ReminderStatus.active,
        );

        final impact = await purge.emptyImpactOf(env: home);
        expect(impact.goes[PurgePart.reminder], 1);
        expect(impact.kept.containsKey(PurgePart.otherSideReminder), isFalse);
        final out = await purge.empty(env: home, shown: impact);
        expect(out.changed, isFalse);
        expect(await tasks.getTask(id), isNull);
        expect(await reminders.getReminder(r), isNull);
        expect(await count('notification_queue', "status = 'pending'"), 0);
      },
    );
  }

  test('a reminder left on the other side (older data) that stays is marked '
      'changed', () async {
    final id = await tasks.create(title: 'Fix the tap', environment: home);
    final r = await reminders.create(
      title: 'Fix the tap',
      environment: home,
      remindAt: start,
      taskId: id,
    );
    // The app moves a task's reminders with it now: only older data
    // has one left on the other side.
    await leftOnOtherSide(r);
    await reminders.softDelete(r);
    await tasks.softDelete([id]);
    await db.customStatement(
      "UPDATE reminders SET updated_at = 1000 WHERE id = '$r'",
    );
    await purge.empty(
      env: home,
      shown: await purge.emptyImpactOf(env: home),
    );
    final kept = (await reminders.getReminder(r))!;
    expect(kept.taskId, isNull);
    expect(kept.updatedAt.isAfter(DateTime(2000)), isTrue);
  });

  test('across the batch size: 801 tasks with a reminder each', () async {
    for (var i = 0; i < 801; i++) {
      final id = await tasks.create(title: 'Task $i', environment: work);
      await db
          .into(db.reminders)
          .insert(
            RemindersCompanion.insert(
              title: 'Task $i',
              environment: work,
              remindAt: start,
              taskId: Value(id),
            ),
          );
    }
    await db.customStatement('UPDATE tasks SET deleted_at = 1900000000');
    final impact = await purge.emptyImpactOf(env: work);
    expect(impact.total, 801);
    expect(impact.goes[PurgePart.reminder], 801);
    await purge.empty(env: work, shown: impact);
    expect(await count('tasks'), 0);
    expect(await count('reminders'), 0);
  });

  test('a few hundred items in one go', () async {
    for (var i = 0; i < 300; i++) {
      final id = await tasks.create(title: 'Task $i', environment: work);
      await tasks.addSubtask(id, 'Step');
    }
    for (var i = 0; i < 60; i++) {
      await projects.create(name: 'Project $i', environment: work);
    }
    await db.customStatement('UPDATE tasks SET deleted_at = 1900000000');
    await db.customStatement('UPDATE projects SET deleted_at = 1900000000');
    final impact = await purge.emptyImpactOf();
    expect(impact.total, 360);
    expect(impact.goes[PurgePart.subtask], 300);
    final out = await purge.empty(shown: impact);
    expect(out.changed, isFalse);
    expect(await count('tasks'), 0);
    expect(await count('projects'), 0);
    expect(await count('subtasks'), 0);
  });
}
