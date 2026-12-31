// Renders the Tasks screens from the REAL widget tree to PNGs for visual
// review (layout, contrast, overflow). Not part of the test suite.
// Run:  flutter test tool/review/tasks_screens_test.dart
// Output: build/review_frames/*.png
//
// Uses an in-memory database with made-up tasks: no personal data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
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
import 'package:personal_os/app/shell/right_panel.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/tag_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/tasks/application/task_list.dart';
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
  final activity = ActivityRepository(db);
  final tasks = TaskRepository(db, activity);
  final projects = ProjectRepository(db, activity);
  final tags = TagRepository(db);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final acme = await projects.create(
    name: 'Acme',
    environment: LifeEnvironment.work,
  );
  final design = await tags.getOrCreate('design', LifeEnvironment.work);
  final client = await tags.getOrCreate('client', LifeEnvironment.work);

  final landing = await tasks.create(
    title: 'Finish Acme landing page',
    environment: LifeEnvironment.work,
    projectId: acme,
    priority: Priority.critical,
    dueAt: today.add(const Duration(hours: 15)),
    hasDueTime: true,
    estimatedMinutes: 120,
    category: 'Development',
    tagIds: [design.id],
  );
  await ReminderRepository(db, activity).create(
    title: 'Finish Acme landing page',
    environment: LifeEnvironment.work,
    remindAt: today.add(const Duration(hours: 14)),
    taskId: landing,
  );
  await tasks.setRecurrence(
    landing,
    const RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      weekdays: [1, 3],
    ),
  );
  await tasks.addSubtask(landing, 'Hero section');
  await tasks.addSubtask(landing, 'Pricing table');
  await tasks.addSubtask(landing, 'Deploy preview');
  final subs = await (db.select(db.subtasks)).get();
  await tasks.toggleSubtask(subs.first.id, true);
  await tasks.create(
    title: 'Send Northwind POS invoice',
    environment: LifeEnvironment.work,
    priority: Priority.high,
    dueAt: today.subtract(const Duration(days: 2)),
    tagIds: [client.id],
  );
  await tasks.create(
    title: 'Harbour proposal v2',
    environment: LifeEnvironment.work,
    priority: Priority.medium,
    startDate: today.subtract(const Duration(days: 1)),
    dueAt: today.add(const Duration(days: 4)),
  );
  await tasks.create(
    title: 'Client follow-up: Harbour demo',
    environment: LifeEnvironment.work,
    status: TaskStatus.waiting,
    dueAt: today.add(const Duration(days: 3)),
  );
  await tasks.create(
    title: 'Boxing session',
    environment: LifeEnvironment.personal,
    priority: Priority.medium,
    dueAt: today.add(const Duration(hours: 19)),
    hasDueTime: true,
    recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
  );
  await tasks.create(
    title: 'Groceries for the week',
    environment: LifeEnvironment.personal,
    dueAt: today.add(const Duration(days: 1)),
  );
  await tasks.create(
    title: 'Read about SQLite WAL mode',
    environment: LifeEnvironment.personal,
    priority: Priority.low,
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

  // (name, window, theme, text scale, with sample tasks)
  for (final (name, size, theme, scale, seeded) in [
    ('dark_1440', const Size(1440, 900), AppThemeMode.dark, 1.0, true),
    ('light_1440', const Size(1440, 900), AppThemeMode.light, 1.0, true),
    ('dark_min_1100', const Size(1100, 700), AppThemeMode.dark, 1.0, true),
    // Double text size (an accessibility setting) at the smallest window.
    (
      'dark_min_1100_text2x',
      const Size(1100, 700),
      AppThemeMode.dark,
      2.0,
      true,
    ),
    (
      'empty_min_1100_text2x',
      const Size(1100, 700),
      AppThemeMode.dark,
      2.0,
      false,
    ),
  ]) {
    testWidgets('tasks $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
            p.join(outDir, 'tasks_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      // The app opens on Overview.
      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/tasks');
      await shot('list');
      if (!seeded) {
        expect(tester.takeException(), isNull);
        return;
      }
      if (scale != 1) {
        // The details panel (of the first task shown), top and bottom.
        await tester.tap(find.text('Send Northwind POS invoice').first);
        await shot('details');
        await tester.drag(find.text('Status').last, const Offset(0, -2000));
        await shot('details_end');
        expect(tester.takeException(), isNull);
        return;
      }
      // Completing says so, with Undo (then undone, so the rest is as
      // before).
      final check = find.byType(AnimatedCheck);
      if (check.evaluate().isNotEmpty) {
        await tester.tap(check.first);
        await tester.pump(const Duration(milliseconds: 300));
        await shot('completed_undo');
        await tester.tap(find.text('Undo'));
        await settle();
      }
      // Two tasks Ctrl-selected: the bulk bar.
      for (final t in ['Boxing session', 'Groceries for the week']) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text(t).first);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await shot('bulk');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.tap(find.text('Finish Acme landing page').first);
      await shot('details');
      // The board, with the details closed (at narrow sizes the floating
      // panel covers the view switch).
      await tester.tap(find.byTooltip('Close details'));
      await shot('details_closed');
      await tester.tap(find.bySemanticsLabel('Board'));
      await shot('board');
      // The sidebar has a Calendar section too: the view switch is the
      // later one.
      await tester.tap(find.bySemanticsLabel('Calendar').last);
      await shot('calendar');
      await tester.tap(find.bySemanticsLabel('Timeline'));
      await shot('timeline');
      // The view switch from the keyboard: Left from Timeline picks
      // Calendar, with the focus outline on it.
      Focus.of(tester.element(find.text('TIMELINE'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await shot('view_switch_keyboard');
      expect(tester.takeException(), isNull);
    });
  }

  // Moving tasks to the other side: the message says which linked events
  // and notes came along, which left their project, and how many
  // blocked-by links to the other side were removed.
  for (final (name, size, scale) in [
    ('move_1600', const Size(1600, 1000), 1.0),
    ('move_min_1100', const Size(1100, 700), 1.0),
    ('move_min_1100_text2x', const Size(1100, 700), 2.0),
  ]) {
    testWidgets('tasks $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
        final activity = ActivityRepository(db);
        final tasks = TaskRepository(db, activity);
        final events = EventRepository(db, activity);
        final project = await ProjectRepository(
          db,
          activity,
        ).create(name: 'Website relaunch', environment: LifeEnvironment.work);
        final brief = await tasks.create(
          title: 'Send the brief to Alex Doe',
          environment: LifeEnvironment.work,
          projectId: project,
        );
        final room = await tasks.create(
          title: 'Book the meeting room',
          environment: LifeEnvironment.work,
        );
        // Both waited for a finished task that stays on Work.
        final draft = await tasks.create(
          title: 'Draft the agenda',
          environment: LifeEnvironment.work,
        );
        await tasks.addDependency(brief, draft);
        await tasks.addDependency(room, draft);
        await tasks.setStatus(draft, TaskStatus.completed);
        final start = DateTime(2027, 3, 10, 15);
        for (final (i, title) in ['Kickoff', 'Design review', 'Demo'].indexed) {
          await events.create(
            title: title,
            environment: LifeEnvironment.work,
            startAt: start.add(Duration(days: i)),
            endAt: start.add(Duration(days: i, hours: 1)),
            taskId: brief,
            projectId: i < 2 ? project : null,
          );
        }
        await db
            .into(db.notes)
            .insert(
              NotesCompanion.insert(
                title: const Value('Agenda'),
                environment: LifeEnvironment.work,
                taskId: Value(brief),
              ),
            );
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
                const AppSettings(themeMode: AppThemeMode.dark),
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

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/tasks');
      await settle();
      for (final t in ['Send the brief to Alex Doe', 'Book the meeting room']) {
        await tester.ensureVisible(find.text(t).first);
        await settle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text(t).first);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await settle();
      }
      await tester.tap(find.byTooltip('Move all selected to Work or Personal'));
      await settle();
      await tester.tap(find.text('Move to Personal').last);
      await settle();
      await tester.runAsync(() async {
        final ro =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await ro.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          p.join(outDir, 'tasks_${name}_message.png'),
        ).writeAsBytesSync(png!.buffer.asUint8List());
        image.dispose();
      });
      expect(tester.takeException(), isNull);
    });
  }

  // "Focus on this" in the details: the button (and its tooltip), the
  // Focus page it opens, and the message when a session is already open.
  for (final (name, size, theme, scale) in [
    ('focus_dark_1600', const Size(1600, 1000), AppThemeMode.dark, 1.0),
    ('focus_light_1600', const Size(1600, 1000), AppThemeMode.light, 1.0),
    ('focus_dark_min_1100', const Size(1100, 700), AppThemeMode.dark, 1.0),
    (
      'focus_light_min_1100_text2x',
      const Size(1100, 700),
      AppThemeMode.light,
      2.0,
    ),
  ]) {
    testWidgets('tasks $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
        final activity = ActivityRepository(db);
        final tasks = TaskRepository(db, activity);
        final project = await ProjectRepository(db, activity).create(
          name: 'Website relaunch',
          environment: LifeEnvironment.personal,
        );
        await tasks.create(
          title: 'Draft the launch plan and the press note for Alex Doe',
          environment: LifeEnvironment.personal,
          projectId: project,
          priority: Priority.high,
          estimatedMinutes: 90,
        );
        await tasks.create(
          title: 'Weekly review',
          environment: LifeEnvironment.personal,
        );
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
            p.join(outDir, 'tasks_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      final router = GoRouter.of(tester.element(find.byType(AppShell)));
      await settle();
      router.go('/tasks');
      await settle();
      await tester.tap(find.textContaining('Draft the launch plan').first);
      await settle();
      const button = Key('focus-on-task');
      // Hovered: the tooltip says what it starts.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byKey(button)));
      await tester.pump(const Duration(seconds: 2));
      await shot('details');
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(seconds: 1));
      // Pressed: a Pomodoro on the task, on the Focus page.
      await tester.tap(find.byKey(button));
      // The page fade, and the details leaving with the Tasks page.
      await settle();
      await tester.pump(const Duration(seconds: 1));
      await shot('started');
      // Another task while that one runs: nothing starts; it says so.
      router.go('/tasks');
      await settle();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Weekly review').first);
      await settle();
      await tester.tap(find.byKey(button));
      await settle();
      await tester.pump(const Duration(milliseconds: 500));
      await shot('already_running');
      expect(tester.takeException(), isNull);
    });
  }

  // Focused time beside the estimate in the details: under the estimate
  // (with the typed Actual beside it), and over it with a session open on
  // the task and the tooltip showing.
  for (final (name, size, theme, scale) in [
    ('focused_dark_1600', const Size(1600, 1000), AppThemeMode.dark, 1.0),
    ('focused_light_1600', const Size(1600, 1000), AppThemeMode.light, 1.0),
    ('focused_dark_min_1100', const Size(1100, 700), AppThemeMode.dark, 1.0),
    ('focused_light_min_1100', const Size(1100, 700), AppThemeMode.light, 1.0),
    (
      'focused_dark_min_1100_text2x',
      const Size(1100, 700),
      AppThemeMode.dark,
      2.0,
    ),
  ]) {
    testWidgets('tasks $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      late String over;
      await tester.runAsync(() async {
        final activity = ActivityRepository(db);
        final tasks = TaskRepository(db, activity);
        final project = await ProjectRepository(
          db,
          activity,
        ).create(name: 'Website relaunch', environment: LifeEnvironment.work);
        final under = await tasks.create(
          title: 'Draft the launch plan and the press note for Alex Doe',
          environment: LifeEnvironment.work,
          projectId: project,
          priority: Priority.high,
          estimatedMinutes: 120,
        );
        await tasks.update(
          under,
          const TasksCompanion(actualMinutes: Value(45)),
        );
        over = await tasks.create(
          title: 'Rewrite the pricing page copy',
          environment: LifeEnvironment.work,
          projectId: project,
          estimatedMinutes: 120,
        );
        // Finished sessions, the day before (made-up times).
        final end = DateTime.now().subtract(const Duration(days: 1));
        Future<void> session(String task, int minutes, {int paused = 0}) => db
            .into(db.focusSessions)
            .insert(
              FocusSessionsCompanion.insert(
                environment: LifeEnvironment.work,
                taskId: Value(task),
                projectId: Value(project),
                startedAt: end.subtract(Duration(minutes: minutes + paused)),
                endedAt: Value(end),
                pausedSeconds: Value(paused * 60),
              ),
            );
        await session(under, 25);
        await session(under, 45, paused: 10);
        await session(over, 50);
        await session(over, 50);
        await session(over, 50);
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
            p.join(outDir, 'tasks_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      /// Scrolls the details panel to the row.
      Future<void> showRow() async {
        await tester.scrollUntilVisible(
          find.byKey(const Key('task-focused')),
          150,
          scrollable: find
              .descendant(
                of: find.byType(RightPanel),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        // With the estimate and Actual above it in view.
        await tester.runAsync(
          () => Scrollable.ensureVisible(
            tester.element(find.byKey(const Key('task-focused'))),
            alignment: 0.4,
          ),
        );
        await settle();
      }

      final router = GoRouter.of(tester.element(find.byType(AppShell)));
      await settle();
      router.go('/tasks');
      await settle();
      await tester.tap(find.textContaining('Draft the launch plan').first);
      await settle();
      await showRow();
      await shot('under');

      // The other task's details, then a session started on it (the row
      // updates in place), with the tooltip showing. (Picked as a click
      // on its row picks it: on a narrow window the floating details
      // cover the list.)
      ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(selectedTaskProvider.notifier).select(over);
      await settle();
      await tester.runAsync(
        () => FocusRepository(db).start(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          taskId: over,
          env: LifeEnvironment.work,
        ),
      );
      await settle();
      await showRow();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(
        tester.getCenter(find.byKey(const Key('task-focused-figure'))),
      );
      await tester.pump(const Duration(seconds: 2));
      await shot('over');
      expect(tester.takeException(), isNull);
    });
  }
}
