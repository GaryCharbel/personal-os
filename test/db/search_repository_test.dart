import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/search_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late SearchRepository search;
  late TaskRepository tasks;
  late ProjectRepository projects;
  late NoteRepository notes;
  late HabitRepository habits;

  setUp(() {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    search = SearchRepository(db);
    tasks = TaskRepository(db, activity);
    projects = ProjectRepository(db, activity);
    notes = NoteRepository(db, activity);
    habits = HabitRepository(db);
  });
  tearDown(() => db.close());

  const work = LifeEnvironment.work;
  const personal = LifeEnvironment.personal;

  Future<List<String>> taskTitles(String q, {LifeEnvironment? env}) async => [
    for (final h in await search.findTasks(q, environment: env)) h.task.title,
  ];

  test('a blank query finds nothing of any kind', () async {
    await tasks.create(title: 'Website relaunch', environment: work);
    await projects.create(name: 'Website relaunch', environment: work);
    await notes.create(title: 'Website relaunch', environment: work);
    await habits.create(name: 'Website relaunch', environment: work);
    for (final q in ['', '   ']) {
      expect(await search.findTasks(q), isEmpty);
      expect(await search.findProjects(q), isEmpty);
      expect(await search.findNotes(q), isEmpty);
      expect(await search.findHabits(q), isEmpty);
    }
  });

  test('tasks: any case, with or without accents, letters in order; every '
      'word must be there', () async {
    await tasks.create(title: 'Website relaunch', environment: work);
    await tasks.create(title: 'Café order for the team', environment: work);
    await tasks.create(title: 'Book the dentist', environment: personal);
    expect(await taskTitles('WEBSITE'), ['Website relaunch']);
    expect(await taskTitles('wbr'), ['Website relaunch']);
    expect(await taskTitles('cafe team'), ['Café order for the team']);
    expect(await taskTitles('CAFÉ'), ['Café order for the team']);
    expect(await taskTitles('dentist web'), isEmpty);
    expect(await taskTitles('zebra'), isEmpty);
  });

  test('only the side asked for; never deleted or archived ones', () async {
    final gone = await tasks.create(title: 'Plan offsite', environment: work);
    await tasks.softDelete([gone]);
    final put = await tasks.create(title: 'Plan budget', environment: work);
    await tasks.archive([put]);
    await tasks.create(title: 'Plan trip', environment: personal);
    await tasks.create(title: 'Plan agenda', environment: work);
    await tasks.create(
      title: 'Plan done',
      environment: work,
      status: TaskStatus.completed,
    );
    expect((await taskTitles('plan')).toSet(), {
      'Plan trip',
      'Plan agenda',
      'Plan done',
    });
    expect((await taskTitles('plan', env: work)).toSet(), {
      'Plan agenda',
      'Plan done',
    });
    expect(await taskTitles('plan', env: personal), ['Plan trip']);
  });

  test('a task comes with its project\'s name, while that project is '
      'there', () async {
    final p = await projects.create(name: 'Spring campaign', environment: work);
    final gone = await projects.create(name: 'Old site', environment: work);
    await tasks.create(
      title: 'Draft the brief',
      environment: work,
      projectId: p,
    );
    await tasks.create(title: 'Draft the plan', environment: work);
    await tasks.create(
      title: 'Draft the sitemap',
      environment: work,
      projectId: gone,
    );
    await projects.softDelete(gone);
    final hits = {
      for (final h in await search.findTasks('draft'))
        h.task.title: h.projectName,
    };
    expect(hits, {
      'Draft the brief': 'Spring campaign',
      'Draft the plan': null,
      'Draft the sitemap': null,
    });
  });

  test('a short query on many rows still brings the names that start with '
      'it, within the limit', () async {
    // Older names with the letters spread out...
    for (var i = 0; i < 120; i++) {
      await tasks.create(
        title: 'Read chapter $i of the manual',
        environment: work,
      );
    }
    // ...and one that starts with them, saved first.
    final starts = await db
        .into(db.tasks)
        .insert(
          TasksCompanion.insert(
            title: 'Rem plan',
            environment: work,
            updatedAt: Value(DateTime.utc(2020)),
          ),
        );
    expect(starts, isNotNull);
    final hits = await search.findTasks('rem', limit: 10);
    expect(hits, hasLength(10));
    expect(hits.first.task.title, 'Rem plan');
  });

  test(
    'projects: by name, on the side asked, not archived or deleted',
    () async {
      await projects.create(name: 'Website relaunch', environment: work);
      await projects.create(
        name: 'Website archive',
        environment: work,
        status: ProjectStatus.archived,
      );
      final gone = await projects.create(
        name: 'Website old',
        environment: work,
      );
      await projects.softDelete(gone);
      await projects.create(
        name: 'Website for the club',
        environment: personal,
      );
      await projects.create(
        name: 'Website finished',
        environment: work,
        status: ProjectStatus.completed,
      );
      expect((await search.findProjects('web')).map((p) => p.name).toSet(), {
        'Website relaunch',
        'Website for the club',
        'Website finished',
      });
      expect(
        (await search.findProjects(
          'web',
          environment: personal,
        )).map((p) => p.name),
        ['Website for the club'],
      );
    },
  );

  test('notes: by title; an untitled one by its first words; never by the '
      'text of a titled one', () async {
    await notes.create(title: 'Meeting notes', environment: work);
    await notes.create(body: 'Groceries\n- milk', environment: personal);
    await notes.create(
      title: 'Holiday ideas',
      body: 'groceries for the trip',
      environment: personal,
    );
    final gone = await notes.create(title: 'Meeting old', environment: work);
    await notes.softDelete(gone);
    expect((await search.findNotes('meet')).map((n) => n.title), [
      'Meeting notes',
    ]);
    expect((await search.findNotes('groceries')).map((n) => n.body), [
      'Groceries\n- milk',
    ]);
    expect(await search.findNotes('meet', environment: personal), isEmpty);
  });

  test('habits: by name, on the side asked, not archived or deleted', () async {
    await habits.create(name: 'Morning run', environment: personal);
    final put = await habits.create(
      name: 'Morning pages',
      environment: personal,
    );
    await habits.setArchived(put, archived: true);
    final gone = await habits.create(
      name: 'Morning yoga',
      environment: personal,
    );
    await habits.softDelete(gone);
    await habits.create(name: 'Morning standup', environment: work);
    expect((await search.findHabits('morn')).map((h) => h.name).toSet(), {
      'Morning run',
      'Morning standup',
    });
    expect(
      (await search.findHabits('morn', environment: work)).map((h) => h.name),
      ['Morning standup'],
    );
  });
}
