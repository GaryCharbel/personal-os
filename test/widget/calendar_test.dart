import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/features/tasks/presentation/task_detail_panel.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late TaskRepository tasks;
  late EventRepository events;
  late ReminderRepository reminders;

  setUp(() async {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    tasks = TaskRepository(db, activity);
    events = EventRepository(db, activity);
    reminders = ReminderRepository(db, activity);
    tmp = await Directory.systemTemp.createTemp('pos_calendar_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  final today = DateTime.now().startOfDay;
  // A day in the middle of this month, so it's always on the grid.
  final mid = DateTime(today.year, today.month, 15);

  Future<void> open(WidgetTester tester, {Size? size}) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/calendar',
    size: size ?? const Size(1600, 1000),
  );

  /// The month the calendar shows (by its label, not the mini calendar's).
  Finder monthIs(DateTime m) => find.byWidgetPredicate(
    (w) =>
        w is Text &&
        w.key == const Key('calendar-month') &&
        w.data == DateFormat('MMMM yyyy').format(m),
  );

  Finder inDay(DateTime day, Finder f) => find.descendant(
    of: find.byKey(ValueKey('calendar-day-${dayKey(day)}')),
    matching: f,
  );

  testWidgets('events, deadlines and reminders on their days', (tester) async {
    await events.create(
      title: 'Standup',
      environment: LifeEnvironment.work,
      startAt: mid.add(const Duration(hours: 9)),
      endAt: mid.add(const Duration(hours: 9, minutes: 15)),
    );
    await events.create(
      title: 'Offsite',
      environment: LifeEnvironment.work,
      startAt: mid.addDays(1),
      endAt: mid.addDays(3),
      allDay: true,
    );
    await tasks.create(
      title: 'File taxes',
      environment: LifeEnvironment.personal,
      dueAt: mid,
    );
    await reminders.create(
      title: 'Call mum',
      environment: LifeEnvironment.personal,
      remindAt: mid.add(const Duration(hours: 18)),
    );
    await open(tester);
    expect(monthIs(today), findsOneWidget);
    for (final t in ['Standup', 'File taxes', 'Call mum']) {
      expect(inDay(mid, find.text(t)), findsOneWidget, reason: t);
    }
    expect(inDay(mid.addDays(1), find.text('Offsite')), findsOneWidget);
    expect(inDay(mid.addDays(2), find.text('Offsite')), findsOneWidget);
    expect(inDay(mid.addDays(3), find.text('Offsite')), findsNothing);
  });

  testWidgets('follows the Work/Personal view', (tester) async {
    await events.create(
      title: 'Standup',
      environment: LifeEnvironment.work,
      startAt: mid.add(const Duration(hours: 9)),
      endAt: mid.add(const Duration(hours: 10)),
    );
    await tasks.create(
      title: 'File taxes',
      environment: LifeEnvironment.personal,
      dueAt: mid,
    );
    await open(tester);
    await tester.tap(find.text('PERSONAL'));
    await settleApp(tester);
    expect(find.text('Standup'), findsNothing);
    expect(find.text('File taxes'), findsOneWidget);
  });

  testWidgets('months change with the buttons and keys; Today comes back', (
    tester,
  ) async {
    final next = DateTime(today.year, today.month + 1);
    await events.create(
      title: 'Next month thing',
      environment: LifeEnvironment.work,
      startAt: DateTime(next.year, next.month, 20, 9),
      endAt: DateTime(next.year, next.month, 20, 10),
    );
    await open(tester);
    expect(find.text('Next month thing'), findsNothing);
    await tester.tap(find.byKey(const Key('calendar-next')));
    await settleApp(tester);
    expect(monthIs(next), findsOneWidget);
    expect(find.text('Next month thing'), findsOneWidget);

    await tester.tap(find.byKey(const Key('calendar-today')));
    await settleApp(tester);
    expect(monthIs(today), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settleApp(tester);
    expect(monthIs(next), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await settleApp(tester);
    expect(monthIs(today), findsOneWidget);
  });

  testWidgets('a full day shows "+N more", which lists it all', (tester) async {
    for (var i = 0; i < 9; i++) {
      await tasks.create(
        title: 'Busy $i',
        environment: LifeEnvironment.work,
        dueAt: mid.add(Duration(hours: 8 + i)),
        hasDueTime: true,
      );
    }
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull, reason: 'fits the smallest window');
    final more = find.byKey(ValueKey('calendar-more-${dayKey(mid)}'));
    expect(more, findsOneWidget);
    await tester.tap(more);
    await settleApp(tester);
    final list = find.byKey(const Key('calendar-day-list'));
    for (var i = 0; i < 9; i++) {
      expect(
        find.descendant(of: list, matching: find.text('Busy $i')),
        findsOneWidget,
      );
    }
  });

  testWidgets('clicking a deadline opens the task', (tester) async {
    final id = await tasks.create(
      title: 'File taxes',
      environment: LifeEnvironment.personal,
      dueAt: mid,
    );
    await open(tester);
    await tester.tap(find.byKey(ValueKey('calendar-item-task-$id')));
    await settleApp(tester);
    expect(find.byType(TaskDetailPanel), findsOneWidget);
  });

  testWidgets('an empty month says so', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('calendar-empty')), findsOneWidget);
    await tasks.create(
      title: 'Something',
      environment: LifeEnvironment.work,
      dueAt: mid,
    );
    await settleApp(tester);
    expect(find.byKey(const Key('calendar-empty')), findsNothing);
  });

  testWidgets('changing month keeps the grid (no spinner)', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('calendar-next')));
    await tester.pump();
    expect(find.byType(LoadingState), findsNothing);
    await settleApp(tester);
  });

  testWidgets('a narrow day keeps the title; the time shows when it fits', (
    tester,
  ) async {
    await events.create(
      title: 'Standup',
      environment: LifeEnvironment.work,
      startAt: mid.add(const Duration(hours: 9)),
      endAt: mid.add(const Duration(hours: 10)),
    );
    await open(tester, size: const Size(1100, 700));
    expect(inDay(mid, find.text('Standup')), findsOneWidget);
    expect(inDay(mid, find.text('9am')), findsNothing);

    await open(tester, size: const Size(2400, 1200));
    expect(inDay(mid, find.text('Standup')), findsOneWidget);
    expect(inDay(mid, find.text('9am')), findsOneWidget);
  });
}
