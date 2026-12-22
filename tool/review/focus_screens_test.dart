// Renders the Focus page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/focus_screens_test.dart
// Output: build/review_frames/focus_*.png
//
// Uses an in-memory database with made-up tasks and sessions on a fixed
// day: no personal data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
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
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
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

final _day = DateTime(2026, 5, 4);

/// A believable focus day, ending with [open] left running (or not).
Future<void> _seed(
  AppDatabase db,
  DateTime Function() clock,
  void Function(DateTime) setClock, {
  required bool leaveOpen,
}) async {
  final activity = ActivityRepository(db);
  final tasks = TaskRepository(db, activity);
  final focus = FocusRepository(db, clock: clock);
  final launch = await tasks.create(
    title: 'Website relaunch: write the new pricing page copy and FAQ',
    environment: LifeEnvironment.work,
  );
  final review = await tasks.create(
    title: 'Review the onboarding survey results',
    environment: LifeEnvironment.work,
  );
  final reading = await tasks.create(
    title: 'Read two chapters of the novel',
    environment: LifeEnvironment.personal,
  );
  Future<void> session(
    int h,
    int m,
    FocusMode mode,
    int minutes, {
    String? taskId,
    LifeEnvironment env = LifeEnvironment.work,
    int interruptions = 0,
  }) async {
    setClock(_day.add(Duration(hours: h, minutes: m)));
    final id = await focus.start(
      mode: mode,
      plannedMinutes: mode == FocusMode.custom ? 50 : 25,
      taskId: taskId,
      env: env,
    );
    for (var i = 0; i < interruptions; i++) {
      await focus.addInterruption(id);
    }
    setClock(clock().add(Duration(minutes: minutes)));
    await focus.stop(id);
  }

  await session(8, 30, FocusMode.pomodoro, 25, taskId: launch);
  await session(9, 0, FocusMode.pomodoro, 25, taskId: launch, interruptions: 2);
  await session(9, 40, FocusMode.custom, 50, taskId: review);
  await session(11, 0, FocusMode.stopwatch, 18, interruptions: 1);
  await session(
    12,
    30,
    FocusMode.pomodoro,
    25,
    taskId: reading,
    env: LifeEnvironment.personal,
  );
  setClock(_day.add(const Duration(hours: 14)));
  if (leaveOpen) {
    final id = await focus.start(
      mode: FocusMode.pomodoro,
      plannedMinutes: 25,
      taskId: launch,
      env: LifeEnvironment.work,
    );
    setClock(clock().add(const Duration(minutes: 9)));
    await focus.heartbeat(id);
    await focus.addInterruption(id);
    setClock(_day.add(const Duration(hours: 16, minutes: 5)));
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

  for (final (name, size) in [
    ('dark_1600', const Size(1600, 1000)),
    ('dark_min_1100', const Size(1100, 700)),
  ]) {
    for (final recovery in [false, true]) {
      testWidgets('focus $name${recovery ? ' recovery' : ''}', (tester) async {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        final db = AppDatabase(NativeDatabase.memory());
        final tmp = Directory.systemTemp.createTempSync('pos_review');
        var clock = _day.add(const Duration(hours: 8));
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          await tester.pump(Duration.zero);
          await db.close();
          tmp.deleteSync(recursive: true);
        });
        await tester.runAsync(
          () => _seed(db, () => clock, (d) => clock = d, leaveOpen: recovery),
        );
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final bootstrap = await tester.runAsync(
          () => BootstrapConfig.load(tmp),
        );
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: ProviderScope(
              overrides: [
                databaseProvider.overrideWithValue(db),
                initialSettingsProvider.overrideWithValue(
                  const AppSettings(userName: 'Alex Doe'),
                ),
                bootstrapConfigProvider.overrideWithValue(bootstrap!),
                appDataDirProvider.overrideWithValue(() async => tmp),
                focusClockProvider.overrideWithValue(() => clock),
                todayProvider.overrideWithValue(_day),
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
              p.join(outDir, 'focus_${name}_$suffix.png'),
            ).writeAsBytesSync(png!.buffer.asUint8List());
            image.dispose();
          });
        }

        await settle();
        GoRouter.of(tester.element(find.byType(AppShell))).go('/focus');
        if (recovery) {
          // The session left open at 14:09, found at 16:05.
          await shot('recovery');
          await tester.tap(find.byKey(const Key('focus-recovery-keep')));
          await settle();
          clock = clock.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          await shot('kept_running');
          return;
        }
        await shot('setup');
        // A custom length.
        await tester.tap(find.text('CUSTOM'));
        await shot('setup_custom');
        await tester.tap(find.text('POMODORO 25'));
        await settle();
        // Running, 7 minutes in, with an interruption.
        await tester.tap(find.byKey(const Key('focus-start')));
        await settle();
        clock = clock.add(const Duration(minutes: 7, seconds: 12));
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.byKey(const Key('focus-interruption')));
        await shot('running');
        await tester.tap(find.byKey(const Key('focus-pause')));
        await shot('paused');
        await tester.tap(find.byKey(const Key('focus-stop')));
        await shot('stopped');
      });
    }
  }
}
