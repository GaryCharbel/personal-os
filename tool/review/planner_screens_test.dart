// Renders the planner (Plan today / Review day inside My Day) from the REAL
// widget tree to PNGs for visual review (layout, contrast, overflow). Not
// part of the test suite.
// Run:  flutter test tool/review/planner_screens_test.dart
// Output: build/review_frames/planner_*.png
//
// Uses an in-memory database with made-up tasks: no personal data.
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
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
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
  ]) {
    testWidgets('planner $name', (tester) async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      await tester.runAsync(() => _seed(db));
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
            p.join(outDir, 'planner_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/my-day');
      await shot('1_unplanned');

      await tester.tap(find.byKey(const Key('day-plan-button')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('plan-intention')),
        'Get the relaunch timeline to Alex Doe and clear every overdue '
        'invoice before the afternoon review meeting starts',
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
      await tester.tap(find.byKey(const Key('review-save')));
      // The toast slides in once the previous one has gone.
      for (var i = 0; i < 4; i++) {
        await settle();
      }
      await shot('7_reviewed_undo');
      expect(tester.takeException(), isNull);
    });
  }
}
