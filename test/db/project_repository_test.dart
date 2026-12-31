import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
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

  test('moving a project drops blocked-by links to tasks that stay behind, '
      'and keeps the ones between its own tasks', () async {
    const work = LifeEnvironment.work;
    final project = await projects.create(
      name: 'Website relaunch',
      environment: work,
    );
    final design = await tasks.create(
      title: 'Design the home page',
      environment: work,
      projectId: project,
    );
    final build = await tasks.create(
      title: 'Build the home page',
      environment: work,
      projectId: project,
    );
    final brief = await tasks.create(
      title: 'Write the brief',
      environment: work,
    );
    final launch = await tasks.create(title: 'Announce it', environment: work);
    await tasks.addDependency(build, design); // both move: kept
    await tasks.addDependency(design, brief); // brief stays: dropped
    await tasks.addDependency(launch, build); // launch stays: dropped

    final along = await projects.moveToEnvironment(
      project,
      LifeEnvironment.personal,
    );

    expect(along.links, 2, reason: 'the two to tasks that stay');
    expect((await tasks.watchDependencies(build).first).map((t) => t.id), [
      design,
    ]);
    expect(await tasks.watchDependencies(design).first, isEmpty);
    expect(await tasks.watchDependencies(launch).first, isEmpty);
    expect(await tasks.watchBlockedIds().first, {build});
  });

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

    // Status and a field in one save: both are in the history.
    expect(
      await projects.edit(
        id,
        name: 'Acme 2',
        description: 'New site',
        status: ProjectStatus.completed,
        priority: Priority.high,
        color: 0xFF14B8A6,
        startDate: DateTime(2026, 12, 1),
        deadline: DateTime(2027, 1, 20),
      ),
      isTrue,
    );
    Future<List<String>> history() async => [
      for (final a in await db.select(db.activityLogs).get()) a.action,
    ];
    final log = await history();
    expect(log.where((a) => a == 'edited'), hasLength(2));
    expect(log, contains('status → Completed'));
    // Saved again unchanged: nothing written, nothing logged.
    final before = (await projects.getProject(id))!;
    expect(
      await projects.edit(
        id,
        name: 'Acme 2',
        description: 'New site',
        status: ProjectStatus.completed,
        priority: Priority.high,
        color: 0xFF14B8A6,
        startDate: DateTime(2026, 12, 1),
        deadline: DateTime(2027, 1, 20),
      ),
      isTrue,
    );
    expect(await history(), hasLength(log.length));
    expect((await projects.getProject(id))!.updatedAt, before.updatedAt);

    await projects.softDelete(id);
    expect(await edit(), isFalse);
    expect((await projects.getProject(id))!.status, ProjectStatus.completed);
  });

  test(
    'an edit keeps a date stored with a time when its day is unchanged',
    () async {
      final id = await projects.create(
        name: 'Acme',
        environment: LifeEnvironment.work,
        startDate: DateTime(2026, 12, 3, 15, 30),
        deadline: DateTime(2027, 1, 20, 18),
      );
      Future<void> edit({required DateTime deadline}) => projects.edit(
        id,
        name: 'Acme renamed',
        description: '',
        status: ProjectStatus.active,
        priority: Priority.none,
        color: 0xFF4D8DFF,
        startDate: DateTime(2026, 12, 3),
        deadline: deadline,
      );
      await edit(deadline: DateTime(2027, 1, 20));
      var p = (await projects.getProject(id))!;
      expect(p.name, 'Acme renamed');
      expect(p.startDate!.toLocal(), DateTime(2026, 12, 3, 15, 30));
      expect(p.deadline!.toLocal(), DateTime(2027, 1, 20, 18));
      // Another day is taken as picked.
      await edit(deadline: DateTime(2027, 1, 21));
      p = (await projects.getProject(id))!;
      expect(p.deadline!.toLocal(), DateTime(2027, 1, 21));
      expect(p.startDate!.toLocal(), DateTime(2026, 12, 3, 15, 30));
    },
  );

  test('a project’s history: newest first within a second too; a task '
      'deleted and restored is in it; so is the project’s restore', () async {
    final activity = ActivityRepository(db);
    final id = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    final task = await tasks.create(
      title: 'Copy',
      environment: LifeEnvironment.work,
      projectId: id,
    );
    await tasks.softDelete([task]);
    await tasks.restore([task]);
    await projects.softDelete(id);
    await projects.restore(id);
    final log = await activity.watchForProject(id).first;
    expect(
      [for (final a in log) '${a.entityType.name} ${a.action} ${a.details}'],
      [
        'project restored ',
        'project deleted ',
        'task restored Copy',
        'task deleted Copy',
        'task created Copy',
        'project created Acme',
      ],
    );
  });

  test('milestones: added, edited, reached, removed and put back, each in '
      'the project’s history', () async {
    final activity = ActivityRepository(db);
    final id = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    final m = await projects.addMilestone(
      id,
      ' Beta ',
      dueDate: DateTime(2026, 12, 20, 15),
    );
    var now = (await projects.getMilestone(m))!;
    expect(now.title, 'Beta');
    expect(now.completedAt, isNull);

    // The same day keeps the stored time; an unchanged save does nothing.
    expect(
      await projects.editMilestone(
        m,
        title: 'Beta',
        dueDate: DateTime(2026, 12, 20),
      ),
      isTrue,
    );
    expect(
      (await projects.getMilestone(m))!.dueDate!.toLocal(),
      DateTime(2026, 12, 20, 15),
    );
    expect(
      await projects.editMilestone(
        m,
        title: 'Public beta',
        dueDate: DateTime(2026, 12, 22),
      ),
      isTrue,
    );
    now = (await projects.getMilestone(m))!;
    expect(now.title, 'Public beta');
    expect(now.dueDate!.toLocal(), DateTime(2026, 12, 22));

    final reachedAt = DateTime(2026, 12, 18, 10);
    expect(await projects.setMilestoneReached(m, reachedAt), isTrue);
    expect((await projects.getMilestone(m))!.completedAt!.toLocal(), reachedAt);
    // Already reached: nothing more is logged.
    expect(await projects.setMilestoneReached(m, DateTime.now()), isTrue);
    expect((await projects.getMilestone(m))!.completedAt!.toLocal(), reachedAt);
    expect(await projects.setMilestoneReached(m, null), isTrue);
    expect((await projects.getMilestone(m))!.completedAt, isNull);

    now = (await projects.getMilestone(m))!;
    final removed = await projects.deleteMilestone(m);
    expect(removed?.title, 'Public beta');
    expect(await projects.getMilestone(m), isNull);
    // Gone: nothing is written or logged by any of these.
    expect(await projects.deleteMilestone(m), isNull);
    expect(await projects.setMilestoneReached(m, DateTime.now()), isFalse);
    expect(await projects.editMilestone(m, title: 'x', dueDate: null), isFalse);
    expect(await projects.restoreMilestone(now), isTrue);
    // (already back: not logged twice)
    expect(await projects.restoreMilestone(now), isTrue);
    final back = (await projects.getMilestone(m))!;
    expect(back.title, 'Public beta');
    expect(back.dueDate, now.dueDate);

    final log = await activity.watchForProject(id).first;
    expect(
      [for (final a in log) '${a.action} ${a.details}'],
      [
        'milestone restored Public beta',
        'milestone removed Public beta',
        'milestone reopened Public beta',
        'milestone reached Public beta',
        'milestone edited Public beta',
        'milestone added Beta',
        'created Acme',
      ],
    );
  });

  /// Archive → Delete forever (no attachments involved).
  Future<void> purgeForever(String id) => ArchivePurgeRepository(
    db,
    AttachmentRepository(db, () async => Directory.systemTemp),
  ).purge(EntityType.project, id);

  test('deleting a project for good removes its milestones', () async {
    final id = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    final m = await projects.addMilestone(id, 'Beta');
    await projects.softDelete(id);
    await purgeForever(id);
    expect(await projects.getMilestone(m), isNull);
  });

  test(
    'a milestone of a deleted project is neither changed nor put back',
    () async {
      final activity = ActivityRepository(db);
      final id = await projects.create(
        name: 'Acme',
        environment: LifeEnvironment.work,
      );
      final kept = await projects.addMilestone(id, 'Beta');
      final gone = await projects.addMilestone(id, 'Launch');
      final removed = (await projects.deleteMilestone(gone))!;
      await projects.softDelete(id);
      final before = (await activity.watchForProject(id).first).length;
      expect(
        await projects.editMilestone(kept, title: 'Beta 2', dueDate: null),
        isFalse,
      );
      expect(await projects.restoreMilestone(removed), isFalse);
      expect((await projects.getMilestone(kept))!.title, 'Beta');
      expect(await projects.getMilestone(gone), isNull);
      expect(await activity.watchForProject(id).first, hasLength(before));
      // Its project deleted for good: still a plain "no", not an error.
      await purgeForever(id);
      expect(await projects.restoreMilestone(removed), isFalse);
    },
  );

  test('tags: by name on the project’s side, added once, taken off; the '
      'tag itself stays', () async {
    final id = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    final personal = await tags.getOrCreate('client', LifeEnvironment.personal);
    expect(await projects.addTag(id, ' #Client '), isTrue);
    expect(await projects.addTag(id, 'client'), isTrue);
    expect(await projects.addTag(id, 'web'), isTrue);
    var mine = await projects.watchProjectTags(id).first;
    expect(mine.map((t) => t.name), ['Client', 'web']);
    // (its own side's tag, not the other side's of the same name)
    expect(mine.first.id, isNot(personal.id));
    expect(mine.first.environment, LifeEnvironment.work);

    // Capitals outside ASCII match too (SQLite alone wouldn't).
    expect(await projects.addTag(id, 'École'), isTrue);
    expect(await projects.addTag(id, 'école'), isTrue);
    expect((await projects.watchProjectTags(id).first).map((t) => t.name), [
      'Client',
      'web',
      'École',
    ]);
    final ecole = await tags.getOrCreate('ÉCOLE', LifeEnvironment.work);
    expect(ecole.name, 'École');
    await projects.removeTag(id, ecole.id);

    await projects.removeTag(id, mine.first.id);
    mine = await projects.watchProjectTags(id).first;
    expect(mine.map((t) => t.name), ['web']);
    final all = await tags.watchAll(environment: LifeEnvironment.work).first;
    expect(all.map((t) => t.name), containsAll(['Client', 'web']));

    await projects.softDelete(id);
    expect(await projects.addTag(id, 'late'), isFalse);
    expect(
      (await tags.watchAll(environment: LifeEnvironment.work).first).map(
        (t) => t.name,
      ),
      isNot(contains('late')),
    );
  });

  test('notes: saved and logged once; unchanged or on a deleted project, '
      'nothing', () async {
    final activity = ActivityRepository(db);
    final id = await projects.create(
      name: 'Acme',
      environment: LifeEnvironment.work,
    );
    expect(await projects.setNotes(id, 'Call Sam first'), isTrue);
    expect(await projects.setNotes(id, 'Call Sam first'), isTrue);
    expect((await projects.getProject(id))!.notes, 'Call Sam first');
    Future<int> entries() async => (await activity.watchForProject(id).first)
        .where((a) => a.action == 'notes edited')
        .length;
    expect(await entries(), 1);
    // Typed on in the same sitting: saved, under the same history entry.
    expect(await projects.setNotes(id, 'Call Sam first, then Alex'), isTrue);
    expect((await projects.getProject(id))!.notes, 'Call Sam first, then Alex');
    expect(await entries(), 1);
    // Something else happened in between: a new entry.
    await projects.setStatus(id, ProjectStatus.onHold);
    expect(await projects.setNotes(id, 'Call Sam first'), isTrue);
    expect(await entries(), 2);
    await projects.softDelete(id);
    expect(await projects.setNotes(id, 'Too late'), isFalse);
    expect((await projects.getProject(id))!.notes, 'Call Sam first');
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
