import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_reminder_sync.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/test_db.dart';

/// What the Archive page relies on: every restore says whether something
/// came back, and every deleted list is newest-deleted first.
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late ProjectRepository projects;
  late EventRepository events;
  late ReminderRepository reminders;
  late NoteRepository notes;

  /// The reminders' clock: tests move it.
  var clock = DateTime(2030, 3, 4, 8);

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    clock = DateTime(2030, 3, 4, 8);
    reminders = ReminderRepository(db, activity, clock: () => clock);
    tasks = TaskRepository(
      db,
      activity,
      reminders: TaskReminderSync(db, reminders, clock: () => clock),
    );
    projects = ProjectRepository(db, activity);
    events = EventRepository(db, activity, reminders: reminders);
    notes = NoteRepository(db, activity);
  });
  tearDown(() => db.close());

  const work = LifeEnvironment.work;
  final start = DateTime(2030, 3, 4, 10);

  Future<String> task(String title) =>
      tasks.create(title: title, environment: work);
  Future<String> project(String name) =>
      projects.create(name: name, environment: work);
  Future<String> event(String title) => events.create(
    title: title,
    environment: work,
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
  );
  Future<String> reminder(String title, {DateTime? at}) =>
      reminders.create(title: title, environment: work, remindAt: at ?? start);
  Future<String> note(String title) =>
      notes.create(environment: work, title: title);

  /// Archive → Delete forever (no attachments involved).
  Future<void> forever(EntityType type, String id) => ArchivePurgeRepository(
    db,
    AttachmentRepository(db, () async => Directory.systemTemp),
  ).purge(type, id);

  group('restore says whether it came back', () {
    test('a task', () async {
      final id = await task('Send the invoice');
      expect(await tasks.restore([id]), isFalse, reason: 'never deleted');
      await tasks.softDelete([id]);
      expect(await tasks.restore([id]), isTrue);
      expect((await tasks.getTask(id))!.deletedAt, isNull);
      expect(await tasks.restore([id]), isFalse, reason: 'already back');
      await tasks.softDelete([id]);
      await forever(EntityType.task, id);
      expect(await tasks.restore([id]), isFalse, reason: 'deleted for good');
    });

    test('a project', () async {
      final id = await project('Website relaunch');
      expect(await projects.restore(id), isFalse);
      await projects.softDelete(id);
      expect(await projects.restore(id), isTrue);
      expect((await projects.getProject(id))!.deletedAt, isNull);
      expect(await projects.restore(id), isFalse);
      await projects.softDelete(id);
      await forever(EntityType.project, id);
      expect(await projects.restore(id), isFalse);
    });

    test('an event', () async {
      final id = await event('Design review');
      expect(await events.restore(id), isFalse);
      await events.softDelete(id);
      expect(await events.restore(id), isTrue);
      expect((await events.getEvent(id))!.deletedAt, isNull);
      expect(await events.restore(id), isFalse);
      await events.softDelete(id);
      await events.purge(id);
      expect(await events.restore(id), isFalse);
    });

    test('a reminder', () async {
      final id = await reminder('Call the bank');
      expect(await reminders.restore(id), ReminderRestore.gone);
      await reminders.softDelete(id);
      expect((await reminders.restore(id)).isBack, isTrue);
      expect((await reminders.getReminder(id))!.deletedAt, isNull);
      expect(await reminders.restore(id), ReminderRestore.gone);
      await reminders.softDelete(id);
      await forever(EntityType.reminder, id);
      expect(await reminders.restore(id), ReminderRestore.gone);
    });

    test('a note', () async {
      final id = await note('Ideas');
      expect(await notes.restore(id), isFalse);
      await notes.softDelete(id);
      expect(await notes.restore(id), isTrue);
      expect((await notes.getNote(id))!.deletedAt, isNull);
      expect(await notes.restore(id), isFalse);
      await notes.softDelete(id);
      await forever(EntityType.note, id);
      expect(await notes.restore(id), isFalse);
    });
  });

  Future<List<QueuedNotification>> pending(String id) =>
      (db.select(db.notificationQueue)..where(
            (q) =>
                q.reminderId.equals(id) &
                q.status.equalsValue(QueueStatus.pending),
          ))
          .get();

  group('a one-time reminder restored after its time', () {
    // Due at 10:00.
    final due = DateTime(2030, 3, 4, 10);

    Future<String> deletedAt(DateTime at, {RecurrenceRule? repeat}) async {
      final id = await reminders.create(
        title: 'Call the bank',
        environment: work,
        remindAt: due,
        recurrence: repeat,
      );
      clock = at;
      await reminders.softDelete(id);
      return id;
    }

    Future<Reminder> restoredAt(
      String id,
      DateTime at, {
      ReminderRestore outcome = ReminderRestore.restored,
    }) async {
      clock = at;
      expect(await reminders.restore(id), outcome);
      return (await reminders.getReminder(id))!;
    }

    test(
      'deleted before it and back over two minutes late: stays quiet',
      () async {
        final id = await deletedAt(DateTime(2030, 3, 4, 9));
        final at = DateTime(2030, 3, 4, 10, 2, 1);
        clock = at;
        final r = (await reminders.getReminder(id))!;
        expect(ReminderRepository.passedWhileDeleted(r, at), isTrue);
        final back = await restoredAt(
          id,
          at,
          outcome: ReminderRestore.restoredQuiet,
        );
        expect(back.status, ReminderStatus.active);
        expect(ReminderRepository.nextFireTime(back), isNull);
        expect(await pending(id), isEmpty);
      },
    );

    test('back within two minutes of its time: it still goes off', () async {
      // Deleted at 9:59:58, Undo at 10:00:02.
      final id = await deletedAt(DateTime(2030, 3, 4, 9, 59, 58));
      final back = await restoredAt(id, DateTime(2030, 3, 4, 10, 0, 2));
      expect(ReminderRepository.nextFireTime(back), due);
      expect((await pending(id)).single.fireAt.isAtSameMomentAs(due), isTrue);
    });

    test('exactly two minutes late: it still goes off', () async {
      final id = await deletedAt(DateTime(2030, 3, 4, 9));
      final back = await restoredAt(id, DateTime(2030, 3, 4, 10, 2));
      expect(ReminderRepository.nextFireTime(back), due);
    });

    test('deleted after its time (already missed): it goes off', () async {
      final id = await deletedAt(DateTime(2030, 3, 4, 10, 30));
      final back = await restoredAt(id, DateTime(2030, 3, 4, 12));
      expect(ReminderRepository.nextFireTime(back), due);
      expect(await pending(id), hasLength(1));
    });

    test('still ahead: armed again', () async {
      final id = await deletedAt(DateTime(2030, 3, 4, 9));
      final back = await restoredAt(id, DateTime(2030, 3, 4, 9, 30));
      expect((await pending(id)).single.fireAt.isAtSameMomentAs(due), isTrue);
      expect(back.lastFiredAt, isNull);
    });

    test('a repeating one restored late fires its missed time', () async {
      final id = await deletedAt(
        DateTime(2030, 3, 4, 9),
        repeat: RecurrenceRule.daily,
      );
      final r = (await reminders.getReminder(id))!;
      expect(
        ReminderRepository.passedWhileDeleted(r, DateTime(2030, 3, 4, 12)),
        isFalse,
      );
      final back = await restoredAt(id, DateTime(2030, 3, 4, 12));
      expect(ReminderRepository.nextFireTime(back), due);
      expect(await pending(id), hasLength(1));
    });

    test(
      'a snoozed one whose snooze ran out while deleted stays quiet',
      () async {
        final id = await reminders.create(
          title: 'Call the bank',
          environment: work,
          remindAt: DateTime(2030, 3, 4, 7),
        );
        await reminders.snooze(
          id,
          SnoozeOption.hour1,
          now: DateTime(2030, 3, 4, 7),
        );
        clock = DateTime(2030, 3, 4, 7, 30);
        await reminders.softDelete(id);
        final back = await restoredAt(
          id,
          DateTime(2030, 3, 4, 9),
          outcome: ReminderRestore.restoredQuiet,
        );
        expect(back.snoozedUntil, isNull);
        expect(ReminderRepository.nextFireTime(back), isNull);
        expect(await pending(id), isEmpty);
      },
    );

    test('a snoozed one restored before its snooze ends keeps it', () async {
      final id = await reminders.create(
        title: 'Call the bank',
        environment: work,
        remindAt: DateTime(2030, 3, 4, 7),
      );
      await reminders.snooze(
        id,
        SnoozeOption.hour1,
        now: DateTime(2030, 3, 4, 7),
      );
      clock = DateTime(2030, 3, 4, 7, 30);
      await reminders.softDelete(id);
      final back = await restoredAt(id, DateTime(2030, 3, 4, 7, 40));
      expect(ReminderRepository.nextFireTime(back), DateTime(2030, 3, 4, 8));
    });
  });

  group('a task reminder removed by hand, and its task deleted', () {
    Future<(String, String)> setUpBoth() async {
      final taskId = await tasks.create(
        title: 'Send the invoice',
        environment: work,
        dueAt: DateTime(2030, 3, 5, 12),
      );
      final id = await reminders.create(
        title: 'Send the invoice',
        environment: work,
        remindAt: DateTime(2030, 3, 5, 9),
        taskId: taskId,
      );
      // "Remove this reminder", then the task is deleted a minute later.
      await reminders.softDelete(id);
      clock = clock.add(const Duration(minutes: 1));
      await tasks.softDelete([taskId]);
      return (taskId, id);
    }

    test('the task delete leaves the removed reminder as it was', () async {
      final (_, id) = await setUpBoth();
      final r = (await reminders.getReminder(id))!;
      expect(r.status, ReminderStatus.active);
      expect(r.deletedAt, isNotNull);
    });

    test('reminder first, then the task: it is active and armed', () async {
      final (taskId, id) = await setUpBoth();
      expect((await reminders.restore(id)).isBack, isTrue);
      expect((await reminders.getReminder(id))!.status, ReminderStatus.active);
      // Quiet while its task is deleted.
      expect(await reminders.dueAt(DateTime(2030, 3, 5, 10)), isEmpty);
      expect(await tasks.restore([taskId]), isTrue);
      final r = (await reminders.getReminder(id))!;
      expect(r.status, ReminderStatus.active);
      expect(r.deletedAt, isNull);
      expect(await pending(id), hasLength(1));
      expect(await reminders.dueAt(DateTime(2030, 3, 5, 10)), hasLength(1));
    });

    test('task first, then the reminder: it is active and armed', () async {
      final (taskId, id) = await setUpBoth();
      expect(await tasks.restore([taskId]), isTrue);
      // Still removed (it was removed before the task went).
      expect((await reminders.getReminder(id))!.deletedAt, isNotNull);
      expect((await reminders.restore(id)).isBack, isTrue);
      final r = (await reminders.getReminder(id))!;
      expect(r.status, ReminderStatus.active);
      expect(await pending(id), hasLength(1));
      expect(await reminders.dueAt(DateTime(2030, 3, 5, 10)), hasLength(1));
    });
  });

  test('a removed task reminder follows its task while removed', () async {
    // "1 day before" a task due 5 March at 12:00.
    final taskId = await tasks.create(
      title: 'Send the invoice',
      environment: work,
      dueAt: DateTime(2030, 3, 5, 12),
    );
    await tasks.setDue(taskId, DateTime(2030, 3, 5, 12), hasTime: true);
    final id = await reminders.create(
      title: 'Send the invoice',
      environment: work,
      remindAt: DateTime(2030, 3, 4, 12),
      taskId: taskId,
    );
    await reminders.softDelete(id);
    // The task moves to 10 March and is renamed.
    await tasks.setDue(taskId, DateTime(2030, 3, 10, 12), hasTime: true);
    await tasks.update(
      taskId,
      const TasksCompanion(title: Value('Send the March invoice')),
    );
    expect(await reminders.restore(id), ReminderRestore.restored);
    final r = (await reminders.getReminder(id))!;
    expect(r.remindAt, DateTime(2030, 3, 9, 12));
    expect(r.title, 'Send the March invoice');
    expect(
      (await pending(
        id,
      )).single.fireAt.isAtSameMomentAs(DateTime(2030, 3, 9, 12)),
      isTrue,
    );
  });

  group('a task reminder restored while its task is deleted', () {
    // Due 10:00; the task is deleted at 9:00.
    final due = DateTime(2030, 3, 4, 10);

    Future<(String, String)> setUpBoth() async {
      final taskId = await tasks.create(
        title: 'Join the call',
        environment: work,
      );
      final id = await reminders.create(
        title: 'Join the call',
        environment: work,
        remindAt: due,
        taskId: taskId,
      );
      await reminders.softDelete(id);
      clock = DateTime(2030, 3, 4, 9);
      await tasks.softDelete([taskId]);
      // Back from the Archive while the task is still deleted.
      expect(await reminders.restore(id), ReminderRestore.restored);
      return (taskId, id);
    }

    test('its time passes; the task comes back late: no missed fire', () async {
      final (taskId, id) = await setUpBoth();
      clock = DateTime(2030, 3, 4, 10, 2, 1);
      expect(await tasks.restore([taskId]), isTrue);
      final r = (await reminders.getReminder(id))!;
      expect(r.status, ReminderStatus.active);
      expect(ReminderRepository.nextFireTime(r), isNull);
      expect(await pending(id), isEmpty);
      expect(await reminders.dueAt(DateTime(2030, 3, 4, 11)), isEmpty);
    });

    test('the task comes back within two minutes: it goes off', () async {
      final (taskId, id) = await setUpBoth();
      clock = DateTime(2030, 3, 4, 10, 2);
      expect(await tasks.restore([taskId]), isTrue);
      final r = (await reminders.getReminder(id))!;
      expect(ReminderRepository.nextFireTime(r), due);
      expect(await reminders.dueAt(DateTime(2030, 3, 4, 10, 3)), hasLength(1));
    });
  });

  test('a task restored while its project stays deleted', () async {
    final projectId = await project('Website relaunch');
    final id = await tasks.create(
      title: 'Write the copy',
      environment: work,
      projectId: projectId,
    );
    await tasks.softDelete([id]);
    await projects.softDelete(projectId);
    expect(await tasks.restore([id]), isTrue);
    final t = (await tasks.getTask(id))!;
    expect(t.deletedAt, isNull);
    expect(t.projectId, projectId, reason: 'the link is kept for later');
    expect((await projects.getProject(projectId))!.deletedAt, isNotNull);
    // Restoring the project afterwards puts the task back in it.
    expect(await projects.restore(projectId), isTrue);
    expect((await tasks.getTask(id))!.projectId, projectId);
  });

  test("an event's reminder comes back with it", () async {
    final eventsWithReminder = EventRepository(
      db,
      ActivityRepository(db),
      reminders: reminders,
    );
    final id = await eventsWithReminder.create(
      title: 'Design review',
      environment: work,
      startAt: start,
      endAt: start.add(const Duration(hours: 1)),
      reminderMinutesBefore: 15,
    );
    Future<List<Reminder>> live() => (db.select(
      db.reminders,
    )..where((r) => r.eventId.equals(id) & r.deletedAt.isNull())).get();
    expect(await live(), hasLength(1));
    await eventsWithReminder.softDelete(id);
    expect(await live(), isEmpty);
    // The Archive leaves the event's reminder out; the event brings it.
    expect(await eventsWithReminder.restore(id), isTrue);
    final back = await live();
    expect(back, hasLength(1));
    expect(back.single.status, ReminderStatus.active);
    expect(await pending(back.single.id), hasLength(1));
  });

  group('watchDeleted is newest-deleted first', () {
    /// Stamps [table]'s row [id] as deleted at [at] (deletes made in one
    /// second would tie).
    Future<void> deletedAt(String table, String id, DateTime at) =>
        db.customUpdate(
          'UPDATE $table SET deleted_at = ? WHERE id = ?',
          variables: [Variable.withDateTime(at), Variable.withString(id)],
        );

    final early = DateTime(2030, 1, 1, 9);
    final middle = DateTime(2030, 1, 5, 9);
    final late = DateTime(2030, 2, 1, 9);

    Future<void> check(
      String table,
      Future<String> Function(String) make,
      Stream<List<Object>> Function() watch,
      String Function(Object) idOf,
    ) async {
      final a = await make('A'), b = await make('B'), c = await make('C');
      await deletedAt(table, a, middle);
      await deletedAt(table, b, early);
      await deletedAt(table, c, late);
      final ids = (await watch().first).map(idOf).toList();
      expect(ids, [c, a, b]);
    }

    test('tasks', () async {
      await check('tasks', task, tasks.watchDeleted, (t) => (t as Task).id);
    });
    test('projects', () async {
      await check(
        'projects',
        project,
        projects.watchDeleted,
        (p) => (p as Project).id,
      );
    });
    test('events', () async {
      await check('events', event, events.watchDeleted, (e) => (e as Event).id);
    });
    test('reminders', () async {
      await check(
        'reminders',
        reminder,
        reminders.watchDeleted,
        (r) => (r as Reminder).id,
      );
    });
    test('notes', () async {
      await check('notes', note, notes.watchDeleted, (n) => (n as Note).id);
    });
  });
}
