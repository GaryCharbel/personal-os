import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/planning_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/tasks/application/task_list.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// Watching the day fails: the plan row's error state.
class _BrokenPlanning extends PlanningRepository {
  _BrokenPlanning(super.db);

  @override
  Stream<DailyReview?> watchDay(String day) =>
      Stream.error(StateError('disk unavailable'));
}

/// Counts review saves: a second Ctrl+Enter while saving mustn't save
/// twice.
class _CountingPlanning extends PlanningRepository {
  _CountingPlanning(super.db);
  int reviews = 0;

  @override
  Future<void> saveReview(
    String day, {
    required String wins,
    required String blockers,
    int? rating,
  }) {
    reviews++;
    return super.saveReview(
      day,
      wins: wins,
      blockers: blockers,
      rating: rating,
    );
  }
}

/// The test's "today", which a test can move past midnight.
class _Day extends Notifier<DateTime> {
  @override
  DateTime build() => DateTime(2026, 3, 31);

  void set(DateTime d) => state = d;
}

final _day = NotifierProvider<_Day, DateTime>(_Day.new);

/// The test's "now" for the time blocks sheet (today follows it).
class _Now extends Notifier<DateTime> {
  @override
  DateTime build() => DateTime(2026, 3, 31, 9);

  void set(DateTime t) => state = t;
}

final _now = NotifierProvider<_Now, DateTime>(_Now.new);

/// Watching the neglected tasks fails: that section's error state.
class _BrokenNeglected extends TaskRepository {
  _BrokenNeglected(AppDatabase db) : super(db, ActivityRepository(db));

  @override
  Stream<NeglectedTasks> watchNeglected(
    DateTime before, {
    required DateTime tomorrow,
    LifeEnvironment? environment,
    int limit = TaskRepository.neglectedLimit,
  }) => Stream.error(StateError('disk unavailable'));
}

