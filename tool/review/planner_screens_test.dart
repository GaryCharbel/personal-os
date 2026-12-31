// Renders the planner (Plan today / Review day inside My Day) from the REAL
// widget tree to PNGs for visual review (layout, contrast, overflow). Not
// part of the test suite.
// Run:  flutter test tool/review/planner_screens_test.dart
// Output: build/review_frames/planner_*.png
//
// Uses an in-memory database with made-up tasks: no personal data.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/planning_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = 'build/review_frames';

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

Future<void> _seed(AppDatabase db) async {
  final tasks = TaskRepository(db, ActivityRepository(db));
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final key = dayKey(today);
  // On today's list.
  await tasks.create(
    title: 'Draft the website relaunch timeline',
    environment: LifeEnvironment.work,
    priority: Priority.high,
    estimatedMinutes: 90,
    myDayDate: key,
  );
  await tasks.create(
    title: 'Review the onboarding copy with Alex Doe',
    environment: LifeEnvironment.work,
    estimatedMinutes: 45,
    myDayDate: key,
  );
  await tasks.create(
    title: 'Book the dentist',
    environment: LifeEnvironment.personal,
    status: TaskStatus.completed,
    myDayDate: key,
  );
  await tasks.create(
    title: 'Water the plants',
    environment: LifeEnvironment.personal,
    status: TaskStatus.completed,
    myDayDate: key,
  );
  // Suggestions: overdue, due today, from an earlier day, high priority.
  await tasks.create(
    title:
        'Send the Northwind invoice for the October maintenance work and '
        'the extra support hours',
    environment: LifeEnvironment.work,
    priority: Priority.critical,
    dueAt: today.subtract(const Duration(days: 2)),
  );
  await tasks.create(
    title: 'Renew the domain for the sample site',
    environment: LifeEnvironment.work,
    dueAt: today.add(const Duration(hours: 17)),
    hasDueTime: true,
  );
  await tasks.create(
    title: 'Sort the receipts folder',
    environment: LifeEnvironment.personal,
    myDayDate: dayKey(today.subtract(const Duration(days: 1))),
  );
  for (final t in [
    'Prepare the quarterly numbers',
    'Fix the broken contact form',
    'Plan the team offsite agenda',
    'Call the insurance about the claim',
  ]) {
    await tasks.create(
      title: t,
      environment: LifeEnvironment.work,
      priority: Priority.high,
    );
  }
}

/// Open tasks nobody has changed for weeks: the plan sheet's "Not touched
/// in two weeks". [many] adds enough to pass the list's cap.
Future<void> _seedNeglected(AppDatabase db, {bool many = false}) async {
  final tasks = TaskRepository(db, ActivityRepository(db));
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  Future<void> untouched(
    String title,
    int daysAgo, {
    LifeEnvironment environment = LifeEnvironment.work,
    TaskStatus status = TaskStatus.todo,
    Priority priority = Priority.none,
    DateTime? dueAt,
  }) async {
    final id = await tasks.create(
      title: title,
      environment: environment,
      status: status,
      priority: priority,
      dueAt: dueAt,
    );
    // update() stamps the real time: the old time goes straight in.
    await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
      TasksCompanion(
        updatedAt: Value(today.subtract(Duration(days: daysAgo, hours: -9))),
      ),
    );
  }

  await untouched(
    'Write up the website relaunch retro notes with Alex Doe and the rest '
    'of the team before the next planning round',
    400,
    priority: Priority.medium,
  );
  await untouched('Return the borrowed projector', 90);
  await untouched(
    'Renew the gym membership',
    40,
    environment: LifeEnvironment.personal,
  );
  // Not due for weeks: not neglected, so never listed.
  await untouched(
    'Book the summer trip (due later, never listed)',
    40,
    environment: LifeEnvironment.personal,
    dueAt: today.add(const Duration(days: 20)),
  );
  // Exactly two weeks: listed. Thirteen days: not yet.
  await untouched('Sort the shared drive folders', 14);
  await untouched('Tidy the desk (13 days, never listed)', 13);
  await untouched(
    'Check the warranty on the old laptop',
    21,
    environment: LifeEnvironment.personal,
    status: TaskStatus.waiting,
  );
  await untouched('Update the sample site footer links', 15);
  if (many) {
    for (var i = 0; i < 24; i++) {
      await untouched(
        'Old idea number ${i + 1} for the website relaunch backlog',
        60 + i,
      );
    }
  }
}

