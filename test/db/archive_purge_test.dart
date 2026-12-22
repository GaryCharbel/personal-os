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
import 'package:personal_os/data/repositories/task_reminder_sync.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/purge_impact.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/test_db.dart';

/// Delete forever (Archive): what goes with each kind, in one transaction,
/// files only after it commits, and nothing still live ever purged.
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

  /// What the purge's file step saw: whether the item was already gone
  /// from the database when it ran.
  late List<bool> goneWhenFilesRemoved;
  late String? watchTaskId;

  final clock = DateTime(2030, 3, 4, 8);

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_purge_test');
    store = Directory(p.join(tmp.path, 'attachments'));
    activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity, clock: () => clock);
    tasks = TaskRepository(
      db,
      activity,
      reminders: TaskReminderSync(db, reminders, clock: () => clock),
    );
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
    purge = ArchivePurgeRepository(db, attachments);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  const work = LifeEnvironment.work;
  final start = DateTime(2030, 3, 4, 10);

  Future<File> source(String name) async =>
      File(p.join(tmp.path, name))..writeAsStringSync('x');

  Future<int> count(String table, [String where = '1 = 1']) async {
    final row = await db
        .customSelect('SELECT COUNT(*) AS c FROM $table WHERE $where')
        .getSingle();
    return row.read<int>('c');
  }

  Future<int> history(EntityType type, String id) => count(
    'activity_logs',
    "entity_type = '${type.code}' AND entity_id = '$id'",
  );

  /// The history of [id] and of the reminders that hang off it.
  Future<int> historyWithReminders(EntityType type, String id) async =>
      await history(type, id) +
      await count(
        'activity_logs',
        "entity_type = 'reminder' AND entity_id IN "
            "(SELECT id FROM reminders WHERE ${type.code}_id = '$id')",
      );

  /// A task with everything that can hang off it.
  Future<({String id, Attachment file, String note, String event})>
  fullTask() async {
    final id = await tasks.create(title: 'Send the invoice', environment: work);
    final other = await tasks.create(title: 'Get approval', environment: work);
    await tasks.addSubtask(id, 'Draft');
    await tasks.addSubtask(id, 'Check totals');
    await tasks.addSubtask(id, 'Attach receipt', kind: SubtaskKind.checklist);
    await tasks.addDependency(id, other);
    final tag = await tags.getOrCreate('billing', work);
    await tasks.addTag(id, tag.id);
    await reminders.create(
      title: 'Send the invoice',
      environment: work,
      remindAt: start,
      taskId: id,
    );
    final file = await attachments.add(
      EntityType.task,
      id,
      await source('invoice.pdf'),
    );
    final note = await notes.create(
      environment: work,
      title: 'Invoice notes',
      taskId: id,
    );
    final event = await events.create(
      title: 'Invoice call',
      environment: work,
      startAt: start,
      endAt: start.add(const Duration(hours: 1)),
      taskId: id,
    );
    await db
        .into(db.focusSessions)
        .insert(
          FocusSessionsCompanion.insert(
            environment: work,
            startedAt: start,
            taskId: Value(id),
          ),
        );
    return (id: id, file: file, note: note, event: event);
  }

  group('a task', () {
    test('a live task: no impact, nothing purged', () async {
      final t = await fullTask();
      expect(await purge.impactOf(EntityType.task, t.id), isNull);
      expect(await purge.purge(EntityType.task, t.id), isNull);
      expect(await tasks.getTask(t.id), isNotNull);
      expect(await count('subtasks'), 3);
      expect((await attachments.fileOf(t.file)).existsSync(), isTrue);
    });

    test('says what goes with it and what stays', () async {
      final t = await fullTask();
      await tasks.softDelete([t.id]);
      final impact = await purge.impactOf(EntityType.task, t.id);
      expect(impact!.goes, {
        PurgePart.subtask: 2,
        PurgePart.checklistItem: 1,
        PurgePart.reminder: 1,
        PurgePart.attachment: 1,
        PurgePart.history: await historyWithReminders(EntityType.task, t.id),
        PurgePart.tag: 1,
        PurgePart.dependency: 1,
      });
      expect(impact.kept, {
        PurgePart.note: 1,
        PurgePart.event: 1,
        PurgePart.focusSession: 1,
      });
      expect(impact.repeats, isFalse);
    });

    test('goes with everything it owns; files after the commit', () async {
      final t = await fullTask();
      await tasks.softDelete([t.id]);
      final folder = (await attachments.fileOf(t.file)).parent;
      watchTaskId = t.id;

      final out = await purge.purge(EntityType.task, t.id);

      expect(out, isNotNull);
      expect(out!.leftFiles, isEmpty);
      expect(await tasks.getTask(t.id), isNull);
      expect(await count('subtasks'), 0);
      expect(await count('task_dependencies'), 0);
      expect(await count('task_tags'), 0);
      expect(await count('tags'), 1, reason: 'the tag itself stays');
      expect(await count('reminders'), 0);
      expect(await count('notification_queue'), 0);
      expect(await count('attachments'), 0);
      expect(await history(EntityType.task, t.id), 0);
      expect(await count('activity_logs', "entity_type = 'reminder'"), 0);
      expect(folder.existsSync(), isFalse);
      expect(goneWhenFilesRemoved, [true], reason: 'files after the commit');
      // What stays loses only its link.
      expect((await notes.getNote(t.note))!.taskId, isNull);
      expect((await events.getEvent(t.event))!.taskId, isNull);
      expect(await count('focus_sessions', 'task_id IS NULL'), 1);
    });

    test('a file that can’t be removed doesn’t fail it; says where', () async {
      final t = await fullTask();
      await tasks.softDelete([t.id]);
      final folder = (await attachments.fileOf(t.file)).parent;
      purge = ArchivePurgeRepository(
        db,
        AttachmentRepository(
          db,
          () async => store,
          deleteFolder: (dir) async =>
              throw FileSystemException('in use', dir.path),
        ),
      );
      final out = await purge.purge(EntityType.task, t.id);
      expect(out!.leftFiles, [folder.path]);
      expect(await tasks.getTask(t.id), isNull);
      expect(await count('attachments'), 0);
      expect(folder.existsSync(), isTrue);
    });

    test('a failure part-way changes nothing and keeps the files', () async {
      final t = await fullTask();
      await tasks.softDelete([t.id]);
      final folder = (await attachments.fileOf(t.file)).parent;
      await db.customStatement(
        'CREATE TRIGGER no_delete BEFORE DELETE ON tasks '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await expectLater(purge.purge(EntityType.task, t.id), throwsA(anything));
      expect(await tasks.getTask(t.id), isNotNull);
      expect(await count('subtasks'), 3);
      expect(await count('attachments'), 1);
      expect(await history(EntityType.task, t.id), greaterThan(0));
      expect(folder.existsSync(), isTrue);
    });

    test('already gone: null, nothing else touched', () async {
      final t = await fullTask();
      await tasks.softDelete([t.id]);
      expect(await purge.purge(EntityType.task, t.id), isNotNull);
      expect(await purge.purge(EntityType.task, t.id), isNull);
      expect(await purge.impactOf(EntityType.task, t.id), isNull);
    });
  });

  group('a project', () {
    test('takes its deleted tasks; its live tasks and the rest stay, '
        'without it', () async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: work,
      );
      await projects.addMilestone(id, 'Beta');
      await projects.addTag(id, 'client');
      final live = await tasks.create(
        title: 'Write the copy',
        environment: work,
        projectId: id,
      );
      final shelved = await tasks.create(
        title: 'Old idea',
        environment: work,
        projectId: id,
      );
      await tasks.archive([shelved]);
      final gone = await tasks.create(
        title: 'Pick a font',
        environment: work,
        projectId: id,
      );
      await tasks.addSubtask(gone, 'Shortlist');
      final file = await attachments.add(
        EntityType.task,
        gone,
        await source('fonts.zip'),
      );
      await tasks.softDelete([gone]);
      final note = await notes.create(
        environment: work,
        title: 'Brief',
        projectId: id,
      );
      final event = await events.create(
        title: 'Kick-off',
        environment: work,
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        projectId: id,
      );
      await projects.softDelete(id);

      final impact = await purge.impactOf(EntityType.project, id);
      expect(impact!.goes, {
        PurgePart.milestone: 1,
        PurgePart.tag: 1,
        PurgePart.deletedTask: 1,
        PurgePart.attachment: 1,
        PurgePart.history:
            await history(EntityType.project, id) +
            await history(EntityType.task, gone),
      });
      expect(impact.kept, {
        PurgePart.liveTask: 2,
        PurgePart.note: 1,
        PurgePart.event: 1,
      });

      final folder = (await attachments.fileOf(file)).parent;
      final out = await purge.purge(EntityType.project, id);
      expect(out!.leftFiles, isEmpty);
      expect(await projects.getProject(id), isNull);
      expect(await count('milestones'), 0);
      expect(await count('project_tags'), 0);
      expect(await tasks.getTask(gone), isNull);
      expect(await count('subtasks'), 0);
      expect(folder.existsSync(), isFalse);
      expect((await tasks.getTask(live))!.projectId, isNull);
      expect((await tasks.getTask(shelved))!.projectId, isNull);
      expect((await tasks.getTask(shelved))!.status, TaskStatus.archived);
      expect((await notes.getNote(note))!.projectId, isNull);
      expect((await events.getEvent(event))!.projectId, isNull);
      expect(await history(EntityType.project, id), 0);
      expect(await count('activity_logs', "project_id = '$id'"), 0);
      expect(await history(EntityType.task, live), greaterThan(0));
    });

    test('a live project: nothing purged', () async {
      final id = await projects.create(name: 'Website', environment: work);
      expect(await purge.impactOf(EntityType.project, id), isNull);
      expect(await purge.purge(EntityType.project, id), isNull);
      expect(await projects.getProject(id), isNotNull);
    });
  });

  test(
    'an event: its whole series, changed occurrences and reminder',
    () async {
      final id = await events.create(
        title: 'Stand-up',
        environment: work,
        startAt: start,
        endAt: start.add(const Duration(minutes: 15)),
        recurrence: RecurrenceRule.daily,
        reminderMinutesBefore: 10,
      );
      await events.skipOccurrence(id, start.add(const Duration(days: 1)));
      await events.skipOccurrence(id, start.add(const Duration(days: 2)));
      await events.softDelete(id);
      expect(await count('reminders', "event_id = '$id'"), 1);

      final impact = await purge.impactOf(EntityType.event, id);
      expect(impact!.repeats, isTrue);
      expect(impact.goes, {
        PurgePart.changedOccurrence: 2,
        PurgePart.reminder: 1,
        PurgePart.history: await historyWithReminders(EntityType.event, id),
      });
      expect(impact.kept, isEmpty);

      expect(await purge.purge(EntityType.event, id), isNotNull);
      expect(await events.getEvent(id), isNull);
      expect(await count('reminders'), 0);
      expect(await count('notification_queue'), 0);
      expect(await history(EntityType.event, id), 0);
    },
  );

  test('a reminder: its queued notification goes too', () async {
    final id = await reminders.create(
      title: 'Call the bank',
      environment: work,
      remindAt: start,
    );
    expect(await purge.impactOf(EntityType.reminder, id), isNull);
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
    final impact = await purge.impactOf(EntityType.reminder, id);
    expect(impact!.goes[PurgePart.queuedNotification], 1);
    var changed = 0;
    final sub = reminders.queueChanges.listen((_) => changed++);
    addTearDown(sub.cancel);
    purge = ArchivePurgeRepository(db, attachments, reminders: reminders);
    expect(await purge.purge(EntityType.reminder, id), isNotNull);
    expect(await reminders.getReminder(id), isNull);
    expect(await count('notification_queue'), 0);
    expect(changed, greaterThan(0), reason: 'the scheduler re-plans');
  });

  test('a note: its tags go; its task and project stay', () async {
    final task = await tasks.create(title: 'Plan', environment: work);
    final project = await projects.create(name: 'Website', environment: work);
    final id = await notes.create(
      environment: work,
      title: 'Ideas',
      taskId: task,
      projectId: project,
    );
    final a = await tags.getOrCreate('draft', work);
    final b = await tags.getOrCreate('web', work);
    await notes.setTags(id, [a.id, b.id]);
    await notes.softDelete(id);

    final impact = await purge.impactOf(EntityType.note, id);
    expect(impact!.goes, {
      PurgePart.tag: 2,
      PurgePart.history: await history(EntityType.note, id),
    });
    expect(impact.kept, {PurgePart.ownTask: 1, PurgePart.ownProject: 1});

    expect(await purge.purge(EntityType.note, id), isNotNull);
    expect(await notes.getNote(id), isNull);
    expect(await count('note_tags'), 0);
    expect(await history(EntityType.note, id), 0);
    expect(await count('tags'), 2);
    expect(await tasks.getTask(task), isNotNull);
    expect(await projects.getProject(project), isNotNull);
  });
}
