import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/theme/app_colors.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/projects/presentation/projects_screen.dart';
import 'package:personal_os/features/tasks/presentation/task_detail_panel.dart';
import 'package:personal_os/services/logger.dart';

import '../helpers/app_harness.dart';
import '../helpers/contrast.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late ProjectRepository projects;
  late TaskRepository tasks;

  setUp(() async {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    projects = ProjectRepository(db, activity);
    tasks = TaskRepository(db, activity);
    tmp = await Directory.systemTemp.createTemp('pos_projects_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  final today = DateTime.now().startOfDay;

  Future<void> open(WidgetTester tester, {Size? size}) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/projects',
    size: size ?? const Size(1440, 900),
  );

  Future<Project> get(WidgetTester tester, String id) async =>
      (await tester.runAsync<Project?>(() => projects.getProject(id)))!;

  Finder inGroup(ProjectStatus s, String name) => find.descendant(
    of: find.byKey(ValueKey('projects-group-${s.name}')),
    matching: find.text(name),
  );

  testWidgets('nothing yet: says how to create one', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('projects-empty')), findsOneWidget);
    expect(find.text('No projects yet'), findsOneWidget);
  });

  testWidgets('by status, with task numbers, progress and what is late', (
    tester,
  ) async {
    final site = await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.work,
      deadline: today.addDays(-2),
    );
    await projects.create(
      name: 'Garden',
      environment: LifeEnvironment.personal,
      status: ProjectStatus.planning,
    );
    final done = await tasks.create(
      title: 'Wireframes',
      environment: LifeEnvironment.work,
      projectId: site,
    );
    await tasks.setStatus(done, TaskStatus.completed);
    await tasks.create(
      title: 'Copy',
      environment: LifeEnvironment.work,
      projectId: site,
      dueAt: today.addDays(-1),
    );
    await tasks.create(
      title: 'Launch',
      environment: LifeEnvironment.work,
      projectId: site,
    );
    await tasks.create(
      title: 'Analytics',
      environment: LifeEnvironment.work,
      projectId: site,
    );
    await open(tester);
    expect(inGroup(ProjectStatus.active, 'Website relaunch'), findsOneWidget);
    expect(inGroup(ProjectStatus.planning, 'Garden'), findsOneWidget);
    final details = tester.widget<Text>(
      find.byKey(ValueKey('project-details-$site')),
    );
    expect(details.data, contains('Work'));
    expect(details.data, contains('Was due'));
    expect(details.data, contains('3 of 4 tasks left'));
    expect(details.data, contains('1 overdue'));
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(ValueKey('project-progress-$site')),
          )
          .value,
      0.25,
    );
    expect(find.text('25%'), findsOneWidget);
    expect(find.textContaining('No tasks yet'), findsOneWidget);
  });

  testWidgets('task numbers read naturally: one left, all done', (
    tester,
  ) async {
    final one = await projects.create(
      name: 'One',
      environment: LifeEnvironment.work,
    );
    await tasks.create(
      title: 'Only',
      environment: LifeEnvironment.work,
      projectId: one,
    );
    final all = await projects.create(
      name: 'All',
      environment: LifeEnvironment.work,
      status: ProjectStatus.completed,
    );
    for (final title in ['A', 'B']) {
      final id = await tasks.create(
        title: title,
        environment: LifeEnvironment.work,
        projectId: all,
        dueAt: today.addDays(-3),
      );
      await tasks.setStatus(id, TaskStatus.completed);
    }
    await open(tester);
    String details(String id) =>
        tester.widget<Text>(find.byKey(ValueKey('project-details-$id'))).data!;
    expect(details(one), 'Work · 1 task left');
    expect(details(all), 'Work · All 2 tasks done');
    expect(find.text('100%'), findsOneWidget);
  });

  group('the editor', () {
    testWidgets('a new project, with N: saved as filled in', (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await settleApp(tester);
      expect(find.byKey(const Key('project-editor')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('project-name')),
        'Website relaunch',
      );
      await tester.tap(find.text('PERSONAL').last);
      await tester.tap(find.byKey(const Key('project-status')));
      await settleApp(tester);
      await tester.tap(find.text('Planning').last);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('project-priority')));
      await settleApp(tester);
      await tester.tap(find.text('High').last);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('project-color-4')));
      await tester.enterText(
        find.byKey(const Key('project-description')),
        'New look, same content',
      );
      await tester.tap(find.byKey(const Key('project-save')));
      await settleApp(tester);
      expect(find.byKey(const Key('project-editor')), findsNothing);
      expect(find.text('Project added: “Website relaunch”.'), findsOneWidget);
      final p = (await tester.runAsync(
        () => projects.watchAll().first,
      ))!.single;
      expect(p.name, 'Website relaunch');
      expect(p.environment, LifeEnvironment.personal);
      expect(p.status, ProjectStatus.planning);
      expect(p.priority, Priority.high);
      expect(p.color, 0xFFF59E0B);
      expect(p.description, 'New look, same content');
      expect(
        inGroup(ProjectStatus.planning, 'Website relaunch'),
        findsOneWidget,
      );
    });

    testWidgets('the button opens it too, on the side being shown', (
      tester,
    ) async {
      await open(tester);
      ProviderScope.containerOf(tester.element(find.byType(ProjectsScreen)))
          .read(environmentFilterProvider.notifier)
          .set(EnvironmentFilter.personal);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('projects-new')));
      await settleApp(tester);
      await tester.enterText(find.byKey(const Key('project-name')), 'Garden');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await settleApp(tester);
      final p = (await tester.runAsync(
        () => projects.watchAll().first,
      ))!.single;
      expect(p.environment, LifeEnvironment.personal);
    });

    testWidgets('what can’t be saved says why, and clears as it’s fixed', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('projects-new')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('project-save')));
      await settleApp(tester);
      expect(find.text('Give the project a name.'), findsOneWidget);
      expect(find.byKey(const Key('project-editor')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('project-name')), 'Site');
      await settleApp(tester);
      expect(find.byKey(const Key('project-problem')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await settleApp(tester);
      expect(await tester.runAsync(() => projects.watchAll().first), isEmpty);
    });

    testWidgets('click a project to change it; its side is fixed; a date '
        'can be cleared', (tester) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
        deadline: today.addDays(10),
      );
      await open(tester);
      await tester.tap(find.byKey(ValueKey('project-edit-$id')));
      await settleApp(tester);
      expect(find.text('Edit project'), findsOneWidget);
      // (its side doesn't change here)
      await tester.tap(find.text('PERSONAL').last, warnIfMissed: false);
      await tester.enterText(
        find.byKey(const Key('project-name')),
        'Website relaunch 2',
      );
      await tester.tap(find.byKey(const Key('project-deadline-clear')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('project-save')));
      await settleApp(tester);
      expect(find.text('Saved “Website relaunch 2”.'), findsOneWidget);
      final p = await get(tester, id);
      expect(p.name, 'Website relaunch 2');
      expect(p.environment, LifeEnvironment.work);
      expect(p.deadline, isNull);
    });

    testWidgets('fits the smallest window', (tester) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
        startDate: today,
        deadline: today.addDays(10),
      );
      await open(tester, size: const Size(1100, 700));
      await tester.tap(find.byKey(ValueKey('project-edit-$id')));
      await settleApp(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('project-start-clear')), findsOneWidget);
    });
  });

  group('the dashboard', () {
    Future<String> seeded() async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
        description: 'New look, same content',
        priority: Priority.high,
        deadline: today.addDays(-2),
      );
      final done = await tasks.create(
        title: 'Wireframes',
        environment: LifeEnvironment.work,
        projectId: id,
      );
      await tasks.setStatus(done, TaskStatus.completed);
      await tasks.create(
        title: 'Copy',
        environment: LifeEnvironment.work,
        projectId: id,
        dueAt: today.addDays(-1),
      );
      await tasks.create(
        title: 'Launch',
        environment: LifeEnvironment.work,
        projectId: id,
        dueAt: today.addDays(5),
      );
      await tasks.create(
        title: 'Analytics',
        environment: LifeEnvironment.work,
        projectId: id,
      );
      return id;
    }

    String tile(WidgetTester tester, String key) => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data)
        .join(' | ');

    testWidgets('a click opens it: numbers, dates, open tasks, history', (
      tester,
    ) async {
      final id = await seeded();
      await open(tester);
      await tester.tap(find.byKey(ValueKey('project-open-$id')));
      await settleApp(tester);
      expect(find.byKey(const Key('project-dashboard')), findsOneWidget);
      expect(tile(tester, 'project-tile-progress'), contains('25%'));
      expect(tile(tester, 'project-tile-progress'), contains('1 of 4 tasks'));
      expect(tile(tester, 'project-tile-completed'), contains('| 1'));
      expect(tile(tester, 'project-tile-remaining'), contains('| 3'));
      expect(tile(tester, 'project-tile-overdue'), contains('| 1'));
      final dates = tester
          .widget<Text>(find.byKey(const Key('project-dates')))
          .data!;
      expect(dates, startsWith('Work · Was due '));
      expect(dates, endsWith('High priority'));
      expect(find.text('New look, same content'), findsOneWidget);
      // Open tasks, soonest deadline first, the undated one last; not the
      // finished one.
      final inTasks = find.byKey(const Key('project-tasks'));
      double y(String title) => tester
          .getTopLeft(find.descendant(of: inTasks, matching: find.text(title)))
          .dy;
      expect(y('Copy'), lessThan(y('Launch')));
      expect(y('Launch'), lessThan(y('Analytics')));
      expect(
        find.descendant(of: inTasks, matching: find.text('Wireframes')),
        findsNothing,
      );
      expect(find.textContaining('Overdue · '), findsOneWidget);
      // History.
      final history = find.byKey(const Key('project-activity'));
      await tester.scrollUntilVisible(
        history,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('project-dashboard')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        find.descendant(of: history, matching: find.text('Project created')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: history,
          matching: find.text('Task “Wireframes”: completed'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a task opens its details; Edit changes the project; back '
        'returns to the list', (tester) async {
      final id = await seeded();
      await open(tester);
      await tester.tap(find.byKey(ValueKey('project-open-$id')));
      await settleApp(tester);
      await tester.tap(find.text('Launch'));
      await settleApp(tester);
      expect(find.byType(TaskDetailPanel), findsOneWidget);
      await tester.tap(find.byKey(const Key('project-edit')));
      await settleApp(tester);
      await tester.enterText(
        find.byKey(const Key('project-name')),
        'Website 2',
      );
      await tester.tap(find.byKey(const Key('project-save')));
      await settleApp(tester);
      expect(find.text('Website 2'), findsWidgets);
      await tester.tap(find.byKey(const Key('project-back')));
      await settleApp(tester);
      expect(find.byKey(const Key('projects-list')), findsOneWidget);
      expect(find.byKey(const Key('project-dashboard')), findsNothing);
    });

    testWidgets('a project with nothing says so; a deleted one too', (
      tester,
    ) async {
      final id = await projects.create(
        name: 'Garden',
        environment: LifeEnvironment.personal,
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
      );
      expect(tile(tester, 'project-tile-progress'), contains('No tasks yet'));
      expect(find.byKey(const Key('project-tasks-empty')), findsOneWidget);
      await tester.runAsync(() => projects.softDelete(id));
      await settleApp(tester);
      expect(find.byKey(const Key('project-gone')), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'All projects'));
      await settleApp(tester);
      expect(find.byKey(const Key('projects-empty')), findsOneWidget);
    });

    for (final size in [const Size(1440, 900), const Size(1100, 700)]) {
      // The default glass and none at all.
      for (final glass in [const AppSettings().glassIntensity, 0.0]) {
        testWidgets('a late project’s status reads in the light theme '
            '(${size.width.toInt()}x${size.height.toInt()}, glass $glass)', (
          tester,
        ) async {
          final id = await projects.create(
            name: 'Website relaunch',
            environment: LifeEnvironment.work,
            deadline: today.addDays(-2),
          );
          await pumpPersonalOs(
            tester,
            db: db,
            dataDir: tmp,
            location: '/projects',
            size: size,
            settings: AppSettings(
              themeMode: AppThemeMode.light,
              glassIntensity: glass,
            ),
          );
          final status = (await get(tester, id)).status.label;
          await tester.tap(find.byKey(ValueKey('project-open-$id')));
          await settleApp(tester);
          final pill = find.ancestor(
            of: find.descendant(
              of: find.byType(PageHeader),
              matching: find.text(status),
            ),
            matching: find.byType(Pill),
          );
          expect(tester.widget<Pill>(pill).color, AppPalette.warning);
          expect(tester.widget<Pill>(pill).onCard, isFalse);
          // It sits on the page itself, in the header, with no card behind
          // it: measured against the page and its tint under every glow at
          // full strength.
          expectReadablePill(tester, status, within: find.byType(PageHeader));
        });
      }
    }

    // The default glass and none at all.
    for (final glass in [const AppSettings().glassIntensity, 0.0]) {
      testWidgets('a late project’s dates and overdue task read in the light '
          'theme (glass $glass)', (tester) async {
        final now = DateTime(2026, 3, 10, 14);
        final id = await projects.create(
          name: 'Website relaunch',
          environment: LifeEnvironment.work,
          deadline: DateTime(2026, 3, 8),
        );
        await tasks.create(
          title: 'Write the copy',
          environment: LifeEnvironment.work,
          projectId: id,
          dueAt: DateTime(2026, 3, 9),
        );
        await pumpPersonalOs(
          tester,
          db: db,
          dataDir: tmp,
          location: '/projects',
          settings: AppSettings(
            themeMode: AppThemeMode.light,
            glassIntensity: glass,
          ),
          overrides: [nowProvider.overrideWithValue(now)],
        );
        await tester.tap(find.byKey(ValueKey('project-open-$id')));
        await settleApp(tester);
        final dates = find.byKey(const Key('project-dates'));
        expect(tester.widget<Text>(dates).data, startsWith('Work · Was due '));
        // It sits on the page, in the header: measured against the glows
        // as painted there.
        expect(
          contrastBehind(tester, dates, glows: Glows.asPainted),
          greaterThanOrEqualTo(4.5),
          reason: 'the dates line',
        );
        final overdue = find.textContaining('Overdue · ');
        expect(overdue, findsOneWidget);
        expect(
          contrastBehind(tester, overdue),
          greaterThanOrEqualTo(4.5),
          reason: 'the overdue task on its card',
        );
      });
    }

    testWidgets('fits the smallest window', (tester) async {
      final id = await seeded();
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
        size: const Size(1100, 700),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('project-tile-overdue')), findsOneWidget);
    });
  });

  group('tags and notes', () {
    Future<String> openDashboard(WidgetTester tester, {Size? size}) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
        size: size ?? const Size(1440, 900),
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('project-notes-field')),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('project-dashboard')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      return id;
    }

    Future<List<Tag>> tagsOf(WidgetTester tester, String id) async =>
        (await tester.runAsync(() => projects.watchProjectTags(id).first))!;

    testWidgets('add a tag, then take it off', (tester) async {
      final id = await openDashboard(tester);
      await tester.enterText(
        find.byKey(const Key('project-add-tag')),
        '#client',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      final tag = (await tagsOf(tester, id)).single;
      expect(tag.name, 'client');
      expect(find.text('#client  ×'), findsOneWidget);
      // (the field is ready for the next one)
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('project-add-tag')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.tap(find.byKey(ValueKey('project-tag-${tag.id}')));
      await settleApp(tester);
      expect(await tagsOf(tester, id), isEmpty);
      expect(find.text('#client  ×'), findsNothing);
    });

    testWidgets('a failed tag removal logs the operation, never the tag', (
      tester,
    ) async {
      final logs = Directory(p.join(tmp.path, 'logs'));
      await tester.runAsync(() => log.init(logs));
      addTearDown(log.close);
      final id = await openDashboard(tester);
      await tester.enterText(
        find.byKey(const Key('project-add-tag')),
        '#alexdoe',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      final tag = (await tagsOf(tester, id)).single;
      // Taking a tag off fails, the way a full disk would.
      await tester.runAsync(
        () => db.customStatement(
          'CREATE TRIGGER refuse_untag BEFORE DELETE ON project_tags '
          "BEGIN SELECT RAISE(ABORT, 'refused by test'); END",
        ),
      );
      await tester.tap(find.byKey(ValueKey('project-tag-${tag.id}')));
      await settleApp(tester);
      expect(find.textContaining("Couldn't remove #alexdoe"), findsOneWidget);

      await log.flush();
      final written = File(
        p.join(logs.path, 'personal_os.log'),
      ).readAsStringSync();
      expect(written, contains('project action failed: remove the tag'));
      expect(written, isNot(contains('alexdoe')));
    });

    testWidgets('a tag that is too long says so and stays typed', (
      tester,
    ) async {
      final id = await openDashboard(tester);
      await tester.enterText(
        find.byKey(const Key('project-add-tag')),
        'a' * 51,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleApp(tester);
      expect(
        find.text('Tags can be up to 50 characters. Shorten it.'),
        findsOneWidget,
      );
      expect(await tagsOf(tester, id), isEmpty);
      expect(find.text('a' * 51), findsOneWidget);
    });

    testWidgets('notes are saved with Ctrl+Enter, and on leaving the field', (
      tester,
    ) async {
      final id = await openDashboard(tester);
      String state() => tester
          .widget<Text>(find.byKey(const Key('project-notes-state')))
          .data!;
      await tester.tap(find.byKey(const Key('project-notes-field')));
      await tester.enterText(
        find.byKey(const Key('project-notes-field')),
        'Call Sam first',
      );
      await tester.pump();
      expect(state(), 'Not saved yet');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await settleApp(tester);
      expect((await get(tester, id)).notes, 'Call Sam first');
      expect(state(), isEmpty);

      await tester.enterText(
        find.byKey(const Key('project-notes-field')),
        'Call Sam first, then Alex',
      );
      await tester.pump();
      // Leaving the field (to the tag field) saves.
      await tester.tap(find.byKey(const Key('project-add-tag')));
      await settleApp(tester);
      expect((await get(tester, id)).notes, 'Call Sam first, then Alex');
      expect(state(), isEmpty);
    });

    testWidgets('notes save themselves a moment after the typing stops', (
      tester,
    ) async {
      final id = await openDashboard(tester);
      await tester.tap(find.byKey(const Key('project-notes-field')));
      await tester.enterText(
        find.byKey(const Key('project-notes-field')),
        'Typed and left alone',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect((await get(tester, id)).notes, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      await settleApp(tester);
      expect((await get(tester, id)).notes, 'Typed and left alone');
      expect(
        tester.widget<Text>(find.byKey(const Key('project-notes-state'))).data,
        isEmpty,
      );
    });

    testWidgets('leaving a project just deleted, with notes typed, says '
        'nothing about them', (tester) async {
      final id = await openDashboard(tester);
      await tester.tap(find.byKey(const Key('project-notes-field')));
      await tester.enterText(
        find.byKey(const Key('project-notes-field')),
        'Typed, then deleted',
      );
      await tester.pump();
      await tester.runAsync(() => projects.softDelete(id));
      await settleApp(tester);
      expect(find.byKey(const Key('project-gone')), findsOneWidget);
      expect(find.textContaining('weren’t saved'), findsNothing);
    });

    testWidgets('notes not yet saved are saved on leaving the page', (
      tester,
    ) async {
      final id = await openDashboard(tester);
      await tester.tap(find.byKey(const Key('project-notes-field')));
      await tester.enterText(
        find.byKey(const Key('project-notes-field')),
        'Typed, then left',
      );
      await tester.pump();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/projects');
      await settleApp(tester);
      expect((await get(tester, id)).notes, 'Typed, then left');
    });

    testWidgets('fits the smallest window', (tester) async {
      await openDashboard(tester, size: const Size(1100, 700));
      expect(tester.takeException(), isNull);
    });
  });

  group('milestones', () {
    Future<String> openDashboard(WidgetTester tester, {Size? size}) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
        size: size ?? const Size(1440, 900),
      );
      return id;
    }

    Future<List<Milestone>> all(WidgetTester tester, String id) async =>
        (await tester.runAsync(() => projects.watchMilestones(id).first))!;

    testWidgets('none yet says so; add one; what can’t be saved says why', (
      tester,
    ) async {
      final id = await openDashboard(tester);
      expect(find.byKey(const Key('project-milestones-empty')), findsOneWidget);
      await tester.tap(find.byKey(const Key('milestone-add')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('milestone-save')));
      await settleApp(tester);
      expect(find.text('Give the milestone a name.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('milestone-title')), 'Beta');
      await settleApp(tester);
      expect(find.byKey(const Key('milestone-problem')), findsNothing);
      await tester.tap(find.byKey(const Key('milestone-save')));
      await settleApp(tester);
      expect(find.byKey(const Key('milestone-editor')), findsNothing);
      expect(find.text('Milestone added: “Beta”.'), findsOneWidget);
      final m = (await all(tester, id)).single;
      expect(m.title, 'Beta');
      expect(m.dueDate, isNull);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('milestone-${m.id}')),
          matching: find.text('No date'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('listed soonest first with what is late; tick one, with '
        'Undo; reached ones go last', (tester) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      final late = await projects.addMilestone(
        id,
        'Design signed off',
        dueDate: today.addDays(-3),
      );
      await projects.addMilestone(id, 'Beta', dueDate: today.addDays(10));
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
      );
      double y(String title) => tester.getTopLeft(find.text(title)).dy;
      expect(y('Design signed off'), lessThan(y('Beta')));
      expect(find.textContaining('Was due'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('milestone-check-$late')));
      await settleApp(tester);
      expect(find.text('Reached: “Design signed off”.'), findsOneWidget);
      expect(
        (await all(tester, id)).firstWhere((m) => m.id == late).completedAt,
        isNotNull,
      );
      expect(y('Beta'), lessThan(y('Design signed off')));
      expect(find.text('Reached today'), findsOneWidget);
      // (the date sits at the row's end, by the remove button)
      expect(
        tester.getTopRight(find.text('Reached today')).dx,
        greaterThan(
          tester.getTopLeft(find.byKey(ValueKey('milestone-delete-$late'))).dx -
              24,
        ),
      );
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(
        (await all(tester, id)).firstWhere((m) => m.id == late).completedAt,
        isNull,
      );
      expect(y('Design signed off'), lessThan(y('Beta')));
    });

    testWidgets('the tick works from the keyboard', (tester) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      final m = await projects.addMilestone(id, 'Beta');
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
      );
      Focus.of(
        tester.element(
          find
              .descendant(
                of: find.byKey(ValueKey('milestone-check-$m')),
                matching: find.byType(AnimatedContainer),
              )
              .first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settleApp(tester);
      expect((await all(tester, id)).single.completedAt, isNotNull);
    });

    testWidgets('Undo after its project is deleted says why it can’t', (
      tester,
    ) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      final m = await projects.addMilestone(id, 'Beta');
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
      );
      await tester.tap(find.byKey(ValueKey('milestone-delete-$m')));
      await settleApp(tester);
      await tester.runAsync(() => projects.softDelete(id));
      await settleApp(tester);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(
        find.text('Its project no longer exists, so “Beta” can’t be put back.'),
        findsOneWidget,
      );
      expect(await all(tester, id), isEmpty);
    });

    testWidgets('click one to change it; remove it, with Undo', (tester) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      final m = await projects.addMilestone(
        id,
        'Beta',
        dueDate: today.addDays(10),
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
      );
      await tester.tap(find.byKey(ValueKey('milestone-edit-$m')));
      await settleApp(tester);
      expect(find.text('Edit milestone'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('milestone-title')),
        'Public beta',
      );
      await tester.tap(find.byKey(const Key('milestone-date-clear')));
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('milestone-save')));
      await settleApp(tester);
      var now = (await all(tester, id)).single;
      expect(now.title, 'Public beta');
      expect(now.dueDate, isNull);

      await tester.tap(find.byKey(ValueKey('milestone-delete-$m')));
      await settleApp(tester);
      expect(find.text('Removed “Public beta”.'), findsOneWidget);
      expect(await all(tester, id), isEmpty);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      now = (await all(tester, id)).single;
      expect(now.id, m);
      expect(now.title, 'Public beta');
      expect(find.text('Public beta'), findsOneWidget);
    });

    testWidgets('fits the smallest window', (tester) async {
      final id = await projects.create(
        name: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      await projects.addMilestone(
        id,
        'A milestone with quite a long name that has to shorten somewhere '
        'before it runs into its date',
        dueDate: today.addDays(-3),
      );
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: '/projects?id=$id',
        size: const Size(1100, 700),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('milestone-add')));
      await settleApp(tester);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('move to another status, with Undo', (tester) async {
    final id = await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.work,
    );
    await open(tester);
    await tester.tap(find.byKey(ValueKey('project-status-$id')));
    await settleApp(tester);
    // (not offered: the status it already has)
    expect(
      find.widgetWithText(PopupMenuItem<ProjectStatus>, 'Active'),
      findsNothing,
    );
    await tester.tap(find.text('On Hold').last);
    await settleApp(tester);
    expect((await get(tester, id)).status, ProjectStatus.onHold);
    expect(inGroup(ProjectStatus.onHold, 'Website relaunch'), findsOneWidget);
    expect(find.text('“Website relaunch” is now On Hold.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect((await get(tester, id)).status, ProjectStatus.active);
    expect(inGroup(ProjectStatus.active, 'Website relaunch'), findsOneWidget);
  });

  testWidgets('archived projects are hidden until shown', (tester) async {
    await projects.create(
      name: 'Old site',
      environment: LifeEnvironment.work,
      status: ProjectStatus.archived,
    );
    await open(tester);
    expect(find.text('Old site'), findsNothing);
    expect(find.text('Only archived projects'), findsOneWidget);
    await tester.tap(find.byKey(const Key('projects-show-archived')));
    await settleApp(tester);
    expect(inGroup(ProjectStatus.archived, 'Old site'), findsOneWidget);
    await tester.tap(find.byKey(const Key('projects-show-archived')));
    await settleApp(tester);
    expect(find.text('Old site'), findsNothing);
  });

  testWidgets('a task keeps its project’s name when the project is '
      'archived, in the list and in its details', (tester) async {
    final id = await projects.create(
      name: 'Old site',
      environment: LifeEnvironment.work,
      status: ProjectStatus.archived,
    );
    await projects.create(name: 'New site', environment: LifeEnvironment.work);
    await tasks.create(
      title: 'Export the posts',
      environment: LifeEnvironment.work,
      projectId: id,
    );
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    expect(find.text('Old site'), findsWidgets);
    await tester.tap(find.text('Export the posts'));
    await settleApp(tester);
    expect(
      find.descendant(
        of: find.byType(TaskDetailPanel),
        matching: find.text('Old site'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(TaskDetailPanel),
        matching: find.text('No project'),
      ),
      findsNothing,
    );
  });

  testWidgets('delete keeps its tasks, with Undo', (tester) async {
    final id = await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.work,
    );
    final task = await tasks.create(
      title: 'Copy',
      environment: LifeEnvironment.work,
      projectId: id,
    );
    await open(tester);
    await tester.tap(find.byKey(ValueKey('project-delete-$id')));
    await settleApp(tester);
    expect(find.text('Website relaunch'), findsNothing);
    expect((await get(tester, id)).deletedAt, isNotNull);
    final kept = await tester.runAsync(() => tasks.getTask(task));
    expect(kept?.deletedAt, isNull);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect((await get(tester, id)).deletedAt, isNull);
    expect(find.text('Website relaunch'), findsOneWidget);
  });

  testWidgets('follows the Work/Personal view', (tester) async {
    await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.work,
    );
    await projects.create(
      name: 'Garden',
      environment: LifeEnvironment.personal,
    );
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProjectsScreen)),
    );
    container
        .read(environmentFilterProvider.notifier)
        .set(EnvironmentFilter.personal);
    await settleApp(tester);
    expect(find.text('Garden'), findsOneWidget);
    expect(find.text('Website relaunch'), findsNothing);
    // (one environment shown: its name isn't repeated on every row)
    expect(find.textContaining('Personal ·'), findsNothing);
  });

  testWidgets('fits the smallest window', (tester) async {
    final id = await projects.create(
      name: 'A project with quite a long name that has to shorten somewhere',
      environment: LifeEnvironment.work,
      priority: Priority.high,
      deadline: today.addDays(-2),
    );
    await tasks.create(
      title: 'Copy',
      environment: LifeEnvironment.work,
      projectId: id,
      dueAt: today.addDays(-1),
    );
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    expect(find.byKey(ValueKey('project-$id')), findsOneWidget);
  });
}
