import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_reminder_sync.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late ReminderRepository reminders;

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    tasks = TaskRepository(
      db,
      activity,
      reminders: TaskReminderSync(db, reminders),
    );
  });
  tearDown(() => db.close());

  final soon = DateTime.now().add(const Duration(days: 2));
  final due = DateTime(soon.year, soon.month, soon.day, 15);

  Future<String> taskWithReminder({RecurrenceRule? repeat}) async {
    final id = await tasks.create(
      title: 'Demo',
      environment: LifeEnvironment.work,
      dueAt: due,
      hasDueTime: true,
      recurrence: repeat,
    );
    await reminders.create(
      title: 'Demo',
      environment: LifeEnvironment.work,
      remindAt: due.subtract(const Duration(hours: 1)),
      taskId: id,
    );
    return id;
  }

  Future<List<Reminder>> remindersOf(String taskId) =>
      reminders.watchForTask(taskId).first;

  group('delivery', () {
    test(
      'a finished task never fires its reminder; reopening brings it back',
      () async {
        final id = await taskWithReminder();
        final later = due.add(const Duration(days: 1));
        expect(await reminders.dueAt(later), hasLength(1));
        await tasks.setStatus(id, TaskStatus.completed);
        expect(await reminders.dueAt(later), isEmpty);
        expect(
          await reminders.nextPendingAt(),
          isNull,
          reason: 'the scheduler doesn\'t wake up for it',
        );
        await tasks.setStatus(id, TaskStatus.todo);
        expect(await reminders.dueAt(later), hasLength(1));
      },
    );

    test('a deleted task never fires its reminder', () async {
      final id = await taskWithReminder();
      await tasks.softDelete([id]);
      expect(await reminders.dueAt(due.add(const Duration(days: 1))), isEmpty);
    });

    test('reminders without a task are unaffected', () async {
      await reminders.create(
        title: 'Plain',
        environment: LifeEnvironment.personal,
        remindAt: due,
      );
      expect(
        await reminders.dueAt(due.add(const Duration(minutes: 1))),
        hasLength(1),
      );
    });
  });

  group('reminders follow the task', () {
    test('rescheduling moves the reminder by the same amount', () async {
      final id = await taskWithReminder();
      await tasks.setDue(id, due.add(const Duration(days: 3)), hasTime: true);
      expect(
        (await remindersOf(id)).single.remindAt.toLocal(),
        due.add(const Duration(days: 3)).subtract(const Duration(hours: 1)),
      );
    });

    test('dragging to another day and Undo move it there and back', () async {
      final id = await taskWithReminder();
      final before = (await tasks.getTask(id))!;
      await tasks.shiftDays(id, 2);
      expect(
        (await remindersOf(id)).single.remindAt.toLocal(),
        DateTime(due.year, due.month, due.day + 2, 14),
      );
      await tasks.restoreDates(
        id,
        dueAt: before.dueAt,
        startDate: before.startDate,
        seriesStart: before.seriesStart,
      );
      expect(
        (await remindersOf(id)).single.remindAt.toLocal(),
        due.subtract(const Duration(hours: 1)),
      );
    });

    test('bulk reschedule and its Undo move reminders too', () async {
      final id = await taskWithReminder();
      final snapshot = await tasks.setDueMany(
        [id],
        due.add(const Duration(days: 7)),
        hasTime: true,
      );
      expect(
        (await remindersOf(id)).single.remindAt.toLocal(),
        due.add(const Duration(days: 7)).subtract(const Duration(hours: 1)),
      );
      await tasks.restoreDatesMany(snapshot);
      expect(
        (await remindersOf(id)).single.remindAt.toLocal(),
        due.subtract(const Duration(hours: 1)),
      );
    });

    test('a recurring task\'s next copy gets the same reminder', () async {
      final id = await taskWithReminder(
        repeat: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      final next = await tasks.setStatus(id, TaskStatus.completed);
      final nextTask = (await tasks.getTask(next!))!;
      final copy = (await remindersOf(next)).single;
      expect(
        copy.remindAt.toLocal(),
        nextTask.dueAt!.toLocal().subtract(const Duration(hours: 1)),
      );
    });

    test('a copied reminder that would already be past is left out', () async {
      final id = await tasks.create(
        title: 'Daily',
        environment: LifeEnvironment.work,
        dueAt: due,
        hasDueTime: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      );
      // Thirty days before: the next copy's reminder would be in the past.
      await reminders.create(
        title: 'Daily',
        environment: LifeEnvironment.work,
        remindAt: due.subtract(const Duration(days: 30)),
        taskId: id,
      );
      final next = await tasks.setStatus(id, TaskStatus.completed);
      expect(await remindersOf(next!), isEmpty);
    });
  });

  group('setRecurrence', () {
    test('repeats from the due date; refuses a task without dates', () async {
      final dated = await tasks.create(
        title: 'Dated',
        environment: LifeEnvironment.work,
        dueAt: due,
      );
      final undated = await tasks.create(
        title: 'Undated',
        environment: LifeEnvironment.work,
      );
      const rule = RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        weekdays: [1, 3],
      );
      expect(await tasks.setRecurrence(dated, rule), isTrue);
      final t = (await tasks.getTask(dated))!;
      expect(RecurrenceRule.decode(t.recurrence), rule);
      expect(t.seriesStart, t.dueAt);

      expect(await tasks.setRecurrence(undated, rule), isFalse);
      expect((await tasks.getTask(undated))!.recurrence, isNull);

      expect(await tasks.setRecurrence(dated, null), isTrue);
      final stopped = (await tasks.getTask(dated))!;
      expect(stopped.recurrence, isNull);
      expect(stopped.seriesStart, isNull);
    });
  });

  group('regressions from the reminders review', () {
    test(
      'moving a fired reminder back into the past does not fire again',
      () async {
        final id = await taskWithReminder();
        final r = (await remindersOf(id)).single;
        // It already fired.
        await reminders.update(
          r.id,
          RemindersCompanion(lastFiredAt: Value(r.remindAt)),
        );
        final before = (await tasks.getTask(id))!;
        await tasks.shiftDays(id, -5); // reminder time now in the past
        await tasks.restoreDates(
          id,
          dueAt: before.dueAt,
          startDate: before.startDate,
          seriesStart: before.seriesStart,
        );
        await tasks.shiftDays(id, -5);
        expect(
          await reminders.dueAt(DateTime.now()),
          isEmpty,
          reason: 'no stale "missed" notification',
        );
      },
    );

    test('rescheduling into the future re-arms the reminder', () async {
      final id = await taskWithReminder();
      final r = (await remindersOf(id)).single;
      await reminders.update(
        r.id,
        RemindersCompanion(lastFiredAt: Value(r.remindAt)),
      );
      await tasks.shiftDays(id, 3);
      final moved = (await remindersOf(id)).single;
      expect(moved.lastFiredAt, isNull);
      expect(await reminders.nextPendingAt(), isNotNull);
    });

    test(
      'reopening a task skips reminders that passed while it was done',
      () async {
        final id = await tasks.create(
          title: 'Past',
          environment: LifeEnvironment.work,
          dueAt: DateTime.now().add(const Duration(hours: 2)),
          hasDueTime: true,
        );
        await reminders.create(
          title: 'Past',
          environment: LifeEnvironment.work,
          remindAt: DateTime.now().add(const Duration(seconds: 1)),
          taskId: id,
        );
        await tasks.setStatus(id, TaskStatus.completed);
        await Future<void>.delayed(const Duration(seconds: 2));
        await tasks.setStatus(id, TaskStatus.todo);
        expect(await reminders.dueAt(DateTime.now()), isEmpty);
      },
    );

    test(
      'adding a time to a date-only task keeps a 9:00 reminder at 9:00',
      () async {
        final day = DateTime(soon.year, soon.month, soon.day);
        final id = await tasks.create(
          title: 'Date only',
          environment: LifeEnvironment.work,
          dueAt: day,
        );
        await reminders.create(
          title: 'Date only',
          environment: LifeEnvironment.work,
          remindAt: DateTime(day.year, day.month, day.day, 9),
          taskId: id,
        );
        await tasks.setDue(
          id,
          DateTime(day.year, day.month, day.day, 15),
          hasTime: true,
        );
        expect(
          (await remindersOf(id)).single.remindAt.toLocal(),
          DateTime(day.year, day.month, day.day, 9),
        );
      },
    );

    test('moves keep the wall-clock time across a DST weekend', () async {
      // Late March: a DST change in many timezones (no-op elsewhere).
      final id = await tasks.create(
        title: 'Spring',
        environment: LifeEnvironment.work,
        dueAt: DateTime(2027, 3, 26, 10),
        hasDueTime: true,
      );
      await reminders.create(
        title: 'Spring',
        environment: LifeEnvironment.work,
        remindAt: DateTime(2027, 3, 25, 9),
        taskId: id,
      );
      await tasks.shiftDays(id, 7);
      expect(
        (await remindersOf(id)).single.remindAt.toLocal(),
        DateTime(2027, 4, 1, 9),
      );
    });

    test('renaming a task renames its reminders', () async {
      final id = await taskWithReminder();
      await tasks.update(
        id,
        const TasksCompanion(title: Value('Send contract')),
      );
      expect((await remindersOf(id)).single.title, 'Send contract');
    });

    test('rebuilding a delivery is announced to the scheduler', () async {
      var events = 0;
      final sub = reminders.queueChanges.listen((_) => events++);
      await taskWithReminder();
      await sub.cancel();
      expect(events, greaterThan(0));
    });
  });

  group('restoring a deleted task', () {
    Future<List<QueuedNotification>> pendingFor(String reminderId) =>
        (db.select(db.notificationQueue)..where(
              (q) =>
                  q.reminderId.equals(reminderId) &
                  q.status.equalsValue(QueueStatus.pending),
            ))
            .get();

    test('brings its reminder back, active and queued', () async {
      final id = await taskWithReminder();
      final r = (await remindersOf(id)).single;
      await tasks.softDelete([id]);
      expect(
        (await reminders.getReminder(r.id))!.status,
        ReminderStatus.dismissed,
      );
      expect(await pendingFor(r.id), isEmpty);

      await tasks.restore([id]);
      final back = (await reminders.getReminder(r.id))!;
      expect(back.status, ReminderStatus.active);
      expect(await pendingFor(r.id), hasLength(1));
      expect(
        await reminders.dueAt(due.add(const Duration(days: 1))),
        hasLength(1),
      );
    });

    test(
      'a reminder dismissed by hand before the delete stays dismissed',
      () async {
        final id = await taskWithReminder();
        final kept = (await remindersOf(id)).single;
        final dismissed = await reminders.create(
          title: 'Demo',
          environment: LifeEnvironment.work,
          remindAt: due.subtract(const Duration(hours: 2)),
          taskId: id,
        );
        await reminders.dismiss(dismissed);
        // Dismissed some time before the task was deleted.
        await (db.update(
          db.reminders,
        )..where((x) => x.id.equals(dismissed))).write(
          RemindersCompanion(
            updatedAt: Value(DateTime.now().subtract(const Duration(hours: 1))),
          ),
        );
        await tasks.softDelete([id]);
        await tasks.restore([id]);
        expect(
          (await reminders.getReminder(kept.id))!.status,
          ReminderStatus.active,
        );
        expect(
          (await reminders.getReminder(dismissed))!.status,
          ReminderStatus.dismissed,
        );
        expect(await pendingFor(dismissed), isEmpty);
      },
    );

    test('a reminder completed before the delete stays completed', () async {
      final id = await taskWithReminder();
      final r = (await remindersOf(id)).single;
      await reminders.complete(r.id);
      await tasks.softDelete([id]);
      await tasks.restore([id]);
      expect(
        (await reminders.getReminder(r.id))!.status,
        ReminderStatus.completed,
      );
    });

    test('a reminder whose time passed while deleted does not fire', () async {
      final id = await taskWithReminder();
      final r = (await remindersOf(id)).single;
      await tasks.softDelete([id]);
      // Restored the day after the task was due: the reminder's time passed.
      final later = due.add(const Duration(days: 1));
      final restoring = TaskRepository(
        db,
        ActivityRepository(db),
        reminders: TaskReminderSync(db, reminders, clock: () => later),
      );
      await restoring.restore([id]);
      final back = (await reminders.getReminder(r.id))!;
      expect(back.status, ReminderStatus.active);
      expect(back.lastFiredAt, back.remindAt, reason: 'counts as delivered');
      expect(await reminders.dueAt(later), isEmpty);
      expect(await pendingFor(r.id), isEmpty);
    });

    TaskRepository restoringAt(DateTime clock) => TaskRepository(
      db,
      ActivityRepository(db),
      reminders: TaskReminderSync(db, reminders, clock: () => clock),
    );

    Future<void> snooze(String reminderId, DateTime until) async {
      final r = (await reminders.getReminder(reminderId))!;
      await (db.update(
        db.reminders,
      )..where((x) => x.id.equals(reminderId))).write(
        RemindersCompanion(
          lastFiredAt: Value(r.remindAt),
          snoozedUntil: Value(until),
        ),
      );
      await reminders.syncQueue(reminderId);
    }

    test('a snooze still ahead is kept and queued', () async {
      final id = await taskWithReminder();
      final r = (await remindersOf(id)).single;
      final later = due.add(const Duration(days: 1));
      final until = later.add(const Duration(hours: 1));
      await snooze(r.id, until);
      await tasks.softDelete([id]);
      await restoringAt(later).restore([id]);
      final back = (await reminders.getReminder(r.id))!;
      expect(back.status, ReminderStatus.active);
      expect(back.snoozedUntil, until);
      expect((await pendingFor(r.id)).single.fireAt, until);
    });

    test('a snooze that passed while deleted is cleared, no firing', () async {
      final id = await taskWithReminder();
      final r = (await remindersOf(id)).single;
      final later = due.add(const Duration(days: 1));
      await snooze(r.id, later.subtract(const Duration(hours: 1)));
      await tasks.softDelete([id]);
      await restoringAt(later).restore([id]);
      final back = (await reminders.getReminder(r.id))!;
      expect(back.status, ReminderStatus.active);
      expect(back.snoozedUntil, isNull);
      expect(await reminders.dueAt(later), isEmpty);
      expect(await pendingFor(r.id), isEmpty);
    });

    /// Deletes [id] the way the code before the fix did: every reminder
    /// dismissed, stamped in the same second as the task.
    Future<void> deleteTheOldWay(String id, DateTime at) async {
      await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(deletedAt: Value(at), updatedAt: Value(at)),
      );
      await db.dismissRemindersWhere((r) => r.taskId.equals(id), at: at);
    }

    Future<void> setRestoreSince(DateTime at) => db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: TaskReminderSync.restoreSinceKey,
            value: '${at.millisecondsSinceEpoch ~/ 1000}',
          ),
        );

    test('a task deleted before the fix keeps its reminders off', () async {
      final id = await taskWithReminder();
      final active = (await remindersOf(id)).single;
      final completed = await reminders.create(
        title: 'Demo',
        environment: LifeEnvironment.work,
        remindAt: due.subtract(const Duration(hours: 2)),
        taskId: id,
      );
      await reminders.complete(completed);
      final deletedAt = DateTime.now().subtract(const Duration(days: 3));
      await deleteTheOldWay(id, deletedAt);
      await setRestoreSince(deletedAt.add(const Duration(days: 1)));
      await tasks.restore([id]);
      expect((await tasks.getTask(id))!.deletedAt, isNull);
      for (final r in [active.id, completed]) {
        expect(
          (await reminders.getReminder(r))!.status,
          ReminderStatus.dismissed,
        );
        expect(await pendingFor(r), isEmpty);
      }
    });

    test(
      'without the marker (e.g. an older backup) nothing comes back',
      () async {
        final id = await taskWithReminder();
        final r = (await remindersOf(id)).single;
        await deleteTheOldWay(id, DateTime.now());
        await tasks.restore([id]);
        expect(
          (await reminders.getReminder(r.id))!.status,
          ReminderStatus.dismissed,
        );
      },
    );

    test(
      'the marker is written once; later deletes restore as usual',
      () async {
        final first = await taskWithReminder();
        final second = await taskWithReminder();
        final markedAt = DateTime.now().subtract(const Duration(days: 1));
        await setRestoreSince(markedAt);
        await tasks.softDelete([first]);
        final row =
            await (db.select(
                  db.settings,
                )..where((s) => s.key.equals(TaskReminderSync.restoreSinceKey)))
                .getSingle();
        expect(row.value, '${markedAt.millisecondsSinceEpoch ~/ 1000}');
        await tasks.softDelete([second]);
        await tasks.restore([first, second]);
        for (final id in [first, second]) {
          expect((await remindersOf(id)).single.status, ReminderStatus.active);
        }
      },
    );

    test('restoring several tasks brings back each one\'s reminders', () async {
      final a = await taskWithReminder();
      final b = await taskWithReminder();
      final c = await taskWithReminder();
      await tasks.softDelete([a, b, c]);
      await tasks.restore([a, b]);
      for (final id in [a, b]) {
        expect((await remindersOf(id)).single.status, ReminderStatus.active);
      }
      expect((await remindersOf(c)).single.status, ReminderStatus.dismissed);
      expect(
        await reminders.dueAt(due.add(const Duration(days: 1))),
        hasLength(2),
      );
    });
  });

  test(
    'standalone repeating reminders: own ones only, active, repeating',
    () async {
      const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
      final mine = await reminders.create(
        title: 'Stretch',
        environment: LifeEnvironment.personal,
        remindAt: due,
        recurrence: daily,
      );
      await reminders.create(
        title: 'Once',
        environment: LifeEnvironment.personal,
        remindAt: due,
      );
      final taskId = await taskWithReminder(repeat: daily);
      expect(taskId, isNotEmpty);
      final list = await reminders.watchStandaloneRepeating().first;
      expect(list.map((r) => r.id), [mine]);
    },
  );

  group('moving a task to the other side takes its reminders', () {
    /// A Work task with an active reminder, a dismissed one and one removed
    /// into the Archive.
    Future<({String task, String active, String dismissed, String removed})>
    workTaskWithThree({String? projectId}) async {
      final task = await tasks.create(
        title: 'Website relaunch',
        environment: LifeEnvironment.work,
        dueAt: due,
        hasDueTime: true,
        projectId: projectId,
      );
      Future<String> add(int hours) => reminders.create(
        title: 'Website relaunch',
        environment: LifeEnvironment.work,
        remindAt: due.subtract(Duration(hours: hours)),
        taskId: task,
      );
      final active = await add(1);
      final dismissed = await add(2);
      final removed = await add(3);
      await reminders.dismiss(dismissed);
      await reminders.softDelete(removed);
      return (
        task: task,
        active: active,
        dismissed: dismissed,
        removed: removed,
      );
    }

    Future<List<QueuedNotification>> queue() =>
        db.select(db.notificationQueue).get();

    Future<void> expectAllMoved(
      ({String task, String active, String dismissed, String removed}) t,
      List<Reminder> before,
    ) async {
      for (final b in before) {
        final r = (await reminders.getReminder(b.id))!;
        expect(r.environment, LifeEnvironment.personal, reason: b.id);
        expect(r.taskId, t.task, reason: 'still linked');
        expect(r.remindAt, b.remindAt, reason: 'same time');
        expect(r.status, b.status);
        expect(r.deletedAt, b.deletedAt);
        // (not an edit of the reminder, as for a moved task's notes)
        expect(r.updatedAt, b.updatedAt);
      }
      expect(
        (await reminders.watchAll(environment: LifeEnvironment.work).first)
            .where((r) => r.taskId == t.task),
        isEmpty,
        reason: 'nothing left under Work',
      );
    }

    test('a task move: active, dismissed and archived ones', () async {
      final t = await workTaskWithThree();
      final before = [
        for (final id in [t.active, t.dismissed, t.removed])
          (await reminders.getReminder(id))!,
      ];
      final queued = await queue();
      expect(
        queued.where((q) => q.status == QueueStatus.pending),
        hasLength(1),
      );
      var replans = 0;
      final sub = reminders.queueChanges.listen((_) => replans++);

      await tasks.moveToEnvironment([t.task], LifeEnvironment.personal);
      await sub.cancel();

      await expectAllMoved(t, before);
      // Delivery depends only on the time: its one pending notification is
      // untouched (no duplicate, none lost) and the scheduler has nothing
      // to re-plan.
      expect(await queue(), queued);
      expect(replans, 0);
    });

    test(
      'saving an editor opened before the move keeps the new side',
      () async {
        final t = await workTaskWithThree();
        // The editor's draft was filled while the task was still on Work.
        final draft = (await reminders.getReminder(t.active))!;
        await tasks.moveToEnvironment([t.task], LifeEnvironment.personal);
        expect(
          await reminders.edit(
            t.active,
            title: 'Send the brief',
            environment: draft.environment,
            remindAt: draft.remindAt,
            recurrence: null,
            notes: 'Ask Alex Doe',
          ),
          isTrue,
        );
        final r = (await reminders.getReminder(t.active))!;
        expect(r.environment, LifeEnvironment.personal, reason: "its task's");
        expect(r.title, 'Send the brief');
        expect(r.notes, 'Ask Alex Doe');
      },
    );

    test('a project move takes its tasks\' reminders', () async {
      final projects = ProjectRepository(db, ActivityRepository(db));
      final project = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      final t = await workTaskWithThree(projectId: project);
      final before = [
        for (final id in [t.active, t.dismissed, t.removed])
          (await reminders.getReminder(id))!,
      ];
      final queued = await queue();

      await projects.moveToEnvironment(project, LifeEnvironment.personal);

      await expectAllMoved(t, before);
      expect(await queue(), queued);
    });

    test('a reminder left on the wrong side before the fix is repaired at '
        'start-up, once', () async {
      final t = await workTaskWithThree();
      // The task moved by a version that left its reminders behind.
      await (db.update(db.tasks)..where((x) => x.id.equals(t.task))).write(
        const TasksCompanion(environment: Value(LifeEnvironment.personal)),
      );
      final plain = await reminders.create(
        title: 'Call Alex Doe',
        environment: LifeEnvironment.work,
        remindAt: due,
      );
      final before = [
        for (final id in [t.active, t.dismissed, t.removed])
          (await reminders.getReminder(id))!,
      ];

      await reminders.resyncAll();
      await expectAllMoved(t, before);
      expect(
        (await reminders.getReminder(plain))!.environment,
        LifeEnvironment.work,
        reason: 'a reminder without a task keeps its side',
      );

      final after = [
        for (final id in [t.active, t.dismissed, t.removed])
          (await reminders.getReminder(id))!,
      ];
      await reminders.resyncAll();
      expect([
        for (final id in [t.active, t.dismissed, t.removed])
          (await reminders.getReminder(id))!,
      ], after);
    });
  });
}
