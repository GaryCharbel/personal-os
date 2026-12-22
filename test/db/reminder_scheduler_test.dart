import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/services/notification_service.dart';
import 'package:personal_os/services/reminder_scheduler.dart';

import '../helpers/test_db.dart';

/// Waits until [done] holds, checking every few milliseconds, for up to
/// [timeout]: as short as the machine allows, and long enough for a busy
/// one. (The assertions after it say what was expected if it never held.)
Future<void> until(
  Future<bool> Function() done, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!await done() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late AppDatabase db;
  late ReminderRepository reminders;
  late TaskRepository tasks;
  late NullNotificationService notifications;
  late DateTime now;

  ReminderScheduler scheduler({int maxMissed = 3}) => ReminderScheduler(
    reminders: reminders,
    tasks: tasks,
    notifications: notifications,
    clock: () => now,
    maxIndividualMissed: maxMissed,
  );

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    tasks = TaskRepository(db, activity);
    notifications = NullNotificationService();
    // Second precision: matches how SQLite stores timestamps.
    now = DateTime(2026, 12, 10, 9);
  });
  tearDown(() => db.close());

  Future<List<QueuedNotification>> pending() => (db.select(
    db.notificationQueue,
  )..where((q) => q.status.equalsValue(QueueStatus.pending))).get();

  test('creating a reminder queues exactly one pending delivery', () async {
    await reminders.create(
      title: 'Call client',
      environment: LifeEnvironment.work,
      remindAt: now.add(const Duration(hours: 1)),
    );
    expect(await pending(), hasLength(1));
  });

  test('a due one-time reminder is delivered once and not re-armed', () async {
    final id = await reminders.create(
      title: 'Stand up',
      environment: LifeEnvironment.work,
      remindAt: now,
    );
    final s = scheduler();
    await s.tick();
    expect(notifications.shown, ['Stand up']);
    expect(await pending(), isEmpty);
    await s.tick();
    expect(notifications.shown, hasLength(1), reason: 'no duplicate delivery');
    expect((await reminders.getReminder(id))!.lastFiredAt, isNotNull);
    s.stop();
  });

  test('recurring reminders advance to the next occurrence', () async {
    final id = await reminders.create(
      title: 'Stretch',
      environment: LifeEnvironment.personal,
      remindAt: now,
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );
    final s = scheduler();
    await s.tick();
    final r = (await reminders.getReminder(id))!;
    expect(r.remindAt.toLocal(), DateTime(2026, 12, 11, 9));
    expect(
      (await pending()).single.fireAt.toLocal(),
      DateTime(2026, 12, 11, 9),
    );
    s.stop();
  });

  test(
    'monthly reminders on the 31st do not drift after a short month',
    () async {
      now = DateTime(2027, 1, 31, 8);
      final id = await reminders.create(
        title: 'Pay rent',
        environment: LifeEnvironment.personal,
        remindAt: now,
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.monthly,
        ),
      );
      final s = scheduler();
      await s.tick(); // fires Jan 31 → next Feb 28
      now = DateTime(2027, 2, 28, 8);
      await s.tick(); // fires Feb 28 → next must be Mar 31, not Mar 28
      expect(
        (await reminders.getReminder(id))!.remindAt.toLocal(),
        DateTime(2027, 3, 31, 8),
      );
      s.stop();
    },
  );

  test(
    'snooze re-arms at the chosen time; tomorrow keeps the time of day',
    () async {
      final id = await reminders.create(
        title: 'Email',
        environment: LifeEnvironment.work,
        remindAt: now,
      );
      final s = scheduler();
      await s.tick();
      await reminders.snooze(id, SnoozeOption.min15, now: now);
      expect(
        (await pending()).single.fireAt.toLocal(),
        now.add(const Duration(minutes: 15)),
      );
      final at = await reminders.snooze(id, SnoozeOption.tomorrow, now: now);
      expect(at, DateTime(2026, 12, 11, 9));
      s.stop();
    },
  );

  test(
    'notification actions: complete also completes the linked task',
    () async {
      final taskId = await tasks.create(
        title: 'Invoice',
        environment: LifeEnvironment.work,
      );
      final id = await reminders.create(
        title: 'Invoice',
        environment: LifeEnvironment.work,
        remindAt: now,
        taskId: taskId,
      );
      final s = scheduler();
      await s.start();
      notifications.simulate(
        NotificationAction(NotificationActionKind.complete, id),
      );
      // (handled in the background: wait for it, not for a fixed time)
      await until(
        () async =>
            (await tasks.getTask(taskId))!.status == TaskStatus.completed,
      );
      expect(
        (await reminders.getReminder(id))!.status,
        ReminderStatus.completed,
      );
      expect((await tasks.getTask(taskId))!.status, TaskStatus.completed);
      s.stop();
    },
  );

  test('dismissing a recurring reminder keeps the series active', () async {
    final id = await reminders.create(
      title: 'Daily review',
      environment: LifeEnvironment.work,
      remindAt: now,
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );
    final s = scheduler();
    await s.tick();
    await reminders.dismiss(id);
    expect((await reminders.getReminder(id))!.status, ReminderStatus.active);
    expect(await pending(), hasLength(1));
    s.stop();
  });

  test(
    'reminders missed while closed survive a restart; many collapse into one summary',
    () async {
      for (var i = 0; i < 5; i++) {
        await reminders.create(
          title: 'R$i',
          environment: LifeEnvironment.work,
          remindAt: now.subtract(Duration(hours: i + 1)),
        );
      }
      // Simulate an app restart: brand-new scheduler on the same database.
      final s = scheduler(maxMissed: 3);
      await s.start();
      expect(notifications.shown, ['You missed 5 reminders']);
      expect(await pending(), isEmpty);
      s.stop();
    },
  );

  test('deleting a reminder cancels its pending delivery', () async {
    final id = await reminders.create(
      title: 'X',
      environment: LifeEnvironment.work,
      remindAt: now.add(const Duration(hours: 1)),
    );
    await reminders.softDelete(id);
    expect(await pending(), isEmpty);
  });

  group('regressions from PR #1 review', () {
    test(
      'notifications off keeps reminders queued; turning on delivers them',
      () async {
        await reminders.create(
          title: 'Held',
          environment: LifeEnvironment.work,
          remindAt: now,
        );
        final s = scheduler();
        s.enabled = false;
        await s.start();
        expect(notifications.shown, isEmpty);
        expect(await pending(), hasLength(1), reason: 'nothing consumed');
        s.enabled = true;
        await until(
          () async =>
              notifications.shown.isNotEmpty && (await pending()).isEmpty,
        );
        expect(notifications.shown, ['Held']);
        expect(await pending(), isEmpty);
        s.stop();
      },
    );

    test('one failing notification does not block the others', () async {
      await reminders.create(
        title: 'Broken',
        environment: LifeEnvironment.work,
        remindAt: now.subtract(const Duration(minutes: 2)),
      );
      await reminders.create(
        title: 'Fine',
        environment: LifeEnvironment.work,
        remindAt: now.subtract(const Duration(minutes: 1)),
      );
      notifications.failFor.add('Broken');
      final s = scheduler();
      await s.tick();
      expect(notifications.shown, ['Fine']);
      final left = await pending();
      expect(left, hasLength(1), reason: 'only the failed one stays queued');
      expect(
        (await reminders.getReminder(left.single.reminderId))!.title,
        'Broken',
      );
      s.stop();
    });
    test('deleting a task cancels its queued reminder', () async {
      final taskId = await tasks.create(
        title: 'Report',
        environment: LifeEnvironment.work,
      );
      await reminders.create(
        title: 'Report',
        environment: LifeEnvironment.work,
        remindAt: now,
        taskId: taskId,
      );
      await tasks.softDelete([taskId]);
      expect(await pending(), isEmpty);
      final s = scheduler();
      await s.tick();
      expect(notifications.shown, isEmpty);
      s.stop();
    });

    test(
      'a stale queue row for an inactive reminder never wakes the scheduler',
      () async {
        final id = await reminders.create(
          title: 'Done already',
          environment: LifeEnvironment.work,
          remindAt: now.subtract(const Duration(hours: 1)),
        );
        // Simulate a leftover pending row (e.g. from an old import): mark
        // the reminder completed without cancelling its queue row.
        await (db.update(db.reminders)..where((r) => r.id.equals(id))).write(
          const RemindersCompanion(status: Value(ReminderStatus.completed)),
        );
        expect(await pending(), hasLength(1));
        expect(await reminders.nextPendingAt(), isNull);
        expect(await reminders.dueAt(now), isEmpty);
      },
    );

    test(
      'writing the same time does not re-arm a delivered reminder',
      () async {
        final id = await reminders.create(
          title: 'Once',
          environment: LifeEnvironment.work,
          remindAt: now,
        );
        final s = scheduler();
        await s.tick();
        final r = (await reminders.getReminder(id))!;
        await reminders.update(
          id,
          RemindersCompanion(
            remindAt: Value(r.remindAt),
            title: const Value('Renamed'),
          ),
        );
        expect(await pending(), isEmpty);
        s.stop();
      },
    );
  });

  group('regressions from PR #9 review', () {
    test('a failed notification is retried, not consumed', () async {
      final id = await reminders.create(
        title: 'Flaky',
        environment: LifeEnvironment.work,
        remindAt: now,
      );
      notifications.failFor.add('Flaky');
      final s = scheduler();
      await s.tick();
      expect(notifications.shown, isEmpty);
      expect(await pending(), hasLength(1), reason: 'still queued');
      expect((await reminders.getReminder(id))!.lastFiredAt, isNull);

      notifications.failFor.clear(); // the OS recovers
      await s.tick();
      expect(notifications.shown, ['Flaky']);
      expect(await pending(), isEmpty);
      expect((await reminders.getReminder(id))!.lastFiredAt, isNotNull);
      s.stop();
    });

    test('a notification that keeps failing is given up on', () async {
      await reminders.create(
        title: 'Dead',
        environment: LifeEnvironment.work,
        remindAt: now,
      );
      notifications.failFor.add('Dead');
      final s = scheduler();
      for (var i = 1; i < ReminderScheduler.maxDeliveryAttempts; i++) {
        await s.tick();
        expect(await pending(), hasLength(1), reason: 'attempt $i retried');
      }
      await s.tick();
      expect(await pending(), isEmpty, reason: 'queue never jams');
      s.stop();
    });
  });
}
