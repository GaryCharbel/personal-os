import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/features/projects/presentation/projects_screen.dart';
import 'package:personal_os/features/tasks/presentation/task_detail_panel.dart';

import '../helpers/app_harness.dart';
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
