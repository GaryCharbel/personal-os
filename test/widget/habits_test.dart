import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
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

  Future<void> open(
    WidgetTester tester, {
    Size? size,
    EnvironmentFilter view = EnvironmentFilter.all,
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/habits',
    size: size ?? const Size(1440, 900),
    settings: AppSettings(defaultEnvironment: view),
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
    // (added on 1 January 2026, not on the day the test runs)
    await habits.update(id, HabitsCompanion(createdAt: Value(DateTime(2026))));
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
      'Work · 2×/week · 1 of 2 this week',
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
    expect(find.textContaining('4×/week'), findsOneWidget);
  });

  // Adds a habit called [name] from the editor (N), on [side].
  Future<void> addFromEditor(
    WidgetTester tester,
    String name,
    LifeEnvironment side,
  ) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('habit-name')), name);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('habit-editor')),
        matching: find.text(side.label.toUpperCase()),
      ),
    );
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('habit-save')));
    await settleApp(tester);
  }

  testWidgets('added on the side the view hides: it says where it went, and '
      'Open switches to it', (tester) async {
    await open(tester, view: EnvironmentFilter.personal);
    await addFromEditor(tester, 'Standup', LifeEnvironment.work);
    expect(find.byKey(const Key('habit-editor')), findsNothing);
    expect(
      find.text(
        'Habit added to Work: “Standup”. You’re viewing Personal; Open '
        'switches to it.',
      ),
      findsOneWidget,
    );
    final h = (await tester.runAsync(() => habits.watchAll().first))!.single;
    expect(h.environment, LifeEnvironment.work);
    expect(find.text('Standup'), findsNothing);
    await tester.tap(find.text('Open'));
    await settleApp(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HabitsScreen)),
    );
    expect(container.read(environmentFilterProvider), EnvironmentFilter.work);
    expect(find.byKey(ValueKey('habit-details-${h.id}')), findsOneWidget);
    expect(find.text('Standup'), findsOneWidget);
  });

  testWidgets('added on the side in view: the plain message, no Open', (
    tester,
  ) async {
    await open(tester, view: EnvironmentFilter.work);
    await addFromEditor(tester, 'Standup', LifeEnvironment.work);
    expect(find.text('Habit added: “Standup”.'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    expect(find.text('Standup'), findsOneWidget);
  });

  testWidgets('added in the All view: the plain message, whichever side', (
    tester,
  ) async {
    await open(tester);
    await addFromEditor(tester, 'Standup', LifeEnvironment.work);
    expect(find.text('Habit added: “Standup”.'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    expect(find.text('Standup'), findsOneWidget);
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
    // It has days done: it asks first, and says they are kept with it in
    // the Archive.
    expect(find.text('Delete “Gym”?'), findsOneWidget);
    expect(
      find.text(
        'It moves to the Archive with the 2 days you ticked, where you can '
        'restore it.',
      ),
      findsOneWidget,
    );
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

  Future<void> archive(String id, {DateTime? on}) => habits.update(
    id,
    HabitsCompanion(archivedAt: Value(on ?? DateTime(2026, 3, 2, 18))),
  );

  StatTile tile(WidgetTester tester, String k) =>
      tester.widget<StatTile>(find.byKey(Key(k)));

  testWidgets('Archive takes it off the list and out of the figures; Undo '
      'brings it back', (tester) async {
    final gym = await add('Gym', done: [9, 10, 11]);
    await add('Reading', done: [10]);
    await open(tester);
    expect(tile(tester, 'habits-tile-today').value, '1 of 2');
    final button = find.byKey(ValueKey('habit-archive-$gym'));
    expect(
      tester.widget<IconButton>(button).tooltip,
      'Archive (its history is kept)',
    );
    await tester.tap(button);
    await settleApp(tester);
    expect(find.text('Archived “Gym”. Its history is kept.'), findsOneWidget);
    expect(find.byKey(ValueKey('habit-$gym')), findsNothing);
    expect(tile(tester, 'habits-tile-today').value, '0 of 1');
    expect(tile(tester, 'habits-tile-week').footnote, '1 of 7 times');
    expect(tile(tester, 'habits-tile-streak').footnote, '“Reading”');
    // Its days are kept.
    expect(await doneDays(tester, gym), [key(9), key(10), key(11)]);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.byKey(ValueKey('habit-$gym')), findsOneWidget);
    expect(tile(tester, 'habits-tile-today').value, '1 of 2');
    expect(text(tester, 'habit-streak-$gym'), '3-day streak');
  });

  /// The focus of the button with [k] (an icon button).
  FocusNode focusOf(WidgetTester tester, String k) => Focus.of(
    tester.element(
      find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(Icon)),
    ),
  );

  testWidgets('archived from the keyboard: the keyboard goes to the next '
      'row’s Archive, the one before from the last, then the page', (
    tester,
  ) async {
    final gym = await add('Gym');
    final reading = await add('Reading');
    final boxing = await add('Boxing');
    await open(tester);
    Future<void> archiveWithEnter(String id) async {
      focusOf(tester, 'habit-archive-$id').requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(find.byKey(ValueKey('habit-$id')), findsNothing);
    }

    await archiveWithEnter(gym);
    expect(focusOf(tester, 'habit-archive-$reading').hasPrimaryFocus, isTrue);
    // The last row: the one before it.
    await archiveWithEnter(boxing);
    expect(focusOf(tester, 'habit-archive-$reading').hasPrimaryFocus, isTrue);
    // None left: the page, where N still adds a habit.
    await archiveWithEnter(reading);
    final focused = FocusManager.instance.primaryFocus!;
    expect(
      focused.context!.findAncestorWidgetOfExactType<HabitsScreen>(),
      isNotNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(find.byKey(const Key('habit-editor')), findsOneWidget);
  });

  testWidgets('archived with a click: focus stays put, no other habit’s '
      'Archive is focused (so none shows the focus outline)', (tester) async {
    final gym = await add('Gym');
    final reading = await add('Reading');
    await open(tester);
    final before = FocusManager.instance.primaryFocus;
    await tester.tap(find.byKey(ValueKey('habit-archive-$gym')));
    await settleApp(tester);
    expect(find.byKey(ValueKey('habit-$gym')), findsNothing);
    expect(focusOf(tester, 'habit-archive-$reading').hasFocus, isFalse);
    expect(FocusManager.instance.primaryFocus, before);
  });

  testWidgets('a double click on Archive archives it once, quietly', (
    tester,
  ) async {
    final gym = await add('Gym');
    await add('Reading');
    await open(tester);
    final button = find.byKey(ValueKey('habit-archive-$gym'));
    await tester.tap(button);
    await tester.tap(button);
    await settleApp(tester);
    expect(find.text('Archived “Gym”. Its history is kept.'), findsOneWidget);
    expect(find.textContaining('no longer exists'), findsNothing);
    expect(
      (await tester.runAsync(() => habits.getHabit(gym)))!.archivedAt,
      isNotNull,
    );
  });

  testWidgets('a times-a-week row says it in short; the full line is in its '
      'tooltip', (tester) async {
    final id = await add(
      'Gym',
      schedule: HabitSchedule.weekly,
      timesPerWeek: 3,
      done: [9],
    );
    await open(tester, size: const Size(1100, 700));
    expect(
      text(tester, 'habit-details-$id'),
      'Personal · 3×/week · 1 of 3 this week',
    );
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            w.message == 'Personal · 3 times a week · 1 of 3 this week',
      ),
      findsOneWidget,
    );
    // (whether it fits is seen on the rendered frames: the test font is
    // far wider than the app's)
    expect(tester.takeException(), isNull);
  });

  testWidgets('Show archived looks switched on when it is', (tester) async {
    await open(tester);
    final toggle = find.byKey(const Key('habits-show-archived'));
    expect(tester.widget<IconButton>(toggle).style, isNull);
    await tester.tap(toggle);
    await settleApp(tester);
    expect(tester.widget<IconButton>(toggle).isSelected, isTrue);
    expect(
      tester.widget<IconButton>(toggle).style?.backgroundColor?.resolve({
        WidgetState.selected,
      }),
      isNotNull,
    );
  });

  testWidgets('deleting asks with the count of days that count for it', (
    tester,
  ) async {
    // Mondays and Fridays, with a tick left on Tuesday and Wednesday from
    // before its days were changed: 1 day counts (Monday the 9th).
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
    await tester.tap(find.byKey(ValueKey('habit-delete-$id')));
    await settleApp(tester);
    expect(
      find.text(
        'It moves to the Archive with the day you ticked, where you can '
        'restore it.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('only archived habits: it says so, and shows them on asking', (
    tester,
  ) async {
    final gym = await add('Gym', done: [9, 10]);
    await archive(gym);
    await open(tester);
    expect(find.text('Only archived habits'), findsOneWidget);
    final toggle = find.byKey(const Key('habits-show-archived'));
    expect(tester.widget<IconButton>(toggle).tooltip, 'Show archived habits');
    await tester.tap(toggle);
    await settleApp(tester);
    expect(tester.widget<IconButton>(toggle).tooltip, 'Hide archived habits');
    expect(find.byKey(const Key('habits-empty')), findsNothing);
    expect(find.byKey(const Key('habits-archived')), findsOneWidget);
    // (nothing active: no figures to show)
    expect(find.byKey(const Key('habits-summary')), findsNothing);
    expect(find.byKey(ValueKey('habit-$gym')), findsOneWidget);
    await tester.tap(toggle);
    await settleApp(tester);
    expect(find.text('Only archived habits'), findsOneWidget);
  });

  testWidgets('shown: below the active ones, quieter, read-only, with '
      'Unarchive and Delete', (tester) async {
    final gym = await add('Gym', done: [9, 10]);
    final reading = await add('Reading', done: [9]);
    await archive(gym);
    await open(tester);
    expect(find.byKey(ValueKey('habit-$gym')), findsNothing);
    await tester.tap(find.byKey(const Key('habits-show-archived')));
    await settleApp(tester);
    final archived = find.byKey(const Key('habits-archived'));
    expect(
      tester.getTopLeft(archived).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const Key('habits-active'))).dy,
      ),
    );
    expect(
      find.descendant(
        of: archived,
        matching: find.byKey(ValueKey('habit-$gym')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: archived,
        matching: find.byKey(ValueKey('habit-$reading')),
      ),
      findsNothing,
    );
    expect(
      text(tester, 'habit-details-$gym'),
      'Archived on 2 Mar 2026 · Personal · Every day',
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('habit-$gym')),
        matching: find.byType(Opacity),
      ),
      findsOneWidget,
    );
    // Its days are only to look at; the figures are still the active one's.
    expect(find.byKey(ValueKey('habit-day-$gym-${key(9)}')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('habit-$gym')),
        matching: find.byType(AnimatedCheck),
      ),
      findsNothing,
    );
    // A done day is a tick on an empty circle, and says it's read only.
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            w.message == 'Monday 9 Mar: done (read only: it’s archived)',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('habit-day-seen-$gym-${key(9)}')),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
    // The days since it was archived are dashed, and say so.
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            w.message == 'Wednesday 11 Mar: after it was archived',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(ValueKey('habit-day-after-$gym-${key(11)}')));
    await settleApp(tester);
    expect(await doneDays(tester, gym), [key(9), key(10)]);
    expect(tile(tester, 'habits-tile-today').value, '0 of 1');
    expect(find.byKey(ValueKey('habit-edit-$gym')), findsNothing);
    expect(find.byKey(ValueKey('habit-archive-$gym')), findsNothing);
    expect(find.byKey(ValueKey('habit-delete-$gym')), findsOneWidget);
    // Unarchived: back with the active ones, its ticks with it.
    expect(
      tester
          .widget<IconButton>(find.byKey(ValueKey('habit-unarchive-$gym')))
          .tooltip,
      'Unarchive (the days since it was archived count as missed again)',
    );
    await tester.tap(find.byKey(ValueKey('habit-unarchive-$gym')));
    await settleApp(tester);
    expect(find.text('Unarchived “Gym”.'), findsOneWidget);
    expect(find.byKey(const Key('habits-archived')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('habits-active')),
        matching: find.byKey(ValueKey('habit-$gym')),
      ),
      findsOneWidget,
    );
    expect(text(tester, 'habit-streak-$gym'), '2-day streak');
    expect(tile(tester, 'habits-tile-today').value, '0 of 2');
  });

  testWidgets('an archived habit can be deleted, asking first', (tester) async {
    final gym = await add('Gym', done: [9]);
    await archive(gym);
    await open(tester);
    await tester.tap(find.byKey(const Key('habits-show-archived')));
    await settleApp(tester);
    await tester.tap(find.byKey(ValueKey('habit-delete-$gym')));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('habit-delete-yes')));
    await settleApp(tester);
    expect(find.text('Deleted “Gym”.'), findsOneWidget);
    expect(find.text('No habits yet'), findsOneWidget);
  });

  testWidgets('fits the smallest window with archived habits shown', (
    tester,
  ) async {
    for (var i = 0; i < 6; i++) {
      await add('Habit $i', done: [9]);
    }
    for (var i = 0; i < 8; i++) {
      final id = await add(
        'An archived habit with a very long name that goes on past the row $i',
        schedule: HabitSchedule.custom,
        weekdays: [1, 3, 5],
        done: [9, 11],
      );
      await archive(id);
    }
    await open(tester, size: const Size(1100, 700));
    await tester.tap(find.byKey(const Key('habits-show-archived')));
    await settleApp(tester);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text(
        'An archived habit with a very long name that goes on past the row 7',
      ),
      200,
      scrollable: find.descendant(
        of: find.byKey(const Key('habits-list')),
        matching: find.byType(Scrollable),
      ),
    );
    await settleApp(tester);
    expect(tester.takeException(), isNull);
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
