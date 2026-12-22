import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/planning_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// Watching the day fails: the plan row's error state.
class _BrokenPlanning extends PlanningRepository {
  _BrokenPlanning(super.db);

  @override
  Stream<DailyReview?> watchDay(String day) =>
      Stream.error(StateError('disk unavailable'));
}

void main() {
  late AppDatabase db;
  late Directory tmp;
  late TaskRepository tasks;
  late PlanningRepository plans;

  // A fixed day (the last of a month), never the real date.
  final today = DateTime(2026, 3, 31);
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
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    location: '/my-day',
    overrides: [
      todayProvider.overrideWithValue(today),
      if (planning != null)
        planningRepositoryProvider.overrideWithValue(planning),
    ],
  );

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
}
