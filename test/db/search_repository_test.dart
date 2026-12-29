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

  test('tasks: any case, with or without accents; every word must be '
      'there unbroken', () async {
    await tasks.create(title: 'Website relaunch', environment: work);
    await tasks.create(title: 'Café order for the team', environment: work);
    await tasks.create(title: 'Book the dentist', environment: personal);
    expect(await taskTitles('WEBSITE'), ['Website relaunch']);
    expect(await taskTitles('wbr'), isEmpty, reason: 'letters spread out');
    expect(await taskTitles('LAUNCH'), ['Website relaunch']);
    expect(await taskTitles('Strasse'), isEmpty);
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
    // Newer names with it inside a word...
    for (var i = 0; i < 120; i++) {
      await tasks.create(title: 'Prove theorem $i', environment: work);
    }
    // ...and an older one that starts with it.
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

  test('wildcard characters typed are looked for as themselves', () async {
    await tasks.create(title: 'Plan *now*', environment: work);
    await tasks.create(title: 'Plan now', environment: work);
    await tasks.create(title: 'Why? Because', environment: work);
    await tasks.create(title: 'Why not', environment: work);
    await tasks.create(title: '[draft] budget', environment: work);
    await tasks.create(title: 'd budget', environment: work);
    expect(await taskTitles('*'), ['Plan *now*']);
    expect(await taskTitles('n*'), isEmpty);
    expect(await taskTitles('*now'), ['Plan *now*']);
    expect(await taskTitles('?'), ['Why? Because']);
    expect(await taskTitles('y?'), ['Why? Because']);
    expect(await taskTitles('[d'), ['[draft] budget']);
    expect(await taskTitles('[draft]'), ['[draft] budget']);
    expect(await taskTitles(']'), ['[draft] budget']);
  });

  test(
    'accents and ligatures in the name are found from plain letters',
    () async {
      await tasks.create(title: 'Straße 12 handover', environment: work);
      await tasks.create(title: 'ÆSOP reading', environment: work);
      expect(await taskTitles('strasse'), ['Straße 12 handover']);
      expect(await taskTitles('aesop'), ['ÆSOP reading']);
    },
  );

  test('an open task is found before finished copies of it, even past the '
      'limit', () async {
    // A repeating task: the open one is the oldest row...
    await db
        .into(db.tasks)
        .insert(
          TasksCompanion.insert(
            title: 'Weekly review',
            environment: work,
            status: const Value(TaskStatus.todo),
            updatedAt: Value(DateTime.utc(2020)),
          ),
        );
    // ...and sixty finished copies are newer.
    for (var i = 0; i < 60; i++) {
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              title: 'Weekly review',
              environment: work,
              status: const Value(TaskStatus.completed),
              updatedAt: Value(DateTime.utc(2021, 1, 1 + i)),
            ),
          );
    }
    final hits = await search.findTasks('weekly', limit: 10);
    expect(hits, hasLength(10));
    expect(hits.first.task.status, TaskStatus.todo);
    // The finished ones newest first.
    expect(hits[1].task.updatedAt.isAfter(hits[2].task.updatedAt), isTrue);
  });

  test('an untitled note is found by the start of its text only, so many '
      'newer notes mentioning the words later never crowd it out', () async {
    final filler = 'Lorem ipsum dolor sit amet. ' * 10; // 280 characters
    await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            body: const Value('Plan the trip\n- book the train'),
            environment: personal,
            updatedAt: Value(DateTime.utc(2020)),
          ),
        );
    for (var i = 0; i < 60; i++) {
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              body: Value('Note $i\n${filler}plan B'),
              environment: personal,
              updatedAt: Value(DateTime.utc(2021, 1, 1 + i)),
            ),
          );
    }
    final hits = await search.findNotes('plan', limit: 50);
    expect(hits.map((n) => n.body), ['Plan the trip\n- book the train']);
  });

  test('finished tasks come after every open one, even ones that start with '
      'the word', () async {
    await db
        .into(db.tasks)
        .insert(
          TasksCompanion.insert(
            title: 'Weekly review',
            environment: work,
            status: const Value(TaskStatus.todo),
            updatedAt: Value(DateTime.utc(2020)),
          ),
        );
    for (var i = 0; i < 60; i++) {
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              title: 'Review inbox',
              environment: work,
              status: const Value(TaskStatus.completed),
              updatedAt: Value(DateTime.utc(2021, 1, 1 + i)),
            ),
          );
    }
    final hits = await search.findTasks('review', limit: 10);
    expect(hits.first.task.title, 'Weekly review');
  });

  test('finished projects come after open ones', () async {
    await projects.create(
      name: 'Review the brand',
      environment: work,
      status: ProjectStatus.completed,
    );
    await projects.create(name: 'Annual review', environment: work);
    expect((await search.findProjects('review')).map((p) => p.name), [
      'Annual review',
      'Review the brand',
    ]);
  });

  test('a letter pair is looked for as typed or as its ligature, never as '
      'one letter and anything', () async {
    await tasks.create(title: 'Do the documents', environment: work);
    await tasks.create(title: 'Straße 12 handover', environment: work);
    await tasks.create(title: 'ÆSOP reading', environment: work);
    await tasks.create(title: 'Who does what', environment: work);
    expect(await taskTitles('does'), ['Who does what']);
    expect(await taskTitles('strasse'), ['Straße 12 handover']);
    expect(await taskTitles('aesop'), ['ÆSOP reading']);
  });
}
