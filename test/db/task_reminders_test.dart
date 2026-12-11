import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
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
}
