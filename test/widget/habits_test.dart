import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/features/habits/application/habits.dart';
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
    tmp = await Directory.systemTemp.createTemp('pos_habits_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  // A fixed day, so nothing here depends on when it runs: Wednesday
  // 11 March 2026 (its week is Monday 9 to Sunday 15).
  final today = DateTime(2026, 3, 11);
  String key(int marchDay) => '2026-03-${marchDay.toString().padLeft(2, '0')}';

  Future<void> open(WidgetTester tester, {Size? size}) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/habits',
    size: size ?? const Size(1440, 900),
    overrides: [todayProvider.overrideWithValue(today)],
  );

  Future<String> add(
    String name, {
    LifeEnvironment env = LifeEnvironment.personal,
    HabitSchedule schedule = HabitSchedule.daily,
    int timesPerWeek = 3,
    List<int> weekdays = const [1, 2, 3, 4, 5, 6, 7],
    List<int> done = const [],
  }) async {
    final id = await habits.create(
      name: name,
      environment: env,
      schedule: schedule,
      timesPerWeek: timesPerWeek,
      weekdayMask: maskOf(weekdays),
    );
    for (final d in done) {
      await habits.setDone(id, DateTime(2026, 3, d), true, today: today);
    }
    return id;
  }

  Future<List<String>> doneDays(WidgetTester tester, String id) async => [
    for (final l in (await tester.runAsync(
      () => habits.watchHabitLogs(id).first,
    ))!)
      l.day,
  ];

  String text(WidgetTester tester, String k) =>
      tester.widget<Text>(find.byKey(ValueKey(k))).data!;

  testWidgets('nothing yet: says how to add one', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('habits-empty')), findsOneWidget);
    expect(find.text('No habits yet'), findsOneWidget);
  });

  testWidgets('each habit: its schedule, this week and its streak', (
    tester,
  ) async {
    final gym = await add('Gym', done: [8, 9, 10]);
    final read = await add(
      'Reading',
      env: LifeEnvironment.work,
      schedule: HabitSchedule.weekly,
      timesPerWeek: 2,
      done: [3, 5, 9],
    );
    final box = await add(
      'Boxing',
      schedule: HabitSchedule.custom,
      weekdays: [1, 3, 5],
    );
    await open(tester);
    expect(
      text(tester, 'habit-details-$gym'),
      'Personal · Every day · 2 of 7 this week',
    );
    // (today still open: yesterday's run stands)
    expect(text(tester, 'habit-streak-$gym'), '3-day streak');
    expect(
      text(tester, 'habit-details-$read'),
      'Work · Twice a week · 1 of 2 this week',
    );
    expect(text(tester, 'habit-streak-$read'), '1-week streak');
    expect(
      text(tester, 'habit-details-$box'),
      'Personal · Mon, Wed, Fri · 0 of 3 this week',
    );
    expect(text(tester, 'habit-streak-$box'), 'No streak yet');
    // Days up to today can be ticked; Tuesday isn't one of Boxing's days,
    // and the days still to come have no tick.
    expect(find.byKey(ValueKey('habit-day-$box-${key(9)}')), findsOneWidget);
    expect(find.byKey(ValueKey('habit-day-$box-${key(10)}')), findsNothing);
    expect(find.byKey(ValueKey('habit-day-$box-${key(11)}')), findsOneWidget);
    expect(find.byKey(ValueKey('habit-day-$box-${key(13)}')), findsNothing);
    expect(find.byKey(ValueKey('habit-day-$gym-${key(12)}')), findsNothing);
  });

  testWidgets('ticking today counts at once; unticking takes it back', (
    tester,
  ) async {
    final id = await add('Gym', done: [9, 10]);
    await open(tester);
    final box = find.byKey(ValueKey('habit-day-$id-${key(11)}'));
    await tester.tap(box);
    await settleApp(tester);
    expect(await doneDays(tester, id), [key(9), key(10), key(11)]);
    expect(text(tester, 'habit-streak-$id'), '3-day streak');
    expect(text(tester, 'habit-details-$id'), endsWith('3 of 7 this week'));
    expect(tester.widget<AnimatedCheck>(box).checked, isTrue);
    await tester.tap(box);
    await settleApp(tester);
    expect(await doneDays(tester, id), [key(9), key(10)]);
    expect(text(tester, 'habit-streak-$id'), '2-day streak');
  });

  testWidgets('an earlier day of the week can still be ticked', (tester) async {
    final id = await add('Gym', done: [10]);
    await open(tester);
    await tester.tap(find.byKey(ValueKey('habit-day-$id-${key(9)}')));
    await settleApp(tester);
    expect(await doneDays(tester, id), [key(9), key(10)]);
    expect(text(tester, 'habit-streak-$id'), '2-day streak');
  });

  testWidgets('follows the Work/Personal view', (tester) async {
    final gym = await add('Gym');
    await add('Standup', env: LifeEnvironment.work);
    await open(tester);
    expect(find.text('Gym'), findsOneWidget);
    expect(find.text('Standup'), findsOneWidget);
    ProviderScope.containerOf(
      tester.element(find.byType(HabitsScreen)),
    ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.personal);
    await settleApp(tester);
    expect(find.text('Standup'), findsNothing);
    // (one side showing: the row doesn't repeat which)
    expect(text(tester, 'habit-details-$gym'), startsWith('Every day'));
  });

  testWidgets('N adds a habit, a number of times a week', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('habit-name')), 'Reading');
    await tester.tap(find.text('TIMES A WEEK'));
    await settleApp(tester);
    expect(text(tester, 'habit-times'), '3 times a week');
    await tester.tap(find.byKey(const Key('habit-times-more')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('habit-color-2')));
    await tester.tap(find.byKey(const Key('habit-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('habit-editor')), findsNothing);
    expect(find.text('Habit added: “Reading”.'), findsOneWidget);
    final h = (await tester.runAsync(() => habits.watchAll().first))!.single;
    expect(h.name, 'Reading');
    expect(h.schedule, HabitSchedule.weekly);
    expect(h.timesPerWeek, 4);
    expect(h.environment, LifeEnvironment.personal);
    expect(find.textContaining('4 times a week'), findsOneWidget);
  });

  testWidgets('chosen days: none picked says so; picking fixes it', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('habits-new')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('habit-save')));
    await settleApp(tester);
    expect(find.text('Give the habit a name.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('habit-name')), 'Boxing');
    await tester.tap(find.text('CHOSEN DAYS'));
    await settleApp(tester);
    // (Monday to Friday to start with: take them all off)
    for (var d = 1; d <= 5; d++) {
      await tester.tap(find.byKey(Key('habit-day-$d')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('habit-save')));
    await settleApp(tester);
    expect(find.text('Pick at least one day for it.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('habit-day-6')));
    await settleApp(tester);
    expect(find.byKey(const Key('habit-problem')), findsNothing);
    await tester.tap(find.byKey(const Key('habit-save')));
    await settleApp(tester);
    final h = (await tester.runAsync(() => habits.watchAll().first))!.single;
    expect(h.schedule, HabitSchedule.custom);
    expect(weekdaysOf(h.weekdayMask), [6]);
    expect(find.textContaining('Sat'), findsWidgets);
  });

  testWidgets('editing keeps what was done', (tester) async {
    final id = await add('Gym', done: [9, 10]);
    await open(tester);
    await tester.tap(find.byKey(ValueKey('habit-edit-$id')));
    await settleApp(tester);
    expect(find.text('Edit habit'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('habit-name')), 'Boxing');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.text('Saved “Boxing”.'), findsOneWidget);
    expect(find.text('Boxing'), findsOneWidget);
    expect(text(tester, 'habit-streak-$id'), '2-day streak');
  });

  testWidgets('deleting takes it away; Undo brings it back with its days', (
    tester,
  ) async {
    final id = await add('Gym', done: [9, 10]);
    await open(tester);
    await tester.tap(find.byKey(ValueKey('habit-delete-$id')));
    await settleApp(tester);
    // It has days done: it asks first, and says how many go with it.
    expect(find.text('Delete “Gym”?'), findsOneWidget);
    expect(find.text('The 2 days you ticked go with it.'), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await settleApp(tester);
    expect(find.text('Gym'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('habit-delete-$id')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('habit-delete-yes')));
    await settleApp(tester);
    expect(find.text('Deleted “Gym”.'), findsOneWidget);
    expect(find.byKey(const Key('habits-empty')), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(text(tester, 'habit-streak-$id'), '2-day streak');
  });

  testWidgets('a habit with nothing done yet is deleted without asking', (
    tester,
  ) async {
    final id = await add('Gym');
    await open(tester);
    await tester.tap(find.byKey(ValueKey('habit-delete-$id')));
    await settleApp(tester);
    expect(find.byKey(const Key('habit-delete-confirm')), findsNothing);
    expect(find.text('Deleted “Gym”.'), findsOneWidget);
  });

  testWidgets('a tick left on a day that is no longer one of its days '
      'shows, but doesn’t count', (tester) async {
    // Done Monday to Wednesday, then changed to Mondays and Fridays.
    final id = await add('Gym', done: [9, 10, 11]);
    await habits.edit(
      id,
      name: 'Gym',
      color: 0xFF4D8DFF,
      schedule: HabitSchedule.custom,
      timesPerWeek: 3,
      weekdayMask: maskOf([1, 5]),
    );
    await open(tester);
    expect(text(tester, 'habit-details-$id'), endsWith('1 of 2 this week'));
    expect(text(tester, 'habit-streak-$id'), '1-day streak');
    // (still there to untick)
    expect(find.byKey(ValueKey('habit-day-$id-${key(10)}')), findsOneWidget);
  });

  testWidgets('fits the smallest window with a long name', (tester) async {
    await add(
      'A habit with a very long name that goes on and on past the row',
      schedule: HabitSchedule.custom,
      weekdays: [1, 2, 3, 4, 5, 6],
      done: [9, 10],
    );
    for (var i = 0; i < 14; i++) {
      await add('Habit $i');
    }
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('habits-new')));
    await settleApp(tester);
    await tester.tap(find.text('CHOSEN DAYS'));
    await settleApp(tester);
    expect(tester.takeException(), isNull);
  });
}
