// Fills a Personal OS database with realistic sample data for trying the
// app by hand. Not part of the test suite (it writes to a real database).
//
// Run with the app CLOSED:
//   flutter test tool/dev/seed_demo_data_test.dart \
//     --dart-define=POS_DB=<path to personal_os.sqlite>
//
// Add `--dart-define=POS_ONLY=notes` (or `=habits`) to add only the sample
// notes (or habits). Notes link to the sample tasks and projects where the
// database has them. Ones whose title or name is already there are left
// alone.
//
// Uses the app's own repositories, so every rule (sort order, recurrence,
// activity log) applies exactly as if the tasks were entered in the UI.
import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/habit_repository.dart';
import 'package:personal_os/data/repositories/note_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/tag_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

const dbPath = String.fromEnvironment('POS_DB');
const only = String.fromEnvironment('POS_ONLY');

void main() {
  test('seed demo data', () async {
    expect(dbPath, isNotEmpty, reason: 'pass --dart-define=POS_DB=<path>');
    expect(
      only,
      anyOf('', 'notes', 'habits'),
      reason: 'POS_ONLY takes only "notes" or "habits"',
    );
    expect(File(dbPath).existsSync(), isTrue, reason: 'no database at $dbPath');
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase(File(dbPath)));
    addTearDown(db.close);

    final activity = ActivityRepository(db);
    final tasks = TaskRepository(db, activity);
    final projects = ProjectRepository(db, activity);
    final tags = TagRepository(db);

    if (only == 'habits') {
      final added = await seedHabits(db);
      // ignore: avoid_print
      print('Seeded: $added habits.');
      return;
    }
    if (only == 'notes') {
      final added = await seedNotes(db, activity);
      // ignore: avoid_print
      print('Seeded: $added notes.');
      return;
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    DateTime day(int offset, [int hour = 0, int minute = 0]) =>
        DateTime(today.year, today.month, today.day + offset, hour, minute);

    const work = LifeEnvironment.work;
    const personal = LifeEnvironment.personal;

    // Projects and tags.
    final acme = await projects.create(name: 'Acme', environment: work);
    final northwind = await projects.create(
      name: 'Northwind POS',
      environment: work,
    );
    final salon = await projects.create(
      name: 'Harbour salon',
      environment: work,
    );
    final fitness = await projects.create(
      name: 'Fitness',
      environment: personal,
    );
    final home = await projects.create(name: 'Home', environment: personal);
    Future<String> tag(String name, LifeEnvironment env) async =>
        (await tags.getOrCreate(name, env)).id;
    final design = await tag('design', work);
    final client = await tag('client', work);
    final backend = await tag('backend', work);
    final urgent = await tag('urgent', work);
    final health = await tag('health', personal);
    final errands = await tag('errands', personal);

    Future<String> add(
      String title,
      LifeEnvironment env, {
      String? project,
      Priority priority = Priority.none,
      TaskStatus status = TaskStatus.todo,
      DateTime? due,
      bool time = false,
      int? estimate,
      String? category,
      List<String> tagIds = const [],
      RecurrenceRule? repeat,
      String description = '',
      List<String> subtasks = const [],
      List<String> checklist = const [],
      int subtasksDone = 0,
    }) async {
      final id = await tasks.create(
        title: title,
        environment: env,
        projectId: project,
        priority: priority,
        status: status == TaskStatus.completed ? TaskStatus.todo : status,
        dueAt: due,
        hasDueTime: time,
        estimatedMinutes: estimate,
        category: category,
        tagIds: tagIds,
        recurrence: repeat,
        description: description,
      );
      for (final s in subtasks) {
        await tasks.addSubtask(id, s);
      }
      for (final c in checklist) {
        await tasks.addSubtask(id, c, kind: SubtaskKind.checklist);
      }
      if (subtasksDone > 0) {
        final items = await tasks.watchSubtasks(id).first;
        for (final s in items.take(subtasksDone)) {
          await tasks.toggleSubtask(s.id, true);
        }
      }
      if (status == TaskStatus.completed) {
        await tasks.setStatus(id, TaskStatus.completed);
      }
      return id;
    }

    // ---------------------------------------------------------------- work
    await add(
      'Finish Acme landing page',
      work,
      project: acme,
      priority: Priority.critical,
      due: day(0, 15),
      time: true,
      estimate: 120,
      category: 'Development',
      tagIds: [design, urgent],
      description:
          'Hero, pricing table and the signup form, deployed to the preview.',
      subtasks: [
        'Hero section',
        'Pricing table',
        'Signup form',
        'Deploy preview',
      ],
      subtasksDone: 1,
    );
    await add(
      'Send Northwind POS invoice for November',
      work,
      project: northwind,
      priority: Priority.high,
      due: day(-2),
      category: 'Finance',
      tagIds: [client],
    );
    await add(
      'Fix login timeout on the employees app',
      work,
      project: northwind,
      priority: Priority.high,
      status: TaskStatus.inProgress,
      due: day(1, 11),
      time: true,
      estimate: 90,
      category: 'Development',
      tagIds: [backend, urgent],
      subtasks: ['Reproduce on staging', 'Raise token lifetime', 'Add test'],
      subtasksDone: 2,
    );
    await add(
      'Client follow-up: Harbour demo feedback',
      work,
      project: salon,
      status: TaskStatus.waiting,
      due: day(3),
      category: 'Sales',
      tagIds: [client],
    );
    await add(
      'Prepare Harbour proposal v2',
      work,
      project: salon,
      priority: Priority.medium,
      due: day(5, 10),
      time: true,
      estimate: 180,
      category: 'Sales',
      checklist: ['Pricing', 'Timeline', 'Screens', 'Terms'],
    );
    await add(
      'Weekly team sync notes',
      work,
      priority: Priority.low,
      due: day(2, 9, 30),
      time: true,
      repeat: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      category: 'Meetings',
    );
    await add(
      'Review support tickets',
      work,
      project: northwind,
      due: day(0, 17),
      time: true,
      estimate: 45,
      repeat: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      category: 'Support',
    );
    await add(
      'Database backup strategy for Acme',
      work,
      project: acme,
      priority: Priority.medium,
      status: TaskStatus.inbox,
      category: 'Development',
      tagIds: [backend],
    );
    await add(
      'Update portfolio with Harbour case study',
      work,
      status: TaskStatus.inbox,
      priority: Priority.low,
    );
    await add(
      'Ship release 0.1.0',
      work,
      priority: Priority.high,
      status: TaskStatus.completed,
      due: day(-1),
      category: 'Development',
    );
    await add(
      'Sign NDA with new client',
      work,
      status: TaskStatus.completed,
      due: day(-3),
      tagIds: [client],
    );
    await add(
      'Plan Q1 roadmap',
      work,
      priority: Priority.medium,
      due: day(9),
      estimate: 120,
      category: 'Planning',
      subtasks: ['List features', 'Estimate', 'Order by value'],
    );

    // ------------------------------------------------------------ personal
    await add(
      'Boxing session',
      personal,
      project: fitness,
      priority: Priority.medium,
      due: day(0, 19),
      time: true,
      estimate: 90,
      repeat: const RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        weekdays: [1, 3, 5],
      ),
      tagIds: [health],
    );
    await add(
      'Gym: legs',
      personal,
      project: fitness,
      due: day(1, 7),
      time: true,
      estimate: 60,
      tagIds: [health],
    );
    await add(
      'Groceries for the week',
      personal,
      project: home,
      due: day(1),
      tagIds: [errands],
      checklist: ['Eggs', 'Chicken', 'Rice', 'Coffee', 'Fruit'],
    );
    await add(
      'Pay electricity bill',
      personal,
      project: home,
      priority: Priority.high,
      due: day(-1),
      category: 'Bills',
    );
    await add('Call mum', personal, due: day(2, 20), time: true);
    await add(
      'Book dentist appointment',
      personal,
      status: TaskStatus.waiting,
      due: day(4),
      tagIds: [health],
    );
    await add(
      'Read: Designing Data-Intensive Applications, ch. 5',
      personal,
      priority: Priority.low,
      status: TaskStatus.inProgress,
      estimate: 60,
      category: 'Learning',
    );
    await add(
      'Renew car insurance',
      personal,
      priority: Priority.medium,
      due: day(12),
      category: 'Bills',
      tagIds: [errands],
    );
    await add('Plan weekend trip', personal, status: TaskStatus.inbox);
    await add(
      'Clean the desk setup',
      personal,
      project: home,
      status: TaskStatus.completed,
      due: day(-2),
    );

    final count = (await tasks.fetch(
      const TaskQuery(includeArchived: true),
    )).length;
    final notes = await seedNotes(db, activity);
    final habits = await seedHabits(db);
    // ignore: avoid_print
    print(
      'Seeded: $count tasks, 5 projects, 6 tags, $notes notes, '
      '$habits habits.',
    );
  });
}

