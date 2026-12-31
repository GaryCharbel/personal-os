// Renders the Focus page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/focus_screens_test.dart
// Output: build/review_frames/focus_<theme>_<size>_<frame>.png
//
// Uses an in-memory database with made-up tasks and sessions on one fixed
// day (4 May 2026, also the side panel's), on an injected clock: no
// personal data, and the same figures in every frame.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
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
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/focus/application/focus.dart';
import 'package:personal_os/features/focus/application/focus_history.dart';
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

final _day = DateTime(2026, 5, 4);
DateTime _at(int h, [int m = 0, int s = 0]) =>
    _day.add(Duration(hours: h, minutes: m, seconds: s));

const _longWord =
    'Antidisestablishmentarianismpneumonoultramicroscopicsilicovolcano'
    'coniosisreport';

/// What a run shows.
enum _Scene {
  main,
  empty,
  edge,
  recovery,

  /// The recovery dialog with the largest text.
  recoveryLargeText,
  sleep,
  loading,
  error,
  history,

  /// A Pomodoro length chosen in Settings, and the setting itself.
  pomodoro,

  /// The timer in the top bar, seen from Tasks: running, paused, and past
  /// the end of its block.
  chip,

  /// The timer in the top bar with the largest text.
  chipLargeText,
}

/// The test's world: database, clock, repositories.
class _World {
  _World(this.db) {
    tasks = TaskRepository(db, ActivityRepository(db));
    projects = ProjectRepository(db, ActivityRepository(db));
    focus = FocusRepository(db, clock: () => clock);
  }
  final AppDatabase db;
  late final TaskRepository tasks;
  late final ProjectRepository projects;
  late final FocusRepository focus;
  DateTime clock = _at(8);

  /// The project most of the sample work is in (see [seedDay]).
  late String site;

  Future<String> task(String title, LifeEnvironment env, {String? project}) =>
      tasks.create(title: title, environment: env, projectId: project);

  Future<String> session(
    DateTime start,
    FocusMode mode,
    int minutes, {
    String? taskId,
    LifeEnvironment env = LifeEnvironment.work,
    int interruptions = 0,
  }) async {
    clock = start;
    final id = await focus.start(
      mode: mode,
      plannedMinutes: mode == FocusMode.custom ? 50 : 25,
      taskId: taskId,
      env: env,
    );
    for (var i = 0; i < interruptions; i++) {
      await focus.addInterruption(id);
    }
    clock = clock.add(Duration(minutes: minutes));
    await focus.stop(id);
    return id;
  }

