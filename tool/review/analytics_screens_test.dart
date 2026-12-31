// Renders the Analytics screen from the REAL widget tree to PNGs for visual
// review (layout, contrast, overflow). Not part of the test suite.
// Run:  flutter test tool/review/analytics_screens_test.dart
// Output: build/review_frames/analytics_*.png (another folder with
// --dart-define=REVIEW_OUT=<folder>)
//
// Uses an in-memory database with made-up tasks and a fixed date: no
// personal data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/focus_totals.dart';
import 'package:personal_os/features/analytics/application/analytics.dart';
import 'package:personal_os/features/analytics/application/breakdowns.dart';
import 'package:personal_os/features/habits/application/habits.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = String.fromEnvironment(
  'REVIEW_OUT',
  defaultValue: 'build/review_frames',
);

/// A fixed Wednesday morning, so the frames are the same on every run.
final _now = DateTime(2026, 3, 18, 10);

const _titles = [
  'Draft the quarterly plan',
  'Website relaunch: review the pricing page',
  'Reply to Alex Doe about the workshop',
  'Water the plants',
  'Renew the gym membership',
  'Clean up the shared drive',
];

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

/// About three months of finished tasks with a weekday rhythm, plus a few
/// open ones (which Analytics doesn't count).
Future<void> _seed(AppDatabase db) async {
  final tasks = TaskRepository(db, ActivityRepository(db));
  for (var d = 0; d < 84; d++) {
    final day = DateTime(_now.year, _now.month, _now.day - d);
    final weekend = day.weekday >= DateTime.saturday;
    final work = weekend ? 0 : (d * 5 + 3) % 6;
    final personal = weekend ? (d % 4) + 1 : d % 3;
    for (var n = 0; n < work + personal; n++) {
      final id = await tasks.create(
        title: _titles[(d + n) % _titles.length],
        environment: n < work ? LifeEnvironment.work : LifeEnvironment.personal,
      );
      await tasks.update(
        id,
        TasksCompanion(
          status: const Value(TaskStatus.completed),
          completedAt: Value(day.add(Duration(hours: 9 + n))),
        ),
      );
    }
  }
  await tasks.create(
    title: 'Still open: plan the team offsite',
    environment: LifeEnvironment.work,
  );
  await _seedHabitsAndProjects(db);
}

/// Made-up habits (one archived ten days ago, one added last week) ticked
/// in a steady rhythm, and active projects at different stages.
Future<void> _seedHabitsAndProjects(
  AppDatabase db, {
  bool long = false,
  bool withProjects = true,
}) async {
  final today = DateTime(_now.year, _now.month, _now.day);
  final habits = HabitRepository(db);
  String name(String s) =>
      long ? '$s, every single day without fail, whatever happens' : s;
  final habitSpecs = [
    ('Read 20 pages', HabitSchedule.daily, LifeEnvironment.personal, 9, 0),
    ('Morning walk', HabitSchedule.daily, LifeEnvironment.personal, 5, 0),
    ('Stretch', HabitSchedule.weekly, LifeEnvironment.personal, 3, 0),
    ('Practise guitar', HabitSchedule.custom, LifeEnvironment.personal, 4, 0),
    ('Drink water', HabitSchedule.daily, LifeEnvironment.personal, 7, 0),
    ('Inbox zero', HabitSchedule.daily, LifeEnvironment.work, 3, 0),
    ('Plan the week', HabitSchedule.weekly, LifeEnvironment.work, 8, 0),
    ('Journal', HabitSchedule.daily, LifeEnvironment.personal, 8, 10),
    ('Learn Spanish', HabitSchedule.daily, LifeEnvironment.personal, 6, -1),
  ];
  for (final (i, (title, schedule, env, rhythm, archivedAgo))
      in habitSpecs.indexed) {
    final id = await habits.create(
      name: name(title),
      environment: env,
      schedule: schedule,
      timesPerWeek: schedule == HabitSchedule.weekly ? 2 + i % 2 : 3,
      weekdayMask: schedule == HabitSchedule.custom ? 1 | 4 | 16 : 127,
      color: [
        0xFF4D8DFF,
        0xFF34C38F,
        0xFFF5A524,
        0xFFA78BFA,
        0xFF22D3EE,
        0xFFF472B6,
      ][i % 6],
    );
    // Done on the days the rhythm hits: [rhythm] out of every 10 (since
    // it was added).
    for (var d = 0; d < (archivedAgo < 0 ? 7 : 100); d++) {
      if ((d * 7 + i) % 10 < rhythm) {
        await habits.setDone(
          id,
          DateTime(today.year, today.month, today.day - d),
          true,
          today: today,
        );
      }
    }
    final added = archivedAgo < 0
        ? DateTime(today.year, today.month, today.day - 6)
        : DateTime(today.year - 1, today.month, today.day);
    await habits.update(
      id,
      HabitsCompanion(
        createdAt: Value(added),
        archivedAt: Value(
          archivedAgo > 0
              ? DateTime(today.year, today.month, today.day - archivedAgo, 20)
              : null,
        ),
      ),
    );
  }

  if (!withProjects) return;
  final projects = ProjectRepository(db, ActivityRepository(db));
  final tasks = TaskRepository(db, ActivityRepository(db));
  final projectSpecs = [
    ('Website relaunch', LifeEnvironment.work, 12, 8, 0xFF4D8DFF),
    ('Quarterly plan', LifeEnvironment.work, 3, 6, 0xFF34C38F),
    ('Workshop with Alex Doe', LifeEnvironment.work, 2, 2, 0xFFF5A524),
    ('Garden beds', LifeEnvironment.personal, 5, 1, 0xFF22D3EE),
    ('Kitchen repaint', LifeEnvironment.personal, 0, 4, 0xFFF472B6),
    ('Team offsite', LifeEnvironment.work, 1, 6, 0xFFA78BFA),
    ('Reading list', LifeEnvironment.personal, 8, 22, 0xFF34C38F),
    ('Photo archive', LifeEnvironment.personal, 0, 0, 0xFF4D8DFF),
  ];
  for (final (i, (title, env, done, open, color)) in projectSpecs.indexed) {
    final id = await projects.create(
      name: name(title),
      environment: env,
      color: color,
    );
    for (var n = 0; n < done + open; n++) {
      final t = await tasks.create(
        title: '${_titles[n % _titles.length]} ($title)',
        environment: env,
        projectId: id,
      );
      if (n < done) {
        await tasks.update(
          t,
          TasksCompanion(
            status: const Value(TaskStatus.completed),
            // Spread over the last ten weeks.
            completedAt: Value(
              DateTime(_now.year, _now.month, _now.day - (n * 9 + i) % 70, 15),
            ),
          ),
        );
      }
    }
  }
  await projects.create(
    name: 'Someday: a boat',
    environment: LifeEnvironment.personal,
    status: ProjectStatus.planning,
  );
}

