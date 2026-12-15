import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/tag_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late ProjectRepository projects;
  late TaskRepository tasks;
  late NoteRepository notes;
  late TagRepository tags;

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    projects = ProjectRepository(db, activity);
    tasks = TaskRepository(db, activity);
    notes = NoteRepository(db, activity);
    tags = TagRepository(db);
  });
  tearDown(() => db.close());

  test(
    'moving a project moves its tasks and notes and drops foreign tags',
    () async {
      final projectId = await projects.create(
        name: 'Side project',
        environment: LifeEnvironment.work,
      );
      final workTag = await tags.getOrCreate('dev', LifeEnvironment.work);
      final taskId = await tasks.create(
        title: 'Prototype',
        environment: LifeEnvironment.work,
        projectId: projectId,
        category: 'Engineering',
        tagIds: [workTag.id],
      );
      final noteId = await notes.create(
        environment: LifeEnvironment.work,
        title: 'Ideas',
        projectId: projectId,
      );
      await notes.setTags(noteId, [workTag.id]);

      await projects.moveToEnvironment(projectId, LifeEnvironment.personal);

      final task = (await tasks.getTask(taskId))!;
      expect(task.environment, LifeEnvironment.personal);
      expect(task.category, isNull, reason: 'categories are per environment');
      expect(await tasks.watchTaskTags(taskId).first, isEmpty);
      expect(await notes.watchNoteTags(noteId).first, isEmpty);
      expect(
        (await projects.getProject(projectId))!.environment,
        LifeEnvironment.personal,
      );
    },
  );

  test('progress counts completed and overdue tasks per project', () async {
    final projectId = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    final done = await tasks.create(
      title: 'Done',
      environment: LifeEnvironment.work,
      projectId: projectId,
    );
    await tasks.setStatus(done, TaskStatus.completed);
    await tasks.create(
      title: 'Late',
      environment: LifeEnvironment.work,
      projectId: projectId,
      dueAt: DateTime.now().subtract(const Duration(days: 2)),
    );
    final progress = (await projects.watchProgress().first)[projectId]!;
    expect(progress.total, 2);
    expect(progress.completed, 1);
    expect(progress.overdue, 1);
    expect(progress.ratio, 0.5);
  });

  test('overdue follows the task list: a date-only task is late only once '
      'its day is over, a timed one once its time has passed', () async {
    final now = DateTime(2026, 12, 15, 14);
    final projectId = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    Future<void> task(String title, DateTime due, {bool timed = false}) =>
        tasks.create(
          title: title,
          environment: LifeEnvironment.work,
          projectId: projectId,
          dueAt: due,
          hasDueTime: timed,
        );
    await task('Due today, no time', DateTime(2026, 12, 15));
    await task('Due today at 9', DateTime(2026, 12, 15, 9), timed: true);
    await task('Due today at 17', DateTime(2026, 12, 15, 17), timed: true);
    await task('Due yesterday', DateTime(2026, 12, 14));
    await tasks.create(
      title: 'No date',
      environment: LifeEnvironment.work,
      projectId: projectId,
    );
    final progress = (await projects.watchProgress(now: now).first)[projectId]!;
    expect(progress.total, 5);
    expect(progress.overdue, 2);
  });

  test('edit changes what the editor edits and logs it; a deleted project '
      'is refused', () async {
    final id = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    Future<bool> edit({ProjectStatus status = ProjectStatus.active}) =>
        projects.edit(
          id,
          name: ' Acme relaunch ',
          description: 'New site',
          status: status,
          priority: Priority.high,
          color: 0xFF14B8A6,
          startDate: DateTime(2026, 12, 1),
          deadline: DateTime(2027, 1, 20),
        );
    expect(await edit(), isTrue);
    var p = (await projects.getProject(id))!;
    expect(p.name, 'Acme relaunch');
    expect(p.description, 'New site');
    expect(p.priority, Priority.high);
    expect(p.color, 0xFF14B8A6);
    expect(p.startDate!.toLocal(), DateTime(2026, 12, 1));
    expect(p.deadline!.toLocal(), DateTime(2027, 1, 20));
    expect(p.environment, LifeEnvironment.work);
    expect(await edit(status: ProjectStatus.onHold), isTrue);
    p = (await projects.getProject(id))!;
    expect(p.status, ProjectStatus.onHold);
    final actions = [
      for (final a in await db.select(db.activityLogs).get()) a.action,
    ];
    expect(actions, containsAll(['created', 'edited', 'status → On Hold']));

    await projects.softDelete(id);
    expect(await edit(), isFalse);
    expect((await projects.getProject(id))!.status, ProjectStatus.onHold);
  });

  test('a task due on the minute is overdue as soon as the minute has '
      'started (the clock ticks a few milliseconds in)', () async {
    final projectId = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    await tasks.create(
      title: 'Due at 9',
      environment: LifeEnvironment.work,
      projectId: projectId,
      dueAt: DateTime(2026, 12, 15, 9),
      hasDueTime: true,
    );
    Future<int> overdueAt(DateTime now) async =>
        (await projects.watchProgress(now: now).first)[projectId]!.overdue;
    expect(await overdueAt(DateTime(2026, 12, 15, 9)), 0);
    expect(await overdueAt(DateTime(2026, 12, 15, 9, 0, 0, 3)), 1);
    expect(await overdueAt(DateTime(2026, 12, 15, 8, 59, 59, 999)), 0);
  });
}