/// Today's calendar for the time blocks sheet: a standup, lunch, two
/// calls that overlap, and an all-day event. [full] adds tasks that can't
/// all fit.
Future<void> _seedBlocks(AppDatabase db, {bool full = false}) async {
  final activity = ActivityRepository(db);
  final events = EventRepository(db, activity);
  final tasks = TaskRepository(db, activity);
  final now = DateTime.now();
  DateTime at(int h, [int m = 0]) =>
      DateTime(now.year, now.month, now.day, h, m);
  final key = dayKey(now);
  await events.create(
    title: 'Team standup',
    environment: LifeEnvironment.work,
    startAt: at(10, 30),
    endAt: at(11),
  );
  await events.create(
    title: 'Lunch with Alex Doe',
    environment: LifeEnvironment.personal,
    startAt: at(12, 30),
    endAt: at(13, 30),
  );
  await events.create(
    title: 'Website relaunch client call',
    environment: LifeEnvironment.work,
    startAt: at(15),
    endAt: at(16),
  );
  await events.create(
    title: 'Design review for the sample site',
    environment: LifeEnvironment.work,
    startAt: at(15, 30),
    endAt: at(16, 30),
  );
  await events.create(
    title: 'Website relaunch week',
    environment: LifeEnvironment.work,
    startAt: at(0),
    endAt: DateTime(now.year, now.month, now.day + 1),
    allDay: true,
  );
  await tasks.create(
    title: 'Call the printer about the flyers',
    environment: LifeEnvironment.work,
    myDayDate: key,
  );
  if (full) {
    await tasks.create(
      title:
          'Rewrite the whole pricing page for the website relaunch, with '
          'every plan and the comparison table',
      environment: LifeEnvironment.work,
      priority: Priority.critical,
      estimatedMinutes: 8 * 60,
      myDayDate: key,
    );
    for (final (t, m) in [
      ('Prepare the slides for the quarterly review', 120),
      ('Clean up the shared drive', 90),
      ('Answer the support inbox', 60),
      ('Plan the weekend trip', 45),
    ]) {
      await tasks.create(
        title: t,
        environment: LifeEnvironment.work,
        estimatedMinutes: m,
        myDayDate: key,
      );
    }
  }
}

/// Scrolls the open plan sheet so "Not touched in two weeks" is at the top.
Future<void> _toNeglected(WidgetTester tester) async {
  await Scrollable.ensureVisible(
    tester.element(find.byKey(const Key('plan-neglected-title'))),
  );
}

/// Watching the day never answers: the plan row's loading state.
class _SlowPlanning extends PlanningRepository {
  _SlowPlanning(super.db);

  @override
  Stream<DailyReview?> watchDay(String day) =>
      StreamController<DailyReview?>().stream;
}

/// Watching the day fails: the plan row's error state.
class _BrokenPlanning extends PlanningRepository {
  _BrokenPlanning(super.db);

  @override
  Stream<DailyReview?> watchDay(String day) =>
      Stream.error(StateError('disk unavailable'));
}

/// "Today", which a frame can move past midnight.
class _Day extends Notifier<DateTime> {
  @override
  DateTime build() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  void next() => state = DateTime(state.year, state.month, state.day + 1);
}

final _day = NotifierProvider<_Day, DateTime>(_Day.new);

typedef _Shot = Future<void> Function(String suffix);

/// Pumps the app on a seeded in-memory database at [size] in [theme], on
/// My Day; returns the frame taker, the database and a settle step.
Future<(_Shot, AppDatabase, Future<void> Function())> _open(
  WidgetTester tester,
  String name,
  Size size,
  AppThemeMode theme, {
  PlanningRepository Function(AppDatabase db)? planning,

  /// More made-up data, written before the app opens.
  Future<void> Function(AppDatabase db)? alsoSeed,

  /// The hour of today the app's clock shows (null: the real time).
  int? hour,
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
  await tester.runAsync(() async {
    await _seed(db);
    await alsoSeed?.call(db);
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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
          todayProvider.overrideWith((ref) => ref.watch(_day)),
          if (hour != null)
            nowProvider.overrideWith((ref) {
              final d = ref.watch(_day);
              return DateTime(d.year, d.month, d.day, hour);
            }),
          if (planning != null)
            planningRepositoryProvider.overrideWithValue(planning(db)),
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
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await ro.toImage(pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        p.join(outDir, 'planner_${name}_$suffix.png'),
      ).writeAsBytesSync(png!.buffer.asUint8List());
      image.dispose();
    });
  }

  await settle();
  GoRouter.of(tester.element(find.byType(AppShell))).go('/my-day');
  await settle();
  return (shot, db, settle);
}

