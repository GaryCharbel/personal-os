// Renders the Analytics screen from the REAL widget tree to PNGs for visual
// review (layout, contrast, overflow). Not part of the test suite.
// Run:  flutter test tool/review/analytics_screens_test.dart
// Output: build/review_frames/analytics_*.png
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
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = 'build/review_frames';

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

  for (final (name, size, theme, seeded) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark, true),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light, true),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark, true),
    ('empty_min_1100', const Size(1100, 700), AppThemeMode.dark, false),
  ]) {
    testWidgets('analytics $name', (tester) async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      if (seeded) await tester.runAsync(() => _seed(db));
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
              nowProvider.overrideWithValue(_now),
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
            p.join(outDir, 'analytics_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/analytics');
      await shot('7days');
      if (!seeded) {
        expect(tester.takeException(), isNull);
        return;
      }
      // Hovering a bar shows its day and the Work/Personal split.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final chart = tester.getRect(
        find.byKey(const Key('analytics-per-day-chart')),
      );
      await mouse.moveTo(chart.bottomRight - const Offset(40, 60));
      await tester.pump(const Duration(seconds: 1));
      await shot('7days_hover');
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(seconds: 1));

      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await shot('30days');
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await shot('12weeks');
      // The Work view: work tasks only, in the Work colour.
      await tester.tap(find.text('WORK').first);
      await shot('12weeks_work');
      expect(tester.takeException(), isNull);
    });
  }
}
