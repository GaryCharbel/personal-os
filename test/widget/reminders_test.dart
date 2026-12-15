import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/tasks/presentation/task_detail_panel.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late ReminderRepository reminders;
  late TaskRepository tasks;

  setUp(() async {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    tasks = TaskRepository(db, activity);
    tmp = await Directory.systemTemp.createTemp('pos_reminders_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  final today = DateTime.now().startOfDay;

  Future<void> open(WidgetTester tester, {Size? size}) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/reminders',
    size: size ?? const Size(1440, 900),
  );

  Future<Reminder> get(WidgetTester tester, String id) async =>
      (await tester.runAsync<Reminder?>(() => reminders.getReminder(id)))!;

  testWidgets('nothing yet: says how to add one', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('reminders-empty')), findsOneWidget);
  });

  testWidgets('grouped: what went off needs attention; the rest is coming', (
    tester,
  ) async {
    await reminders.create(
      title: 'Call the bank',
      environment: LifeEnvironment.personal,
      remindAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    await reminders.create(
      title: 'Book the dentist',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(3).add(const Duration(hours: 9)),
    );
    await open(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reminders-group-attention')),
        matching: find.text('Call the bank'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reminders-group-upcoming')),
        matching: find.text('Book the dentist'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('done, with Undo; snooze; dismiss; delete with Undo', (
    tester,
  ) async {
    final a = await reminders.create(
      title: 'Water plants',
      environment: LifeEnvironment.personal,
      remindAt: DateTime.now().subtract(const Duration(minutes: 30)),
    );
    final b = await reminders.create(
      title: 'Stretch',
      environment: LifeEnvironment.personal,
      remindAt: DateTime.now().subtract(const Duration(minutes: 10)),
    );
    await open(tester);

    await tester.tap(find.byKey(ValueKey('reminder-done-$a')));
    await settleApp(tester);
    expect((await get(tester, a)).status, ReminderStatus.completed);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect((await get(tester, a)).status, ReminderStatus.active);

    await tester.tap(find.byKey(ValueKey('reminder-snooze-$b')));
    await settleApp(tester);
    await tester.tap(find.text('15 minutes').last);
    await settleApp(tester);
    expect((await get(tester, b)).snoozedUntil, isNotNull);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reminders-group-snoozed')),
        matching: find.text('Stretch'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(ValueKey('reminder-dismiss-$a')));
    await settleApp(tester);
    expect((await get(tester, a)).status, ReminderStatus.dismissed);

    await tester.tap(find.byKey(ValueKey('reminder-delete-$b')));
    await settleApp(tester);
    expect((await get(tester, b)).deletedAt, isNotNull);
    expect(find.text('Stretch'), findsNothing);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.text('Stretch'), findsOneWidget);
  });

  testWidgets('each kind gets the actions that make sense for it', (
    tester,
  ) async {
    final events = EventRepository(
      db,
      ActivityRepository(db),
      reminders: reminders,
    );
    final coming = await reminders.create(
      title: 'Book the dentist',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(3).add(const Duration(hours: 9)),
    );
    final repeating = await reminders.create(
      title: 'Water plants',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(1).add(const Duration(hours: 8)),
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );
    final eventId = await events.create(
      title: 'Design review',
      environment: LifeEnvironment.work,
      startAt: today.addDays(2).add(const Duration(hours: 15)),
      endAt: today.addDays(2).add(const Duration(hours: 16)),
      reminderMinutesBefore: 30,
    );
    final ofEvent = (await (db.select(
      db.reminders,
    )..where((r) => r.eventId.equals(eventId))).get()).single.id;
    await open(tester);
    Finder key(String what, String id) =>
        find.byKey(ValueKey('reminder-$what-$id'));

    // Still coming: nothing to snooze yet (it would go off twice).
    expect(key('snooze', coming), findsNothing);
    expect(key('dismiss', coming), findsOneWidget);
    expect(key('delete', coming), findsOneWidget);
    // An event's reminder is removed in the event, not deleted here.
    expect(key('delete', ofEvent).hitTestable(), findsNothing);
    expect(key('open', ofEvent), findsOneWidget);
    // A repeating one is skipped, not dismissed: it really moves on.
    expect(key('dismiss', repeating), findsNothing);
    await tester.tap(key('skip', repeating));
    await settleApp(tester);
    expect(
      (await get(tester, repeating)).remindAt.toLocal(),
      today.addDays(2).add(const Duration(hours: 8)),
    );
    expect(find.textContaining('Skipped.'), findsOneWidget);

    // Done ones can be brought back.
    await tester.tap(key('done', coming));
    await settleApp(tester);
    expect(key('done', coming), findsNothing);
    await tester.tap(key('restore', coming));
    await settleApp(tester);
    expect((await get(tester, coming)).status, ReminderStatus.active);
    expect(key('done', coming), findsOneWidget);
  });

  testWidgets("a finished task's reminder isn't listed", (tester) async {
    final taskId = await tasks.create(
      title: 'Renew passport',
      environment: LifeEnvironment.personal,
    );
    await reminders.create(
      title: 'Renew passport',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(2).add(const Duration(hours: 9)),
      taskId: taskId,
    );
    await tasks.setStatus(taskId, TaskStatus.completed);
    await open(tester);
    expect(find.byKey(const Key('reminders-empty')), findsOneWidget);
  });

  testWidgets("a task's reminder opens its task; fits 1100x700", (
    tester,
  ) async {
    final taskId = await tasks.create(
      title: 'Renew passport',
      environment: LifeEnvironment.personal,
    );
    final r = await reminders.create(
      title: 'Renew passport with a long reminder title that must fit',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(2).add(const Duration(hours: 9)),
      taskId: taskId,
    );
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(ValueKey('reminder-open-$r')));
    await settleApp(tester);
    expect(find.byType(TaskDetailPanel), findsOneWidget);
  });
}
