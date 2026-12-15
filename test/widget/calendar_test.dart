import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/theme/app_colors.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/calendar/application/calendar.dart';
import 'package:personal_os/features/calendar/presentation/calendar_screen.dart';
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
  // A day in the middle of this month, so it's always on the grid; never
  // today, whose items also show in the right panel's Today list.
  final mid = DateTime(today.year, today.month, today.day == 15 ? 16 : 15);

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

  /// The header's period label reads [text].
  Finder monthIs2(String text) => find.byWidgetPredicate(
    (w) => w is Text && w.key == const Key('calendar-month') && w.data == text,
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
    // When the test runs on the 15th, `mid` is today, so the side panel's
    // Today list shows PERSONAL and the task too: tap the view switch itself
    // and look in that day's cell.
    await tester.tap(
      find.descendant(
        of: find.byType(EnvironmentToggle),
        matching: find.text('PERSONAL'),
      ),
    );
    await settleApp(tester);
    expect(inDay(mid, find.text('Standup')), findsNothing);
    expect(inDay(mid, find.text('File taxes')), findsOneWidget);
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

  group('week and day', () {
    // A day in the middle of this week, and this week's days.
    final weekDay = today;

    /// A wall-clock time on [d] (right on clock-change days too).
    DateTime at(DateTime d, int h, [int m = 0]) =>
        DateTime(d.year, d.month, d.day, h, m);

    testWidgets('W shows the week: timed events at their hours, all-day on '
        'top', (tester) async {
      final standup = await events.create(
        title: 'Standup',
        environment: LifeEnvironment.work,
        startAt: at(weekDay, 9),
        endAt: at(weekDay, 10),
      );
      await events.create(
        title: 'Holiday',
        environment: LifeEnvironment.personal,
        startAt: weekDay,
        endAt: weekDay.addDays(1),
        allDay: true,
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await settleApp(tester);
      expect(find.byKey(const Key('calendar-time-grid')), findsOneWidget);
      final block = find.byKey(
        ValueKey('calendar-block-$standup-${dayKey(weekDay)}'),
      );
      expect(block, findsOneWidget);
      // 9 AM on a 48 px/hour grid, inside today's column.
      final column = find.byKey(ValueKey('calendar-column-${dayKey(weekDay)}'));
      final top = tester.getTopLeft(block).dy - tester.getTopLeft(column).dy;
      expect(top, closeTo(9 * 48 + 1, 0.5));
      expect(find.text('Holiday'), findsOneWidget);
      expect(find.byKey(const Key('calendar-now-line')), findsOneWidget);

      await tester.tap(block);
      await settleApp(tester);
      expect(find.text('Edit event'), findsOneWidget);
    });

    testWidgets('Page Down moves a week; a date opens its day; Page Down a '
        'day', (tester) async {
      await open(tester);
      await tester.tap(find.text('WEEK'));
      await settleApp(tester);
      final days = daysShown(CalendarView.week, today, DateTime.monday);
      expect(
        monthIs2(periodLabel(CalendarView.week, today, days)),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await settleApp(tester);
      final next = daysShown(
        CalendarView.week,
        today.addDays(7),
        DateTime.monday,
      );
      expect(
        monthIs2(periodLabel(CalendarView.week, today, next)),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(ValueKey('calendar-open-${dayKey(next.first)}')),
      );
      await settleApp(tester);
      expect(
        monthIs2(DateFormat('EEE d MMM yyyy').format(next.first)),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await settleApp(tester);
      expect(
        monthIs2(DateFormat('EEE d MMM yyyy').format(next.first.addDays(1))),
        findsOneWidget,
      );
    });

    testWidgets('overlapping events sit side by side', (tester) async {
      final a = await events.create(
        title: 'A',
        environment: LifeEnvironment.work,
        startAt: at(weekDay, 10),
        endAt: at(weekDay, 11),
      );
      final b = await events.create(
        title: 'B',
        environment: LifeEnvironment.work,
        startAt: at(weekDay, 10, 30),
        endAt: at(weekDay, 12),
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await settleApp(tester);
      final ra = tester.getRect(
        find.byKey(ValueKey('calendar-block-$a-${dayKey(weekDay)}')),
      );
      final rb = tester.getRect(
        find.byKey(ValueKey('calendar-block-$b-${dayKey(weekDay)}')),
      );
      expect(ra.right, lessThanOrEqualTo(rb.left + 1), reason: 'no overlap');
      expect(ra.width, closeTo(rb.width, 1));
    });

    testWidgets('double-click a time adds an event then', (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await settleApp(tester);
      final slots = find.byKey(ValueKey('calendar-slots-${dayKey(today)}'));
      // Scroll the hours so 2 PM is in view, then double-click just below
      // the 2:30 line.
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const Key('calendar-hours')),
          matching: find.byType(Scrollable),
        ),
      );
      scroll.position.jumpTo(13 * 48);
      await settleApp(tester);
      final at = tester.getTopLeft(slots) + const Offset(20, 14.5 * 48 + 6);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await settleApp(tester);
      expect(find.byKey(const Key('event-editor')), findsOneWidget);
      const formats = DateFormats();
      expect(
        find.descendant(
          of: find.byKey(const Key('event-start-time')),
          matching: find.text(formats.time(DateTime(2000, 1, 1, 14, 30))),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a day opens where its events are, not at a fixed hour', (
      tester,
    ) async {
      final early = await events.create(
        title: 'Early flight',
        environment: LifeEnvironment.personal,
        startAt: at(weekDay.addDays(1), 5),
        endAt: at(weekDay.addDays(1), 6),
      );
      await open(tester, size: const Size(1100, 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await settleApp(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown); // tomorrow
      await settleApp(tester);
      final block = find.byKey(
        ValueKey('calendar-block-$early-${dayKey(weekDay.addDays(1))}'),
      );
      final hours = tester.getRect(find.byKey(const Key('calendar-hours')));
      final r = tester.getRect(block);
      expect(r.top, greaterThanOrEqualTo(hours.top), reason: 'in view');
      expect(r.bottom, lessThanOrEqualTo(hours.bottom));
    });

    testWidgets('week and day fit the smallest window', (tester) async {
      await events.create(
        title: 'A long event title that has to fit somehow',
        environment: LifeEnvironment.work,
        startAt: at(weekDay, 9),
        endAt: at(weekDay, 9, 15),
      );
      await open(tester, size: const Size(1100, 700));
      for (final k in [LogicalKeyboardKey.keyW, LogicalKeyboardKey.keyD]) {
        await tester.sendKeyEvent(k);
        await settleApp(tester);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('paging months keeps the day; W then shows this week', (
      tester,
    ) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await settleApp(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await settleApp(tester);
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('calendar-today')))
            .onPressed,
        isNull,
        reason: 'back on this month: on today',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await settleApp(tester);
      final week = daysShown(CalendarView.week, today, DateTime.monday);
      expect(
        monthIs2(periodLabel(CalendarView.week, today, week)),
        findsOneWidget,
      );
    });

    testWidgets("paging back doesn't flash 'nothing this week'", (
      tester,
    ) async {
      final last = today.addDays(-7);
      await events.create(
        title: 'Last week',
        environment: LifeEnvironment.work,
        startAt: at(last, 9),
        endAt: at(last, 10),
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await settleApp(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      for (var i = 0; i < 4; i++) {
        await tester.pump();
        expect(find.byKey(const Key('calendar-empty')), findsNothing);
      }
      await settleApp(tester);
      expect(find.text('Last week'), findsOneWidget);
    });

    testWidgets("an overnight event doesn't make the next day open at "
        'midnight', (tester) async {
      final d1 = today.addDays(1), d2 = today.addDays(2);
      await events.create(
        title: 'Night shift',
        environment: LifeEnvironment.work,
        startAt: at(d1, 22),
        endAt: at(d2, 6),
      );
      final talk = await events.create(
        title: 'Afternoon talk',
        environment: LifeEnvironment.work,
        startAt: at(d2, 15),
        endAt: at(d2, 16),
      );
      await open(tester, size: const Size(1100, 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await settleApp(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await settleApp(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await settleApp(tester);
      final hours = tester.getRect(find.byKey(const Key('calendar-hours')));
      final r = tester.getRect(
        find.byKey(ValueKey('calendar-block-$talk-${dayKey(d2)}')),
      );
      expect(r.top, greaterThanOrEqualTo(hours.top));
      expect(r.bottom, lessThanOrEqualTo(hours.bottom));
    });
  });

  group('agenda', () {
    DateTime at(DateTime d, int h, [int m = 0]) =>
        DateTime(d.year, d.month, d.day, h, m);

    testWidgets('A lists the next four weeks by day; rows open', (
      tester,
    ) async {
      await events.create(
        title: 'Trip',
        environment: LifeEnvironment.personal,
        startAt: at(today.addDays(1), 18),
        endAt: at(today.addDays(2), 15),
      );
      final taskId = await tasks.create(
        title: 'File taxes',
        environment: LifeEnvironment.personal,
        dueAt: today.addDays(20),
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await settleApp(tester);
      expect(find.byKey(const Key('calendar-agenda-list')), findsOneWidget);
      // Today is always there for bearings, saying it's free.
      expect(
        find.byKey(ValueKey('calendar-agenda-day-${dayKey(today)}')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('calendar-agenda-nothing-today')),
        findsOneWidget,
      );
      // Other empty days aren't listed.
      expect(
        find.byKey(ValueKey('calendar-agenda-day-${dayKey(today.addDays(5))}')),
        findsNothing,
      );
      expect(
        find.textContaining('Tomorrow · '),
        findsOneWidget,
        reason: 'the trip starts tomorrow',
      );
      // On its second day it says until when.
      expect(find.textContaining('Until '), findsOneWidget);

      final row = find.byKey(
        ValueKey(
          'calendar-agenda-item-task-$taskId-${dayKey(today.addDays(20))}',
        ),
      );
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.descendant(
          of: find.byKey(const Key('calendar-agenda-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(row);
      await settleApp(tester);
      expect(find.byType(TaskDetailPanel), findsOneWidget);
    });

    testWidgets('times: midnight ends today; a longer one shows its end '
        'below; rows are screen-reader buttons', (tester) async {
      final d = today.addDays(2);
      final late = await events.create(
        title: 'Late show',
        environment: LifeEnvironment.personal,
        startAt: at(d, 22),
        endAt: at(d.addDays(1), 0),
      );
      await events.create(
        title: 'Conference',
        environment: LifeEnvironment.work,
        startAt: at(d, 13),
        endAt: at(d.addDays(2), 14),
      );
      await open(tester, size: const Size(1100, 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await settleApp(tester);
      const f = DateFormats();
      expect(
        find.text('${f.compactTime(at(d, 22))} – ${f.compactTime(at(d, 0))}'),
        findsOneWidget,
        reason: 'no next-day date for a midnight end',
      );
      expect(find.text('${f.compactTime(at(d, 13))} →'), findsOneWidget);
      expect(
        find.text('${f.shortDate(d.addDays(2))} ${f.compactTime(at(d, 14))}'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      final row = find.byKey(
        ValueKey('calendar-agenda-item-event-$late-${dayKey(d)}'),
      );
      final node = tester.getSemantics(row);
      expect(node, isSemantics(isButton: true, hasTapAction: true));
      expect(node.label, contains('Late show'));
    });

    testWidgets('a new page starts at its top', (tester) async {
      for (var i = 0; i < 20; i++) {
        await tasks.create(
          title: 'Task $i',
          environment: LifeEnvironment.work,
          dueAt: today.addDays(1 + i),
        );
      }
      for (var i = 0; i < 5; i++) {
        await tasks.create(
          title: 'Later $i',
          environment: LifeEnvironment.work,
          dueAt: today.addDays(agendaDays + 1 + i),
        );
      }
      await open(tester, size: const Size(1100, 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await settleApp(tester);
      final list = find.descendant(
        of: find.byKey(const Key('calendar-agenda-list')),
        matching: find.byType(Scrollable),
      );
      await tester.drag(list, const Offset(0, -800));
      await settleApp(tester);
      expect(
        tester.state<ScrollableState>(list).position.pixels,
        greaterThan(0),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await settleApp(tester);
      expect(tester.state<ScrollableState>(list).position.pixels, 0);
      expect(find.text('Later 0'), findsOneWidget);
    });

    testWidgets('Page Down moves four weeks; empty weeks say so', (
      tester,
    ) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await settleApp(tester);
      // With today shown (and free), the first page isn't empty.
      expect(find.text('Nothing today'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await settleApp(tester);
      expect(find.byKey(const Key('calendar-agenda-empty')), findsOneWidget);
      final next = daysShown(
        CalendarView.agenda,
        today.addDays(agendaDays),
        DateTime.monday,
      );
      expect(
        monthIs2(periodLabel(CalendarView.agenda, next.first, next)),
        findsOneWidget,
      );
    });

    testWidgets('clicking an event row edits it; fits 1100x700', (
      tester,
    ) async {
      final id = await events.create(
        title: 'Dentist with a rather long description of where to go',
        environment: LifeEnvironment.personal,
        startAt: at(today.addDays(3), 16),
        endAt: at(today.addDays(3), 17),
        location: 'Main Street 12, second floor',
      );
      await open(tester, size: const Size(1100, 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await settleApp(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(
          ValueKey(
            'calendar-agenda-item-event-$id-${dayKey(today.addDays(3))}',
          ),
        ),
      );
      await settleApp(tester);
      expect(find.text('Edit event'), findsOneWidget);
    });
  });

  testWidgets('the period always shows in full at 1100x700', (tester) async {
    await open(tester, size: const Size(1100, 700));
    for (final k in [
      LogicalKeyboardKey.keyM,
      LogicalKeyboardKey.keyW,
      LogicalKeyboardKey.keyD,
      LogicalKeyboardKey.keyA,
    ]) {
      await tester.sendKeyEvent(k);
      await settleApp(tester);
      final label = find.byKey(const Key('calendar-month'));
      final text = tester.widget<Text>(label).data!;
      final p = tester.renderObject<RenderParagraph>(label);
      expect(p.didExceedMaxLines, isFalse, reason: text);
      // Its painted width holds the whole text (not ellipsized).
      expect(p.text.toPlainText(), text);
      expect(tester.takeException(), isNull);
    }
  });

  group('drag to reschedule', () {
    DateTime at(DateTime d, int h, [int m = 0]) =>
        DateTime(d.year, d.month, d.day, h, m);

    testWidgets('month: drag an event to another day; it keeps its time; '
        'Undo puts it back', (tester) async {
      final id = await events.create(
        title: 'Standup',
        environment: LifeEnvironment.work,
        startAt: at(mid, 9),
        endAt: at(mid, 9, 30),
      );
      await open(tester);
      final chip = find.byKey(ValueKey('calendar-item-event-$id'));
      final target = find.byKey(
        ValueKey('calendar-day-${dayKey(mid.addDays(2))}'),
      );
      await tester.drag(
        chip,
        tester.getCenter(target) - tester.getCenter(chip),
      );
      await settleApp(tester);
      final moved = (await tester.runAsync<Event?>(() => events.getEvent(id)))!;
      expect(moved.startAt.toLocal(), at(mid.addDays(2), 9));
      expect(moved.endAt.toLocal(), at(mid.addDays(2), 9, 30));
      expect(find.textContaining('moved to'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      final back = (await tester.runAsync<Event?>(() => events.getEvent(id)))!;
      expect(back.startAt.toLocal(), at(mid, 9));
    });

    testWidgets('month: drag a deadline to another day', (tester) async {
      final id = await tasks.create(
        title: 'File taxes',
        environment: LifeEnvironment.personal,
        dueAt: at(mid, 17),
        hasDueTime: true,
      );
      await open(tester);
      final chip = find.byKey(ValueKey('calendar-item-task-$id'));
      final target = find.byKey(
        ValueKey('calendar-day-${dayKey(mid.addDays(-3))}'),
      );
      await tester.drag(
        chip,
        tester.getCenter(target) - tester.getCenter(chip),
      );
      await settleApp(tester);
      final t = (await tester.runAsync<Task?>(() => tasks.getTask(id)))!;
      expect(t.dueAt!.toLocal(), at(mid.addDays(-3), 17));
    });

    testWidgets('week: drag an event two hours later and a day on', (
      tester,
    ) async {
      final day = today;
      final id = await events.create(
        title: 'Design review',
        environment: LifeEnvironment.work,
        startAt: at(day, 10),
        endAt: at(day, 11),
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await settleApp(tester);
      final block = find.byKey(ValueKey('calendar-block-$id-${dayKey(day)}'));
      // Two hours down (48 px an hour).
      await tester.drag(block, const Offset(0, 2 * 48.0));
      await settleApp(tester);
      var e = (await tester.runAsync<Event?>(() => events.getEvent(id)))!;
      expect(e.startAt.toLocal(), at(day, 12));
      expect(e.endAt.toLocal(), at(day, 13), reason: 'same length');

      // In the week, onto the next day's column at the same height.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await settleApp(tester);
      final days = daysShown(CalendarView.week, today, DateTime.monday);
      final next = days.indexOf(day) < 6 ? day.addDays(1) : day.addDays(-1);
      final b2 = find.byKey(ValueKey('calendar-block-$id-${dayKey(day)}'));
      final col = find.byKey(ValueKey('calendar-column-${dayKey(next)}'));
      await tester.drag(
        b2,
        Offset(tester.getCenter(col).dx - tester.getCenter(b2).dx, 0),
      );
      await settleApp(tester);
      e = (await tester.runAsync<Event?>(() => events.getEvent(id)))!;
      expect(e.startAt.toLocal(), at(next, 12));
    });

    testWidgets('day: drag a deadline to a new time', (tester) async {
      final id = await tasks.create(
        title: 'Send report',
        environment: LifeEnvironment.work,
        dueAt: at(today, 9),
        hasDueTime: true,
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await settleApp(tester);
      final chip = find.byKey(ValueKey('calendar-item-task-$id'));
      // An hour and a half later.
      await tester.drag(chip, const Offset(0, 1.5 * 48));
      await settleApp(tester);
      final t = (await tester.runAsync<Task?>(() => tasks.getTask(id)))!;
      expect(t.dueAt!.toLocal(), at(today, 10, 30));
      expect(t.hasDueTime, isTrue);
    });

    testWidgets('a Mon/Wed series dragged a day becomes Tue/Thu', (
      tester,
    ) async {
      // The Monday of the week holding the 15th.
      final monday = mid.startOfWeek(DateTime.monday);
      final id = await events.create(
        title: 'Class',
        environment: LifeEnvironment.personal,
        startAt: at(monday, 18),
        endAt: at(monday, 19),
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.weekly,
          weekdays: [1, 3],
        ),
      );
      await open(tester);
      final chip = find.descendant(
        of: find.byKey(ValueKey('calendar-day-${dayKey(monday)}')),
        matching: find.byKey(ValueKey('calendar-item-event-$id')),
      );
      final target = find.byKey(
        ValueKey('calendar-day-${dayKey(monday.addDays(1))}'),
      );
      await tester.drag(
        chip,
        tester.getCenter(target) - tester.getCenter(chip),
      );
      await settleApp(tester);
      // Every time it repeats (not only this one).
      await tester.tap(find.byKey(const Key('occurrence-scope-all')));
      await settleApp(tester);
      final e = (await tester.runAsync<Event?>(() => events.getEvent(id)))!;
      expect(e.startAt.toLocal(), at(monday.addDays(1), 18));
      expect(RecurrenceRule.decode(e.recurrence)!.weekdays, [2, 4]);
      // It's on Tuesday and Thursday now, not Monday or Wednesday.
      for (final (offset, there) in [
        (0, false),
        (1, true),
        (2, false),
        (3, true),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(
              ValueKey('calendar-day-${dayKey(monday.addDays(offset))}'),
            ),
            matching: find.text('Class'),
          ),
          there ? findsOneWidget : findsNothing,
          reason: 'day +$offset',
        );
      }
    });

    testWidgets('a deadline without a time stays without one on the grid', (
      tester,
    ) async {
      final id = await tasks.create(
        title: 'Pay rent',
        environment: LifeEnvironment.personal,
        dueAt: today,
      );
      await events.create(
        title: 'Anchor',
        environment: LifeEnvironment.work,
        startAt: at(today, 6),
        endAt: at(today, 7),
        allDay: true,
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await settleApp(tester);
      final days = daysShown(CalendarView.week, today, DateTime.monday);
      final other = days.firstWhere((d) => !d.isSameDay(today));
      final chip = find.byKey(ValueKey('calendar-item-task-$id'));
      final col = find.byKey(ValueKey('calendar-column-${dayKey(other)}'));
      await tester.drag(
        chip,
        Offset(
          tester.getCenter(col).dx - tester.getCenter(chip).dx,
          tester.getCenter(col).dy - tester.getCenter(chip).dy,
        ),
      );
      await settleApp(tester);
      final t = (await tester.runAsync<Task?>(() => tasks.getTask(id)))!;
      expect(t.hasDueTime, isFalse, reason: 'still date-only');
      expect(dayKey(t.dueAt!.toLocal()), dayKey(other));
    });

    testWidgets('dragging near the bottom scrolls the hours', (tester) async {
      final id = await events.create(
        title: 'Review',
        environment: LifeEnvironment.work,
        startAt: at(today, 9),
        endAt: at(today, 10),
      );
      await open(tester, size: const Size(1100, 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await settleApp(tester);
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const Key('calendar-hours')),
          matching: find.byType(Scrollable),
        ),
      );
      // The day opens an hour before now: just after midnight that's the
      // top, with 9 AM below the fold. Start where the event is on screen.
      scroll.position.jumpTo(7 * 48);
      await tester.pump();
      final before = scroll.position.pixels;
      final block = find.byKey(ValueKey('calendar-block-$id-${dayKey(today)}'));
      final hours = tester.getRect(find.byKey(const Key('calendar-hours')));
      // Where it is before the drag (while dragging there's also its
      // lifted copy).
      final start = tester.getCenter(block);
      final g = await tester.startGesture(start);
      await g.moveBy(const Offset(0, 20));
      await tester.pump();
      await g.moveTo(Offset(start.dx, hours.bottom - 10));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(scroll.position.pixels, greaterThan(before + 100));
      await g.up();
      await settleApp(tester);
    });

    testWidgets('a repeating event moves as a series, and says so', (
      tester,
    ) async {
      final id = await events.create(
        title: 'Gym',
        environment: LifeEnvironment.personal,
        startAt: at(mid, 18),
        endAt: at(mid, 19),
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      );
      await open(tester);
      final chip = find.byKey(ValueKey('calendar-item-event-$id')).first;
      final target = find.byKey(
        ValueKey('calendar-day-${dayKey(mid.addDays(1))}'),
      );
      await tester.drag(
        chip,
        tester.getCenter(target) - tester.getCenter(chip),
      );
      await settleApp(tester);
      // Every time it repeats (not only this one).
      await tester.tap(find.byKey(const Key('occurrence-scope-all')));
      await settleApp(tester);
      expect(
        find.textContaining('Every time it repeats moved too'),
        findsOneWidget,
      );
      final e = (await tester.runAsync<Event?>(() => events.getEvent(id)))!;
      expect(e.startAt.toLocal(), at(mid.addDays(1), 18));
    });
  });

  testWidgets('a daily reminder shows on each coming day, not just its next', (
    tester,
  ) async {
    // From tomorrow (the coming days are always ahead and on the grid).
    final first = today.addDays(1);
    await reminders.create(
      title: 'Stretch',
      environment: LifeEnvironment.personal,
      remindAt: DateTime(first.year, first.month, first.day, 15),
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );
    await open(tester);
    for (final d in [first, first.addDays(1), first.addDays(2)]) {
      expect(inDay(d, find.text('Stretch')), findsOneWidget, reason: '$d');
    }
  });

  testWidgets('a colour for a whole category colours all its events', (
    tester,
  ) async {
    DateTime at(int h) => DateTime(mid.year, mid.month, mid.day, h);
    final a = await events.create(
      title: 'Standup',
      environment: LifeEnvironment.work,
      category: 'Meeting',
      startAt: at(9),
      endAt: at(10),
    );
    final b = await events.create(
      title: 'Review',
      environment: LifeEnvironment.work,
      category: 'meeting',
      startAt: at(11),
      endAt: at(12),
    );
    await open(tester);
    await tester.tap(find.byKey(ValueKey('calendar-item-event-$a')));
    await settleApp(tester);
    expect(find.byKey(const Key('event-category-color')), findsNothing);
    await tester.tap(find.byKey(const Key('event-color-3'))); // green
    await tester.pump();
    await tester.tap(find.byKey(const Key('event-category-color')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('event-save')));
    await settleApp(tester);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(CalendarScreen)),
    );
    expect(
      container.read(settingsProvider).categoryColors['meeting'],
      AppPalette.swatches[3].toARGB32(),
    );
    final saved = (await tester.runAsync<Event?>(() => events.getEvent(a)))!;
    expect(saved.color, isNull, reason: 'follows its category now');
    // The other Meeting event, never edited, has the colour too.
    final grid = monthGrid(mid, DateTime.monday).first;
    final items = container.read(calendarItemsProvider(grid)).value!;
    final other = items[dayKey(mid)]!.firstWhere((i) => i.id == b);
    expect(other.color, AppPalette.swatches[3].toARGB32());
  });

  testWidgets('a new event starts with the default reminder; all day none', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('calendar-new-event')));
    await settleApp(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key('event-reminder')),
        matching: find.text('10 minutes before'),
      ),
      findsOneWidget,
      reason: 'the Settings default (10)',
    );
    await tester.tap(find.byKey(const Key('event-all-day')));
    await settleApp(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key('event-reminder')),
        matching: find.text('No reminder'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("a category's colour can be removed, and that can be undone", (
    tester,
  ) async {
    DateTime at(int h) => DateTime(mid.year, mid.month, mid.day, h);
    final a = await events.create(
      title: 'Standup',
      environment: LifeEnvironment.work,
      category: 'Meeting',
      startAt: at(9),
      endAt: at(10),
    );
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CalendarScreen)),
    );
    final green = AppPalette.swatches[3].toARGB32();
    await container
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(categoryColors: {'meeting': green}));
    await settleApp(tester);
    await tester.tap(find.byKey(ValueKey('calendar-item-event-$a')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('event-category-color-remove')));
    await settleApp(tester);
    expect(container.read(settingsProvider).categoryColors, isEmpty);
    expect(
      find.textContaining('Work or Personal colour again'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('event-category-color-undo')));
    await settleApp(tester);
    expect(container.read(settingsProvider).categoryColors['meeting'], green);

    // Picking the category's own colour for the event: it just follows it.
    await tester.tap(find.byKey(const Key('event-color-3')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('event-save')));
    await settleApp(tester);
    final saved = (await tester.runAsync<Event?>(() => events.getEvent(a)))!;
    expect(saved.color, isNull);
  });

  group('event and task links', () {
    DateTime at(DateTime d, int h) => DateTime(d.year, d.month, d.day, h);

    testWidgets("an event's linked task opens from its editor", (tester) async {
      final taskId = await tasks.create(
        title: 'Prepare slides',
        environment: LifeEnvironment.work,
      );
      final id = await events.create(
        title: 'Pitch meeting',
        environment: LifeEnvironment.work,
        startAt: at(mid, 10),
        endAt: at(mid, 11),
        taskId: taskId,
      );
      await open(tester);
      await tester.tap(find.byKey(ValueKey('calendar-item-event-$id')));
      await settleApp(tester);
      expect(find.text('Prepare slides'), findsOneWidget);
      await tester.tap(find.byKey(const Key('event-task-open')));
      await settleApp(tester);
      expect(find.byKey(const Key('event-editor')), findsNothing);
      expect(find.byType(TaskDetailPanel), findsOneWidget);
    });

    testWidgets("a task's details list its events, open them and add one "
        'already linked', (tester) async {
      final taskId = await tasks.create(
        title: 'Prepare slides',
        environment: LifeEnvironment.work,
        dueAt: mid,
      );
      await events.create(
        title: 'Pitch meeting',
        environment: LifeEnvironment.work,
        startAt: at(mid, 10),
        endAt: at(mid, 11),
        taskId: taskId,
      );
      await open(tester);
      await tester.tap(find.byKey(ValueKey('calendar-item-task-$taskId')));
      await settleApp(tester);
      final panel = find.byType(TaskDetailPanel);
      final linked = find.descendant(
        of: panel,
        matching: find.text('Pitch meeting'),
      );
      await tester.scrollUntilVisible(
        linked,
        200,
        scrollable: find
            .descendant(of: panel, matching: find.byType(Scrollable))
            .first,
      );
      await tester.tap(linked);
      await settleApp(tester);
      expect(find.text('Edit event'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settleApp(tester);

      await tester.tap(find.byKey(const Key('task-add-event')));
      await settleApp(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('event-editor')),
          matching: find.text('Prepare slides'),
        ),
        findsOneWidget,
        reason: 'already linked to the task',
      );
      await tester.enterText(find.byKey(const Key('event-title')), 'Rehearsal');
      await tester.tap(find.byKey(const Key('event-save')));
      await settleApp(tester);
      final all = (await tester.runAsync(() => db.select(db.events).get()))!;
      expect(all.firstWhere((e) => e.title == 'Rehearsal').taskId, taskId);
    });

    testWidgets("a deleted linked task isn't offered; unsaved edits keep "
        'the editor open', (tester) async {
      final gone = await tasks.create(
        title: 'Old task',
        environment: LifeEnvironment.work,
      );
      final kept = await tasks.create(
        title: 'Live task',
        environment: LifeEnvironment.work,
      );
      final a = await events.create(
        title: 'A',
        environment: LifeEnvironment.work,
        startAt: at(mid, 9),
        endAt: at(mid, 10),
        taskId: gone,
      );
      final b = await events.create(
        title: 'B',
        environment: LifeEnvironment.work,
        startAt: at(mid, 11),
        endAt: at(mid, 12),
        taskId: kept,
      );
      await tasks.softDelete([gone]);
      await open(tester);
      await tester.tap(find.byKey(ValueKey('calendar-item-event-$a')));
      await settleApp(tester);
      expect(find.text('A deleted task'), findsOneWidget);
      expect(find.byKey(const Key('event-task-open')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await settleApp(tester);

      await tester.tap(find.byKey(ValueKey('calendar-item-event-$b')));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('event-title')), 'B2');
      await tester.pump();
      final button = tester.widget<IconButton>(
        find.byKey(const Key('event-task-open')),
      );
      expect(button.onPressed, isNull, reason: 'would lose the edit');
    });

    testWidgets("an archived project's name still shows", (tester) async {
      final projects = ProjectRepository(db, ActivityRepository(db));
      final project = await projects.create(
        name: 'Old relaunch',
        environment: LifeEnvironment.work,
      );
      await events.create(
        title: 'Retro',
        environment: LifeEnvironment.work,
        startAt: at(today.addDays(1), 10),
        endAt: at(today.addDays(1), 11),
        projectId: project,
      );
      await projects.setStatus(project, ProjectStatus.archived);
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await settleApp(tester);
      expect(find.textContaining('Old relaunch'), findsOneWidget);
    });

    testWidgets('an event added for a Personal task is Personal', (
      tester,
    ) async {
      final taskId = await tasks.create(
        title: 'Plan the trip',
        environment: LifeEnvironment.personal,
        dueAt: mid,
      );
      await open(tester);
      await tester.tap(find.byKey(ValueKey('calendar-item-task-$taskId')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('task-add-event')));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('event-title')), 'Book it');
      await tester.tap(find.byKey(const Key('event-save')));
      await settleApp(tester);
      final e = (await tester.runAsync(
        () => db.select(db.events).get(),
      ))!.single;
      expect(e.environment, LifeEnvironment.personal);
      expect(e.taskId, taskId);
    });

    testWidgets("an event's project shows in the agenda", (tester) async {
      final project = await ProjectRepository(
        db,
        ActivityRepository(db),
      ).create(name: 'Website relaunch', environment: LifeEnvironment.work);
      await events.create(
        title: 'Kick-off',
        environment: LifeEnvironment.work,
        startAt: at(today.addDays(1), 10),
        endAt: at(today.addDays(1), 11),
        projectId: project,
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await settleApp(tester);
      expect(find.textContaining('Website relaunch'), findsOneWidget);
    });
  });

  group('only this one', () {
    // A weekly event starting the Monday of the week holding the 15th.
    final monday = mid.startOfWeek(DateTime.monday);
    DateTime at(DateTime d, int h) => DateTime(d.year, d.month, d.day, h);
    final next = monday.addDays(7);

    Future<String> weekly() => events.create(
      title: 'Sync',
      environment: LifeEnvironment.work,
      startAt: at(monday, 9),
      endAt: at(monday, 10),
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
    );

    Finder onDay(DateTime d, String text) => find.descendant(
      of: find.byKey(ValueKey('calendar-day-${dayKey(d)}')),
      matching: find.text(text),
    );

    Future<void> openOccurrence(
      WidgetTester tester,
      String id,
      DateTime d,
    ) async {
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey('calendar-day-${dayKey(d)}')),
          matching: find.byKey(ValueKey('calendar-item-event-$id')),
        ),
      );
      await settleApp(tester);
    }

    testWidgets('change only one occurrence; Undo puts it back', (
      tester,
    ) async {
      final id = await weekly();
      await open(tester);
      await openOccurrence(tester, id, next);
      // The editor shows that occurrence's date.
      expect(
        find.descendant(
          of: find.byKey(const Key('event-start-date')),
          matching: find.text(DateFormat('EEE d MMM yyyy').format(next)),
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('event-title')),
        'Sync (moved)',
      );
      await tester.tap(find.byKey(const Key('event-save')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('occurrence-scope-one')));
      await settleApp(tester);
      expect(onDay(next, 'Sync (moved)'), findsOneWidget);
      expect(onDay(next, 'Sync'), findsNothing);
      expect(onDay(monday, 'Sync'), findsOneWidget, reason: 'others unchanged');

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(onDay(next, 'Sync'), findsOneWidget);
      expect(find.text('Sync (moved)'), findsNothing);
    });

    testWidgets('saving an unchanged occurrence just closes (no question, '
        'no copy)', (tester) async {
      final id = await weekly();
      await open(tester);
      await openOccurrence(tester, id, next);
      await tester.tap(find.byKey(const Key('event-save')));
      await settleApp(tester);
      expect(find.byKey(const Key('occurrence-scope')), findsNothing);
      expect(find.byKey(const Key('event-editor')), findsNothing);
      expect(
        await tester.runAsync(() => db.select(db.events).get()),
        hasLength(1),
      );
    });

    testWidgets('delete only one occurrence', (tester) async {
      final id = await weekly();
      await open(tester);
      await openOccurrence(tester, id, next);
      await tester.tap(find.byKey(const Key('event-delete')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('occurrence-scope-one')));
      await settleApp(tester);
      expect(onDay(next, 'Sync'), findsNothing);
      expect(onDay(monday, 'Sync'), findsOneWidget);
      expect(onDay(next.addDays(7), 'Sync'), findsOneWidget);
    });

    testWidgets('change all of them from one occurrence moves the series', (
      tester,
    ) async {
      final id = await weekly();
      await open(tester);
      await openOccurrence(tester, id, next);
      await tester.enterText(
        find.byKey(const Key('event-title')),
        'Weekly sync',
      );
      await tester.tap(find.byKey(const Key('event-save')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('occurrence-scope-all')));
      await settleApp(tester);
      final e = (await tester.runAsync<Event?>(() => events.getEvent(id)))!;
      expect(e.title, 'Weekly sync');
      expect(e.startAt.toLocal(), at(monday, 9), reason: 'series start kept');
      expect(onDay(monday, 'Weekly sync'), findsOneWidget);
    });

    testWidgets('drag only one occurrence', (tester) async {
      final id = await weekly();
      await open(tester);
      final chip = find.descendant(
        of: find.byKey(ValueKey('calendar-day-${dayKey(next)}')),
        matching: find.byKey(ValueKey('calendar-item-event-$id')),
      );
      final target = find.byKey(
        ValueKey('calendar-day-${dayKey(next.addDays(2))}'),
      );
      await tester.drag(
        chip,
        tester.getCenter(target) - tester.getCenter(chip),
      );
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('occurrence-scope-one')));
      await settleApp(tester);
      expect(onDay(next, 'Sync'), findsNothing);
      expect(onDay(next.addDays(2), 'Sync'), findsOneWidget);
      expect(onDay(monday, 'Sync'), findsOneWidget, reason: 'series unchanged');
    });
  });
}
