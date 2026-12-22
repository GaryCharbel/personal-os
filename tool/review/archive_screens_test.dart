// Renders the Archive page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/archive_screens_test.dart
// Output: build/review_frames/archive_*.png
//
// Uses an in-memory database with made-up deleted things: no personal data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Variable, driftRuntimeOptions;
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
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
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

/// A believable Archive: things deleted over the last weeks, one task whose
/// project is deleted too, and a very long title.
Future<void> _seed(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final reminders = ReminderRepository(db, activity);
  final tasks = TaskRepository(db, activity);
  final projects = ProjectRepository(db, activity);
  final events = EventRepository(db, activity, reminders: reminders);
  final notes = NoteRepository(db, activity);
  final now = DateTime.now();
  const work = LifeEnvironment.work, home = LifeEnvironment.personal;

  Future<void> stamp(String table, String id, Duration ago) => db.customUpdate(
    'UPDATE $table SET deleted_at = ? WHERE id = ?',
    variables: [
      Variable.withDateTime(now.subtract(ago)),
      Variable.withString(id),
    ],
  );

  final site = await projects.create(
    name: 'Website relaunch',
    environment: work,
  );
  await projects.softDelete(site);
  await stamp('projects', site, const Duration(days: 3));
  final podcast = await projects.create(name: 'Podcast', environment: home);
  await projects.softDelete(podcast);
  await stamp('projects', podcast, const Duration(days: 40));

  Future<void> task(
    String title,
    Duration ago, {
    LifeEnvironment env = work,
    String? projectId,
  }) async {
    final id = await tasks.create(
      title: title,
      environment: env,
      projectId: projectId,
    );
    await tasks.softDelete([id]);
    await stamp('tasks', id, ago);
  }

  await task(
    'Write the launch announcement',
    const Duration(minutes: 12),
    projectId: site,
  );
  await task('Book the dentist', const Duration(hours: 3), env: home);
  await task(
    'Collect the signed contracts from the three suppliers, check the '
    'delivery terms against the quote and send the summary to finance '
    'before the quarterly review',
    const Duration(days: 1),
  );
  await task('Renew the parking permit', const Duration(days: 9), env: home);

  final start = DateTime(now.year, now.month, now.day + 2, 10);
  final review = await events.create(
    title: 'Design review',
    environment: work,
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
  );
  await events.softDelete(review);
  await stamp('events', review, const Duration(days: 2));

  final call = await reminders.create(
    title: 'Call the bank about the card',
    environment: home,
    remindAt: start,
  );
  await reminders.softDelete(call);
  await stamp('reminders', call, const Duration(days: 5));

  final ideas = await notes.create(
    environment: work,
    title: 'Homepage ideas',
    projectId: site,
  );
  await notes.softDelete(ideas);
  await stamp('notes', ideas, const Duration(days: 3));
  final list = await notes.create(
    environment: home,
    body: 'Packing list\n- passport\n- charger',
  );
  await notes.softDelete(list);
  await stamp('notes', list, const Duration(days: 21));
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
    testWidgets('archive $name', (tester) async {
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
                const AppSettings(userName: 'Alex Doe'),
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
            p.join(outDir, 'archive_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/archive');
      await shot('page');
      // The keyboard on the first row (Tab).
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await shot('focused');
      // The link to the project that's deleted too.
      await tester.tap(
        find.textContaining('its project “Website relaunch”').first,
      );
      await shot('parent');
      // Restored, with Undo.
      await tester.tap(find.text('Restore').hitTestable().first);
      await shot('restored');
      final messenger = ScaffoldMessenger.of(
        tester.element(find.byType(AppShell)),
      );
      messenger.clearSnackBars();
      await settle();
      // Only the Personal side.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      );
      container
          .read(environmentFilterProvider.notifier)
          .set(EnvironmentFilter.personal);
      await shot('personal');
      // Nothing left.
      for (
        var i = 0;
        i < 20 && find.text('Restore').hitTestable().evaluate().isNotEmpty;
        i++
      ) {
        await tester.tap(find.text('Restore').hitTestable().first);
        await settle();
        messenger.clearSnackBars();
        await settle();
      }
      container
          .read(environmentFilterProvider.notifier)
          .set(EnvironmentFilter.all);
      await settle();
      for (
        var i = 0;
        i < 20 && find.text('Restore').hitTestable().evaluate().isNotEmpty;
        i++
      ) {
        await tester.tap(find.text('Restore').hitTestable().first);
        await settle();
        messenger.clearSnackBars();
        await settle();
      }
      messenger.clearSnackBars();
      await shot('empty');
    });
  }
}
