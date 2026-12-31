import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_reminder_sync.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

/// A task or project that changes side (Work or Personal) takes the
/// calendar events linked to it along, with their reminders.
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late ProjectRepository projects;
  late EventRepository events;
  late ReminderRepository reminders;

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    tasks = TaskRepository(
      db,
      activity,
      reminders: TaskReminderSync(db, reminders),
    );
    projects = ProjectRepository(db, activity);
    events = EventRepository(db, activity, reminders: reminders);
  });
  tearDown(() => db.close());

  const work = LifeEnvironment.work;
  const personal = LifeEnvironment.personal;
  final soon = DateTime.now().add(const Duration(days: 2));
  final start = DateTime(soon.year, soon.month, soon.day, 15);

  Future<String> event({
    String title = 'Design review',
    String? taskId,
    String? projectId,
    int? remind = 15,
  }) => events.create(
    title: title,
    environment: work,
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
    taskId: taskId,
    projectId: projectId,
    reminderMinutesBefore: remind,
  );

  Future<Event> get(String id) async => (await events.getEvent(id))!;

  Future<List<Reminder>> remindersOf(String eventId) =>
      (db.select(db.reminders)..where((r) => r.eventId.equals(eventId))).get();

  Future<List<ActivityLog>> historyOf(String projectId) =>
      (db.select(db.activityLogs)..where(
            (a) =>
                a.projectId.equals(projectId) &
                a.entityType.equalsValue(EntityType.event),
          ))
          .get();

  Future<List<QueuedNotification>> queue() =>
      db.select(db.notificationQueue).get();

  /// [ids] are on [env] with all their reminders, live or not.
  Future<void> expectOn(LifeEnvironment env, List<String> ids) async {
    for (final id in ids) {
      expect((await get(id)).environment, env, reason: id);
      for (final r in await remindersOf(id)) {
        expect(r.environment, env, reason: 'reminder of $id');
      }
    }
  }

  group('a task move', () {
    test('takes its events along, deleted ones and their reminders too, '
        'and leaves the project behind', () async {
      final project = await projects.create(
        name: 'Website relaunch',
        environment: work,
      );
      final task = await tasks.create(
        title: 'Send the brief',
        environment: work,
        projectId: project,
      );
      final linked = await event(taskId: task, projectId: project);
      final removed = await event(title: 'Kickoff', taskId: task);
      await events.softDelete(removed);
      final other = await event(title: 'Call Alex Doe');
      final before = await get(linked);
      final queued = await queue();
      expect(await remindersOf(removed), isNotEmpty);

      final along = await tasks.moveToEnvironment([task], personal);

      // (for the message: the deleted one went too, but isn't counted)
      expect(along, (events: 1, notes: 0, leftProject: 1, links: 0));
      await expectOn(personal, [linked, removed]);
      await expectOn(work, [other]);
      final after = await get(linked);
      expect(after.taskId, task, reason: 'still linked to its task');
      expect(after.projectId, isNull, reason: 'its project stayed on Work');
      expect(after.startAt, before.startAt);
      expect(after.updatedAt, before.updatedAt, reason: 'not an edit');
      expect((await get(removed)).deletedAt, isNotNull);
      // Delivery depends only on the time: nothing re-planned.
      expect(await queue(), queued);
      // The project's history says the event left it.
      final history = await historyOf(project);
      expect(
        history.where((a) => a.entityId == linked && a.action == 'unlinked'),
        hasLength(1),
      );
      expect(await events.watchAll(environment: work).first, [
        isA<Event>().having((e) => e.id, 'id', other),
      ]);
    });

    test('moving it back takes them back', () async {
      final task = await tasks.create(
        title: 'Send the brief',
        environment: work,
      );
      final linked = await event(taskId: task);
      await tasks.moveToEnvironment([task], personal);
      await expectOn(personal, [linked]);
      await tasks.moveToEnvironment([task], work);
      await expectOn(work, [linked]);
      expect((await get(linked)).taskId, task);
    });
  });

  test('several tasks: what came along is counted across them, notes '
      'too', () async {
    final project = await projects.create(
      name: 'Website relaunch',
      environment: work,
    );
    final a = await tasks.create(
      title: 'Send the brief',
      environment: work,
      projectId: project,
    );
    final b = await tasks.create(title: 'Book the room', environment: work);
    await event(taskId: a, projectId: project);
    await event(title: 'Kickoff', taskId: b);
    await event(title: 'Retro', taskId: b);
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            title: const Value('Agenda'),
            environment: work,
            taskId: Value(b),
            projectId: Value(project),
          ),
        );

    final along = await tasks.moveToEnvironment([a, b], personal);

    expect(along, (events: 3, notes: 1, leftProject: 2, links: 0));
    expect(await tasks.moveToEnvironment([a, b], personal), (
      events: 0,
      notes: 0,
      leftProject: 0,
      links: 0,
    ), reason: 'already there: nothing moved');
  });

  group('a project move', () {
    test('takes the events of the project and of its tasks along', () async {
      final project = await projects.create(
        name: 'Website relaunch',
        environment: work,
      );
      final elsewhere = await projects.create(
        name: 'Office move',
        environment: work,
      );
      final inside = await tasks.create(
        title: 'Send the brief',
        environment: work,
        projectId: project,
      );
      final outside = await tasks.create(
        title: 'Book the room',
        environment: work,
      );
      final ofProject = await event(title: 'Kickoff', projectId: project);
      final removed = await event(title: 'Retro', projectId: project);
      await events.softDelete(removed);
      final ofTask = await event(title: 'Review', taskId: inside);
      // Linked to one of its tasks but filed under another project: comes
      // along and leaves that project.
      final ofTaskElsewhere = await event(
        title: 'Demo',
        taskId: inside,
        projectId: elsewhere,
      );
      // Filed under the project but for a task that stays: stays with its
      // task and leaves the project.
      final staying = await event(
        title: 'Room check',
        taskId: outside,
        projectId: project,
      );
      final unrelated = await event(title: 'Call Alex Doe');
      final queued = await queue();

      final along = await projects.moveToEnvironment(project, personal);

      // (for the message: not the deleted one, nor the one that stayed)
      expect(along, (events: 3, notes: 0, leftProject: 1, links: 0));
      await expectOn(personal, [ofProject, removed, ofTask, ofTaskElsewhere]);
      await expectOn(work, [staying, unrelated]);
      expect((await get(ofProject)).projectId, project);
      expect((await get(ofTaskElsewhere)).projectId, isNull);
      expect((await get(ofTaskElsewhere)).taskId, inside);
      expect((await get(staying)).projectId, isNull);
      expect((await get(staying)).taskId, outside);
      expect(await queue(), queued);
      expect(
        (await historyOf(
          project,
        )).where((a) => a.action == 'unlinked').map((a) => a.entityId),
        [staying],
      );
      expect(
        (await historyOf(
          elsewhere,
        )).where((a) => a.action == 'unlinked').map((a) => a.entityId),
        [ofTaskElsewhere],
      );
    });

    test('moving it back takes them back', () async {
      final project = await projects.create(
        name: 'Website relaunch',
        environment: work,
      );
      final linked = await event(projectId: project);
      await projects.moveToEnvironment(project, personal);
      await expectOn(personal, [linked]);
      await projects.moveToEnvironment(project, work);
      await expectOn(work, [linked]);
      expect((await get(linked)).projectId, project);
    });
  });

  test('saving an editor opened before the move keeps the new side', () async {
    final task = await tasks.create(title: 'Send the brief', environment: work);
    final project = await projects.create(
      name: 'Website relaunch',
      environment: work,
    );
    final linked = await event(taskId: task, projectId: project);
    // The editor's draft was filled while the task was still on Work.
    final draft = await get(linked);
    await tasks.moveToEnvironment([task], personal);
    await events.update(
      linked,
      EventsCompanion(
        title: const Value('Design review, round two'),
        environment: Value(draft.environment),
        taskId: Value(draft.taskId),
        projectId: Value(draft.projectId),
        startAt: Value(draft.startAt),
        endAt: Value(draft.endAt),
      ),
    );
    final e = await get(linked);
    expect(e.title, 'Design review, round two');
    expect(e.environment, personal, reason: "its task's side");
    expect(e.projectId, isNull, reason: 'the project stayed on Work');
    for (final r in await remindersOf(linked)) {
      expect(r.environment, personal);
    }
  });

  test(
    'saving an editor that unlinks the task keeps the chosen side',
    () async {
      final task = await tasks.create(
        title: 'Send the brief',
        environment: work,
      );
      final linked = await event(taskId: task);
      await events.update(
        linked,
        const EventsCompanion(
          environment: Value(personal),
          taskId: Value(null),
          projectId: Value(null),
        ),
      );
      expect((await get(linked)).environment, personal);
    },
  );

  test('events left on the wrong side before the fix are repaired at '
      'start-up, once', () async {
    final project = await projects.create(
      name: 'Website relaunch',
      environment: work,
    );
    final task = await tasks.create(
      title: 'Send the brief',
      environment: work,
      projectId: project,
    );
    final ofTask = await event(taskId: task, projectId: project);
    final removed = await event(title: 'Retro', taskId: task);
    await events.softDelete(removed);
    final movedProject = await projects.create(
      name: 'Office move',
      environment: work,
    );
    final ofProject = await event(title: 'Kickoff', projectId: movedProject);
    final plain = await event(title: 'Call Alex Doe');
    // Moved by a version that left their events behind.
    await (db.update(db.tasks)..where((t) => t.id.equals(task))).write(
      const TasksCompanion(
        environment: Value(personal),
        projectId: Value(null),
      ),
    );
    await (db.update(db.projects)..where((p) => p.id.equals(movedProject)))
        .write(const ProjectsCompanion(environment: Value(personal)));

    await reminders.resyncAll();

    await expectOn(personal, [ofTask, removed, ofProject]);
    await expectOn(work, [plain]);
    expect((await get(ofTask)).projectId, isNull);
    expect((await get(ofProject)).projectId, movedProject);
    expect(
      (await historyOf(
        project,
      )).where((a) => a.action == 'unlinked').map((a) => a.entityId),
      [ofTask],
    );

    Future<List<Object>> snapshot() async => [
      ...await db.select(db.events).get(),
      ...await db.select(db.reminders).get(),
      ...await db.select(db.activityLogs).get(),
    ];
    final after = await snapshot();
    await reminders.resyncAll();
    expect(await snapshot(), after, reason: 'nothing left to repair');
  });
}
