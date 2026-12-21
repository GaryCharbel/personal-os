import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/habits/application/habits.dart';
import 'package:personal_os/features/habits/presentation/habit_details_screen.dart';
import 'package:personal_os/features/habits/presentation/habit_heatmap.dart';
import 'package:personal_os/features/habits/presentation/habits_screen.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late HabitRepository habits;

  setUp(() async {
    db = newTestDatabase();
    habits = HabitRepository(db);
    tmp = await Directory.systemTemp.createTemp('pos_habit_details_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  // A fixed day, so nothing here depends on when it runs: Wednesday
  // 11 March 2026 (its week is Monday 9 to Sunday 15).
  final today = DateTime(2026, 3, 11);
  DateTime march(int d) => DateTime(2026, 3, d);
  DateTime february(int d) => DateTime(2026, 2, d);
  String key(int marchDay) => dayKey(march(marchDay));

  Future<void> open(
    WidgetTester tester, {
    String? id,
    Size? size,
    AppSettings settings = const AppSettings(),
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    settings: settings,
    location: id == null ? '/habits' : '/habits?id=$id',
    size: size ?? const Size(1440, 900),
    overrides: [todayProvider.overrideWithValue(today)],
  );

  /// A habit added on 1 January 2026 (not on the day the test runs), done
  /// on [done].
  Future<String> add(
    String name, {
    HabitSchedule schedule = HabitSchedule.daily,
    int timesPerWeek = 3,
    List<int> weekdays = const [1, 2, 3, 4, 5, 6, 7],
    List<DateTime> done = const [],
  }) async {
    final id = await habits.create(
      name: name,
      environment: LifeEnvironment.personal,
      schedule: schedule,
      timesPerWeek: timesPerWeek,
      weekdayMask: maskOf(weekdays),
    );
    await habits.update(id, HabitsCompanion(createdAt: Value(DateTime(2026))));
    for (final d in done) {
      await habits.setDone(id, d, true, today: today);
    }
    return id;
  }

  Future<List<String>> doneDays(WidgetTester tester, String id) async => [
    for (final l in (await tester.runAsync(
      () => habits.watchHabitLogs(id).first,
    ))!)
      l.day,
  ];

  StatTile tile(WidgetTester tester, String k) =>
      tester.widget<StatTile>(find.byKey(Key(k)));

  Finder heat(String id, String day) =>
      find.byKey(ValueKey('habit-heat-$id-$day'));

  Future<void> tapHeat(WidgetTester tester, String id, String day) async {
    await tester.ensureVisible(heat(id, day));
    await tester.pump();
    await tester.tap(heat(id, day));
    await settleApp(tester);
  }

  group('the page summary', () {
    testWidgets('today, this week and the longest streak', (tester) async {
      await add('Gym', done: [march(8), march(9), march(10)]);
      await add(
        'Reading',
        schedule: HabitSchedule.weekly,
        timesPerWeek: 2,
        done: [march(3), march(5), march(9)],
      );
      await add(
        'Boxing',
        schedule: HabitSchedule.custom,
        weekdays: [1, 3, 5],
        done: [march(9), march(11)],
      );
      await open(tester);
      final todayTile = tile(tester, 'habits-tile-today');
      expect((todayTile.value, todayTile.footnote), ('1 of 3', '2 to go'));
      final week = tile(tester, 'habits-tile-week');
      expect((week.value, week.footnote), ('42%', '5 of 12 times'));
      // (a week that reached its number outlasts 3 days)
      final streak = tile(tester, 'habits-tile-streak');
      expect((streak.value, streak.footnote), ('1 week', '“Reading”'));
    });

    testWidgets('ticking today moves it', (tester) async {
      final id = await add('Gym', done: [march(9), march(10)]);
      await open(tester);
      expect(tile(tester, 'habits-tile-today').value, '0 of 1');
      expect(tile(tester, 'habits-tile-streak').value, '2 days');
      await tester.tap(find.byKey(ValueKey('habit-day-$id-${key(11)}')));
      await settleApp(tester);
      final todayTile = tile(tester, 'habits-tile-today');
      expect((todayTile.value, todayTile.footnote), ('1 of 1', 'All done'));
      expect(tile(tester, 'habits-tile-week').value, '43%');
      expect(tile(tester, 'habits-tile-streak').value, '3 days');
    });

    testWidgets('nothing ticked: nothing done, no streak; no habits: no '
        'summary', (tester) async {
      final id = await add(
        'Yoga',
        schedule: HabitSchedule.custom,
        weekdays: [2, 4],
      );
      await open(tester);
      final todayTile = tile(tester, 'habits-tile-today');
      expect((todayTile.value, todayTile.footnote), ('–', 'Nothing due today'));
      expect(tile(tester, 'habits-tile-week').value, '0%');
      final streak = tile(tester, 'habits-tile-streak');
      expect((streak.value, streak.footnote), ('–', 'No streak yet'));
      await tester.runAsync(() => habits.softDelete(id));
      await settleApp(tester);
      expect(find.byKey(const Key('habits-empty')), findsOneWidget);
      expect(find.byKey(const Key('habits-summary')), findsNothing);
    });
  });

  group('opening a habit', () {
    testWidgets('its name opens its history; back returns to the list', (
      tester,
    ) async {
      final id = await add('Gym', done: [march(9), march(10)]);
      await add('Reading');
      await open(tester);
      expect(find.byTooltip('Open its history'), findsNWidgets(2));
      await tester.tap(find.byKey(ValueKey('habit-open-$id')));
      await settleApp(tester);
      expect(find.byType(HabitDetailsScreen), findsOneWidget);
      expect(find.byType(HabitsScreen), findsNothing);
      expect(find.text('Gym'), findsOneWidget);
      expect(find.text('Reading'), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('habit-details-schedule')))
            .data,
        'Personal · Every day',
      );
      expect(find.byKey(const Key('habit-heatmap')), findsOneWidget);
      expect(find.byKey(const Key('habit-weeks')), findsOneWidget);
      await tester.tap(find.byKey(const Key('habit-back')));
      await settleApp(tester);
      expect(find.byType(HabitsScreen), findsOneWidget);
      expect(find.text('Reading'), findsOneWidget);
    });

    testWidgets('with the keyboard: Enter on its name, Esc to go back', (
      tester,
    ) async {
      final id = await add('Gym');
      await open(tester);
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(ValueKey('habit-open-$id')),
            matching: find.text('Gym'),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(find.byType(HabitDetailsScreen), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(find.byType(HabitsScreen), findsOneWidget);
    });

    testWidgets('Edit opens the editor; the new name and schedule show', (
      tester,
    ) async {
      final id = await add('Gym', done: [march(9), march(10)]);
      await open(tester, id: id);
      await tester.tap(find.byKey(const Key('habit-details-edit')));
      await settleApp(tester);
      expect(find.text('Edit habit'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('habit-name')), 'Boxing');
      await tester.tap(find.text('TIMES A WEEK'));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('habit-save')));
      await settleApp(tester);
      expect(find.byKey(const Key('habit-editor')), findsNothing);
      expect(find.text('Boxing'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('habit-details-schedule')))
            .data,
        'Personal · 3 times a week',
      );
      expect(tile(tester, 'habit-tile-recent').label, 'Last 4 weeks');
    });

    testWidgets('a habit that isn’t there says so, and leads back', (
      tester,
    ) async {
      await add('Gym');
      await open(tester, id: 'nope');
      expect(find.byKey(const Key('habit-gone')), findsOneWidget);
      expect(find.text('This habit no longer exists'), findsOneWidget);
      await tester.tap(find.byKey(const Key('habit-gone-back')));
      await settleApp(tester);
      expect(find.byType(HabitsScreen), findsOneWidget);
      expect(find.text('Gym'), findsOneWidget);
    });

    testWidgets('deleted while it’s open: it says so', (tester) async {
      final id = await add('Gym', done: [march(10)]);
      await open(tester, id: id);
      expect(find.byKey(const Key('habit-details')), findsOneWidget);
      await tester.runAsync(() => habits.softDelete(id));
      await settleApp(tester);
      expect(find.byKey(const Key('habit-gone')), findsOneWidget);
      expect(find.byKey(const Key('habit-details')), findsNothing);
    });
  });

  group('its figures', () {
    testWidgets('a daily habit: streaks, the last 30 days, days done', (
      tester,
    ) async {
      final id = await add(
        'Gym',
        done: [
          for (final d in [1, 2, 3, 4, 9, 10]) march(d),
        ],
      );
      await open(tester, id: id);
      expect(tile(tester, 'habit-tile-streak').value, '2 days');
      expect(tile(tester, 'habit-tile-best').value, '4 days');
      final recent = tile(tester, 'habit-tile-recent');
      expect(
        (recent.label, recent.value, recent.footnote),
        ('Last 30 days', '6 of 29', '21% of scheduled days'),
      );
      final total = tile(tester, 'habit-tile-total');
      expect((total.value, total.footnote), ('6', 'Since 1 Mar 2026'));
      // Its weeks: 3 last week (the 1st was the week before), 2 this week.
      expect(find.byTooltip('Week of 2 Mar: 3 of 7'), findsOneWidget);
      expect(find.byTooltip('Week of 9 Mar: 2 of 7'), findsOneWidget);
      expect(find.byTooltip('Week of 19 Jan: 0 of 7'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('habit-week-average'))).data,
        'On average 0.6 of 7 a week, over the last 7 full weeks.',
      );
    });

    testWidgets('a number of times a week: in weeks', (tester) async {
      final id = await add(
        'Reading',
        schedule: HabitSchedule.weekly,
        timesPerWeek: 2,
        done: [
          for (final d in [16, 17, 23, 25, 27]) february(d),
          for (final d in [3, 9, 10]) march(d),
        ],
      );
      await open(tester, id: id);
      expect(tile(tester, 'habit-tile-streak').value, '1 week');
      expect(tile(tester, 'habit-tile-best').value, '2 weeks');
      final recent = tile(tester, 'habit-tile-recent');
      expect(
        (recent.label, recent.value, recent.footnote),
        ('Last 4 weeks', '2 of 4', 'weeks on target'),
      );
      expect(tile(tester, 'habit-tile-total').value, '8');
      expect(find.byTooltip('Week of 23 Feb: 3 of 2'), findsOneWidget);
      // (a day it wasn't done isn't a miss)
      expect(find.byTooltip('Sunday, 8 March 2026: not done'), findsOneWidget);
      expect(find.text('Not done'), findsOneWidget);
      expect(find.text('Missed'), findsNothing);
    });

    testWidgets('nothing ticked yet', (tester) async {
      final id = await add('Gym');
      await open(tester, id: id);
      expect(tile(tester, 'habit-tile-streak').value, '0 days');
      expect(tile(tester, 'habit-tile-best').value, '0 days');
      expect(tile(tester, 'habit-tile-recent').value, '0 of 29');
      final total = tile(tester, 'habit-tile-total');
      expect((total.value, total.footnote), ('0', 'Not ticked yet'));
    });
  });

  group('the calendar', () {
    testWidgets('26 weeks ending this week, each day with its date and '
        'state', (tester) async {
      final id = await add('Gym', done: [march(9)]);
      await open(tester, id: id);
      expect(heat(id, '2025-09-15'), findsOneWidget);
      expect(heat(id, '2025-09-14'), findsNothing);
      expect(heat(id, key(15)), findsOneWidget);
      expect(heat(id, key(16)), findsNothing);
      expect(find.byTooltip('Monday, 9 March 2026: done'), findsOneWidget);
      expect(find.byTooltip('Tuesday, 10 March 2026: missed'), findsOneWidget);
      expect(
        find.byTooltip('Wednesday, 11 March 2026: not done yet'),
        findsOneWidget,
      );
      expect(
        find.byTooltip('Thursday, 12 March 2026: still to come'),
        findsOneWidget,
      );
      expect(
        find.byTooltip('Monday, 15 September 2025: before it started'),
        findsOneWidget,
      );
    });

    testWidgets('the first row is the day the week starts on', (tester) async {
      final id = await add('Gym');
      await open(
        tester,
        id: id,
        settings: const AppSettings(weekStart: DateTime.sunday),
      );
      expect(heat(id, '2025-09-14'), findsOneWidget);
      expect(heat(id, key(14)), findsOneWidget);
      expect(heat(id, key(15)), findsNothing);
      // Sunday's row is above Monday's.
      expect(
        tester.getTopLeft(heat(id, key(8))).dy,
        lessThan(tester.getTopLeft(heat(id, key(9))).dy),
      );
      expect(
        tester.getTopLeft(heat(id, key(8))).dx,
        tester.getTopLeft(heat(id, key(9))).dx,
      );
    });

    testWidgets('ticking a day changes what was done, and the streak', (
      tester,
    ) async {
      final id = await add('Gym', done: [march(9), march(10)]);
      await open(tester, id: id);
      expect(tile(tester, 'habit-tile-streak').value, '2 days');
      await tapHeat(tester, id, key(11));
      expect(await doneDays(tester, id), [key(9), key(10), key(11)]);
      expect(tile(tester, 'habit-tile-streak').value, '3 days');
      expect(tile(tester, 'habit-tile-total').value, '3');
      expect(find.byTooltip('Wednesday, 11 March 2026: done'), findsOneWidget);
      // An earlier day, missed: ticking it joins the run.
      await tapHeat(tester, id, key(8));
      expect(tile(tester, 'habit-tile-streak').value, '4 days');
      expect(tile(tester, 'habit-tile-best').value, '4 days');
      // Unticking takes it back.
      await tapHeat(tester, id, key(10));
      expect(await doneDays(tester, id), [key(8), key(9), key(11)]);
      expect(tile(tester, 'habit-tile-streak').value, '1 day');
      expect(tile(tester, 'habit-tile-best').value, '2 days');
    });

    testWidgets('a day is ticked with Enter or Space', (tester) async {
      final id = await add('Gym');
      await open(tester, id: id);
      Focus.of(
        tester.element(
          find.descendant(
            of: heat(id, key(10)),
            matching: find.byType(GestureDetector),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(await doneDays(tester, id), [key(10)]);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settleApp(tester);
      expect(await doneDays(tester, id), isEmpty);
    });

    testWidgets('days still to come, and days that aren’t its days, can’t '
        'be ticked', (tester) async {
      // Mondays, Wednesdays and Fridays.
      final id = await add(
        'Boxing',
        schedule: HabitSchedule.custom,
        weekdays: [1, 3, 5],
        done: [march(9)],
      );
      await open(tester, id: id);
      expect(
        find.byTooltip('Tuesday, 10 March 2026: not one of its days'),
        findsOneWidget,
      );
      await tapHeat(tester, id, key(10));
      await tapHeat(tester, id, key(13));
      expect(await doneDays(tester, id), [key(9)]);
      expect(find.byType(SnackBar), findsNothing);
      await tapHeat(tester, id, key(6));
      expect(await doneDays(tester, id), [key(6), key(9)]);
    });

    test('squares shrink to fit; then the oldest weeks are left out', () {
      expect(heatLayout(1200), (weeks: 26, cell: 32.0));
      expect(heatLayout(heatmapSideWidth), (weeks: 26, cell: 24.0));
      expect(heatLayout(450), (weeks: 26, cell: 13.0));
      expect(heatLayout(300), (weeks: 19, cell: 11.0));
      for (final w in [300.0, 333.0, 450.0, 611.5, 700.0, 1200.0]) {
        final fit = heatLayout(w);
        // (the day names, then a square and a gap a week, less the last gap)
        expect(34 + fit.weeks * (fit.cell + 3) - 3, lessThanOrEqualTo(w));
        expect(fit.cell, greaterThanOrEqualTo(11));
      }
    });
  });

  testWidgets('a wide window: the calendar and the weeks side by side, as '
      'tall as each other', (tester) async {
    final id = await add('Gym', done: [march(9), march(10)]);
    await open(tester, id: id, size: const Size(1920, 1080));
    expect(tester.takeException(), isNull);
    final calendar = tester.getRect(find.byKey(const Key('habit-heatmap')));
    final weeks = tester.getRect(find.byKey(const Key('habit-weeks')));
    expect(weeks.left, greaterThan(calendar.right));
    expect(weeks.top, calendar.top);
    expect(weeks.height, calendar.height);
    expect(heat(id, '2025-09-15'), findsOneWidget);
  });

  group('fits the smallest window', () {
    testWidgets('the list with its summary', (tester) async {
      await add(
        'A habit with a very long name that goes on and on past the tile',
        done: [for (var d = 1; d <= 10; d++) march(d)],
      );
      for (var i = 0; i < 6; i++) {
        await add('Habit $i');
      }
      await open(tester, size: const Size(1100, 700));
      expect(find.byKey(const Key('habits-summary')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a habit’s history, all 26 weeks of it', (tester) async {
      final id = await add(
        'A habit with a very long name that goes on and on past the header',
        schedule: HabitSchedule.custom,
        weekdays: [1, 2, 3, 4, 5, 6],
        done: [for (var d = 1; d <= 10; d++) march(d)],
      );
      await open(tester, id: id, size: const Size(1100, 700));
      expect(tester.takeException(), isNull);
      expect(heat(id, '2025-09-15'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('habit-week-average')),
        200,
        scrollable: find.descendant(
          of: find.byKey(const Key('habit-details')),
          matching: find.byType(Scrollable),
        ),
      );
      await settleApp(tester);
      expect(tester.takeException(), isNull);
      // Nothing is wider than the page.
      final page = tester.getRect(find.byKey(const Key('habit-details')));
      for (final k in ['habit-heatmap', 'habit-weeks']) {
        final r = tester.getRect(find.byKey(Key(k)));
        expect(r.left, greaterThanOrEqualTo(page.left));
        expect(r.right, lessThanOrEqualTo(page.right));
      }
    });
  });
}