/// Habits only: the Projects card is empty.
Future<void> _seedHabitsOnly(AppDatabase db) =>
    _seedHabitsAndProjects(db, withProjects: false);

/// Habits and projects with very long names, nothing else.
Future<void> _seedLong(AppDatabase db) =>
    _seedHabitsAndProjects(db, long: true);

/// The usual page, and focus sessions on made-up tasks over the last few
/// weeks: eight tasks in the last 7 days (so "N more" shows), one without
/// a task, one deleted, and one session crossing midnight.
Future<void> _seedFocus(AppDatabase db) async {
  await _seed(db);
  final projects = {
    for (final p in await db.select(db.projects).get()) p.name: p.id,
  };
  final tasks = TaskRepository(db, ActivityRepository(db));
  var clock = _now;
  final focus = FocusRepository(db, clock: () => clock);
  final today = DateTime(_now.year, _now.month, _now.day);
  final specs = [
    // (task, project, side, days ago, start hour, minutes)
    (
      'Draft the pricing page copy',
      'Website relaunch',
      LifeEnvironment.work,
      0,
      8,
      95,
    ),
    (
      'Draft the pricing page copy',
      'Website relaunch',
      LifeEnvironment.work,
      2,
      9,
      50,
    ),
    (
      'Quarterly plan: first outline',
      'Quarterly plan',
      LifeEnvironment.work,
      1,
      10,
      75,
    ),
    (
      'Prepare the workshop slides for Alex Doe',
      'Workshop with Alex Doe',
      LifeEnvironment.work,
      3,
      14,
      60,
    ),
    (null, null, LifeEnvironment.work, 4, 11, 25),
    (
      'Plan the raised beds',
      'Garden beds',
      LifeEnvironment.personal,
      5,
      18,
      40,
    ),
    ('Read two chapters', 'Reading list', LifeEnvironment.personal, 1, 23, 70),
    ('Clean up the shared drive', null, LifeEnvironment.work, 6, 15, 20),
    ('Renew the gym membership', null, LifeEnvironment.personal, 2, 19, 15),
    (
      'Sort the photo archive',
      'Photo archive',
      LifeEnvironment.personal,
      3,
      20,
      30,
    ),
    // Further back: the 30 days and 12 weeks only.
    (
      'Quarterly plan: first outline',
      'Quarterly plan',
      LifeEnvironment.work,
      12,
      9,
      120,
    ),
    (
      'Plan the raised beds',
      'Garden beds',
      LifeEnvironment.personal,
      20,
      10,
      45,
    ),
    (
      'Draft the pricing page copy',
      'Website relaunch',
      LifeEnvironment.work,
      40,
      9,
      90,
    ),
  ];
  final ids = <String, String>{};
  for (final (title, project, env, ago, hour, minutes) in specs) {
    String? taskId;
    if (title != null) {
      taskId = ids[title] ??= await tasks.create(
        title: title,
        environment: env,
        projectId: project == null ? null : projects[project],
      );
    }
    clock = DateTime(today.year, today.month, today.day - ago, hour);
    final id = await focus.start(
      mode: FocusMode.stopwatch,
      taskId: taskId,
      env: env,
    );
    clock = clock.add(Duration(minutes: minutes));
    await focus.stop(id);
  }
  // Deleted, still in the Archive: its time is marked so.
  await tasks.softDelete([ids['Renew the gym membership']!]);
}

