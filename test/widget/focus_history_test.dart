import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/focus_totals.dart';
import 'package:personal_os/features/focus/application/focus_history.dart';
import 'package:personal_os/features/focus/presentation/focus_history_card.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FocusRepository focus;
  late TaskRepository tasks;
  late ProjectRepository projects;
  late DateTime clock;
  late DateTime day; // Monday 4 May 2026, until a test moves it

  setUp(() async {
    db = newTestDatabase();
    clock = DateTime(2026, 5, 4, 14);
    day = DateTime(2026, 5, 4);
    focus = FocusRepository(db, clock: () => clock);
    tasks = TaskRepository(db, ActivityRepository(db));
    projects = ProjectRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_focus_history_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 1400),
    AppSettings settings = const AppSettings(),
    List<Override> overrides = const [],
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    location: '/focus',
    settings: settings,
    overrides: [
      focusClockProvider.overrideWithValue(() => clock),
      todayProvider.overrideWith((ref) => day),
      ...overrides,
    ],
  );

  /// A finished session; the clock is left at 14:00 on the day.
  Future<void> session(
    DateTime start,
    int minutes, {
    String? taskId,
    LifeEnvironment env = LifeEnvironment.work,
  }) async {
    clock = start;
    final id = await focus.start(
      mode: FocusMode.stopwatch,
      taskId: taskId,
      env: env,
    );
    clock = start.add(Duration(minutes: minutes));
    await focus.stop(id);
    clock = DateTime(2026, 5, 4, 14);
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppShell)));

  String period(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('focus-history-period'))).data!;

  Finder inside(String key, String text) =>
      find.descendant(of: find.byKey(Key(key)), matching: find.text(text));

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pump();
    await tester.tap(find.byKey(Key(key)));
    await settleApp(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settleApp(tester);
  }

  bool enabled(WidgetTester tester, String key) {
    final w = tester.widget(find.byKey(Key(key)));
    return w is IconButton
        ? w.onPressed != null
        : (w as OutlinedButton).onPressed != null;
  }

  testWidgets('the week: total, split, tasks and projects; Day narrows it, '
      'also with D and W', (tester) async {
    final p = await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.work,
    );
    final t = await tasks.create(
      title: 'Write the FAQ',
      environment: LifeEnvironment.work,
      projectId: p,
    );
    await session(DateTime(2026, 5, 4, 9), 25, taskId: t);
    await session(DateTime(2026, 5, 3, 9), 50, env: LifeEnvironment.personal);
    // Weeks start on Sunday here: the 3rd is in this one.
    await open(tester, settings: const AppSettings(weekStart: 7));
    expect(period(tester), '3 – 9 May 2026');
    expect(inside('focus-history-total', '1h 15m'), findsOneWidget);
    expect(inside('focus-history-work', '25m'), findsOneWidget);
    expect(inside('focus-history-personal', '50m'), findsOneWidget);
    expect(inside('focus-history-tasks', 'Write the FAQ'), findsOneWidget);
    expect(inside('focus-history-tasks', 'No task'), findsOneWidget);
    expect(
      inside('focus-history-projects', 'Website relaunch'),
      findsOneWidget,
    );
    expect(inside('focus-history-projects', 'No project'), findsOneWidget);

    await tester.tap(inside('focus-history-span', 'DAY'));
    await settleApp(tester);
    expect(period(tester), 'Mon 4 May 2026');
    expect(inside('focus-history-total', '25m'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.keyW);
    expect(period(tester), '3 – 9 May 2026');
    await press(tester, LogicalKeyboardKey.keyD);
    expect(period(tester), 'Mon 4 May 2026');
  });

  testWidgets('the buttons page back, forward up to now, and home', (
    tester,
  ) async {
    await session(DateTime(2026, 4, 28, 9), 40);
    await open(tester);
    expect(find.text('No focus time this week'), findsOneWidget);
    expect(enabled(tester, 'focus-history-next'), isFalse);
    expect(enabled(tester, 'focus-history-now'), isFalse);

    await tap(tester, 'focus-history-previous');
    expect(period(tester), '27 Apr – 3 May 2026');
    expect(inside('focus-history-total', '40m'), findsOneWidget);
    await tap(tester, 'focus-history-previous');
    expect(period(tester), '20 – 26 Apr 2026');
    await tap(tester, 'focus-history-next');
    expect(period(tester), '27 Apr – 3 May 2026');
    await tap(tester, 'focus-history-now');
    expect(period(tester), '4 – 10 May 2026');
  });

  testWidgets('Page Up, Page Down and Home page it, and Space still pauses', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'focus-start');
    await press(tester, LogicalKeyboardKey.pageUp);
    expect(period(tester), '27 Apr – 3 May 2026');
    await press(tester, LogicalKeyboardKey.pageUp);
    expect(period(tester), '20 – 26 Apr 2026');
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(period(tester), '27 Apr – 3 May 2026');
    await press(tester, LogicalKeyboardKey.home);
    expect(period(tester), '4 – 10 May 2026');
    // Nothing comes after now.
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(period(tester), '4 – 10 May 2026');

    await press(tester, LogicalKeyboardKey.space);
    expect((await tester.runAsync(focus.running))!.paused, isTrue);
    // And after the buttons were clicked.
    await tap(tester, 'focus-history-previous');
    await press(tester, LogicalKeyboardKey.space);
    expect((await tester.runAsync(focus.running))!.paused, isFalse);
  });

  testWidgets('a button that switches itself off gives the keyboard back to '
      'the page', (tester) async {
    await open(tester);
    await tap(tester, 'focus-start');
    await press(tester, LogicalKeyboardKey.pageUp);
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(const Key('focus-history-next')),
          matching: find.byType(Icon),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    // Enter on Next reaches this week, where Next is off.
    await press(tester, LogicalKeyboardKey.enter);
    expect(period(tester), '4 – 10 May 2026');
    await press(tester, LogicalKeyboardKey.space);
    expect((await tester.runAsync(focus.running))!.paused, isTrue);
    await press(tester, LogicalKeyboardKey.pageUp);
    expect(period(tester), '27 Apr – 3 May 2026');
  });

  testWidgets('in the minutes field the keys belong to the field', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('CUSTOM'));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('focus-custom-minutes')));
    await settleApp(tester);
    for (final key in [
      LogicalKeyboardKey.pageUp,
      LogicalKeyboardKey.home,
      LogicalKeyboardKey.keyD,
    ]) {
      await press(tester, key);
      expect(period(tester), '4 – 10 May 2026');
    }
  });

  testWidgets('it follows the Work/Personal view: one side, no split', (
    tester,
  ) async {
    await session(DateTime(2026, 5, 4, 9), 25);
    await session(DateTime(2026, 5, 4, 10), 10, env: LifeEnvironment.personal);
    await open(tester);
    expect(inside('focus-history-total', '35m'), findsOneWidget);
    container(
      tester,
    ).read(environmentFilterProvider.notifier).set(EnvironmentFilter.personal);
    await settleApp(tester);
    expect(inside('focus-history-total', '10m'), findsOneWidget);
    expect(inside('focus-history-total', 'Focused · Personal'), findsOneWidget);
    expect(find.byKey(const Key('focus-history-work')), findsNothing);
    expect(find.byKey(const Key('focus-history-personal')), findsNothing);
  });

  testWidgets('at midnight it moves on with today; a past week stays', (
    tester,
  ) async {
    day = DateTime(2026, 5, 10); // Sunday
    await open(tester);
    expect(period(tester), '4 – 10 May 2026');
    day = DateTime(2026, 5, 11);
    container(tester).invalidate(todayProvider);
    await settleApp(tester);
    expect(period(tester), '11 – 17 May 2026');

    await press(tester, LogicalKeyboardKey.pageUp);
    expect(period(tester), '4 – 10 May 2026');
    day = DateTime(2026, 5, 18);
    container(tester).invalidate(todayProvider);
    await settleApp(tester);
    expect(period(tester), '4 – 10 May 2026');
  });

  testWidgets('the top six, then the others behind "N more"', (tester) async {
    for (var i = 1; i <= 9; i++) {
      final t = await tasks.create(
        title: 'Task $i',
        environment: LifeEnvironment.work,
      );
      await session(DateTime(2026, 5, 4, i), 10 + i, taskId: t);
    }
    await open(tester);
    expect(inside('focus-history-tasks', 'Task 9'), findsOneWidget);
    expect(inside('focus-history-tasks', 'Task 4'), findsOneWidget);
    expect(inside('focus-history-tasks', 'Task 3'), findsNothing);
    await tester.ensureVisible(find.text('3 more'));
    await tester.pump();
    await tester.tap(find.text('3 more'));
    await settleApp(tester);
    expect(inside('focus-history-tasks', 'Task 1'), findsOneWidget);
    await tester.ensureVisible(find.text('Show less'));
    await tester.pump();
    await tester.tap(find.text('Show less'));
    await settleApp(tester);
    expect(inside('focus-history-tasks', 'Task 1'), findsNothing);
  });

  testWidgets('deleted tasks: named as such in the archive, "No task" once '
      'gone for good', (tester) async {
    final t = await tasks.create(
      title: 'Old draft',
      environment: LifeEnvironment.work,
    );
    await session(DateTime(2026, 5, 4, 9), 25, taskId: t);
    await tasks.softDelete([t]);
    await open(tester);
    expect(inside('focus-history-tasks', '(deleted task)'), findsOneWidget);
    await tester.runAsync(() => tasks.purge([t]));
    await settleApp(tester);
    expect(inside('focus-history-tasks', 'No task'), findsOneWidget);
    expect(inside('focus-history-total', '25m'), findsOneWidget);
  });

  testWidgets('empty: this week, this day', (tester) async {
    await open(tester);
    expect(find.text('No focus time this week'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.keyD);
    expect(find.text('No focus time this day'), findsOneWidget);
  });

  testWidgets('an error says what failed; Try again loads it', (tester) async {
    var broken = true;
    await open(
      tester,
      overrides: [
        focusHistoryProvider.overrideWith(
          (ref) => broken
              ? Stream.error(StateError('the database is busy'))
              : Stream.value(
                  focusTotals([
                    FocusSlice(
                      startedAt: DateTime(2026, 5, 4, 9),
                      focused: const Duration(minutes: 25),
                      environment: LifeEnvironment.work,
                    ),
                  ]),
                ),
        ),
      ],
    );
    expect(find.text("Couldn't add up your focus time."), findsOneWidget);
    broken = false;
    final again = find.descendant(
      of: find.byKey(const Key('focus-history')),
      matching: find.text('Try again'),
    );
    await tester.ensureVisible(again);
    await tester.pump();
    await tester.tap(again);
    await settleApp(tester);
    expect(inside('focus-history-total', '25m'), findsOneWidget);
  });

  testWidgets('loading: a spinner under the period', (tester) async {
    // On its own: a spinner never settles, which opening the app waits for.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          initialSettingsProvider.overrideWithValue(const AppSettings()),
          todayProvider.overrideWith((ref) => day),
          focusHistoryProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          theme: AppTheme.build(
            dark: true,
            accent: AppPalette.blue,
            glassIntensity: 0.5,
            blurIntensity: 0.5,
          ),
          home: const Scaffold(body: FocusHistoryCard()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(period(tester), '4 – 10 May 2026');
    await tester.pumpWidget(const SizedBox());
  });

  group('smallest window (1100x700)', () {
    const small = Size(1100, 700);
    const long =
        'Prepare the quarterly planning workshop materials for the whole '
        'regional team, with the budget appendix and the speaker notes';

    Future<void> busyWeek() async {
      for (var i = 0; i < 9; i++) {
        final p = await projects.create(
          name: '$long $i',
          environment: LifeEnvironment.work,
        );
        final t = await tasks.create(
          title: '$long $i',
          environment: LifeEnvironment.work,
          projectId: p,
        );
        await session(DateTime(2026, 5, 4, i), 59, taskId: t);
      }
      await session(
        DateTime(2026, 5, 4, 10),
        110,
        env: LifeEnvironment.personal,
      );
    }

    testWidgets('a key scrolls the card into view, from under a long day', (
      tester,
    ) async {
      await busyWeek();
      await open(tester, size: small);
      // (Below the edge a finder leaves it out unless told not to.)
      final title = find.byKey(
        const Key('focus-history-period'),
        skipOffstage: false,
      );
      expect(tester.getRect(title).top, greaterThan(700));
      await press(tester, LogicalKeyboardKey.home);
      final r = tester.getRect(title);
      expect(r.top, greaterThan(0));
      expect(r.bottom, lessThan(700));
      expect(tester.takeException(), isNull);
    });

    testWidgets('paging by key from an empty week to a full one shows its '
        'figures, not only its first line', (tester) async {
      for (var i = 0; i < 5; i++) {
        final t = await tasks.create(
          title: 'Task $i',
          environment: LifeEnvironment.work,
        );
        await session(DateTime(2026, 4, 28, 9 + i), 30, taskId: t);
      }
      await open(tester, size: small);
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(inside('focus-history-total', '2h 30m'), findsOneWidget);
      final r = tester.getRect(find.byKey(const Key('focus-history')));
      expect(r.top, greaterThan(0));
      expect(r.bottom, lessThanOrEqualTo(700));
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('long names and many of them, text at ${scale}x: nothing '
          'overflows', (tester) async {
        await busyWeek();
        await open(tester, size: small);
        // Larger text only once a session runs: the timer's mode switch is
        // too wide for this window at 2x, which this doesn't look at.
        await tap(tester, 'focus-start');
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await settleApp(tester);
        await press(tester, LogicalKeyboardKey.home);
        expect(find.byKey(const Key('focus-history-total')), findsOneWidget);
        expect(tester.takeException(), isNull);
        final more = find.text('4 more').first;
        await tester.ensureVisible(more);
        await tester.pump();
        await tester.tap(more);
        await settleApp(tester);
        expect(tester.takeException(), isNull);
        await press(tester, LogicalKeyboardKey.pageUp);
        expect(find.text('No focus time this week'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
