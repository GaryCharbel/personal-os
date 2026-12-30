import 'dart:io';

import 'package:flutter/rendering.dart';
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
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/focus_totals.dart';
import 'package:personal_os/features/focus/application/focus_history.dart';
import 'package:personal_os/features/focus/presentation/focus_history_card.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// Deletes forever, the way the Archive does.
Future<void> forever(AppDatabase db, EntityType type, String id) =>
    ArchivePurgeRepository(
      db,
      AttachmentRepository(db, () async => Directory.systemTemp),
    ).purge(type, id);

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

  testWidgets('back to yesterday by day, then Week: it is this week, and '
      'moves on when the week ends', (tester) async {
    day = DateTime(2026, 5, 10); // Sunday
    await open(tester);
    await press(tester, LogicalKeyboardKey.keyD);
    await press(tester, LogicalKeyboardKey.pageUp);
    expect(period(tester), 'Sat 9 May 2026');
    await press(tester, LogicalKeyboardKey.keyW);
    expect(period(tester), '4 – 10 May 2026');
    day = DateTime(2026, 5, 11);
    container(tester).invalidate(todayProvider);
    await settleApp(tester);
    expect(period(tester), '11 – 17 May 2026');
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

  testWidgets('deleted tasks and projects keep a row and a name each, "No '
      'task" once gone for good; an Archived task is not deleted', (
    tester,
  ) async {
    Future<String> task(String title, int hour, {String? projectId}) async {
      final t = await tasks.create(
        title: title,
        environment: LifeEnvironment.work,
        projectId: projectId,
      );
      await session(DateTime(2026, 5, 4, hour), 25, taskId: t);
      return t;
    }

    final p = await projects.create(
      name: 'Spring fair',
      environment: LifeEnvironment.work,
    );
    final a = await task('Old draft', 9, projectId: p);
    final b = await task('Older draft', 10);
    await tasks.setStatus(await task('Filed away', 11), TaskStatus.archived);
    await tasks.softDelete([a, b]);
    await projects.softDelete(p);
    await open(tester);
    const list = 'focus-history-tasks';
    expect(inside(list, 'Old draft'), findsOneWidget);
    expect(inside(list, 'Older draft'), findsOneWidget);
    expect(inside(list, ' (deleted)'), findsNWidgets(2));
    expect(inside(list, 'Filed away'), findsOneWidget);
    expect(inside('focus-history-projects', 'Spring fair'), findsOneWidget);
    expect(inside('focus-history-projects', ' (deleted)'), findsOneWidget);
    await tester.runAsync(() => forever(db, EntityType.task, a));
    await settleApp(tester);
    expect(inside(list, 'Old draft'), findsNothing);
    expect(inside(list, ' (deleted)'), findsOneWidget);
    expect(inside(list, 'No task'), findsOneWidget);
    expect(inside('focus-history-total', '1h 15m'), findsOneWidget);
  });

  testWidgets('a cut-off name has a tooltip with all of it, read once', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final long = 'Prepare the planning workshop ' * 6;
    for (final (i, title) in [long.trim(), 'Short one'].indexed) {
      final t = await tasks.create(
        title: title,
        environment: LifeEnvironment.work,
      );
      await session(DateTime(2026, 5, 4, 9 + i), 25, taskId: t);
    }
    await open(tester);
    const list = 'focus-history-tasks';
    // (One: a name that fits needs none.)
    final tooltip = tester.widget<Tooltip>(
      find.descendant(
        of: find.byKey(const Key(list)),
        matching: find.byType(Tooltip),
      ),
    );
    expect(tooltip.message, long.trim());
    final node = tester.getSemantics(inside(list, long.trim()));
    expect(node.label, '${long.trim()}\n25m');
    expect(node.tooltip, isEmpty);
    handle.dispose();
  });

  testWidgets('a name with a line break shows its first line, and all of it '
      'in a tooltip', (tester) async {
    const title = 'Write the FAQ\nand the glossary';
    final t = await tasks.create(
      title: title,
      environment: LifeEnvironment.work,
    );
    await session(DateTime(2026, 5, 4, 9), 25, taskId: t);
    await open(tester);
    final tooltip = tester.widget<Tooltip>(
      find.descendant(
        of: find.byKey(const Key('focus-history-tasks')),
        matching: find.byType(Tooltip),
      ),
    );
    expect(tooltip.message, title);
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
                    const FocusSlice(
                      focused: Duration(minutes: 25),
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
      final top = tester.getRect(title).top;
      expect(top, greaterThan(700));
      // Already on this week: nothing changes, so nothing moves.
      for (final key in [
        LogicalKeyboardKey.home,
        LogicalKeyboardKey.pageDown,
        LogicalKeyboardKey.keyW,
      ]) {
        await press(tester, key);
        expect(tester.getRect(title).top, top);
      }
      await press(tester, LogicalKeyboardKey.keyD);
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

    testWidgets('a long deleted name is shortened, never its mark; both are '
        'read once', (tester) async {
      final handle = tester.ensureSemantics();
      final t = await tasks.create(
        title: long,
        environment: LifeEnvironment.work,
      );
      await session(DateTime(2026, 5, 4, 9), 25, taskId: t);
      await tasks.softDelete([t]);
      await open(tester, size: small);
      await press(tester, LogicalKeyboardKey.keyD);
      expect(tester.takeException(), isNull);
      const list = 'focus-history-tasks';
      final mark = inside(list, ' (deleted)');
      final markBox = tester.renderObject<RenderParagraph>(mark);
      expect(markBox.didExceedMaxLines, isFalse);
      expect(
        markBox.size.width,
        moreOrLessEquals(markBox.getMaxIntrinsicWidth(double.infinity)),
        reason: 'whole',
      );
      final name = tester.getRect(inside(list, long));
      expect(name.right, lessThanOrEqualTo(tester.getRect(mark).left));
      expect(
        tester.getRect(mark).right,
        lessThan(tester.getRect(inside(list, '25m')).left),
      );
      final node = tester.getSemantics(mark);
      expect(node.label, '$long\n (deleted)\n25m');
      expect(node.tooltip, isEmpty);
      handle.dispose();
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('long names and many of them, text at ${scale}x: nothing '
          'overflows', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await busyWeek();
        await open(tester, size: small);
        await press(tester, LogicalKeyboardKey.keyD);
        expect(find.byKey(const Key('focus-history-total')), findsOneWidget);
        expect(tester.takeException(), isNull);
        final more = find.text('4 more').first;
        await tester.ensureVisible(more);
        await tester.pump();
        await tester.tap(more);
        await settleApp(tester);
        expect(tester.takeException(), isNull);
        await press(tester, LogicalKeyboardKey.pageUp);
        expect(find.text('No focus time this day'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
