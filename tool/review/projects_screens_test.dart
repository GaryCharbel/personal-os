// Renders the Projects page from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/projects_screens_test.dart
// Output: build/review_frames/projects_*.png
//
// Uses an in-memory database with made-up projects and tasks: no
// personal data.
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
import 'package:personal_os/data/repositories/project_repository.dart';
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

/// A believable set of projects, each with some tasks.
Future<void> _seed(AppDatabase db) async {
  final activity = ActivityRepository(db);
  final tasks = TaskRepository(db, activity);
  final projects = ProjectRepository(db, activity);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime day(int days) => today.add(Duration(days: days));

  Future<void> project(
    String name, {
    LifeEnvironment env = LifeEnvironment.work,
    ProjectStatus status = ProjectStatus.active,
    Priority priority = Priority.none,
    int? color,
    int? deadline,
    int done = 0,
    int open = 0,
    int late = 0,
  }) async {
    final id = await projects.create(
      name: name,
      environment: env,
      status: status,
      priority: priority,
      color: color,
      deadline: deadline == null ? null : day(deadline),
    );
    for (var i = 0; i < done + open + late; i++) {
      final task = await tasks.create(
        title: '$name task ${i + 1}',
        environment: env,
        projectId: id,
        dueAt: i >= done + open ? day(-1 - i) : null,
      );
      if (i < done) await tasks.setStatus(task, TaskStatus.completed);
    }
  }

  await project(
    'Website relaunch',
    priority: Priority.high,
    deadline: 9,
    done: 7,
    open: 3,
    late: 2,
  );
  // Its milestones: one reached, one late, two to come.
  final site = (await projects.watchAll().first).single.id;
  final design = await projects.addMilestone(
    site,
    'Design signed off',
    dueDate: day(-12),
  );
  await projects.setMilestoneReached(design, DateTime.now());
  await projects.addMilestone(site, 'Content migrated', dueDate: day(-2));
  await projects.addMilestone(site, 'Beta with the team', dueDate: day(4));
  await projects.addMilestone(site, 'Launch', dueDate: day(9));
  await projects.addTag(site, 'client');
  await projects.addTag(site, 'q1');
  await projects.setNotes(
    site,
    'Keep the old URLs working (redirect map in the shared folder).\n'
    'Sam signs off the copy; Maya owns analytics.',
  );
  await project(
    'Mobile app 2.0',
    color: 0xFF8B5CF6,
    deadline: 40,
    done: 4,
    open: 12,
  );
  await project(
    'Client onboarding kit',
    color: 0xFFF59E0B,
    priority: Priority.medium,
    deadline: -3,
    done: 5,
    open: 1,
  );
  await project(
    'Kitchen renovation',
    env: LifeEnvironment.personal,
    color: 0xFF14B8A6,
    deadline: 25,
    done: 2,
    open: 6,
  );
  await project(
    'Learn Spanish',
    env: LifeEnvironment.personal,
    status: ProjectStatus.planning,
    color: 0xFFF43F5E,
  );
  await project(
    'Conference talk',
    status: ProjectStatus.planning,
    color: 0xFF22D3EE,
    deadline: 70,
    open: 4,
  );
  await project(
    'Podcast',
    env: LifeEnvironment.personal,
    status: ProjectStatus.onHold,
    color: 0xFF8B5CF6,
    done: 3,
    open: 5,
  );
  await project(
    'Q3 report',
    status: ProjectStatus.completed,
    color: 0xFF34D399,
    done: 9,
  );
  await project(
    'Old blog',
    env: LifeEnvironment.personal,
    status: ProjectStatus.archived,
    done: 2,
    open: 2,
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

  for (final (name, size, mode) in [
    ('dark_1600', const Size(1600, 1000), AppThemeMode.dark),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark),
    ('light_1600', const Size(1600, 1000), AppThemeMode.light),
    ('light_min_1100', const Size(1100, 700), AppThemeMode.light),
  ]) {
    testWidgets('projects $name', (tester) async {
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
                AppSettings(userName: 'Alex Doe', themeMode: mode),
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
            p.join(outDir, 'projects_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/projects');
      await shot('page');
      // Moving one to another status.
      await tester.tap(find.byTooltip('Move to another status').first);
      await shot('status_menu');
      await tester.tap(find.text('On Hold').last);
      await shot('moved_undo');
      // With the archived ones.
      await tester.tap(find.byKey(const Key('projects-show-archived')));
      await shot('archived');
      await tester.tap(find.byKey(const Key('projects-show-archived')));
      await settle();
      // (the toast from the move has gone by now)
      ScaffoldMessenger.of(
        tester.element(find.byType(AppShell)),
      ).clearSnackBars();
      await settle();
      // A new project, then changing one.
      await tester.tap(find.byKey(const Key('projects-new')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('project-name')),
        'Annual report',
      );
      await tester.tap(find.byKey(const Key('project-priority')));
      await shot('editor_new');
      await tester.tap(find.text('High').last);
      await settle();
      await tester.tap(find.text('Cancel'));
      await settle();
      await tester.tap(find.byTooltip('Edit').first);
      await shot('editor_edit');
      // What can't be saved says why.
      await tester.enterText(find.byKey(const Key('project-name')), '');
      await tester.tap(find.byKey(const Key('project-save')));
      await shot('editor_problem');
      await tester.tap(find.text('Cancel'));
      await settle();
      // One project's dashboard.
      await tester.tap(find.text('Website relaunch'));
      await shot('dashboard');
      // A milestone reached, then a new one.
      await tester.tap(find.byTooltip('Mark it reached').first);
      await shot('milestone_reached');
      ScaffoldMessenger.of(
        tester.element(find.byType(AppShell)),
      ).clearSnackBars();
      await settle();
      await tester.tap(find.byKey(const Key('milestone-add')));
      await settle();
      await tester.enterText(
        find.byKey(const Key('milestone-title')),
        'Analytics live',
      );
      await shot('milestone_new');
      await tester.tap(find.text('Cancel'));
      await settle();
      // Its tags and notes, further down.
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const Key('project-dashboard')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      list.position.jumpTo(
        size.height > 800 ? 420 : list.position.maxScrollExtent * 0.45,
      );
      await settle();
      await shot('notes');
    });
  }
}