void main() {
  late AppDatabase db;
  late Directory tmp;
  late TaskRepository tasks;
  late PlanningRepository plans;

  // A fixed day (the last of a month, see [_Day]), never the real date.
  const todayKey = '2026-03-31';
  const tomorrowKey = '2026-04-01';

  setUp(() async {
    db = newTestDatabase();
    tasks = TaskRepository(db, ActivityRepository(db));
    plans = PlanningRepository(db);
    tmp = await Directory.systemTemp.createTemp('pos_planner_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    PlanningRepository? planning,
    TaskRepository? taskRepo,
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    location: '/my-day',
    overrides: [
      todayProvider.overrideWith((ref) => ref.watch(_day)),
      if (planning != null)
        planningRepositoryProvider.overrideWithValue(planning),
      if (taskRepo != null) taskRepositoryProvider.overrideWithValue(taskRepo),
    ],
  );

  /// Moves the app's "today" (the clock passing midnight).
  Future<void> setToday(WidgetTester tester, DateTime d) async {
    ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    ).read(_day.notifier).set(d);
    await settleApp(tester);
  }

  Future<Task> byTitle(String title) async =>
      (await db.select(db.tasks).get()).firstWhere((t) => t.title == title);

  Future<void> ctrlEnter(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await settleApp(tester);
  }

  String buttonText(WidgetTester tester, String key) {
    final texts = find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(Text),
    );
    return tester.widget<Text>(texts.first).data!;
  }

  group('plan today', () {
    testWidgets('saving an intention shows it, and the button becomes Edit '
        'plan', (tester) async {
      await pump(tester);
      expect(buttonText(tester, 'day-plan-button'), 'Plan today');
      expect(find.byKey(const Key('day-plan-intention')), findsNothing);

      await tapKey(tester, 'day-plan-button');
      expect(find.byKey(const Key('plan-sheet')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('plan-intention')),
        '  Ship the release notes  ',
      );
      await ctrlEnter(tester);

      expect(find.byKey(const Key('plan-sheet')), findsNothing);
      final row = (await plans.getDay(todayKey))!;
      expect(row.intention, 'Ship the release notes');
      expect(row.plannedAt, isNotNull);
      expect(
        find.descendant(
          of: find.byKey(const Key('day-plan-intention')),
          matching: find.text('Ship the release notes'),
        ),
        findsOneWidget,
      );
      expect(buttonText(tester, 'day-plan-button'), 'Edit plan');
      expect(find.text('Plan saved for today.'), findsOneWidget);
    });

    testWidgets('Edit plan opens with the saved intention and changes it', (
      tester,
    ) async {
      await plans.savePlan(todayKey, intention: 'First idea');
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      expect(find.text('Edit plan'), findsWidgets);
      final field = tester.widget<TextField>(
        find.byKey(const Key('plan-intention')),
      );
      expect(field.controller!.text, 'First idea');
      await tester.enterText(
        find.byKey(const Key('plan-intention')),
        'Better idea',
      );
      await tapKey(tester, 'plan-save');
      expect((await plans.getDay(todayKey))!.intention, 'Better idea');
      expect(find.text('Better idea'), findsOneWidget);
    });

    testWidgets('adds a suggestion, takes a task off and puts it back', (
      tester,
    ) async {
      final overdue = await tasks.create(
        title: 'Send the invoice',
        environment: LifeEnvironment.work,
        dueAt: DateTime(2026, 3, 29),
      );
      final picked = await tasks.create(
        title: 'Write the brief',
        environment: LifeEnvironment.work,
        myDayDate: todayKey,
      );
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      expect(find.byKey(ValueKey('plan-suggestion-$overdue')), findsOneWidget);
      expect(find.byKey(ValueKey('plan-picked-$picked')), findsOneWidget);

      await tapKey(tester, 'plan-add-$overdue');
      expect((await byTitle('Send the invoice')).myDayDate, todayKey);
      expect(find.byKey(ValueKey('plan-picked-$overdue')), findsOneWidget);
      expect(find.byKey(ValueKey('plan-suggestion-$overdue')), findsNothing);

      await tapKey(tester, 'plan-remove-$picked');
      expect((await byTitle('Write the brief')).myDayDate, isNull);
      // Still in view, to put back.
      expect(find.byKey(ValueKey('plan-taken-off-$picked')), findsOneWidget);
      await tapKey(tester, 'plan-put-back-$picked');
      expect((await byTitle('Write the brief')).myDayDate, todayKey);
      expect(find.byKey(ValueKey('plan-picked-$picked')), findsOneWidget);
      expect(find.byKey(ValueKey('plan-taken-off-$picked')), findsNothing);
      // The page's own list followed.
      await tapKey(tester, 'plan-cancel');
      expect(find.byKey(const Key('plan-sheet')), findsNothing);
      expect(find.text('Send the invoice'), findsOneWidget);
    });

    testWidgets('after adding a suggestion the keyboard is on the next one', (
      tester,
    ) async {
      final first = await tasks.create(
        title: 'First overdue',
        environment: LifeEnvironment.work,
        dueAt: DateTime(2026, 3, 28),
      );
      final second = await tasks.create(
        title: 'Second overdue',
        environment: LifeEnvironment.work,
        dueAt: DateTime(2026, 3, 29),
      );
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      final add = Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(ValueKey('plan-add-$first')),
            matching: find.byType(Icon),
          ),
        ),
      );
      add.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect((await byTitle('First overdue')).myDayDate, todayKey);
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        focused.findAncestorWidgetOfExactType<IconButton>()?.key,
        ValueKey('plan-add-$second'),
      );
    });

    testWidgets('an intention over the limit says what to do; nothing saved', (
      tester,
    ) async {
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      await tester.enterText(
        find.byKey(const Key('plan-intention')),
        'x' * (PlanningRepository.maxIntention + 5),
      );
      await tapKey(tester, 'plan-save');
      expect(find.byKey(const Key('plan-problem')), findsOneWidget);
      expect(find.byKey(const Key('plan-sheet')), findsOneWidget);
      expect(await plans.getDay(todayKey), isNull);
    });

    testWidgets('Esc asks before throwing away typed text', (tester) async {
      await pump(tester);
      // Nothing typed: Esc just closes.
      await tapKey(tester, 'day-plan-button');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(find.byKey(const Key('plan-sheet')), findsNothing);
      expect(find.byKey(const Key('plan-discard')), findsNothing);

      // Opened from the keyboard this time.
      final button = Focus.of(tester.element(find.text('Plan today')));
      button.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(find.byKey(const Key('plan-sheet')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('plan-intention')),
        'Half a thought',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(find.byKey(const Key('plan-discard')), findsOneWidget);
      // Enter keeps editing (the safe choice has the keyboard).
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(find.byKey(const Key('plan-discard')), findsNothing);
      expect(find.byKey(const Key('plan-sheet')), findsOneWidget);
      expect(find.text('Half a thought'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      await tapKey(tester, 'planner-discard-confirm');
      expect(find.byKey(const Key('plan-sheet')), findsNothing);
      expect(await plans.getDay(todayKey), isNull);
      // The keyboard is back on the button that opened it.
      expect(FocusManager.instance.primaryFocus, button);
    });
  });

  group('review day', () {
    testWidgets('done and not done, a rating by keyboard, saved as Reviewed', (
      tester,
    ) async {
      await tasks.create(
        title: 'Finished thing',
        environment: LifeEnvironment.work,
        status: TaskStatus.completed,
        myDayDate: todayKey,
      );
      await tasks.create(
        title: 'Open thing',
        environment: LifeEnvironment.personal,
        myDayDate: todayKey,
      );
      await pump(tester);
      expect(buttonText(tester, 'day-review-button'), 'Review day');
      await tapKey(tester, 'day-review-button');

      final done = find.byKey(const Key('review-done'));
      final notDone = find.byKey(const Key('review-not-done'));
      expect(
        find.descendant(of: done, matching: find.text('Finished thing')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: notDone, matching: find.text('Open thing')),
        findsOneWidget,
      );

      await tester.enterText(find.byKey(const Key('review-wins')), 'Shipped');
      await tester.enterText(
        find.byKey(const Key('review-blockers')),
        'Meetings',
      );
      // From Blockers, Tab reaches the ratings: the fourth one, by Space.
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settleApp(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('review-rating-label'))).data,
        'Good (4 of 5)',
      );
      await ctrlEnter(tester);

      final row = (await plans.getDay(todayKey))!;
      expect(row.wins, 'Shipped');
      expect(row.blockers, 'Meetings');
      expect(row.rating, 4);
      expect(row.reviewedAt, isNotNull);
      expect(buttonText(tester, 'day-review-button'), 'Reviewed · Good 4/5');
      // Not carried unless chosen.
      expect((await byTitle('Open thing')).myDayDate, todayKey);
    });

    testWidgets('carrying the unfinished moves them to tomorrow, with Undo', (
      tester,
    ) async {
      await tasks.create(
        title: 'Finished thing',
        environment: LifeEnvironment.work,
        status: TaskStatus.completed,
        myDayDate: todayKey,
      );
      for (final t in ['Open one', 'Open two']) {
        await tasks.create(
          title: t,
          environment: LifeEnvironment.work,
          myDayDate: todayKey,
        );
      }
      await pump(tester);
      await tapKey(tester, 'day-review-button');
      expect(find.text('Carry 2 unfinished to tomorrow'), findsOneWidget);
      await tapKey(tester, 'review-carry');
      await tapKey(tester, 'review-save');

      expect((await byTitle('Open one')).myDayDate, tomorrowKey);
      expect((await byTitle('Open two')).myDayDate, tomorrowKey);
      expect((await byTitle('Finished thing')).myDayDate, todayKey);
      expect(
        find.textContaining('Moved 2 unfinished tasks to tomorrow'),
        findsOneWidget,
      );

      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect((await byTitle('Open one')).myDayDate, todayKey);
      expect((await byTitle('Open two')).myDayDate, todayKey);
    });

    testWidgets('Esc asks before throwing away a typed review', (tester) async {
      await pump(tester);
      await tapKey(tester, 'day-review-button');
      expect(find.byKey(const Key('review-empty')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('review-wins')), 'A win');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(find.byKey(const Key('review-discard')), findsOneWidget);
      await tapKey(tester, 'planner-discard-confirm');
      expect(find.byKey(const Key('review-sheet')), findsNothing);
      expect(await plans.getDay(todayKey), isNull);
    });
  });

  testWidgets('the page keeps Ctrl+N: it still goes to the add bar', (
    tester,
  ) async {
    await plans.savePlan(todayKey, intention: 'Focus');
    await pump(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    final field = tester.widget<TextField>(
      find.byKey(const Key('add-task-field')),
    );
    expect(field.focusNode?.hasFocus, isTrue);
  });

  testWidgets('a plan that cannot load says what to do, with Try again', (
    tester,
  ) async {
    await pump(tester, planning: _BrokenPlanning(db));
    expect(find.byKey(const Key('day-plan-error')), findsOneWidget);
    expect(find.byKey(const Key('day-plan-retry')), findsOneWidget);
    expect(find.byKey(const Key('day-plan-button')), findsNothing);
  });

  testWidgets('fits the smallest window: long intention, many tasks', (
    tester,
  ) async {
    const long =
        'Finish the quarterly planning document for the website relaunch '
        'and send it to Alex Doe before the afternoon review meeting';
    await plans.savePlan(todayKey, intention: long.substring(0, 120));
    await plans.saveReview(todayKey, wins: 'Many', blockers: '', rating: 5);
    for (var i = 0; i < 14; i++) {
      await tasks.create(
        title:
            'Overdue task number $i with a long title that keeps on going '
            'well past the edge of the row',
        environment: LifeEnvironment.work,
        priority: Priority.high,
        dueAt: DateTime(2026, 3, 20 + (i % 9)),
        myDayDate: i < 5 ? todayKey : null,
        status: i == 0 ? TaskStatus.completed : TaskStatus.todo,
      );
    }
    await pump(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('day-plan-intention')), findsOneWidget);
    expect(buttonText(tester, 'day-review-button'), 'Reviewed · Great 5/5');

    await tapKey(tester, 'day-plan-button');
    await tester.enterText(find.byKey(const Key('plan-intention')), long);
    await settleApp(tester);
    expect(tester.takeException(), isNull);
    await tapKey(tester, 'plan-cancel');
    await tapKey(tester, 'planner-discard-confirm');

    await tapKey(tester, 'day-review-button');
    await tester.enterText(
      find.byKey(const Key('review-wins')),
      List.filled(8, 'A long line about the wins of the day.').join('\n'),
    );
    await tapKey(tester, 'review-carry');
    expect(tester.takeException(), isNull);
  });

  group('past midnight', () {
    testWidgets('a review left open keeps its day: lists, carry and save', (
      tester,
    ) async {
      for (final t in ['Open one', 'Open two']) {
        await tasks.create(
          title: t,
          environment: LifeEnvironment.work,
          myDayDate: todayKey,
        );
      }
      await pump(tester);
      await tapKey(tester, 'day-review-button');
      await tester.enterText(find.byKey(const Key('review-wins')), 'Late');
      await setToday(tester, DateTime(2026, 4, 1));

      expect(
        tester.widget<Text>(find.byKey(const Key('review-title'))).data,
        'Review Tuesday, 31 March',
      );
      // Still the 31st's tasks, going to the 1st, which is now today.
      expect(
        find.descendant(
          of: find.byKey(const Key('review-not-done')),
          matching: find.text('Open one'),
        ),
        findsOneWidget,
      );
      expect(find.text('Carry 2 unfinished to today'), findsOneWidget);
      await tapKey(tester, 'review-carry');
      await tapKey(tester, 'review-save');

      expect((await plans.getDay(todayKey))!.wins, 'Late');
      expect(await plans.getDay(tomorrowKey), isNull);
      expect((await byTitle('Open one')).myDayDate, tomorrowKey);
      expect(
        find.textContaining('Moved 2 unfinished tasks to today’s My Day'),
        findsOneWidget,
      );
    });

    testWidgets('a plan left open keeps its day, its list read-only; the '
        'intention still saves', (tester) async {
      final overdue = await tasks.create(
        title: 'Send the invoice',
        environment: LifeEnvironment.work,
        dueAt: DateTime(2026, 3, 29),
      );
      final picked = await tasks.create(
        title: 'Write the brief',
        environment: LifeEnvironment.work,
        myDayDate: todayKey,
      );
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      await setToday(tester, DateTime(2026, 4, 1));
      expect(
        tester.widget<Text>(find.byKey(const Key('plan-title'))).data,
        'Plan Tuesday, 31 March',
      );
      // Looking back: nothing to add or take off.
      for (final key in ['plan-add-$overdue', 'plan-remove-$picked']) {
        final button = tester.widget<IconButton>(find.byKey(ValueKey(key)));
        expect(button.onPressed, isNull);
        expect(button.tooltip, 'This day has passed');
      }
      await tester.tap(find.byKey(ValueKey('plan-add-$overdue')));
      await settleApp(tester);
      expect((await byTitle('Send the invoice')).myDayDate, isNull);
      expect((await byTitle('Write the brief')).myDayDate, todayKey);
      await tester.enterText(find.byKey(const Key('plan-intention')), 'Late');
      await tapKey(tester, 'plan-save');
      expect((await plans.getDay(todayKey))!.intention, 'Late');
      expect(find.text('Plan saved for Tuesday, 31 March.'), findsOneWidget);
    });
  });

  testWidgets('Put back after the task was completed meanwhile: not put '
      'back, and it says why', (tester) async {
    final id = await tasks.create(
      title: 'Write the brief',
      environment: LifeEnvironment.work,
      myDayDate: todayKey,
    );
    await pump(tester);
    await tapKey(tester, 'day-plan-button');
    await tapKey(tester, 'plan-remove-$id');
    // Completed elsewhere; pressed before the sheet has caught up.
    await tasks.toggleComplete(id);
    await tester.tap(find.byKey(ValueKey('plan-put-back-$id')));
    await settleApp(tester);
    final t = await byTitle('Write the brief');
    expect(t.status, TaskStatus.completed);
    expect(t.myDayDate, isNull);
    expect(find.textContaining('wasn’t put back'), findsOneWidget);
    expect(find.byKey(ValueKey('plan-taken-off-$id')), findsNothing);
  });

  testWidgets('a taken-off task deleted elsewhere leaves the sheet', (
    tester,
  ) async {
    final id = await tasks.create(
      title: 'Write the brief',
      environment: LifeEnvironment.work,
      myDayDate: todayKey,
    );
    await pump(tester);
    await tapKey(tester, 'day-plan-button');
    await tapKey(tester, 'plan-remove-$id');
    expect(find.byKey(ValueKey('plan-put-back-$id')), findsOneWidget);
    await tasks.softDelete([id]);
    await settleApp(tester);
    expect(find.byKey(ValueKey('plan-put-back-$id')), findsNothing);
  });

  testWidgets('with Work showing, the sheets name the side', (tester) async {
    await tasks.create(
      title: 'Work task',
      environment: LifeEnvironment.work,
      myDayDate: todayKey,
    );
    await tasks.create(
      title: 'Home task',
      environment: LifeEnvironment.personal,
      myDayDate: todayKey,
    );
    await pump(tester);
    ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.work);
    await settleApp(tester);

    await tapKey(tester, 'day-plan-button');
    final sheet = find.byKey(const Key('plan-sheet'));
    expect(
      find.descendant(of: sheet, matching: find.text('On today’s list · Work')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Work task')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Home task')),
      findsNothing,
    );
    await tapKey(tester, 'plan-cancel');

    // The review is of the whole day, and says so.
    await tapKey(tester, 'day-review-button');
    expect(
      find.text('Carry 2 unfinished to tomorrow (Work and Personal)'),
      findsOneWidget,
    );
  });

  testWidgets('Ctrl+Enter saves from inside the multi-line Wins field', (
    tester,
  ) async {
    await pump(tester);
    await tapKey(tester, 'day-review-button');
    await tester.enterText(
      find.byKey(const Key('review-wins')),
      'Line one\nLine two',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('review-wins')))
          .focusNode
          ?.hasFocus,
      isTrue,
    );
    await ctrlEnter(tester);
    expect(find.byKey(const Key('review-sheet')), findsNothing);
    expect((await plans.getDay(todayKey))!.wins, 'Line one\nLine two');
  });

  testWidgets('a second Ctrl+Enter while saving saves once', (tester) async {
    final counting = _CountingPlanning(db);
    await pump(tester, planning: counting);
    await tapKey(tester, 'day-review-button');
    await tester.enterText(find.byKey(const Key('review-wins')), 'Once');
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
    await settleApp(tester);
    expect(counting.reviews, 1);
    expect(find.byKey(const Key('review-sheet')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Undo of a carry leaves a task changed meanwhile as it is', (
    tester,
  ) async {
    for (final t in ['Open one', 'Open two']) {
      await tasks.create(
        title: t,
        environment: LifeEnvironment.work,
        myDayDate: todayKey,
      );
    }
    await pump(tester);
    await tapKey(tester, 'day-review-button');
    await tapKey(tester, 'review-carry');
    await tapKey(tester, 'review-save');
    // Taken off tomorrow's list before Undo.
    await tasks.setMyDay([(await byTitle('Open two')).id], null);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect((await byTitle('Open one')).myDayDate, todayKey);
    expect((await byTitle('Open two')).myDayDate, isNull);
  });

  testWidgets('limits: a counter near the limit, and the review focuses the '
      'field that is too long', (tester) async {
    await pump(tester);
    await tapKey(tester, 'day-plan-button');
    expect(find.text('10 / 200'), findsNothing);
    await tester.enterText(find.byKey(const Key('plan-intention')), 'x' * 170);
    await settleApp(tester);
    expect(find.text('170 / 200'), findsOneWidget);
    await tapKey(tester, 'plan-cancel');
    await tapKey(tester, 'planner-discard-confirm');

    await tapKey(tester, 'day-review-button');
    await tester.enterText(
      find.byKey(const Key('review-blockers')),
      'y' * (PlanningRepository.maxNote + 1),
    );
    await tester.tap(find.byKey(const Key('review-wins')));
    await tapKey(tester, 'review-save');
    expect(find.byKey(const Key('review-problem')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('review-blockers')))
          .focusNode
          ?.hasFocus,
      isTrue,
    );
    expect(await plans.getDay(todayKey), isNull);
  });

  testWidgets('opening a sheet closes the toast left behind it', (
    tester,
  ) async {
    await pump(tester);
    await tapKey(tester, 'day-plan-button');
    await tester.enterText(find.byKey(const Key('plan-intention')), 'Focus');
    await tapKey(tester, 'plan-save');
    expect(find.text('Plan saved for today.'), findsOneWidget);
    await tapKey(tester, 'day-review-button');
    expect(find.text('Plan saved for today.'), findsNothing);
  });

  testWidgets('adding a suggestion completed meanwhile says it was not added', (
    tester,
  ) async {
    final id = await tasks.create(
      title: 'Send the invoice',
      environment: LifeEnvironment.work,
      dueAt: DateTime(2026, 3, 29),
    );
    await pump(tester);
    await tapKey(tester, 'day-plan-button');
    // Completed elsewhere; pressed before the sheet has caught up.
    await tasks.toggleComplete(id);
    await tester.tap(find.byKey(ValueKey('plan-add-$id')));
    await settleApp(tester);
    expect((await byTitle('Send the invoice')).myDayDate, isNull);
    expect(find.textContaining('so it wasn’t added'), findsOneWidget);
    expect(find.textContaining('took it off'), findsNothing);
  });

  testWidgets('a pasted line break in the intention becomes a space', (
    tester,
  ) async {
    await pump(tester);
    await tapKey(tester, 'day-plan-button');
    await tester.enterText(
      find.byKey(const Key('plan-intention')),
      'First line\nsecond line',
    );
    final field = tester.widget<TextField>(
      find.byKey(const Key('plan-intention')),
    );
    expect(field.controller!.text, 'First line second line');
    await tapKey(tester, 'plan-save');
    expect((await plans.getDay(todayKey))!.intention, 'First line second line');
  });

  testWidgets('reopening Review keeps the carry’s Undo, which still works', (
    tester,
  ) async {
    for (final t in ['Open one', 'Open two']) {
      await tasks.create(
        title: t,
        environment: LifeEnvironment.work,
        myDayDate: todayKey,
      );
    }
    await pump(tester);
    await tapKey(tester, 'day-review-button');
    await tapKey(tester, 'review-carry');
    await tapKey(tester, 'review-save');
    expect(find.text('Undo'), findsOneWidget);
    // Back in to look at it again: the Undo stays behind the sheet.
    await tapKey(tester, 'day-review-button');
    expect(find.byKey(const Key('review-sheet')), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    await tapKey(tester, 'review-cancel');
    expect(find.byKey(const Key('review-sheet')), findsNothing);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect((await byTitle('Open one')).myDayDate, todayKey);
    expect((await byTitle('Open two')).myDayDate, todayKey);
  });

  group('not touched in two weeks', () {
    /// A task last changed on [touched] (update() stamps the real time, so
    /// it is written straight to the row).
    Future<String> untouched(
      String title,
      DateTime touched, {
      DateTime? dueAt,
    }) async {
      final id = await tasks.create(
        title: title,
        environment: LifeEnvironment.work,
        dueAt: dueAt,
      );
      await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(updatedAt: Value(touched)),
      );
      return id;
    }

    testWidgets('listed with when each was last changed; Add to today puts '
        'it on the list and it leaves the section', (tester) async {
      final old = await untouched('Renew the passport', DateTime(2026, 3, 9));
      final recent = await untouched('Tidy the desk', DateTime(2026, 3, 20));
      await pump(tester);
      await tapKey(tester, 'day-plan-button');

      final row = find.byKey(ValueKey('plan-neglected-$old'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('3 weeks ago')),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('plan-neglected-$recent')), findsNothing);
      // Nothing is changed by looking.
      expect((await byTitle('Renew the passport')).myDayDate, isNull);

      await tapKey(tester, 'plan-neglected-add-$old');
      expect((await byTitle('Renew the passport')).myDayDate, todayKey);
      expect(find.byKey(ValueKey('plan-picked-$old')), findsOneWidget);
      expect(find.byKey(ValueKey('plan-neglected-$old')), findsNothing);
      expect(find.byKey(const Key('plan-neglected-empty')), findsOneWidget);
      // The keyboard isn't lost with the row: it's on the intention.
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextField>()
            ?.key,
        const Key('plan-intention'),
      );
    });

    testWidgets('a task already suggested is not listed twice', (tester) async {
      final both = await untouched(
        'Send the overdue invoice',
        DateTime(2026, 2, 1),
        dueAt: DateTime(2026, 3, 20),
      );
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      expect(find.byKey(ValueKey('plan-suggestion-$both')), findsOneWidget);
      expect(find.byKey(ValueKey('plan-neglected-$both')), findsNothing);
      expect(find.byKey(const Key('plan-neglected-empty')), findsOneWidget);
    });

    testWidgets('a task due or starting later is not neglected yet', (
      tester,
    ) async {
      final later = await untouched(
        'Book the dentist',
        DateTime(2026, 1, 5),
        dueAt: DateTime(2026, 4, 7),
      );
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      expect(find.byKey(ValueKey('plan-neglected-$later')), findsNothing);
      expect(find.byKey(const Key('plan-neglected-empty')), findsOneWidget);
    });

    testWidgets('nothing neglected: a short empty state', (tester) async {
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      expect(find.byKey(const Key('plan-neglected-title')), findsOneWidget);
      expect(find.byKey(const Key('plan-neglected-empty')), findsOneWidget);
      expect(find.text('Nothing neglected'), findsOneWidget);
    });

    testWidgets('Open closes the sheet and shows the task; typed text is '
        'asked about first', (tester) async {
      final id = await untouched('Renew the passport', DateTime(2026, 3, 1));
      await pump(tester);
      await tapKey(tester, 'day-plan-button');
      await tester.enterText(
        find.byKey(const Key('plan-intention')),
        'Half a thought',
      );
      await tapKey(tester, 'plan-neglected-open-$id');
      expect(find.byKey(const Key('plan-discard')), findsOneWidget);
      await tapKey(tester, 'planner-keep-editing');
      expect(find.byKey(const Key('plan-sheet')), findsOneWidget);

      await tapKey(tester, 'plan-neglected-open-$id');
      await tapKey(tester, 'planner-discard-confirm');
      expect(find.byKey(const Key('plan-sheet')), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold).first),
      );
      expect(container.read(selectedTaskProvider), id);
      // Opening isn't a change.
      expect(
        (await byTitle('Renew the passport')).updatedAt,
        DateTime(2026, 3, 1),
      );
    });

    testWidgets('a list that cannot load says so, with Try again', (
      tester,
    ) async {
      await pump(tester, taskRepo: _BrokenNeglected(db));
      await tapKey(tester, 'day-plan-button');
      expect(find.byKey(const Key('plan-neglected-error')), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      // The rest of the sheet still works.
      expect(find.byKey(const Key('plan-picked-empty')), findsOneWidget);
    });

    testWidgets('fits the smallest window at 2x text: long names, more than '
        'are listed', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const extra = TaskRepository.neglectedLimit + 4;
      for (var i = 0; i < extra; i++) {
        await untouched(
          'Neglected task number $i with a long title that keeps on going '
          'well past the edge of the row',
          DateTime(2025, 10, 1 + i),
        );
      }
      await pump(tester, size: const Size(1100, 700));
      await tapKey(tester, 'day-plan-button');
      expect(tester.takeException(), isNull);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'plan-neglected-add-',
              ),
        ),
        findsNWidgets(TaskRepository.neglectedLimit),
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('plan-neglected-more')),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('plan-sheet')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('And 4 more not shown'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
  group('time blocks', () {
    late EventRepository events;
    setUp(() => events = EventRepository(db, ActivityRepository(db)));

    DateTime at(int h, [int m = 0]) => DateTime(2026, 3, 31, h, m);

    /// The app on My Day at [now] (today follows it), never the real time.
    Future<void> pumpAt(
      WidgetTester tester, {
      DateTime? now,
      Size size = const Size(1440, 900),
      AppSettings settings = const AppSettings(),
    }) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: size,
        settings: settings,
        location: '/my-day',
        overrides: [nowProvider.overrideWith((ref) => ref.watch(_now))],
      );
      if (now != null) {
        ProviderScope.containerOf(
          tester.element(find.byType(Scaffold).first),
        ).read(_now.notifier).set(now);
        await settleApp(tester);
      }
    }

    Future<String> planned(
      String title, {
      int? estimate,
      Priority priority = Priority.none,
      LifeEnvironment environment = LifeEnvironment.work,
      TaskStatus status = TaskStatus.todo,
    }) => tasks.create(
      title: title,
      environment: environment,
      estimatedMinutes: estimate,
      priority: priority,
      status: status,
      myDayDate: todayKey,
    );

    Future<List<Event>> saved() => db.select(db.events).get();

    Future<void> openFromBar(WidgetTester tester) =>
        tapKey(tester, 'day-time-blocks');

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await settleApp(tester);
    }

    testWidgets('Plan today offers it: the sheet opens for today’s list', (
      tester,
    ) async {
      final draft = await planned('Draft the timeline', estimate: 60);
      await pumpAt(tester);
      await tapKey(tester, 'day-plan-button');
      await tapKey(tester, 'plan-time-blocks');
      expect(find.byKey(const Key('blocks-sheet')), findsOneWidget);
      expect(find.byKey(ValueKey('blocks-block-$draft')), findsOneWidget);
      // Closing it goes back to the plan sheet.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      expect(find.byKey(const Key('blocks-sheet')), findsNothing);
      expect(find.byKey(const Key('plan-sheet')), findsOneWidget);
    });

    testWidgets('blocks in time order around an event; a task with no '
        'estimate gets 30 minutes, marked', (tester) async {
      final draft = await planned(
        'Draft the timeline',
        estimate: 90,
        priority: Priority.high,
      );
      final plants = await planned('Water the plants');
      await events.create(
        title: 'Standup',
        environment: LifeEnvironment.work,
        startAt: at(10, 30),
        endAt: at(11),
      );
      await pumpAt(tester);
      await openFromBar(tester);

      final a = find.byKey(ValueKey('blocks-block-$draft'));
      final b = find.byKey(ValueKey('blocks-block-$plants'));
      final standup = find.descendant(
        of: find.byKey(const Key('blocks-sheet')),
        matching: find.text('Standup'),
      );
      expect(a, findsOneWidget);
      expect(b, findsOneWidget);
      expect(standup, findsOneWidget);
      expect(tester.getTopLeft(a).dy, lessThan(tester.getTopLeft(standup).dy));
      expect(tester.getTopLeft(standup).dy, lessThan(tester.getTopLeft(b).dy));
      expect(find.text('9:00 AM – 10:30 AM'), findsOneWidget);
      expect(find.text('11:00 AM – 11:30 AM'), findsOneWidget);
      expect(find.byKey(ValueKey('blocks-default-$plants')), findsOneWidget);
      expect(find.text('30 min by default'), findsOneWidget);
      expect(find.byKey(ValueKey('blocks-default-$draft')), findsNothing);
      // Read out as one sentence.
      expect(
        find.bySemanticsLabel(
          RegExp(r'^9:00 AM to 10:30 AM, Draft the timeline'),
        ),
        findsOneWidget,
      );
      // Nothing is written until Add: only the event that was there.
      expect((await saved()).map((e) => e.title), ['Standup']);
    });

    testWidgets('unticking a block leaves it out; Enter adds the rest, with '
        'no reminder, and the keyboard goes back to the button', (
      tester,
    ) async {
      final draft = await planned('Draft the timeline', estimate: 60);
      final plants = await planned('Water the plants');
      await pumpAt(tester);
      // Opened from the keyboard.
      final button = find.descendant(
        of: find.byKey(const Key('day-time-blocks')),
        matching: find.byType(Text),
      );
      Focus.of(tester.element(button)).requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.byKey(const Key('blocks-sheet')), findsOneWidget);
      // The list has the keyboard first.
      expect(
        Focus.of(
          tester.element(find.byKey(ValueKey('blocks-tick-$draft'))),
        ).hasFocus,
        isTrue,
      );

      await tester.tap(find.byKey(ValueKey('blocks-tick-$plants')));
      await settleApp(tester);
      expect(find.text('Add 1 to calendar'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.enter);

      expect(find.byKey(const Key('blocks-sheet')), findsNothing);
      final rows = await saved();
      expect(rows, hasLength(1));
      final e = rows.single;
      expect(e.taskId, draft);
      expect(e.title, 'Draft the timeline');
      expect(e.startAt, at(9));
      expect(e.endAt, at(10));
      expect(e.reminderMinutesBefore, isNull);
      expect(e.allDay, isFalse);
      // On the calendar's own feed for the day.
      final day = (await tester.runAsync(
        () => events
            .watchRange(DateTime(2026, 3, 31), DateTime(2026, 4, 1))
            .first,
      ))!;
      expect(day.map((o) => o.event.id), [e.id]);
      expect(find.text('Added 1 time block to the calendar.'), findsOneWidget);
      expect(Focus.of(tester.element(button)).hasPrimaryFocus, isTrue);
    });

    testWidgets('Undo removes the added blocks for good: none is in the '
        'Archive', (tester) async {
      await planned('Draft the timeline', estimate: 60);
      await planned('Water the plants');
      await pumpAt(tester);
      await openFromBar(tester);
      await tapKey(tester, 'blocks-add');
      expect(await saved(), hasLength(2));
      expect(find.text('Added 2 time blocks to the calendar.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(await saved(), isEmpty);
      expect(await tester.runAsync(() => events.watchDeleted().first), isEmpty);
    });

    testWidgets('a task already blocked is not suggested again, and adding '
        'twice creates nothing more', (tester) async {
      final draft = await planned('Draft the timeline', estimate: 60);
      final plants = await planned('Water the plants');
      await events.create(
        title: 'Draft the timeline (by hand)',
        environment: LifeEnvironment.work,
        startAt: at(14),
        endAt: at(15),
        taskId: draft,
      );
      await pumpAt(tester);
      await openFromBar(tester);
      expect(find.byKey(ValueKey('blocks-block-$draft')), findsNothing);
      expect(find.byKey(ValueKey('blocks-block-$plants')), findsOneWidget);
      expect(
        tester.widget<Pill>(find.byKey(ValueKey('blocks-reason-$draft'))).label,
        'Already on the calendar',
      );
      // Enter twice in a row: one block.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect((await saved()).where((e) => e.taskId == plants), hasLength(1));

      // Open again: both are on the calendar; nothing to add.
      await openFromBar(tester);
      expect(
        find.text('Every task is on the calendar already'),
        findsOneWidget,
      );
      // Nothing could be added: Add isn't offered.
      expect(find.byKey(const Key('blocks-add')), findsNothing);
      await press(tester, LogicalKeyboardKey.enter);
      expect(await saved(), hasLength(2));
    });

    testWidgets('what could not be placed says why', (tester) async {
      final huge = await planned('Rewrite the whole site', estimate: 10 * 60);
      final fill = await planned(
        'Fill the day',
        estimate: 8 * 60,
        priority: Priority.low,
      );
      final extra = await planned(
        'One more call',
        estimate: 90,
        priority: Priority.none,
      );
      await pumpAt(tester);
      await openFromBar(tester);
      String reason(String id) =>
          tester.widget<Pill>(find.byKey(ValueKey('blocks-reason-$id'))).label;
      expect(reason(huge), 'Longer than any free gap today');
      expect(reason(extra), 'No room left today');
      expect(find.byKey(ValueKey('blocks-block-$fill')), findsOneWidget);
    });

    testWidgets('after the working hours: your workday is over', (
      tester,
    ) async {
      final idea = await planned('Late idea', estimate: 15);
      await pumpAt(tester, now: at(18, 30));
      await openFromBar(tester);
      expect(
        tester.widget<Pill>(find.byKey(ValueKey('blocks-reason-$idea'))).label,
        'Your workday is over',
      );
      expect(find.text('Your workday is over'), findsWidgets);
      // With nothing to add, Close has the keyboard.
      expect(find.text('Close'), findsOneWidget);
    });

    testWidgets('no planned tasks: pick today’s tasks first', (tester) async {
      await pumpAt(tester);
      await openFromBar(tester);
      expect(find.byKey(const Key('blocks-no-tasks')), findsOneWidget);
      expect(find.text('Pick today’s tasks first'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(const Key('blocks-sheet')), findsNothing);
    });

    testWidgets('Escape closes at once; after a tick changed it asks first', (
      tester,
    ) async {
      final draft = await planned('Draft the timeline', estimate: 60);
      await pumpAt(tester);
      await openFromBar(tester);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(const Key('blocks-sheet')), findsNothing);

      await openFromBar(tester);
      await tester.tap(find.byKey(ValueKey('blocks-tick-$draft')));
      await settleApp(tester);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(const Key('blocks-discard')), findsOneWidget);
      await tapKey(tester, 'blocks-keep');
      expect(find.byKey(const Key('blocks-sheet')), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      await tapKey(tester, 'blocks-discard-confirm');
      expect(find.byKey(const Key('blocks-sheet')), findsNothing);
      expect(await saved(), isEmpty);
    });

    testWidgets('working hours invalid in storage: 09:00 to 18:00', (
      tester,
    ) async {
      await planned('Draft the timeline', estimate: 30);
      await pumpAt(
        tester,
        now: at(7),
        settings: const AppSettings(
          workdayStartMinutes: 2000,
          workdayEndMinutes: 60,
        ),
      );
      await openFromBar(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('blocks-hours'))).data,
        '9:00 AM – 6:00 PM',
      );
      expect(find.text('9:00 AM – 9:30 AM'), findsOneWidget);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('fits 1100x700 at ${scale}x text with long names, many '
          'blocks, events and overlaps', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (var i = 0; i < 8; i++) {
          await planned(
            'Write up the website relaunch notes with Alex Doe and the '
            'whole team, part ${i + 1} of the long series',
            estimate: i.isEven ? 45 : null,
          );
        }
        await planned('Rewrite everything', estimate: 12 * 60);
        await events.create(
          title:
              'A very long planning meeting about the website relaunch '
              'with everyone involved',
          environment: LifeEnvironment.work,
          startAt: at(11),
          endAt: at(12),
        );
        await events.create(
          title: 'Lunch with Alex Doe',
          environment: LifeEnvironment.personal,
          startAt: at(11, 30),
          endAt: at(12, 30),
        );
        await events.create(
          title: 'Public holiday somewhere',
          environment: LifeEnvironment.personal,
          startAt: DateTime(2026, 3, 31),
          endAt: DateTime(2026, 4, 1),
          allDay: true,
        );
        await pumpAt(tester, size: const Size(1100, 700));
        expect(tester.takeException(), isNull);
        await openFromBar(tester);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('blocks-conflicts-title')), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const Key('blocks-conflicts-title')),
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('blocks-sheet')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(tester.takeException(), isNull);
      });
    }
    testWidgets('a task with yesterday’s block gets today’s, and the toast '
        'counts it', (tester) async {
      final carried = await planned(
        'Carried over from yesterday',
        estimate: 60,
      );
      final fresh = await planned('Water the plants');
      await events.create(
        title: 'Carried over from yesterday',
        environment: LifeEnvironment.work,
        startAt: DateTime(2026, 3, 30, 9),
        endAt: DateTime(2026, 3, 30, 10),
        taskId: carried,
      );
      await pumpAt(tester);
      await openFromBar(tester);
      expect(find.byKey(ValueKey('blocks-block-$carried')), findsOneWidget);
      await tapKey(tester, 'blocks-add');
      expect(find.text('Added 2 time blocks to the calendar.'), findsOneWidget);
      final today = (await saved()).where(
        (e) => e.startAt.isAfter(DateTime(2026, 3, 31)),
      );
      expect(today.map((e) => e.taskId), unorderedEquals([carried, fresh]));
    });

    testWidgets('in the Work view a Personal event is just “Busy”; the All '
        'view names it', (tester) async {
      await planned('Draft the timeline', estimate: 30);
      await events.create(
        title: 'Doctor appointment',
        environment: LifeEnvironment.personal,
        startAt: at(9),
        endAt: at(10),
      );
      await events.create(
        title: 'Standup',
        environment: LifeEnvironment.work,
        startAt: at(9, 30),
        endAt: at(10, 30),
      );
      await pumpAt(
        tester,
        settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
      );
      await openFromBar(tester);
      final sheet = find.byKey(const Key('blocks-sheet'));
      expect(
        find.descendant(of: sheet, matching: find.textContaining('Doctor')),
        findsNothing,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Busy')),
        findsOneWidget,
      );
      expect(find.text('Standup'), findsOneWidget);
      // The overlap note and the screen reader don't name it either.
      expect(
        find.text('“Busy” and “Standup” overlap 9:30 AM – 10:00 AM'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('Doctor')), findsNothing);
      expect(
        find.bySemanticsLabel(
          '9:00 AM to 10:00 AM, Busy, already on your '
          'calendar.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the All view shows the other side’s title', (tester) async {
      await planned('Draft the timeline', estimate: 30);
      await events.create(
        title: 'Doctor appointment',
        environment: LifeEnvironment.personal,
        startAt: at(9),
        endAt: at(10),
      );
      await pumpAt(tester);
      await openFromBar(tester);
      expect(find.text('Doctor appointment'), findsOneWidget);
    });

    testWidgets('everything on today’s list done: its own state, no Add', (
      tester,
    ) async {
      await planned('Done already', status: TaskStatus.completed);
      await pumpAt(tester);
      await openFromBar(tester);
      expect(find.byKey(const Key('blocks-all-done')), findsOneWidget);
      expect(find.text('Everything on today’s list is done.'), findsOneWidget);
      expect(find.text('Pick today’s tasks first'), findsNothing);
      expect(find.byKey(const Key('blocks-add')), findsNothing);
      expect(find.text('Close'), findsOneWidget);
    });

    testWidgets('a Waiting task gets no block: “Waiting on someone”', (
      tester,
    ) async {
      final waiting = await planned(
        'Hear back from Alex Doe',
        estimate: 60,
        status: TaskStatus.waiting,
      );
      final draft = await planned('Draft the timeline', estimate: 30);
      await pumpAt(tester);
      await openFromBar(tester);
      expect(find.byKey(ValueKey('blocks-block-$waiting')), findsNothing);
      expect(find.byKey(ValueKey('blocks-block-$draft')), findsOneWidget);
      expect(find.text('9:00 AM – 9:30 AM'), findsOneWidget);
      expect(
        tester
            .widget<Pill>(find.byKey(ValueKey('blocks-reason-$waiting')))
            .label,
        'Waiting on someone',
      );
    });

    testWidgets('only Waiting tasks: the sheet says so and offers no Add', (
      tester,
    ) async {
      await planned('Hear back from Alex Doe', status: TaskStatus.waiting);
      await pumpAt(tester);
      await openFromBar(tester);
      expect(
        find.text('Today’s tasks are all waiting on someone'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('blocks-add')), findsNothing);
    });
  });
}
