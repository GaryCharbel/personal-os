// Renders the Overview from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/overview_screens_test.dart
// Output: build/review_frames/overview_<theme>_<size>_<frame>.png
//
// Uses an in-memory database with made-up tasks, events and reminders on
// one fixed afternoon (4 May 2026, 14:00), on an injected clock: no
// personal data, and the same briefing in every frame.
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
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/overview/application/briefing.dart';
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
DateTime _at(int h, [int m = 0]) => DateTime(2026, 5, 4, h, m);

const _long =
    'Antidisestablishmentarianism pneumonoultramicroscopic '
    'silicovolcanoconiosis report for the quarterly planning review';

/// What a run shows.
enum _Scene {
  /// A full day in the All view.
  main,

  /// The same at double text size (the capture field still on screen).
  mainLargeText,

  /// The same day in the Work view (Personal left out).
  work,

  /// Nothing today.
  empty,

  /// Long titles and name, many tasks.
  edge,

  /// The same at double text size.
  edgeLargeText,
  loading,
  error,
}

Future<void> _seed(AppDatabase db, {bool long = false}) async {
  final tasks = TaskRepository(db, ActivityRepository(db));
  final events = EventRepository(db, ActivityRepository(db));
  final reminders = ReminderRepository(db, ActivityRepository(db));
  const work = LifeEnvironment.work, personal = LifeEnvironment.personal;
  await tasks.create(
    title: long ? _long : 'Website relaunch: final review of the pricing page',
    environment: work,
    priority: Priority.critical,
    dueAt: _day,
  );
  await tasks.create(
    title: 'Send the April invoice',
    environment: work,
    priority: Priority.medium,
    dueAt: _at(16),
    hasDueTime: true,
  );
  await tasks.create(
    title: 'Answer the partner questions',
    environment: work,
    dueAt: DateTime(2026, 5, 1),
  );
  await tasks.create(
    title: 'Pick up the dry cleaning',
    environment: personal,
    dueAt: _day,
  );
  if (long) {
    for (var i = 0; i < 10; i++) {
      await tasks.create(
        title: '$_long $i',
        environment: work,
        priority: Priority.high,
        dueAt: _day,
      );
    }
  }
  await events.create(
    title: long ? _long : 'Design review with Alex',
    environment: work,
    startAt: _at(15),
    endAt: _at(16),
  );
  await events.create(
    title: 'Team retro',
    environment: work,
    startAt: _at(17),
    endAt: _at(17, 45),
  );
  await events.create(
    title: 'Gym class',
    environment: personal,
    startAt: _at(19),
    endAt: _at(20),
  );
  await events.create(
    title: 'Spring conference',
    environment: work,
    startAt: _day,
    endAt: DateTime(2026, 5, 5),
    allDay: true,
  );
  await reminders.create(
    title: long ? _long : 'Call the bank',
    environment: work,
    remindAt: _at(15, 30),
  );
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
    ],
  ];

  for (final (name, size, light, scene) in runs) {
    testWidgets('overview $name ${scene.name}', (tester) async {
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
        if (scene != _Scene.empty) {
          await _seed(
            db,
            long: scene == _Scene.edge || scene == _Scene.edgeLargeText,
          );
        }
      });
      if (scene == _Scene.edgeLargeText || scene == _Scene.mainLargeText) {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bootstrap = await tester.runAsync(() => BootstrapConfig.load(tmp));
      final boundary = GlobalKey();
      final never = StreamController<Never>.broadcast();
      addTearDown(() => unawaited(never.close()));
      final long = scene == _Scene.edge || scene == _Scene.edgeLargeText;
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: <Override>[
              databaseProvider.overrideWithValue(db),
              initialSettingsProvider.overrideWithValue(
                AppSettings(
                  userName: long
                      ? 'Maximilianalexanderjonathanchristopher Doe'
                      : 'Alex Doe',
                  themeMode: light ? AppThemeMode.light : AppThemeMode.dark,
                  defaultEnvironment: scene == _Scene.work
                      ? EnvironmentFilter.work
                      : EnvironmentFilter.all,
                ),
              ),
              bootstrapConfigProvider.overrideWithValue(bootstrap!),
              appDataDirProvider.overrideWithValue(() async => tmp),
              nowProvider.overrideWithValue(_at(14)),
              if (scene == _Scene.loading)
                todayEventsProvider.overrideWith((ref) => never.stream),
              if (scene == _Scene.error)
                todayEventsProvider.overrideWith(
                  (ref) => Stream.error(
                    StateError('the database is busy (locked by a backup)'),
                  ),
                ),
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

      Future<void> shot(String frame) async {
        await settle();
        await tester.runAsync(() async {
          final ro =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await ro.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(outDir, 'overview_${name}_$frame.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      await shot(switch (scene) {
        _Scene.main => 'briefing',
        _Scene.mainLargeText => 'briefing_2x_text',
        _Scene.work => 'briefing_work_view',
        _Scene.empty => 'briefing_empty',
        _Scene.edge => 'briefing_long',
        _Scene.edgeLargeText => 'briefing_long_2x_text',
        _Scene.loading => 'briefing_loading',
        _Scene.error => 'briefing_error',
      });
      expect(tester.takeException(), isNull);
    });
  }
}
