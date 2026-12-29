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
  Future<
    ({
      String id,
      Attachment file,
      Attachment reminderFile,
      String note,
      String event,
      String other,
      String blocked,
    })
  >
  fullTask() async {
    final id = await tasks.create(title: 'Send the invoice', environment: work);
    final other = await tasks.create(title: 'Get approval', environment: work);
    final blocked = await tasks.create(title: 'File taxes', environment: work);
    await tasks.addSubtask(id, 'Draft');
    await tasks.addSubtask(id, 'Check totals');
    await tasks.addSubtask(id, 'Attach receipt', kind: SubtaskKind.checklist);
    // It waits for one task and another waits for it.
    await tasks.addDependency(id, other);
    await tasks.addDependency(blocked, id);
    final tag = await tags.getOrCreate('billing', work);
    await tasks.addTag(id, tag.id);
    final reminder = await reminders.create(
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
    final reminderFile = await attachments.add(
      EntityType.reminder,
      reminder,
      await source('memo.txt'),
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
    return (
      id: id,
      file: file,
      reminderFile: reminderFile,
      note: note,
      event: event,
      other: other,
      blocked: blocked,
    );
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
        PurgePart.attachment: 2,
        PurgePart.history: await historyWithReminders(EntityType.task, t.id),
        PurgePart.tag: 1,
        PurgePart.dependency: 2,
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
      final reminderFolder = (await attachments.fileOf(t.reminderFile)).parent;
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
      expect(reminderFolder.existsSync(), isFalse);
      expect(goneWhenFilesRemoved, [true, true], reason: 'after the commit');
      // The tasks on either side of its dependencies stay.
      expect(await tasks.getTask(t.other), isNotNull);
      expect(await tasks.getTask(t.blocked), isNotNull);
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
      expect(
        out!.leftFiles,
        contains(LeftFile(folder.path, LeftFileReason.inUse)),
      );
      expect(out.leftFiles, hasLength(2));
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
      expect(await count('attachments'), 2);
      expect(await history(EntityType.task, t.id), greaterThan(0));
      expect(folder.existsSync(), isTrue);
    });

    test('a deleted task with a reminder and a queued notification', () async {
      final id = await tasks.create(title: 'Pay rent', environment: work);
      final r = await reminders.create(
        title: 'Pay rent',
        environment: work,
        remindAt: start,
        taskId: id,
      );
      expect(await count('notification_queue', "status = 'pending'"), 1);
      await tasks.softDelete([id]);
      // (deleting cancelled it; one left pending by an older version)
      await db
          .into(db.notificationQueue)
          .insert(
            NotificationQueueCompanion.insert(
              reminderId: r,
              fireAt: start,
              osId: 9,
            ),
          );
      final impact = await purge.impactOf(EntityType.task, id);
      expect(impact!.goes[PurgePart.reminder], 1);
      expect(impact.goes[PurgePart.queuedNotification], 1);
      expect(await purge.purge(EntityType.task, id), isNotNull);
      expect(await reminders.getReminder(r), isNull);
      expect(await count('notification_queue'), 0);
    });

    test('changed since it was shown: nothing deleted', () async {
      final t = await fullTask();
      await tasks.softDelete([t.id]);
      final shown = (await purge.impactOf(EntityType.task, t.id))!;
      await tasks.addSubtask(t.id, 'One more');
      final out = await purge.purge(EntityType.task, t.id, shown: shown);
      expect(out!.changed, isTrue);
      expect(await tasks.getTask(t.id), isNotNull);
      expect(await count('subtasks'), 4);
      expect(await count('attachments'), 2);
      // As shown now: it goes.
      final now = (await purge.impactOf(EntityType.task, t.id))!;
      final done = await purge.purge(EntityType.task, t.id, shown: now);
      expect(done!.changed, isFalse);
      expect(await tasks.getTask(t.id), isNull);
    });

    test(
      'an old record outside the attachments folder is left alone',
      () async {
        final id = await tasks.create(title: 'Old one', environment: work);
        final outside = await source('outside.pdf');
        await db
            .into(db.attachments)
            .insert(
              AttachmentsCompanion.insert(
                ownerType: EntityType.task,
                ownerId: id,
                fileName: 'outside.pdf',
                path: outside.path,
              ),
            );
        await tasks.softDelete([id]);
        final out = await purge.purge(EntityType.task, id);
        expect(out!.leftFiles, [
          LeftFile(outside.path, LeftFileReason.outsideFolder),
        ]);
        expect(outside.existsSync(), isTrue);
        expect(await count('attachments'), 0);
      },
    );

    test('no attachments folder: says which files, nothing touched', () async {
      final t = await fullTask();
      await tasks.softDelete([t.id]);
      purge = ArchivePurgeRepository(
        db,
        AttachmentRepository(
          db,
          () async => throw const FileSystemException('no data folder'),
        ),
      );
      final out = await purge.purge(EntityType.task, t.id);
      expect(
        out!.leftFiles,
        unorderedEquals([
          LeftFile(t.file.path, LeftFileReason.noFolder),
          LeftFile(t.reminderFile.path, LeftFileReason.noFolder),
        ]),
      );
      expect(await tasks.getTask(t.id), isNull);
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
    test('its tasks, deleted or not, and the rest stay, without it', () async {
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
        PurgePart.history: await history(EntityType.project, id),
      });
      expect(impact.kept, {
        PurgePart.liveTask: 2,
        PurgePart.deletedTask: 1,
        PurgePart.note: 1,
        PurgePart.event: 1,
      });

      final out = await purge.purge(EntityType.project, id);
      expect(out!.leftFiles, isEmpty);
      expect(await projects.getProject(id), isNull);
      expect(await count('milestones'), 0);
      expect(await count('project_tags'), 0);
      // Its deleted task stays in the Archive, whole, without the project.
      final kept = (await tasks.getTask(gone))!;
      expect(kept.deletedAt, isNotNull);
      expect(kept.projectId, isNull);
      expect(await count('subtasks'), 1);
      expect((await attachments.fileOf(file)).existsSync(), isTrue);
      expect(await history(EntityType.task, gone), greaterThan(0));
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

  test('an event: its whole series, skipped dates and reminder', () async {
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
      PurgePart.reminder: 1,
      PurgePart.history: await historyWithReminders(EntityType.event, id),
    });
    // Dates left out may be ones changed on their own (separate events).
    expect(impact.kept, {PurgePart.skippedOccurrence: 2});

    expect(await purge.purge(EntityType.event, id), isNotNull);
    expect(await events.getEvent(id), isNull);
    expect(await count('reminders'), 0);
    expect(await count('notification_queue'), 0);
    expect(await history(EntityType.event, id), 0);
  });

  test('an occurrence changed on its own stays, as its own event', () async {
    final id = await events.create(
      title: 'Stand-up',
      environment: work,
      startAt: start,
      endAt: start.add(const Duration(minutes: 15)),
      recurrence: RecurrenceRule.daily,
    );
    final moved = start.add(const Duration(days: 1, hours: 2));
    final separate = await events.detachOccurrence(
      id,
      start.add(const Duration(days: 1)),
      EventsCompanion(
        title: const Value('Stand-up (moved)'),
        environment: const Value(work),
        startAt: Value(moved),
        endAt: Value(moved.add(const Duration(minutes: 15))),
      ),
    );
    await events.softDelete(id);
    final impact = await purge.impactOf(EntityType.event, id);
    expect(impact!.kept[PurgePart.skippedOccurrence], 1);
    expect(impact.goes.containsKey(PurgePart.skippedOccurrence), isFalse);
    expect(await purge.purge(EntityType.event, id), isNotNull);
    expect(await events.getEvent(id), isNull);
    final kept = (await events.getEvent(separate))!;
    expect(kept.title, 'Stand-up (moved)');
    expect(kept.deletedAt, isNull);
  });

  test('without the database’s cascades, nothing is left behind', () async {
    // The purge deletes and unlinks everything itself: it doesn't rely on
    // the foreign-key cascade (which a damaged or imported file may lack).
    await db.customStatement('PRAGMA foreign_keys = OFF');
    final t = await fullTask();
    final project = await projects.create(name: 'Website', environment: work);
    await projects.addMilestone(project, 'Beta');
    await projects.addTag(project, 'client');
    final linked = await tasks.create(
      title: 'Linked',
      environment: work,
      projectId: project,
    );
    final series = await events.create(
      title: 'Stand-up',
      environment: work,
      startAt: start,
      endAt: start.add(const Duration(minutes: 15)),
      reminderMinutesBefore: 10,
    );
    final note = await notes.create(environment: work, title: 'Ideas');
    await notes.setTags(note, [(await tags.getOrCreate('draft', work)).id]);
    // An attachment record on each kind (files aren't the point here).
    for (final (type, owner) in [
      (EntityType.project, project),
      (EntityType.event, series),
      (EntityType.note, note),
    ]) {
      await db
          .into(db.attachments)
          .insert(
            AttachmentsCompanion.insert(
              ownerType: type,
              ownerId: owner,
              fileName: 'x.txt',
              path: 'missing/x.txt',
            ),
          );
    }
    await tasks.softDelete([t.id]);
    await projects.softDelete(project);
    await events.softDelete(series);
    await notes.softDelete(note);

    await purge.purge(EntityType.task, t.id);
    await purge.purge(EntityType.project, project);
    await purge.purge(EntityType.event, series);
    await purge.purge(EntityType.note, note);

    expect(await count('subtasks'), 0);
    expect(await count('task_dependencies'), 0);
    expect(await count('task_tags'), 0);
    expect(await count('reminders'), 0);
    expect(await count('notification_queue'), 0);
    expect(await count('milestones'), 0);
    expect(await count('project_tags'), 0);
    expect(await count('note_tags'), 0);
    expect(await count('notes', "task_id = '${t.id}'"), 0);
    expect(await count('events', "task_id = '${t.id}'"), 0);
    expect(await count('focus_sessions', "task_id = '${t.id}'"), 0);
    expect(await count('attachments'), 0);
    expect(await history(EntityType.task, t.id), 0);
    expect(await history(EntityType.project, project), 0);
    expect(await history(EntityType.event, series), 0);
    expect(await history(EntityType.note, note), 0);
    expect(await count('activity_logs', "entity_type = 'reminder'"), 0);
    expect((await tasks.getTask(linked))!.projectId, isNull);
  });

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