/// Adds the sample notes, linked to the sample projects and tasks by name
/// where those exist. A note whose title is already there is skipped, so
/// this can run again. Returns how many it added.
Future<int> seedNotes(AppDatabase db, ActivityRepository activity) async {
  final notes = NoteRepository(db, activity);
  const work = LifeEnvironment.work;
  const personal = LifeEnvironment.personal;

  final projects = await (db.select(
    db.projects,
  )..where((p) => p.deletedAt.isNull())).get();
  final tasks = await (db.select(
    db.tasks,
  )..where((t) => t.deletedAt.isNull())).get();
  final have = {
    for (final n in await (db.select(
      db.notes,
    )..where((n) => n.deletedAt.isNull())).get())
      n.title,
  };
  // Only a link on the note's own side is kept; the rest are left off.
  String? project(String name, LifeEnvironment env) => projects
      .where((p) => p.name == name && p.environment == env)
      .firstOrNull
      ?.id;
  String? task(String title, LifeEnvironment env) => tasks
      .where((t) => t.title == title && t.environment == env)
      .firstOrNull
      ?.id;

  var added = 0;
  Future<void> note(
    String title,
    LifeEnvironment env,
    String body, {
    bool pinned = false,
    String? projectName,
    String? taskTitle,
    List<String> tags = const [],
  }) async {
    if (have.contains(title)) return;
    await notes.create(
      environment: env,
      title: title,
      body: body,
      pinned: pinned,
      projectId: projectName == null ? null : project(projectName, env),
      taskId: taskTitle == null ? null : task(taskTitle, env),
      tags: tags,
    );
    added++;
  }

  // Made within the same second, so the page lists them in this order:
  // pinned ones first ("Weekly team sync", then "Ideas"), then the rest.
  await note(
    'Books to read',
    personal,
    '- [x] Designing Data-Intensive Applications\n'
        '- [ ] The Pragmatic Programmer\n'
        '- [ ] A Philosophy of Software Design\n'
        '- [ ] Deep Work',
    tags: ['reading'],
  );
  await note(
    'Weekend trip ideas',
    personal,
    '## Where\n'
        '- The mountains: two nights, a cabin with a fireplace\n'
        '- The coast: one night, leave early on Saturday\n\n'
        '## To sort out\n'
        '- [ ] Check the weather on Thursday\n'
        '- [ ] Book a place\n'
        '- [ ] Car: tyres and fuel',
    taskTitle: 'Plan weekend trip',
    tags: ['travel'],
  );
  await note(
    'Gym plan',
    personal,
    '**Monday** legs\n\n**Wednesday** boxing\n\n**Friday** upper body\n\n'
        '> Add weight only when the last set feels easy.',
    projectName: 'Fitness',
    tags: ['health'],
  );
  await note(
    'Desk setup wishlist',
    personal,
    '- [x] Monitor arm\n- [ ] Desk mat\n- [ ] A lamp that does not glare\n'
        '- [ ] Cable tray',
    projectName: 'Home',
  );
  await note(
    'Backup strategy: options',
    work,
    '## Options\n'
        '1. Nightly full dump, kept 14 days\n'
        '2. Continuous archiving with a weekly base backup\n'
        '3. Managed snapshots\n\n'
        '## Leaning towards\n'
        'Option 2: restores to a point in time, and the cost is storage only.\n\n'
        '`pg_basebackup` weekly, WAL shipped every 5 minutes.',
    projectName: 'Acme',
    taskTitle: 'Database backup strategy for Acme',
    tags: ['backend'],
  );
  await note(
    'Harbour demo feedback',
    work,
    'From the call on Tuesday:\n\n'
        '- They liked the booking flow, *especially* the reminders\n'
        '- Pricing page was unclear: show the monthly total first\n'
        '- Asked for a staff calendar view\n\n'
        '**Next:** send proposal v2 with the calendar as an add-on.',
    projectName: 'Harbour salon',
    taskTitle: 'Client follow-up: Harbour demo feedback',
    tags: ['client', 'meeting'],
  );
  await note(
    'Landing page copy',
    work,
    '# Headline\n'
        'Run the whole shop from one screen.\n\n'
        '## Three points\n'
        '- Set up in an afternoon\n'
        '- Works when the internet does not\n'
        '- One price, no add-ons\n\n'
        '[Reference layout](https://example.com/layout)',
    projectName: 'Acme',
    taskTitle: 'Finish Acme landing page',
    tags: ['design'],
  );
  await note(
    'Q1 roadmap: first thoughts',
    work,
    '- [x] Collect requests from support\n'
        '- [x] Sort by effort and value\n'
        '- [ ] Pick three themes\n'
        '- [ ] Write the one-page summary\n'
        '- [ ] Share with the team',
    taskTitle: 'Plan Q1 roadmap',
    tags: ['planning'],
  );
  await note(
    'Weekly team sync',
    work,
    '## This week\n'
        '- Release 0.1.0 goes out on Thursday\n'
        '- Login timeout fix is in review\n\n'
        '## Decisions\n'
        '- Support tickets are reviewed every morning, not weekly\n\n'
        '## Actions\n'
        '- [ ] Alex: write the release notes\n'
        '- [ ] Sam: check the invoice template',
    pinned: true,
    taskTitle: 'Weekly team sync notes',
    tags: ['meeting'],
  );
  await note(
    'Ideas',
    personal,
    'A place for anything that comes to mind.\n\n'
        '- A reading corner by the window\n'
        '- Learn to make proper bread\n'
        '- Photo book of last summer',
    pinned: true,
  );
  return added;
}