const _longIntention =
    'Get the relaunch timeline to Alex Doe and clear every overdue '
    'invoice before the afternoon review meeting starts';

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

  for (final (name, size, theme) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    testWidgets('planner $name', (tester) async {
      final (shot, _, settle) = await _open(tester, name, size, theme);
      await shot('1_unplanned');

      await tester.tap(find.byKey(const Key('day-plan-button')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('plan-intention')),
        _longIntention,
      );
      await shot('2_plan_sheet');
      // Take one off: it stays, to put back.
      final remove = find.byWidgetPredicate(
        (w) =>
            w is IconButton &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('plan-remove-'),
      );
      await tester.tap(remove.last);
      await shot('3_plan_taken_off');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await shot('4_plan_discard');
      await tester.tap(find.text('Keep editing'));
      await settle();
      await tester.tap(find.byKey(const Key('plan-save')));
      await shot('5_planned');

      await tester.tap(find.byKey(const Key('day-review-button')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('review-wins')),
        'Timeline drafted and shared.\nInvoice sent.',
      );
      await tester.enterText(
        find.byKey(const Key('review-blockers')),
        'Two long calls ate the afternoon.',
      );
      await tester.tap(find.byKey(const Key('review-rating-4')));
      await tester.tap(find.byKey(const Key('review-carry')));
      await shot('6_review_sheet');
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, size, theme) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    testWidgets('planner neglected $name', (tester) async {
      final (shot, _, settle) = await _open(
        tester,
        name,
        size,
        theme,
        alsoSeed: _seedNeglected,
      );
      await tester.tap(find.byKey(const Key('day-plan-button')));
      await settle();
      await _toNeglected(tester);
      await shot('n1_neglected');
      expect(tester.takeException(), isNull);
      // Not due yet, or touched only 13 days ago: not neglected.
      expect(find.textContaining('Book the summer trip'), findsNothing);
      expect(find.textContaining('Tidy the desk'), findsNothing);
    });
  }

  // The working hours in Settings › General: as they start, the picker,
  // and an end picked before the start.
  for (final (name, size, theme) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    testWidgets('planner working hours $name', (tester) async {
      final (shot, _, settle) = await _open(tester, name, size, theme);
      GoRouter.of(tester.element(find.byType(AppShell))).go('/settings');
      await settle();
      final end = find.byKey(const Key('settings-workday-end'));
      await tester.ensureVisible(find.text('Planner'));
      await settle();
      await shot('w1_settings_hours');
      await tester.tap(end);
      await settle();
      await tester.tap(find.byTooltip('Switch to text input mode'));
      await settle();
      final fields = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), '7');
      await tester.enterText(fields.at(1), '30');
      await tester.tap(find.text('AM'));
      FocusManager.instance.primaryFocus?.unfocus();
      await shot('w2_picker');
      await tester.tap(find.text('OK'));
      await settle();
      await tester.ensureVisible(find.text('Planner'));
      await settle();
      await shot('w3_end_before_start');
      expect(tester.takeException(), isNull);
    });
  }

  // The time blocks sheet (from My Day) at 09:00: a normal day, after
  // adding the blocks, and opened again.
  for (final (name, size, theme) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    testWidgets('planner time blocks $name', (tester) async {
      final (shot, _, settle) = await _open(
        tester,
        name,
        size,
        theme,
        hour: 9,
        alsoSeed: _seedBlocks,
      );
      await tester.tap(find.byKey(const Key('day-time-blocks')));
      await settle();
      await shot('b1_blocks');
      await tester.tap(find.byKey(const Key('blocks-add')));
      await settle();
      await shot('b2_added');
      await tester.tap(find.byKey(const Key('day-time-blocks')));
      await settle();
      await shot('b3_reopened');
      expect(tester.takeException(), isNull);
    });

    testWidgets('planner time blocks full day $name', (tester) async {
      final (shot, _, settle) = await _open(
        tester,
        name,
        size,
        theme,
        hour: 9,
        alsoSeed: (db) => _seedBlocks(db, full: true),
      );
      await tester.tap(find.byKey(const Key('day-time-blocks')));
      await settle();
      await shot('b4_full_day');
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('blocks-left-out-title'))),
      );
      await shot('b5_full_day_not_placed');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('planner time blocks: 2x text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final (shot, _, settle) = await _open(
      tester,
      'dark_min_1100',
      const Size(1100, 700),
      AppThemeMode.dark,
      hour: 9,
      alsoSeed: _seedBlocks,
    );
    await shot('b6_my_day_2x');
    await tester.tap(find.byKey(const Key('day-time-blocks')));
    await settle();
    await shot('b7_blocks_2x');
    expect(tester.takeException(), isNull);
  });

  testWidgets('planner time blocks: the workday is over', (tester) async {
    final (shot, _, settle) = await _open(
      tester,
      'dark_min_1100',
      const Size(1100, 700),
      AppThemeMode.dark,
      hour: 19,
      alsoSeed: _seedBlocks,
    );
    await tester.tap(find.byKey(const Key('day-time-blocks')));
    await settle();
    await shot('b8_workday_over');
  });

  testWidgets('planner time blocks: from Plan today, light', (tester) async {
    final (shot, _, settle) = await _open(
      tester,
      'light_min_1100',
      const Size(1100, 700),
      AppThemeMode.light,
      hour: 9,
      alsoSeed: _seedBlocks,
    );
    await tester.tap(find.byKey(const Key('day-plan-button')));
    await settle();
    await shot('b9_plan_sheet_button');
  });

  const name = 'dark_min_1100';
  const size = Size(1100, 700);
  const theme = AppThemeMode.dark;

  testWidgets('planner neglected: 2x text, past the cap', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final (shot, _, settle) = await _open(
      tester,
      name,
      size,
      theme,
      alsoSeed: (db) => _seedNeglected(db, many: true),
    );
    await tester.tap(find.byKey(const Key('day-plan-button')));
    await settle();
    await _toNeglected(tester);
    await shot('n2_neglected_2x');
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const Key('plan-neglected-more'))),
    );
    await shot('n3_neglected_2x_end');
    expect(tester.takeException(), isNull);
  });

  testWidgets('planner neglected: nothing neglected', (tester) async {
    final (shot, _, settle) = await _open(tester, name, size, theme);
    await tester.tap(find.byKey(const Key('day-plan-button')));
    await settle();
    await _toNeglected(tester);
    await shot('n4_neglected_empty');
  });

  testWidgets('planner states: loading', (tester) async {
    final (shot, _, _) = await _open(
      tester,
      name,
      size,
      theme,
      planning: _SlowPlanning.new,
    );
    await shot('s1_loading');
  });

  testWidgets('planner states: error', (tester) async {
    final (shot, _, _) = await _open(
      tester,
      name,
      size,
      theme,
      planning: _BrokenPlanning.new,
    );
    await shot('s2_error');
  });

  testWidgets('planner states: intention too long', (tester) async {
    final (shot, _, settle) = await _open(tester, name, size, theme);
    await tester.tap(find.byKey(const Key('day-plan-button')));
    await settle();
    await tester.enterText(
      find.byKey(const Key('plan-intention')),
      List.filled(3, _longIntention).join(' '),
    );
    await tester.tap(find.byKey(const Key('plan-save')));
    await shot('s3_too_long');
  });

  testWidgets('planner states: everything done, rating by keyboard', (
    tester,
  ) async {
    final (shot, _, settle) = await _open(
      tester,
      name,
      size,
      theme,
      // Today's open ones finished: nothing to carry.
      alsoSeed: (db) async {
        final tasks = TaskRepository(db, ActivityRepository(db));
        final key = dayKey(DateTime.now());
        for (final t in await db.select(db.tasks).get()) {
          if (t.myDayDate == key && t.status != TaskStatus.completed) {
            await tasks.toggleComplete(t.id);
          }
        }
      },
    );
    await settle();
    await tester.tap(find.byKey(const Key('day-review-button')));
    await settle();
    await shot('s4_review_all_done');
    // From Blockers, Tab reaches the ratings: the keyboard outline on 3.
    await tester.tap(find.byKey(const Key('review-blockers')));
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await shot('s5_rating_focused');
  });

  testWidgets('planner states: reviewed, reopened', (tester) async {
    final (shot, _, settle) = await _open(tester, name, size, theme);
    await tester.tap(find.byKey(const Key('day-review-button')));
    await settle();
    await tester.enterText(find.byKey(const Key('review-wins')), 'Shipped');
    await tester.tap(find.byKey(const Key('review-rating-5')));
    await tester.tap(find.byKey(const Key('review-save')));
    await settle();
    await shot('s6_reviewed');
    await tester.tap(find.byKey(const Key('day-review-button')));
    await settle();
    // The test machine poses as a phone and draws a touch handle under the
    // cursor; the desktop app doesn't. Leave the field for the frame.
    FocusManager.instance.primaryFocus?.unfocus();
    await shot('s7_review_reopened');
  });

  testWidgets('planner states: a sheet left open past midnight', (
    tester,
  ) async {
    final (shot, _, settle) = await _open(tester, name, size, theme);
    await tester.tap(find.byKey(const Key('day-review-button')));
    await settle();
    ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    ).read(_day.notifier).next();
    await shot('s8_review_past_day');
  });
}
