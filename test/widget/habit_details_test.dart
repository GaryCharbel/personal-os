import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/habits/application/habit_actions.dart';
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

  /// A day's tooltip on the calendar (it isn't in the semantics, where
  /// the day's label says the same: `find.byTooltip` wouldn't see it).
  Finder tip(String message) =>
      find.byWidgetPredicate((w) => w is Tooltip && w.message == message);

  /// The calendar's one focus node (its days aren't tab stops).
  FocusNode calendar(WidgetTester tester) => Focus.of(
    tester.element(
      find
          .descendant(
            of: find.byKey(const Key('habit-heat-grid')),
            matching: find.byType(Row),
          )
          .first,
    ),
  );

  /// The square drawn for a day.
  Container square(WidgetTester tester, String id, String day) =>
      tester.widget<Container>(
        find.descendant(of: heat(id, day), matching: find.byType(Container)),
      );

  /// Whether the keyboard cursor's ring is on a day.
  bool ringed(WidgetTester tester, String id, String day) =>
      square(tester, id, day).foregroundDecoration != null;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await settleApp(tester);
  }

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

  group('the week’s figure, with only habits a number of times a week '
      'started this week', () {
    Future<String> started(String name) async {
      final id = await add(
        name,
        schedule: HabitSchedule.weekly,
        timesPerWeek: 2,
      );
      // (added on Tuesday the 10th)
      await habits.update(
        id,
        HabitsCompanion(createdAt: Value(DateTime(2026, 3, 10))),
      );
      return id;
    }

    testWidgets('one: it says when it counts, and ticking still counts '
        'for today', (tester) async {
      final id = await started('Reading');
      await open(tester);
      var week = tile(tester, 'habits-tile-week');
      expect(
        (week.value, week.footnote),
        ('–', 'Counts from its first whole week'),
      );
      await tester.tap(find.byKey(ValueKey('habit-day-$id-${key(11)}')));
      await settleApp(tester);
      week = tile(tester, 'habits-tile-week');
      expect(
        (week.value, week.footnote),
        ('–', 'Counts from its first whole week'),
      );
      expect(tile(tester, 'habits-tile-today').value, '1 of 1');
    });

    testWidgets('several: "their"; with another habit, the usual figure', (
      tester,
    ) async {
      await started('Reading');
      await started('Gym');
      // (a daily habit, out of sight until it's brought back)
      final planning = await add('Planning', done: [march(9)]);
      await habits.softDelete(planning);
      await open(tester);
      expect(
        tile(tester, 'habits-tile-week').footnote,
        'Counts from their first whole week',
      );
      await tester.runAsync(() => habits.restore(planning));
      await settleApp(tester);
      final week = tile(tester, 'habits-tile-week');
      expect((week.value, week.footnote), ('14%', '1 of 7 times'));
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

    String archiveLabel(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const Key('habit-details-archive')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    testWidgets('archived: says since when, its figures still show, its '
        'days can’t be ticked; Unarchive brings ticking back', (tester) async {
      final id = await add('Gym', done: [march(9), march(10)]);
      await habits.update(
        id,
        HabitsCompanion(archivedAt: Value(DateTime(2026, 3, 10, 18))),
      );
      await open(tester, id: id);
      expect(
        find.descendant(
          of: find.byKey(const Key('habit-details-archived')),
          matching: find.textContaining('Archived on 10 Mar 2026'),
        ),
        findsOneWidget,
      );
      expect(archiveLabel(tester), 'Unarchive');
      expect(tile(tester, 'habit-tile-streak').value, '2 days');
      expect(tile(tester, 'habit-tile-total').value, '2');
      // Neither a click nor the keyboard ticks a day.
      await tester.tap(heat(id, key(11)));
      await settleApp(tester);
      await tester.tap(heat(id, key(9)));
      await settleApp(tester);
      calendar(tester).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(await doneDays(tester, id), [key(9), key(10)]);
      expect(find.textContaining('can’t be ticked'), findsNothing);
      // Unarchived: the line goes, and the calendar ticks again.
      await tester.tap(find.byKey(const Key('habit-details-archive')));
      await settleApp(tester);
      expect(find.text('Unarchived “Gym”.'), findsOneWidget);
      expect(find.byKey(const Key('habit-details-archived')), findsNothing);
      expect(archiveLabel(tester), 'Archive');
      await tester.tap(heat(id, key(11)));
      await settleApp(tester);
      expect(await doneDays(tester, id), [key(9), key(10), key(11)]);
    });

    testWidgets('archived weeks ago: its figures stop on that day, the '
        'days since aren’t missed, and it can’t be edited', (tester) async {
      // Done every day from 10 to 20 February, archived that evening.
      final id = await add(
        'Gym',
        done: [for (var d = 10; d <= 20; d++) february(d)],
      );
      await habits.update(
        id,
        HabitsCompanion(
          archivedAt: Value(DateTime(2026, 2, 20, 21, 30).toUtc()),
        ),
      );
      await open(tester, id: id);
      expect(tile(tester, 'habit-tile-streak').value, '11 days');
      expect(tile(tester, 'habit-tile-best').value, '11 days');
      expect(tile(tester, 'habit-tile-recent').value, '11 of 30');
      expect(tile(tester, 'habit-tile-total').value, '11');
      expect(
        tip('Monday, 9 March 2026: after it was archived'),
        findsOneWidget,
      );
      expect(tip('Monday, 9 February 2026: missed'), findsOneWidget);
      // (today is after it was put away: not ringed, and said so)
      expect(
        tip('Today, Wednesday, 11 March 2026: after it was archived'),
        findsOneWidget,
      );
      // The weeks say they end with the week it was archived, not that
      // this week is still open.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              (w.message ?? '').contains('up to the week it was archived'),
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is Tooltip && (w.message ?? '').contains('still open'),
        ),
        findsNothing,
      );
      // Its weeks end with the week it was archived.
      expect(find.byKey(ValueKey('habit-week-$id-2026-02-16')), findsOneWidget);
      expect(find.byKey(ValueKey('habit-week-$id-2026-03-09')), findsNothing);
      expect(find.byKey(const Key('habit-details-edit')), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              (w.message ?? '').contains('count as missed again'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a double click on Archive doesn’t archive and then '
        'unarchive', (tester) async {
      final id = await add('Gym');
      await open(tester, id: id);
      final button = find.byKey(const Key('habit-details-archive'));
      await tester.tap(button);
      // (the first click is saved and the button says Unarchive, with no
      // time passing on the test's clock...)
      for (var i = 0; i < 100 && archiveLabel(tester) != 'Unarchive'; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      expect(archiveLabel(tester), 'Unarchive');
      // (...and the second click of the pair does nothing)
      await tester.tap(button);
      await settleApp(tester);
      expect(archiveLabel(tester), 'Unarchive');
      expect(
        (await tester.runAsync(() => habits.getHabit(id)))!.archivedAt,
        isNotNull,
      );
      // A double click's length later, a click counts again.
      await tester.pump(kDoubleTapTimeout);
      await tester.tap(button);
      await settleApp(tester);
      expect(archiveLabel(tester), 'Archive');
    });

    testWidgets('ticking an archived habit says to unarchive it first', (
      tester,
    ) async {
      final id = await add('Gym');
      await open(tester, id: id);
      final h = (await tester.runAsync(() => habits.getHabit(id)))!;
      await tester.runAsync(() => habits.setArchived(id, archived: true));
      await settleApp(tester);
      await HabitActions.of(
        tester.element(find.byType(HabitDetailsScreen)),
      ).setDone(h, today, done: true);
      await settleApp(tester);
      expect(
        find.text(
          '“Gym” is archived, so its days can’t be ticked. Unarchive it '
          'first.',
        ),
        findsOneWidget,
      );
      expect(await doneDays(tester, id), isEmpty);
    });

    testWidgets('Archive from its header: it stays open, archived, with '
        'Undo; the keyboard stays on the button', (tester) async {
      final id = await add('Gym', done: [march(10)]);
      await open(tester, id: id);
      final button = find.byKey(const Key('habit-details-archive'));
      expect(archiveLabel(tester), 'Archive');
      Focus.of(
        tester.element(
          find.descendant(of: button, matching: find.byType(Text)),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(find.text('Archived “Gym”. Its history is kept.'), findsOneWidget);
      expect(find.byKey(const Key('habit-details-archived')), findsOneWidget);
      expect(archiveLabel(tester), 'Unarchive');
      expect(
        Focus.of(
          tester.element(
            find.descendant(of: button, matching: find.byType(Text)),
          ),
        ).hasPrimaryFocus,
        isTrue,
      );
      expect(
        (await tester.runAsync(() => habits.getHabit(id)))!.archivedAt,
        isNotNull,
      );
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(find.byKey(const Key('habit-details-archived')), findsNothing);
      expect(
        (await tester.runAsync(() => habits.getHabit(id)))!.archivedAt,
        isNull,
      );
      expect(await doneDays(tester, id), [key(10)]);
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
      expect(tip('Sunday, 8 March 2026: not done'), findsOneWidget);
      expect(find.text('Not done'), findsOneWidget);
      expect(find.text('Missed'), findsNothing);
    });

    testWidgets('days done: a tick left on a day that’s no longer one of '
        'its days isn’t one', (tester) async {
      // Done Monday to Wednesday, then changed to Mondays and Fridays.
      final id = await add('Gym', done: [march(9), march(10), march(11)]);
      await habits.edit(
        id,
        name: 'Gym',
        color: 0xFF4D8DFF,
        schedule: HabitSchedule.custom,
        timesPerWeek: 3,
        weekdayMask: maskOf([1, 5]),
      );
      await open(tester, id: id);
      final total = tile(tester, 'habit-tile-total');
      expect((total.value, total.footnote), ('1', 'Since 9 Mar 2026'));
      // (still on the calendar, to untick)
      expect(tip('Tuesday, 10 March 2026: done'), findsOneWidget);
    });

    testWidgets('a habit added part-way through last week: no full week '
        'yet', (tester) async {
      final id = await add(
        'Reading',
        schedule: HabitSchedule.weekly,
        timesPerWeek: 3,
      );
      await habits.update(
        id,
        HabitsCompanion(createdAt: Value(DateTime(2026, 3, 7))),
      );
      await habits.setDone(id, march(7), true, today: today);
      await open(tester, id: id);
      final recent = tile(tester, 'habit-tile-recent');
      expect((recent.value, recent.footnote), ('–', 'No full week yet'));
      expect(
        tester.widget<Text>(find.byKey(const Key('habit-week-average'))).data,
        'No full week yet: the average starts next week.',
      );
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
      expect(tip('Monday, 9 March 2026: done'), findsOneWidget);
      expect(tip('Tuesday, 10 March 2026: missed'), findsOneWidget);
      expect(
        tip('Today, Wednesday, 11 March 2026: not done yet'),
        findsOneWidget,
      );
      expect(tip('Thursday, 12 March 2026: still to come'), findsOneWidget);
      expect(
        tip('Monday, 15 September 2025: before it started'),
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
      expect(tip('Today, Wednesday, 11 March 2026: done'), findsOneWidget);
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

    testWidgets('the cursor starts on today; Enter or Space ticks it', (
      tester,
    ) async {
      final id = await add('Gym');
      await open(tester, id: id);
      calendar(tester).requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      expect(await doneDays(tester, id), [key(11)]);
      expect(ringed(tester, id, key(11)), isTrue);
      await press(tester, LogicalKeyboardKey.space);
      expect(await doneDays(tester, id), isEmpty);
      // (the cursor stays where it was)
      expect(ringed(tester, id, key(11)), isTrue);
    });

    testWidgets('the arrow keys move the cursor by day and by week', (
      tester,
    ) async {
      final id = await add('Gym');
      await open(tester, id: id);
      calendar(tester).requestFocus();
      await tester.pump();
      // Up: Tuesday the 10th. Left: the Tuesday before.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(ringed(tester, id, key(10)), isTrue);
      expect(ringed(tester, id, key(11)), isFalse);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(ringed(tester, id, key(3)), isTrue);
      await press(tester, LogicalKeyboardKey.enter);
      expect(await doneDays(tester, id), [key(3)]);
      // Down and right: back on today; it stops at the edges.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(ringed(tester, id, key(11)), isTrue);
      for (var i = 0; i < 9; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      }
      await settleApp(tester);
      expect(ringed(tester, id, key(9)), isTrue);
      // A day still to come can be reached, not ticked.
      for (var i = 0; i < 9; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await press(tester, LogicalKeyboardKey.enter);
      expect(ringed(tester, id, key(15)), isTrue);
      expect(await doneDays(tester, id), [key(3)]);
      expect(find.byType(SnackBar), findsNothing);
      // Home and End: the first and the last day that can be ticked.
      await press(tester, LogicalKeyboardKey.home);
      expect(ringed(tester, id, '2025-09-15'), isTrue);
      await press(tester, LogicalKeyboardKey.end);
      expect(ringed(tester, id, key(11)), isTrue);
    });

    testWidgets('the calendar is one tab stop: Tab leaves it in one press', (
      tester,
    ) async {
      final id = await add('Gym');
      await open(tester, id: id);
      final node = calendar(tester);
      node.requestFocus();
      await tester.pump();
      expect(node.hasPrimaryFocus, isTrue);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(node.hasPrimaryFocus, isTrue);
      await press(tester, LogicalKeyboardKey.tab);
      expect(node.hasFocus, isFalse);
      expect(ringed(tester, id, key(4)), isFalse);
      // And back in with one: the cursor is where it was left.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await settleApp(tester);
      expect(node.hasPrimaryFocus, isTrue);
      expect(ringed(tester, id, key(4)), isTrue);
    });

    testWidgets('a click puts the cursor there; the keyboard carries on', (
      tester,
    ) async {
      final id = await add('Gym');
      await open(tester, id: id);
      await tapHeat(tester, id, key(5));
      expect(await doneDays(tester, id), [key(5)]);
      expect(calendar(tester).hasPrimaryFocus, isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(await doneDays(tester, id), [key(5), key(6)]);
    });

    testWidgets('today stays ringed once it’s ticked', (tester) async {
      final id = await add('Gym', done: [march(10)]);
      await open(tester, id: id);
      BoxBorder? ring(String day) =>
          (square(tester, id, day).decoration! as BoxDecoration).border;
      expect(ring(key(11)), isNotNull);
      await tapHeat(tester, id, key(11));
      expect(await doneDays(tester, id), [key(10), key(11)]);
      expect(ring(key(11)), isNotNull);
      // (a done day that isn't today is a plain filled square)
      expect(ring(key(10)), isNull);
    });

    testWidgets('each day is spoken once: its date and state', (tester) async {
      final id = await add('Gym', done: [march(10)]);
      await open(tester, id: id);
      final handle = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel('Tuesday, 10 March 2026: done'),
        findsOneWidget,
      );
      final node = tester.getSemantics(
        find.bySemanticsLabel('Tuesday, 10 March 2026: done'),
      );
      expect(node.label, 'Tuesday, 10 March 2026: done');
      expect(node.tooltip, isEmpty);
      handle.dispose();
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
        tip('Tuesday, 10 March 2026: not one of its days'),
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

  group('a wide window', () {
    testWidgets('the calendar and the weeks side by side, as tall as each '
        'other', (tester) async {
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

    testWidgets('resizing between side by side and stacked keeps the '
        'calendar’s focus and cursor', (tester) async {
      final id = await add('Gym');
      await open(tester, id: id);
      Rect card(String k) => tester.getRect(find.byKey(Key(k)));
      // Stacked to start with.
      expect(card('habit-weeks').top, greaterThan(card('habit-heatmap').top));
      calendar(tester).requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(ringed(tester, id, key(3)), isTrue);
      // Wider: side by side.
      tester.view.physicalSize = const Size(1920, 1080);
      await settleApp(tester);
      expect(tester.takeException(), isNull);
      expect(card('habit-weeks').top, card('habit-heatmap').top);
      expect(calendar(tester).hasPrimaryFocus, isTrue);
      expect(ringed(tester, id, key(3)), isTrue);
      await press(tester, LogicalKeyboardKey.enter);
      expect(await doneDays(tester, id), [key(3)]);
      // And narrow again.
      tester.view.physicalSize = const Size(1100, 700);
      await settleApp(tester);
      expect(tester.takeException(), isNull);
      expect(card('habit-weeks').top, greaterThan(card('habit-heatmap').top));
      expect(calendar(tester).hasPrimaryFocus, isTrue);
      expect(ringed(tester, id, key(3)), isTrue);
    });

    testWidgets('with larger text: nothing overflows, still as tall', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // (chosen days: the longest legend)
      final id = await add(
        'Boxing',
        schedule: HabitSchedule.custom,
        weekdays: [1, 3, 5],
        done: [march(9)],
      );
      await open(tester, id: id, size: const Size(1920, 1080));
      expect(tester.takeException(), isNull);
      expect(
        MediaQuery.textScalerOf(
          tester.element(find.byKey(const Key('habit-heatmap'))),
        ).scale(10),
        14,
      );
      final calendar = tester.getRect(find.byKey(const Key('habit-heatmap')));
      final weeks = tester.getRect(find.byKey(const Key('habit-weeks')));
      expect(weeks.left, greaterThan(calendar.right));
      expect(weeks.height, calendar.height);
      // The legend is inside its card, whatever height it came out at.
      final legend = tester.getRect(find.byKey(const Key('habit-heat-legend')));
      expect(legend.bottom, lessThan(calendar.bottom));
    });

    testWidgets('with larger text at the smallest window: nothing '
        'overflows', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final id = await add(
        'Boxing',
        schedule: HabitSchedule.custom,
        weekdays: [1, 3, 5],
        done: [march(9)],
      );
      await open(tester, id: id, size: const Size(1100, 700));
      expect(tester.takeException(), isNull);
    });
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

    testWidgets('an archived habit’s history, with a long name', (
      tester,
    ) async {
      final id = await add(
        'An archived habit with a very long name that goes on and on past '
        'the header',
        done: [for (var d = 1; d <= 10; d++) march(d)],
      );
      await habits.update(
        id,
        HabitsCompanion(archivedAt: Value(DateTime(2026, 3, 10, 18))),
      );
      await open(tester, id: id, size: const Size(1100, 700));
      expect(find.byKey(const Key('habit-details-archived')), findsOneWidget);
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