/// Adds the sample habits with about ten weeks of ticks each, ending in a
/// run of done days. A habit whose name is already there is skipped, so
/// this can run again. Returns how many it added.
Future<int> seedHabits(AppDatabase db) async {
  final habits = HabitRepository(db);
  const work = LifeEnvironment.work;
  const personal = LifeEnvironment.personal;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final have = {
    for (final h in await (db.select(
      db.habits,
    )..where((h) => h.deletedAt.isNull())).get())
      h.name,
  };

  var added = 0;
  // [streak]: at least that many last days are done (the pattern may make
  // the run longer). Before that, [done] decides each day
  // from how many days ago it is, so every run gives the same picture.
  Future<void> habit(
    String name,
    LifeEnvironment env, {
    HabitSchedule schedule = HabitSchedule.daily,
    int timesPerWeek = 3,
    required int streak,
    required bool Function(int daysAgo) done,
  }) async {
    if (have.contains(name)) return;
    final id = await habits.create(
      name: name,
      environment: env,
      schedule: schedule,
      timesPerWeek: timesPerWeek,
    );
    const days = 70;
    // A habit counts missed days only from the day it was added, so the
    // sample is dated back to its first day. The app has no way to add a
    // habit in the past, hence the direct write.
    await (db.update(db.habits)..where((h) => h.id.equals(id))).write(
      HabitsCompanion(
        createdAt: Value(
          DateTime(today.year, today.month, today.day - days, 9),
        ),
      ),
    );
    for (var ago = days; ago >= 0; ago--) {
      if (ago < streak || done(ago)) {
        await habits.setDone(
          id,
          DateTime(today.year, today.month, today.day - ago),
          true,
        );
      }
    }
    added++;
  }

  await habit(
    'Read 20 pages',
    personal,
    streak: 9,
    done: (d) => d % 7 != 3 && d % 11 != 5,
  );
  await habit(
    'Workout',
    personal,
    schedule: HabitSchedule.weekly,
    streak: 1,
    done: (d) => d % 7 == 1 || d % 7 == 3 || d % 14 == 5,
  );
  await habit(
    'No phone after 10 pm',
    personal,
    streak: 3,
    done: (d) => d % 3 != 0 || d % 5 == 0,
  );
  await habit(
    'Clear the inbox',
    work,
    streak: 5,
    done: (d) => d % 7 < 5 && d % 13 != 4,
  );
  await habit(
    'Plan tomorrow before leaving',
    work,
    schedule: HabitSchedule.weekly,
    timesPerWeek: 5,
    streak: 2,
    // Five of any seven days, with a miss now and then: most weeks reach 5.
    done: (d) => d % 7 < 5 && d % 17 != 2,
  );
  return added;
}
