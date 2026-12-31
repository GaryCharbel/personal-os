import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/widgets/charts.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/focus_totals.dart';
import 'package:personal_os/features/analytics/application/analytics.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// A fixed Wednesday morning: nothing depends on the real date.
final _now = DateTime(2026, 3, 18, 10);
const _small = Size(1100, 700);

void main() {
  late AppDatabase db;
  late Directory tmp;
  late TaskRepository repo;

  setUp(() async {
    db = newTestDatabase();
    repo = TaskRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_analytics_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> finished(
    WidgetTester tester,
    DateTime at, {
    LifeEnvironment env = LifeEnvironment.work,
    String title = 'Finished task',
  }) => tester.runAsync(() async {
    final id = await repo.create(title: title, environment: env);
    await repo.update(
      id,
      TasksCompanion(
        status: const Value(TaskStatus.completed),
        completedAt: Value(at),
      ),
    );
  });

  Future<void> open(
    WidgetTester tester, {
    AppSettings settings = const AppSettings(),
    List<Override> overrides = const [],
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: _small,
    settings: settings,
    location: '/analytics',
    overrides: [nowProvider.overrideWithValue(_now), ...overrides],
  );

  String tile(WidgetTester tester, String key) => tester
      .widgetList<Text>(
        find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)),
      )
      .map((t) => t.data)
      .join(' | ');

  testWidgets('large system text at the smallest window: nothing clips', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await finished(tester, DateTime(2026, 3, 16, 9));
    await finished(tester, DateTime(2026, 3, 16, 10));
    await finished(tester, DateTime(2026, 3, 17, 9));
    await open(tester);
    expect(find.byKey(const Key('analytics-per-day-chart')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('counts the last 7 days, with a bar per day', (tester) async {
    await finished(tester, DateTime(2026, 3, 12, 9)); // first day of 7
    await finished(tester, DateTime(2026, 3, 16, 9));
    await finished(tester, DateTime(2026, 3, 16, 17));
    await finished(
      tester,
      DateTime(2026, 3, 16, 20),
      env: LifeEnvironment.personal,
    );
    await finished(tester, DateTime(2026, 3, 18, 8));
    // Outside the 7 days: not counted.
    await finished(tester, DateTime(2026, 3, 11, 23));
    await open(tester);

    expect(find.text('Analytics'), findsWidgets);
    expect(tile(tester, 'analytics-completed'), contains('5'));
    expect(tile(tester, 'analytics-completed'), contains('The last 7 days'));
    expect(tile(tester, 'analytics-average'), contains('0.7'));
    expect(tile(tester, 'analytics-best'), contains('3'));
    expect(tile(tester, 'analytics-best'), contains('Mon 16 Mar'));
    final chart = tester.widget<BarChart>(
      find.byKey(const Key('analytics-per-day-chart')),
    );
    expect(chart.bars.map((b) => b.value), [1, 0, 0, 0, 3, 0, 1]);
    expect(chart.bars.last.emphasis, isTrue);
    expect(
      chart.bars[4].tooltip,
      'Mon 16 Mar: 3 completed (2 Work, 1 Personal)',
    );
    expect(find.byKey(const Key('analytics-empty')), findsNothing);
    // The tiles and the chart fit the page body at the smallest window
    // without scrolling (the habit and project cards follow below).
    expect(
      tester.getRect(find.byKey(const Key('analytics-per-day'))).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const Key('analytics-body'))).bottom,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('switches period by click and by the keys 1, 2 and 3', (
    tester,
  ) async {
    await finished(tester, DateTime(2026, 3, 1, 9));
    await finished(tester, DateTime(2026, 1, 5, 9));
    await open(tester);
    expect(find.byKey(const Key('analytics-empty')), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('30 days'));
    await settleApp(tester);
    expect(tile(tester, 'analytics-completed'), contains('The last 30 days'));
    expect(
      tester
          .widget<BarChart>(find.byKey(const Key('analytics-per-day-chart')))
          .bars,
      hasLength(30),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await settleApp(tester);
    expect(tile(tester, 'analytics-completed'), contains('2'));
    // 11 whole weeks from Monday 29 Dec, plus Monday to Wednesday.
    expect(
      tester
          .widget<BarChart>(find.byKey(const Key('analytics-per-day-chart')))
          .bars,
      hasLength(80),
    );
    expect(tester.takeException(), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await settleApp(tester);
    expect(tile(tester, 'analytics-completed'), contains('The last 7 days'));
  });

  testWidgets('follows the Work/Personal view', (tester) async {
    await finished(tester, DateTime(2026, 3, 17, 9));
    await finished(
      tester,
      DateTime(2026, 3, 17, 19),
      env: LifeEnvironment.personal,
    );
    await open(
      tester,
      settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
    );
    expect(tile(tester, 'analytics-completed'), contains('1'));
    expect(find.text('Work only'), findsOneWidget);
    final chart = tester.widget<BarChart>(
      find.byKey(const Key('analytics-per-day-chart')),
    );
    // No split in a one-sided view.
    expect(chart.bars[5].tooltip, 'Tue 17 Mar: 1 completed');
  });

  testWidgets('empty: says so and leads to Tasks', (tester) async {
    await open(tester);
    expect(find.text('Nothing completed in the last 7 days'), findsOneWidget);
    expect(tile(tester, 'analytics-best'), contains('–'));
    expect(tile(tester, 'analytics-best'), contains('Nothing finished yet'));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('analytics-open-tasks')));
    await settleApp(tester);
    expect(find.byKey(const Key('analytics-per-day')), findsNothing);
    expect(find.text('Tasks'), findsWidgets);
  });

  testWidgets('a read error is explained, with Try again', (tester) async {
    await open(
      tester,
      overrides: [
        completedInPeriodProvider.overrideWith(
          (ref) => Stream<List<CompletedTask>>.error(
            StateError('database is locked'),
          ),
        ),
      ],
    );
    expect(find.byKey(const Key('analytics-error')), findsOneWidget);
    expect(find.text('Couldn’t count your finished tasks.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long history at the smallest window: no overflow', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (var d = 0; d < 84; d++) {
        for (var n = 0; n < (d * 7) % 13; n++) {
          final id = await repo.create(
            title:
                'A rather long task name that would never fit anywhere $d-$n',
            environment: n.isEven
                ? LifeEnvironment.work
                : LifeEnvironment.personal,
          );
          await repo.update(
            id,
            TasksCompanion(
              status: const Value(TaskStatus.completed),
              completedAt: Value(DateTime(2026, 3, 18 - d, 9, n)),
            ),
          );
        }
      }
    });
    await open(tester);
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
    ]) {
      await tester.sendKeyEvent(key);
      await settleApp(tester);
      expect(find.byKey(const Key('analytics-per-day-chart')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a wide window: wide bars and their labels lay out', (
    tester,
  ) async {
    await finished(tester, DateTime(2026, 3, 18, 8));
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1920, 1080),
      location: '/analytics',
      overrides: [nowProvider.overrideWithValue(_now)],
    );
    expect(find.byKey(const Key('analytics-per-day-chart')), findsOneWidget);
    expect(find.text('Wed'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+<its place among the sections> opens Analytics', (
    tester,
  ) async {
    // The digit follows the sidebar order, as the shell assigns it (Ctrl+8
    // on develop today, Ctrl+9 once Habits lands before it).
    final i = appSections
        .where((s) => s.group != SectionGroup.system)
        .toList()
        .indexWhere((s) => s.id == 'analytics');
    expect(i, isNonNegative);
    expect(i, lessThan(9));
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: _small,
      overrides: [nowProvider.overrideWithValue(_now)],
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(
      LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('analytics-per-day')), findsOneWidget);
  });

  String? tip(WidgetTester tester) {
    final f = find.descendant(
      of: find.byKey(const Key('bar-chart-tip')),
      matching: find.byType(Text),
    );
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
  }

  bool chartFocused() =>
      FocusManager.instance.primaryFocus?.debugLabel == 'BarChart';

  testWidgets('the chart is one tab stop; arrows, Home and End move by day', (
    tester,
  ) async {
    await finished(tester, DateTime(2026, 3, 12, 9));
    await finished(tester, DateTime(2026, 3, 16, 9));
    await open(tester);
    expect(tip(tester), isNull);
    for (var n = 0; n < 40 && !chartFocused(); n++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(chartFocused(), isTrue);
    // Starts on today, outlined and described.
    expect(tip(tester), 'Wed 18 Mar: 0 completed');
    expect(find.byKey(const Key('bar-chart-cursor')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(tip(tester), 'Mon 16 Mar: 1 completed (1 Work, 0 Personal)');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(tip(tester), 'Thu 12 Mar: 1 completed (1 Work, 0 Personal)');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // stays put
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(tip(tester), 'Fri 13 Mar: 0 completed');
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(tip(tester), 'Wed 18 Mar: 0 completed');

    // The period keys still work from the chart.
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await settleApp(tester);
    expect(tile(tester, 'analytics-completed'), contains('The last 30 days'));
    expect(chartFocused(), isTrue);
    expect(tip(tester), 'Wed 18 Mar: 0 completed');

    // One stop only: the next Tab leaves the chart, and the tip goes.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(chartFocused(), isFalse);
    expect(tip(tester), isNull);
    expect(find.byKey(const Key('bar-chart-cursor')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hovering a bar describes it above the bar, inside the chart', (
    tester,
  ) async {
    await finished(tester, DateTime(2026, 3, 18, 8));
    await finished(tester, DateTime(2026, 3, 18, 9));
    await open(tester);
    final chart = tester.getRect(
      find.byKey(const Key('analytics-per-day-chart')),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(Offset(chart.right - 4, chart.bottom - 40));
    await tester.pump();
    expect(tip(tester), 'Wed 18 Mar: 2 completed (2 Work, 0 Personal)');
    final tipRect = tester.getRect(find.byKey(const Key('bar-chart-tip')));
    expect(tipRect.right, lessThanOrEqualTo(chart.right + 0.5));
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(tip(tester), isNull);
  });

  /// Collects what the app announces to screen readers.
  List<String> listenToAnnouncements(WidgetTester tester) {
    final said = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (message) async {
        final m = message as Map<dynamic, dynamic>;
        if (m['type'] == 'announce') {
          said.add((m['data'] as Map<dynamic, dynamic>)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
    );
    return said;
  }

  testWidgets('arrow moves are announced to screen readers', (tester) async {
    await finished(tester, DateTime(2026, 3, 17, 9));
    await open(tester);
    final said = listenToAnnouncements(tester);
    for (var n = 0; n < 40 && !chartFocused(); n++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(chartFocused(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(said, ['Tue 17 Mar: 1 completed (1 Work, 0 Personal)']);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(said.last, 'Thu 12 Mar: 0 completed');
  });

  testWidgets('with the chart focused, the cursor carries on from a hover', (
    tester,
  ) async {
    await finished(tester, DateTime(2026, 3, 15, 9));
    await open(tester);
    for (var n = 0; n < 40 && !chartFocused(); n++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(chartFocused(), isTrue);
    expect(tip(tester), 'Wed 18 Mar: 0 completed');
    // Hover the fourth bar (Sun 15 Mar): the bars start after the axis
    // gutter, 28 px at this text size.
    final chart = tester.getRect(
      find.byKey(const Key('analytics-per-day-chart')),
    );
    final slot = (chart.width - 28) / 7;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(Offset(chart.left + 28 + slot * 3.5, chart.bottom - 40));
    await tester.pump();
    expect(tip(tester), 'Sun 15 Mar: 1 completed (1 Work, 0 Personal)');
    // Left goes to the day before the hovered one, not before today.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(tip(tester), 'Sat 14 Mar: 0 completed');
    expect(chartFocused(), isTrue);
  });

  group('time focused', () {
    late FocusRepository focus;
    late ProjectRepository projects;
    // The focus repository's own clock, moved by hand.
    var clock = _now;

    setUp(() {
      clock = _now;
      focus = FocusRepository(db, clock: () => clock);
      projects = ProjectRepository(db, ActivityRepository(db));
    });

    /// A finished focus session of [minutes] from [start].
    Future<void> session(
      WidgetTester tester,
      DateTime start,
      int minutes, {
      String? taskId,
      LifeEnvironment env = LifeEnvironment.work,
    }) => tester.runAsync(() async {
      clock = start;
      final id = await focus.start(
        mode: FocusMode.stopwatch,
        taskId: taskId,
        env: env,
      );
      clock = start.add(Duration(minutes: minutes));
      await focus.stop(id);
      clock = _now;
    });

    /// Two Work tasks (one in a project) and a Personal session without a
    /// task in the last 7 days, and an hour before them.
    Future<({String brief, String expenses})> seed(WidgetTester tester) async {
      final ids = await tester.runAsync(() async {
        final project = await projects.create(
          name: 'Website relaunch',
          environment: LifeEnvironment.work,
        );
        final brief = await repo.create(
          title: 'Website relaunch brief',
          environment: LifeEnvironment.work,
          projectId: project,
        );
        final expenses = await repo.create(
          title: 'Expense report',
          environment: LifeEnvironment.work,
        );
        return (brief: brief, expenses: expenses);
      });
      await session(tester, DateTime(2026, 3, 18, 9), 50, taskId: ids!.brief);
      await session(
        tester,
        DateTime(2026, 3, 16, 14),
        30,
        taskId: ids.expenses,
      );
      await session(
        tester,
        DateTime(2026, 3, 17, 20),
        25,
        env: LifeEnvironment.personal,
      );
      // Before the last 7 days, inside the last 30.
      await session(tester, DateTime(2026, 3, 10, 9), 60, taskId: ids.expenses);
      return ids;
    }

    Finder card() => find.byKey(const Key('analytics-focus'));

    /// Scrolls the page until the card's [key] (the card itself unless
    /// given) is in view.
    Future<void> reveal(
      WidgetTester tester, [
      String key = 'analytics-focus',
    ]) async {
      await tester.scrollUntilVisible(
        find.byKey(Key(key)),
        200,
        // (the page's own, not the lists inside its cards)
        scrollable: find
            .descendant(
              of: find.byKey(const Key('analytics-body')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pump();
    }

    Finder inside(String key, String text) =>
        find.descendant(of: find.byKey(Key(key)), matching: find.text(text));

    testWidgets('the total, its Work/Personal split, and time by task and '
        'by project', (tester) async {
      await seed(tester);
      await open(tester);
      await reveal(tester);
      expect(tile(tester, 'analytics-focus-total'), contains('1h 45m'));
      expect(tile(tester, 'analytics-focus-total'), contains('Focused'));
      expect(tile(tester, 'analytics-focus-work'), contains('1h 20m'));
      expect(tile(tester, 'analytics-focus-personal'), contains('25m'));
      await reveal(tester, 'analytics-focus-projects');
      // Most time first; time without a task or project grouped.
      expect(
        tile(tester, 'analytics-focus-tasks'),
        [
          'By task',
          'Website relaunch brief',
          '50m',
          'Expense report',
          '30m',
          'No task',
          '25m',
        ].join(' | '),
      );
      expect(
        tile(tester, 'analytics-focus-projects'),
        [
          'By project',
          'No project',
          '55m',
          'Website relaunch',
          '50m',
        ].join(' | '),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('follows the period switch and its keys', (tester) async {
      await seed(tester);
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await settleApp(tester);
      await reveal(tester);
      expect(tile(tester, 'analytics-focus-total'), contains('2h 45m'));
      expect(tile(tester, 'analytics-focus-work'), contains('2h 20m'));
      expect(inside('analytics-focus-tasks', '1h 30m'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await settleApp(tester);
      expect(tile(tester, 'analytics-focus-total'), contains('1h 45m'));
    });

    testWidgets('one side in view: its time only, without the split', (
      tester,
    ) async {
      await seed(tester);
      await open(
        tester,
        settings: const AppSettings(defaultEnvironment: EnvironmentFilter.work),
      );
      await reveal(tester);
      expect(tile(tester, 'analytics-focus-total'), contains('Focused · Work'));
      expect(tile(tester, 'analytics-focus-total'), contains('1h 20m'));
      // The other side's "0m" would be untrue.
      expect(find.byKey(const Key('analytics-focus-work')), findsNothing);
      expect(find.byKey(const Key('analytics-focus-personal')), findsNothing);
      await reveal(tester, 'analytics-focus-tasks');
      expect(inside('analytics-focus-tasks', 'No task'), findsNothing);
    });

    testWidgets('a deleted task keeps its time, marked deleted', (
      tester,
    ) async {
      final ids = await seed(tester);
      await tester.runAsync(() => repo.softDelete([ids.expenses]));
      await open(tester);
      await reveal(tester, 'analytics-focus-tasks');
      expect(inside('analytics-focus-tasks', 'Expense report'), findsOneWidget);
      expect(inside('analytics-focus-tasks', ' (deleted)'), findsOneWidget);
    });

    testWidgets('empty: says so for the period and leads to Focus', (
      tester,
    ) async {
      // Only outside the last 7 days.
      await session(tester, DateTime(2026, 3, 1, 9), 25);
      await open(tester);
      await reveal(tester);
      expect(find.byKey(const Key('analytics-focus-empty')), findsOneWidget);
      expect(find.text('No focus time in the last 7 days'), findsOneWidget);
      await tester.tap(find.byKey(const Key('analytics-open-focus')));
      await settleApp(tester);
      expect(card(), findsNothing);
      expect(find.byKey(const Key('focus-history')), findsOneWidget);
    });

    testWidgets('shows that it is loading', (tester) async {
      final never = StreamController<FocusTotals>();
      addTearDown(never.close);
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        size: const Size(1100, 1400),
        overrides: [
          nowProvider.overrideWithValue(_now),
          focusInPeriodProvider.overrideWith((ref) => never.stream),
        ],
      );
      GoRouter.of(tester.element(find.byType(AppShell))).go('/analytics');
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byKey(const Key('analytics-focus-loading')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a read error is explained, with Try again', (tester) async {
      await open(
        tester,
        overrides: [
          focusInPeriodProvider.overrideWith(
            (ref) =>
                Stream<FocusTotals>.error(StateError('database is locked')),
          ),
        ],
      );
      await reveal(tester);
      expect(find.byKey(const Key('analytics-focus-error')), findsOneWidget);
      expect(find.text('Couldn’t add up your focus time.'), findsOneWidget);
      expect(
        find.descendant(of: card(), matching: find.text('Try again')),
        findsOneWidget,
      );
      // The rest of the page still shows.
      expect(find.byKey(const Key('analytics-error')), findsNothing);
    });

    testWidgets('long names, many of them, at the smallest window with large '
        'text: nothing clips, and "more" works from the keyboard', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() async {
        for (var n = 0; n < 9; n++) {
          final project = await projects.create(
            name: 'A project with a name far too long to fit anywhere $n',
            environment: LifeEnvironment.work,
          );
          final task = await repo.create(
            title: 'A rather long task name that would never fit anywhere $n',
            environment: n.isEven
                ? LifeEnvironment.work
                : LifeEnvironment.personal,
            projectId: project,
          );
          clock = DateTime(2026, 3, 12 + n % 7, 8 + n);
          final id = await focus.start(
            mode: FocusMode.stopwatch,
            taskId: task,
            env: n.isEven ? LifeEnvironment.work : LifeEnvironment.personal,
          );
          clock = clock.add(Duration(minutes: 10 + 7 * n));
          await focus.stop(id);
        }
        clock = _now;
      });
      await open(tester);
      await reveal(tester, 'analytics-focus-projects');
      expect(tester.takeException(), isNull);
      expect(inside('analytics-focus-tasks', '3 more'), findsOneWidget);

      bool onMore() {
        final c = FocusManager.instance.primaryFocus?.context;
        return c != null &&
            find
                .descendant(
                  of: find.byKey(const Key('analytics-focus-tasks')),
                  matching: find.byWidget(c.widget),
                )
                .evaluate()
                .isNotEmpty;
      }

      for (var n = 0; n < 40 && !onMore(); n++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(onMore(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(inside('analytics-focus-tasks', 'Show less'), findsOneWidget);
      // The keyboard stays on the button.
      expect(onMore(), isTrue);
      await reveal(tester, 'analytics-focus-projects');
      expect(tester.takeException(), isNull);
    });
  });
}