  /// A believable morning; [deletedTask] adds a session whose task is
  /// then deleted.
  Future<String> seedDay({bool deletedTask = false}) async {
    site = await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.work,
    );
    final launch = await task(
      'Website relaunch: write the new pricing page copy and FAQ',
      LifeEnvironment.work,
      project: site,
    );
    final review = await task(
      'Review the onboarding survey results',
      LifeEnvironment.work,
      project: site,
    );
    final reading = await task(
      'Read two chapters of the novel',
      LifeEnvironment.personal,
    );
    await session(_at(8, 30), FocusMode.pomodoro, 25, taskId: launch);
    await session(
      _at(9),
      FocusMode.pomodoro,
      25,
      taskId: launch,
      interruptions: 2,
    );
    await session(_at(9, 40), FocusMode.custom, 50, taskId: review);
    await session(_at(11), FocusMode.stopwatch, 18, interruptions: 1);
    await session(
      _at(12, 30),
      FocusMode.pomodoro,
      25,
      taskId: reading,
      env: LifeEnvironment.personal,
    );
    if (deletedTask) {
      final gone = await task(
        'Old draft of the newsletter',
        LifeEnvironment.work,
      );
      await session(_at(13), FocusMode.pomodoro, 25, taskId: gone);
      await tasks.softDelete([gone]);
    }
    clock = _at(14);
    return launch;
  }

  /// The week before (27 April to 3 May): more tasks than the history
  /// lists at first, in and out of projects, one of them very long. After
  /// [seedDay].
  Future<void> seedLastWeek() async {
    const work = LifeEnvironment.work, personal = LifeEnvironment.personal;
    final event = await projects.create(
      name: 'Autumn customer event',
      environment: work,
    );
    final home = await projects.create(
      name: 'Kitchen makeover',
      environment: personal,
    );
    final plan = <(String, String?, LifeEnvironment, List<int>)>[
      ('Draft the new home page', site, work, [50, 50, 45]),
      ('Collect feedback on the prototype', site, work, [50, 25]),
      ('Choose a venue and book the caterer', event, work, [50, 40]),
      (_longWord, event, work, [35]),
      ('Answer the partner questions', null, work, [25]),
      ('Compare tile samples', home, personal, [25, 20]),
      ('Practise the guitar piece', null, personal, [30, 30]),
      ('Sort the holiday photos', null, personal, [18]),
    ];
    for (final (n, (title, project, env, lengths)) in plan.indexed) {
      final t = await tasks.create(
        title: title,
        environment: env,
        projectId: project,
      );
      for (final (i, minutes) in lengths.indexed) {
        await session(
          DateTime(2026, 4, 27 + n % 7, 9 + 2 * i),
          FocusMode.stopwatch,
          minutes,
          taskId: t,
        );
      }
    }
    await session(DateTime(2026, 5, 2, 18), FocusMode.stopwatch, 15);
    clock = _at(14);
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

  final runs = <(String, Size, bool, _Scene)>[
    for (final (size, label) in [
      (const Size(1600, 1000), '1600'),
      (const Size(1100, 700), 'min_1100'),
    ]) ...[
      for (final scene in _Scene.values) ('dark_$label', size, false, scene),
      ('light_$label', size, true, _Scene.main),
      ('light_$label', size, true, _Scene.recovery),
      ('light_$label', size, true, _Scene.history),
      ('light_$label', size, true, _Scene.pomodoro),
      ('light_$label', size, true, _Scene.chip),
    ],
  ];

  for (final (name, size, light, scene) in runs) {
    testWidgets('focus $name ${scene.name}', (tester) async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final w = _World(AppDatabase(NativeDatabase.memory()));
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await w.db.close();
        tmp.deleteSync(recursive: true);
      });
      String? launchTask;
      await tester.runAsync(() async {
        switch (scene) {
          case _Scene.main || _Scene.loading || _Scene.error || _Scene.pomodoro:
            launchTask = await w.seedDay();
          case _Scene.history:
            await w.seedDay(deletedTask: true);
            await w.seedLastWeek();
          case _Scene.empty:
            w.clock = _at(14);
          case _Scene.edge:
            await w.seedDay(deletedTask: true);
            launchTask = await w.task(_longWord, LifeEnvironment.work);
          case _Scene.recovery || _Scene.recoveryLargeText:
            launchTask = await w.seedDay();
            // Left running at 14:00, last seen at 14:09; opened at 16:05.
            final id = await w.focus.start(
              mode: FocusMode.pomodoro,
              plannedMinutes: 25,
              taskId: launchTask,
              env: LifeEnvironment.work,
            );
            await w.focus.addInterruption(id);
            w.clock = _at(14, 9);
            await w.focus.heartbeat(id);
            w.clock = _at(16, 5);
          case _Scene.sleep || _Scene.chip || _Scene.chipLargeText:
            launchTask = await w.seedDay();
        }
      });
      if (scene == _Scene.recoveryLargeText || scene == _Scene.chipLargeText) {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bootstrap = await tester.runAsync(() => BootstrapConfig.load(tmp));
      final boundary = GlobalKey();
      final never = StreamController<Never>.broadcast();
      // (Not awaited: closing a stream nobody listened to never completes.)
      addTearDown(() => unawaited(never.close()));
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: <Override>[
              databaseProvider.overrideWithValue(w.db),
              initialSettingsProvider.overrideWithValue(
                AppSettings(
                  userName: 'Alex Doe',
                  themeMode: light ? AppThemeMode.light : AppThemeMode.dark,
                  // A length chosen in Settings, for the scene that shows it.
                  pomodoroMinutes: scene == _Scene.pomodoro ? 45 : 25,
                ),
              ),
              bootstrapConfigProvider.overrideWithValue(bootstrap!),
              appDataDirProvider.overrideWithValue(() async => tmp),
              focusClockProvider.overrideWithValue(() => w.clock),
              // One day everywhere, side panel included.
              nowProvider.overrideWith((ref) => w.clock),
              todayProvider.overrideWithValue(_day),
              if (scene == _Scene.loading) ...[
                focusRunningProvider.overrideWith((ref) => never.stream),
                focusTodayProvider.overrideWith((ref) => never.stream),
                focusHistoryProvider.overrideWith((ref) => never.stream),
              ],
              if (scene == _Scene.error) ...[
                focusRunningProvider.overrideWith(
                  (ref) => Stream.error(
                    StateError('the database is busy (locked by a backup)'),
                  ),
                ),
                focusTodayProvider.overrideWith(
                  (ref) => Stream.error(
                    StateError('the database is busy (locked by a backup)'),
                  ),
                ),
                focusHistoryProvider.overrideWith(
                  (ref) => Stream.error(
                    StateError('the database is busy (locked by a backup)'),
                  ),
                ),
              ],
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

      /// A write while the app runs: started here, like the app's own,
      /// and settled until done (inside runAsync it would wait for a query
      /// the fake clock holds).
      Future<T> write<T>(Future<T> Function() op) async {
        var done = false;
        final f = op().whenComplete(() => done = true);
        for (var i = 0; i < 50 && !done; i++) {
          await settle();
        }
        return f;
      }

      Future<void> shot(String frame) async {
        // The side panel's time follows the scene's clock.
        ProviderScope.containerOf(
          tester.element(find.byType(AppShell)),
        ).invalidate(nowProvider);
        await settle();
        await tester.runAsync(() async {
          final ro =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await ro.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(outDir, 'focus_${name}_$frame.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      Future<void> tapKey(String key) async {
        await tester.tap(find.byKey(Key(key)));
        await settle();
      }

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await settle();
      }

      /// Time passes while the app runs: the heartbeat keeps up.
      Future<void> advance(Duration d) async {
        w.clock = w.clock.add(d);
        await write(() async {
          final open = await w.focus.running();
          if (open != null && !open.paused) {
            await w.focus.heartbeat(open.session.id);
          }
        });
        await tester.pump(const Duration(seconds: 1));
        await settle();
      }

      Future<void> dismissToast() async {
        ScaffoldMessenger.of(
          tester.element(find.byType(AppShell)),
        ).hideCurrentSnackBar();
        await settle();
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/focus');
      await settle();

      switch (scene) {
        case _Scene.loading:
          await shot('loading');
          await press(LogicalKeyboardKey.pageUp);
          await shot('history_loading');
        case _Scene.error:
          await shot('error');
          await press(LogicalKeyboardKey.pageUp);
          await shot('history_error');
        case _Scene.empty:
          await shot('empty_today');
          await press(LogicalKeyboardKey.keyD);
          await shot('history_empty_day');
        case _Scene.history:
          await press(LogicalKeyboardKey.keyD);
          await shot('history_day');
          await press(LogicalKeyboardKey.keyW);
          await shot('history_this_week');
          await press(LogicalKeyboardKey.pageUp);
          await shot('history_last_week');
          if (light) return;
          final more = find.textContaining(' more').first;
          await tester.ensureVisible(more);
          await settle();
          await tester.tap(more);
          // (Until the tap's ripple is gone.)
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          await shot('history_all_tasks');
          ProviderScope.containerOf(tester.element(find.byType(AppShell)))
              .read(environmentFilterProvider.notifier)
              .set(EnvironmentFilter.personal);
          await settle();
          await press(LogicalKeyboardKey.pageDown);
          await press(LogicalKeyboardKey.pageUp);
          await shot('history_personal');
        case _Scene.main:
          await shot('setup');
          if (light) {
            await tapKey('focus-start');
            await advance(const Duration(minutes: 7, seconds: 12));
            await tapKey('focus-interruption');
            await dismissToast();
            await shot('running');
            // The paused caption is warning-coloured text too.
            await tapKey('focus-pause');
            await shot('paused');
            // The same on the Personal side's tint.
            await tapKey('focus-stop');
            await dismissToast();
            if (find
                .byKey(const Key('focus-task-clear'))
                .evaluate()
                .isNotEmpty) {
              await tapKey('focus-task-clear');
            }
            await tester.tap(
              find.descendant(
                of: find.byKey(const Key('focus-side')),
                matching: find.textContaining(
                  RegExp('personal', caseSensitive: false),
                ),
              ),
            );
            await settle();
            await tapKey('focus-start');
            await advance(const Duration(minutes: 7, seconds: 12));
            await tapKey('focus-interruption');
            await dismissToast();
            await shot('running_personal');
            return;
          }
          await tester.tap(find.text('CUSTOM'));
          await shot('setup_custom');
          await tester.tap(find.text('POMODORO 25'));
          await settle();
          await tapKey('focus-start');
          await advance(const Duration(minutes: 7, seconds: 12));
          await tapKey('focus-interruption');
          await dismissToast();
          await shot('running');
          await tapKey('focus-pause');
          await shot('paused');
          await tapKey('focus-stop');
          await shot('stopped_toast');
          await dismissToast();
          await tapKey('focus-start');
          await advance(const Duration(seconds: 40));
          await tapKey('focus-stop');
          await shot('under_minute_toast');
          await dismissToast();
          await tester.tap(find.text('STOPWATCH'));
          await settle();
          await tapKey('focus-start');
          await advance(const Duration(minutes: 2, seconds: 30));
          await advance(const Duration(minutes: 2, seconds: 30));
          await dismissToast();
          await shot('stopwatch_running');
        case _Scene.edge:
          // A very long one-word task, 12 interruptions, 15 minutes past
          // the end of its block.
          final id = await write(
            () => w.focus.start(
              mode: FocusMode.pomodoro,
              plannedMinutes: 25,
              taskId: launchTask,
              env: LifeEnvironment.work,
            ),
          );
          await write(() async {
            for (var i = 0; i < 12; i++) {
              await w.focus.addInterruption(id);
            }
          });
          for (var i = 0; i < 13; i++) {
            await advance(const Duration(minutes: 2));
          }
          // 26 minutes in: the block is done, said once in a toast.
          await shot('block_done_toast');
          for (var i = 0; i < 7; i++) {
            await advance(const Duration(minutes: 2));
          }
          await dismissToast();
          await shot('block_done_long_title');
          await tester.drag(
            find.byKey(const Key('focus-page')),
            const Offset(0, -2000),
          );
          await shot('deleted_task_in_list');
        case _Scene.recoveryLargeText:
          await shot('recovery_2x_text');
        case _Scene.recovery:
          await shot('recovery_launch');
          if (light) return;
          await tapKey('focus-recovery-keep');
          await advance(const Duration(seconds: 1));
          await shot('kept_running');
        case _Scene.sleep:
          await write(
            () => w.focus.start(
              mode: FocusMode.custom,
              plannedMinutes: 50,
              taskId: launchTask,
              env: LifeEnvironment.work,
            ),
          );
          await settle();
          await dismissToast();
          for (var i = 0; i < 10; i++) {
            await advance(const Duration(minutes: 2));
          }
          // The PC slept from 14:20 to 22:35.
          w.clock = _at(22, 35);
          await tester.pump(const Duration(seconds: 1));
          await shot('recovery_sleep');
        case _Scene.pomodoro:
          // A 45-minute Pomodoro chosen in Settings, then the setting.
          await shot('pomodoro_45_setup');
          GoRouter.of(tester.element(find.byType(AppShell))).go('/settings');
          await settle();
          final field = find.byKey(const Key('settings-pomodoro-minutes'));
          await tester.ensureVisible(field);
          await settle();
          await shot('settings_focus_group');
          await tester.enterText(field, '4');
          await settle();
          await shot('settings_focus_invalid');
        case _Scene.chip || _Scene.chipLargeText:
          final large = scene == _Scene.chipLargeText ? '_2x_text' : '';
          final id = await write(
            () => w.focus.start(
              mode: FocusMode.pomodoro,
              plannedMinutes: 25,
              taskId: launchTask,
              env: LifeEnvironment.work,
            ),
          );
          GoRouter.of(tester.element(find.byType(AppShell))).go('/tasks');
          await settle();
          await advance(const Duration(minutes: 7, seconds: 12));
          await shot('chip_running$large');
          await write(() => w.focus.pause(id));
          await settle();
          await shot('chip_paused$large');
          await write(() => w.focus.resume(id));
          await settle();
          for (var i = 0; i < 10; i++) {
            await advance(const Duration(minutes: 2));
          }
          await advance(const Duration(minutes: 1, seconds: 58));
          await shot('chip_overtime$large');
      }
    });
  }
}
