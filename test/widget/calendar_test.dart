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

  group('events', () {
    Future<void> type(WidgetTester tester, Key key, String text) async {
      await tester.enterText(find.byKey(key), text);
      await tester.pump();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('event-save')));
      await settleApp(tester);
    }

    testWidgets('New event: add one with a reminder', (tester) async {
      await open(tester);
      // Tomorrow (always on the grid): 9 to 10, so any short reminder is
      // ahead whatever time the test runs.
      final add = find.byKey(
        ValueKey('calendar-add-${dayKey(today.addDays(1))}'),
      );
      await tester.tap(add);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(add);
      await settleApp(tester);
      expect(find.byKey(const Key('event-editor')), findsOneWidget);
      await type(tester, const Key('event-title'), 'Design review');
      await tester.tap(find.byKey(const Key('event-reminder')));
      await settleApp(tester);
      await tester.tap(find.text('15 minutes before').last);
      await settleApp(tester);
      await save(tester);

      expect(find.byKey(const Key('event-editor')), findsNothing);
      expect(find.text('Added “Design review”.'), findsOneWidget);
      final e = (await tester.runAsync(
        () => (db.select(db.events)).get(),
      ))!.single;
      expect(e.title, 'Design review');
      expect(e.reminderMinutesBefore, 15);
      expect(
        inDay(e.startAt.toLocal(), find.text('Design review')),
        findsOneWidget,
      );
      final r = (await tester.runAsync(() => (db.select(db.reminders)).get()))!;
      expect(r.single.eventId, e.id, reason: 'its reminder was set up');
    });

    testWidgets("an event without a title isn't saved; it says why", (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('calendar-new-event')));
      await settleApp(tester);
      await save(tester);
      expect(find.byKey(const Key('event-problem')), findsOneWidget);
      expect(find.text('Give the event a title.'), findsOneWidget);
      expect(find.byKey(const Key('event-editor')), findsOneWidget);
      expect(await tester.runAsync(() => db.select(db.events).get()), isEmpty);
    });

    testWidgets('click an event to edit it; delete it, then Undo', (
      tester,
    ) async {
      final id = await events.create(
        title: 'Standup',
        environment: LifeEnvironment.work,
        startAt: mid.add(const Duration(hours: 9)),
        endAt: mid.add(const Duration(hours: 10)),
      );
      await open(tester);
      await tester.tap(find.byKey(ValueKey('calendar-item-event-$id')));
      await settleApp(tester);
      expect(find.text('Edit event'), findsOneWidget);
      await type(tester, const Key('event-title'), 'Team standup');
      await save(tester);
      expect(inDay(mid, find.text('Team standup')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('calendar-item-event-$id')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('event-delete')));
      await settleApp(tester);
      expect(find.text('Team standup'), findsNothing);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(inDay(mid, find.text('Team standup')), findsOneWidget);
    });

    testWidgets('double-click a day to add an event on it; N opens it too', (
      tester,
    ) async {
      await open(tester);
      final add = find.byKey(ValueKey('calendar-add-${dayKey(mid)}'));
      await tester.tap(add);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(add);
      await settleApp(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('event-start-date')),
          matching: find.text(DateFormat('EEE d MMM yyyy').format(mid)),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await settleApp(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
      expect(find.byKey(const Key('event-editor')), findsOneWidget);
    });

    testWidgets('all day: no times, and it covers its days', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('calendar-new-event')));
      await settleApp(tester);
      await type(tester, const Key('event-title'), 'Holiday');
      await tester.tap(find.byKey(const Key('event-all-day')));
      await settleApp(tester);
      expect(find.byKey(const Key('event-start-time')), findsNothing);
      await save(tester);
      final e = (await tester.runAsync(
        () => db.select(db.events).get(),
      ))!.single;
      expect(e.allDay, isTrue);
      expect(
        e.endAt.toLocal().difference(e.startAt.toLocal()).inHours,
        inInclusiveRange(23, 25),
      );
    });

    testWidgets('a reminder that would already have gone off says so', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('calendar-new-event')));
      await settleApp(tester);
      await type(tester, const Key('event-title'), 'Soon');
      // Starts at the next whole hour: a day before is always past.
      await tester.tap(find.byKey(const Key('event-reminder')));
      await settleApp(tester);
      await tester.tap(find.text('1 day before').last);
      await settleApp(tester);
      await save(tester);
      expect(
        find.textContaining('reminder time has already passed'),
        findsOneWidget,
      );
      expect(
        await tester.runAsync(() => db.select(db.reminders).get()),
        isEmpty,
      );
    });

    testWidgets('the editor fits the smallest window', (tester) async {
      await open(tester, size: const Size(1100, 700));
      await tester.tap(find.byKey(const Key('calendar-new-event')));
      await settleApp(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('event-save')), findsOneWidget);
    });
  });
}