/// One task finished today, nothing else.
Future<void> _seedOne(AppDatabase db) async {
  final tasks = TaskRepository(db, ActivityRepository(db));
  final id = await tasks.create(
    title: _titles.first,
    environment: LifeEnvironment.work,
  );
  await tasks.update(
    id,
    TasksCompanion(
      status: const Value(TaskStatus.completed),
      completedAt: Value(_now.subtract(const Duration(hours: 1))),
    ),
  );
}

/// One very busy day (24 tasks) among empty ones.
Future<void> _seedSpike(AppDatabase db) async {
  final tasks = TaskRepository(db, ActivityRepository(db));
  final day = DateTime(_now.year, _now.month, _now.day - 9);
  for (var n = 0; n < 24; n++) {
    final id = await tasks.create(
      title: _titles[n % _titles.length],
      environment: n.isEven ? LifeEnvironment.work : LifeEnvironment.personal,
    );
    await tasks.update(
      id,
      TasksCompanion(
        status: const Value(TaskStatus.completed),
        completedAt: Value(day.add(Duration(hours: 8, minutes: n * 10))),
      ),
    );
  }
}

Future<void> main() async {
  var root = Directory(p.dirname(p.dirname(Platform.resolvedExecutable)));
  while (!Directory(
        p.join(root.path, 'bin', 'cache', 'artifacts'),
      ).existsSync() &&
      root.parent.path != root.path) {
    root = root.parent;
  }

  setUpAll(() async {
    await _loadFont('Inter', [
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold'])
        'assets/fonts/Inter-$w.ttf',
    ]);
    await _loadFont('MaterialIcons', [
      p.join(
        root.path,
        'bin',
        'cache',
        'artifacts',
        'material_fonts',
        'materialicons-regular.otf',
      ),
    ]);
    Directory(outDir).createSync(recursive: true);
  });

  /// Pumps the app on the Analytics page, runs [steps], fails on any
  /// exception. [shot] saves the frame as analytics_<combo>_<suffix>.png.
  Future<void> scene(
    WidgetTester tester, {
    required String combo,
    required Size size,
    required AppThemeMode theme,
    Future<void> Function(AppDatabase db)? seed,
    List<Override> overrides = const [],
    double textScale = 1,
    required Future<void> Function(Future<void> Function(String) shot) steps,
  }) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase.memory());
    final tmp = Directory.systemTemp.createTempSync('pos_review');
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      await db.close();
      tmp.deleteSync(recursive: true);
    });
    if (seed != null) await tester.runAsync(() => seed(db));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final bootstrap = await tester.runAsync(() => BootstrapConfig.load(tmp));
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            initialSettingsProvider.overrideWithValue(
              AppSettings(themeMode: theme),
            ),
            bootstrapConfigProvider.overrideWithValue(bootstrap!),
            appDataDirProvider.overrideWithValue(() async => tmp),
            nowProvider.overrideWithValue(_now),
            ...overrides,
          ],
          child: const PersonalOsApp(),
        ),
      ),
    );

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> shot(String suffix) async {
      await settle();
      await tester.runAsync(() async {
        final ro =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await ro.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          p.join(outDir, 'analytics_${combo}_$suffix.png'),
        ).writeAsBytesSync(png!.buffer.asUint8List());
        image.dispose();
      });
    }

    await settle();
    GoRouter.of(tester.element(find.byType(AppShell))).go('/analytics');
    await settle();
    await steps(shot);
    expect(tester.takeException(), isNull);
  }

  for (final (combo, size, theme) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('dark_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    testWidgets('analytics $combo: data, hover, keyboard, views', (
      tester,
    ) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seed,
        steps: (shot) async {
          // Hovering a bar shows its day and the Work/Personal split.
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          final chart = tester.getRect(
            find.byKey(const Key('analytics-per-day-chart')),
          );
          // The busiest day in the 7 (Friday, the third bar from the left).
          await mouse.moveTo(
            Offset(
              chart.left + 32 + (chart.width - 32) * 1.5 / 7,
              chart.bottom - 40,
            ),
          );
          await tester.pump();
          await shot('01_7days_hover');
          await mouse.moveTo(Offset.zero);
          await tester.pump();
          await mouse.removePointer();
          // The keyboard cursor: Tab to the chart, two days back.
          for (
            var n = 0;
            n < 40 &&
                FocusManager.instance.primaryFocus?.debugLabel != 'BarChart';
            n++
          ) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await shot('02_7days_keyboard');
          await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
          await shot('03_12weeks_keyboard');
          // (Still on the chart: the period keys work from there.)
          await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
          await tester.tap(find.text('PERSONAL').first);
          await shot('04_30days_personal');
        },
      );
    });

    Future<void> toCards(WidgetTester tester) async {
      final scrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const Key('analytics-body')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // (the list learns its full length as it builds: jump until it stays)
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      }
      await tester.pump();
    }

    testWidgets('analytics $combo: habits and projects', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seed,
        steps: (shot) async {
          await shot('10_page_7days');
          await toCards(tester);
          await shot('11_cards_7days');
          await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
          await toCards(tester);
          await shot('12_cards_30days');
          await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
          await toCards(tester);
          await shot('13_cards_12weeks');
          // The keyboard cursor on the habits list, one row down.
          for (
            var n = 0;
            n < 60 &&
                FocusManager.instance.primaryFocus?.debugLabel != 'MeterList';
            n++
          ) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await toCards(tester);
          await shot('14_cards_keyboard');
          await tester.tap(find.text('WORK').first);
          await toCards(tester);
          await shot('15_cards_work');
        },
      );
    });

    testWidgets('analytics $combo: cards, empty', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        steps: (shot) async {
          await toCards(tester);
          await shot('16_cards_empty');
        },
      );
    });

    testWidgets('analytics $combo: cards, long names, large text', (
      tester,
    ) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seedLong,
        textScale: 1.5,
        steps: (shot) async {
          await toCards(tester);
          await shot('17_cards_long_large_text');
        },
      );
    });

    testWidgets('analytics $combo: cards loading', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seed,
        overrides: [
          analyticsHabitsProvider.overrideWith((ref) => const AsyncLoading()),
          analyticsProjectsProvider.overrideWith((ref) => const AsyncLoading()),
          focusInPeriodProvider.overrideWith(
            (ref) => Stream<FocusTotals>.multi((_) {}),
          ),
        ],
        steps: (shot) async {
          await toCards(tester);
          await shot('18_cards_loading');
        },
      );
    });

    testWidgets('analytics $combo: a card error', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seed,
        overrides: [
          habitDoneDaysProvider.overrideWith(
            (ref) => Stream<Map<String, Set<String>>>.error(
              StateError('database is locked'),
            ),
          ),
          focusInPeriodProvider.overrideWith(
            (ref) =>
                Stream<FocusTotals>.error(StateError('database is locked')),
          ),
        ],
        steps: (shot) async {
          await toCards(tester);
          await shot('19_cards_error');
        },
      );
    });

    testWidgets('analytics $combo: time focused', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seedFocus,
        steps: (shot) async {
          await toCards(tester);
          await shot('21_focus_7days');
          await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
          await toCards(tester);
          await shot('22_focus_30days');
          await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
          await tester.tap(find.text('WORK').first);
          await toCards(tester);
          await shot('23_focus_work');
        },
      );
    });

    testWidgets('analytics $combo: time focused, large text', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seedFocus,
        textScale: 2,
        steps: (shot) async {
          await toCards(tester);
          await shot('24_focus_2x_text');
        },
      );
    });

    testWidgets('analytics $combo: Personal, one card empty', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seedHabitsOnly,
        steps: (shot) async {
          await tester.tap(find.text('PERSONAL').first);
          await toCards(tester);
          await shot('20_personal_one_empty');
        },
      );
    });

    testWidgets('analytics $combo: one task', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seedOne,
        steps: (shot) => shot('05_one_task'),
      );
    });

    testWidgets('analytics $combo: one tall bar', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seedSpike,
        steps: (shot) async {
          await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
          await shot('06_spike_30days');
        },
      );
    });

    testWidgets('analytics $combo: empty', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        steps: (shot) => shot('07_empty'),
      );
    });

    testWidgets('analytics $combo: error', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        overrides: [
          completedInPeriodProvider.overrideWith(
            (ref) => Stream<List<CompletedTask>>.error(
              StateError('database is locked'),
            ),
          ),
        ],
        steps: (shot) => shot('08_error'),
      );
    });

    testWidgets('analytics $combo: large text', (tester) async {
      await scene(
        tester,
        combo: combo,
        size: size,
        theme: theme,
        seed: _seed,
        textScale: 1.5,
        steps: (shot) => shot('09_large_text'),
      );
    });
  }
}
