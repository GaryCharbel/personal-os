import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/services/focus_totals.dart';

import '../helpers/test_db.dart';

/// Deletes forever, the way the Archive does.
Future<void> forever(AppDatabase db, EntityType type, String id) =>
    ArchivePurgeRepository(
      db,
      AttachmentRepository(db, () async => Directory.systemTemp),
    ).purge(type, id);

void main() {
  late AppDatabase db;
  late FocusRepository focus;
  late TaskRepository tasks;
  late ProjectRepository projects;
  // The injected clock: tests move it by hand.
  var now = DateTime(2026, 5, 4, 9);
  final from = DateTime(2026, 5, 4), to = DateTime(2026, 5, 5);

  setUp(() {
    db = newTestDatabase();
    focus = FocusRepository(db, clock: () => now);
    final activity = ActivityRepository(db);
    tasks = TaskRepository(db, activity);
    projects = ProjectRepository(db, activity);
  });
  tearDown(() => db.close());

  Future<void> session(
    DateTime start,
    Duration length, {
    String? taskId,
    LifeEnvironment env = LifeEnvironment.work,
  }) async {
    now = start;
    final id = await focus.start(
      mode: FocusMode.stopwatch,
      taskId: taskId,
      env: env,
    );
    now = start.add(length);
    await focus.stop(id);
  }

  Future<List<FocusSlice>> between({LifeEnvironment? env}) =>
      focus.watchBetween(from, to, environment: env).first;

  const ten = Duration(minutes: 10);

  test('from the first midnight up to, not including, the last', () async {
    Duration minutes(int n) => Duration(minutes: n);
    await session(DateTime(2026, 5, 3, 23, 49, 59), minutes(1));
    await session(from, minutes(2));
    await session(DateTime(2026, 5, 4, 23, 49), minutes(3));
    await session(to, minutes(4));
    expect([for (final s in await between()) s.focused.inMinutes], [2, 3]);
  });

  test('a session crossing midnight counts whole for the day it started, '
      "as in the day's list", () async {
    await session(DateTime(2026, 5, 3, 23, 50), const Duration(minutes: 30));
    await session(DateTime(2026, 5, 4, 23, 50), const Duration(minutes: 40));
    final slices = await between();
    expect(slices.single.focused, const Duration(minutes: 40));
    final list = await focus.watchDay(from).first;
    expect(list.single.session.startedAt, DateTime(2026, 5, 4, 23, 50));
  });

  test('pauses are left out, to the second', () async {
    now = DateTime(2026, 5, 4, 9);
    final id = await focus.start(
      mode: FocusMode.stopwatch,
      env: LifeEnvironment.work,
    );
    now = now.add(const Duration(minutes: 5, seconds: 20));
    await focus.pause(id);
    now = now.add(const Duration(minutes: 30));
    await focus.resume(id);
    now = now.add(const Duration(minutes: 2, seconds: 5));
    await focus.stop(id);
    expect(
      (await between()).single.focused,
      const Duration(minutes: 7, seconds: 25),
    );
  });

  test('an open session is left out until it stops', () async {
    now = DateTime(2026, 5, 4, 9);
    final id = await focus.start(
      mode: FocusMode.stopwatch,
      env: LifeEnvironment.work,
    );
    expect(await between(), isEmpty);
    now = now.add(ten);
    await focus.stop(id);
    expect(await between(), hasLength(1));
  });

  test('only the side asked for', () async {
    await session(DateTime(2026, 5, 4, 9), ten);
    await session(DateTime(2026, 5, 4, 10), ten, env: LifeEnvironment.personal);
    expect(await between(), hasLength(2));
    for (final env in LifeEnvironment.values) {
      expect((await between(env: env)).single.environment, env);
    }
  });

  test('names of the task and project; deleted, they are marked so and '
      'keep them; deleted for good, only the time is left', () async {
    final p = await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.work,
    );
    final t = await tasks.create(
      title: 'Write the FAQ',
      environment: LifeEnvironment.work,
      projectId: p,
    );
    await session(DateTime(2026, 5, 4, 9), ten, taskId: t);
    var s = (await between()).single;
    expect((s.taskId, s.taskTitle, s.taskDeleted), (t, 'Write the FAQ', false));
    expect(
      (s.projectId, s.projectName, s.projectDeleted),
      (p, 'Website relaunch', false),
    );

    await tasks.softDelete([t]);
    await projects.softDelete(p);
    s = (await between()).single;
    expect((s.taskTitle, s.taskDeleted), ('Write the FAQ', true));
    expect((s.projectName, s.projectDeleted), ('Website relaunch', true));

    await forever(db, EntityType.task, t);
    await forever(db, EntityType.project, p);
    s = (await between()).single;
    expect((s.taskId, s.taskTitle, s.taskDeleted), (null, null, false));
    expect((s.projectId, s.projectName, s.projectDeleted), (null, null, false));
    expect(s.focused, ten);
  });

  test('a task with the Archived status is not a deleted one', () async {
    final t = await tasks.create(
      title: 'Write the FAQ',
      environment: LifeEnvironment.work,
    );
    await session(DateTime(2026, 5, 4, 9), ten, taskId: t);
    await tasks.setStatus(t, TaskStatus.archived);
    final s = (await between()).single;
    expect((s.taskTitle, s.taskDeleted), ('Write the FAQ', false));
  });

  test('a task moved to another project and side: the session keeps the '
      'ones it started with', () async {
    final a = await projects.create(
      name: 'Website relaunch',
      environment: LifeEnvironment.work,
    );
    final t = await tasks.create(
      title: 'Write the FAQ',
      environment: LifeEnvironment.work,
      projectId: a,
    );
    await session(DateTime(2026, 5, 4, 9), ten, taskId: t);
    await (db.update(db.tasks)..where((x) => x.id.equals(t))).write(
      const TasksCompanion(
        projectId: Value(null),
        environment: Value(LifeEnvironment.personal),
      ),
    );
    final s = (await between()).single;
    expect(s.projectName, 'Website relaunch');
    expect(s.environment, LifeEnvironment.work);
  });
}
