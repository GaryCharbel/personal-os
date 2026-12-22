// Fills a Personal OS database with realistic sample data for trying the
// app by hand. Not part of the test suite (it writes to a real database).
//
// Run with the app CLOSED:
//   flutter test tool/dev/seed_demo_data_test.dart \
//     --dart-define=POS_DB=<path to personal_os.sqlite>
//
// Uses the app's own repositories, so every rule (sort order, recurrence,
// activity log) applies exactly as if the tasks were entered in the UI.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/tag_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

const dbPath = String.fromEnvironment('POS_DB');

void main() {
  test('seed demo data', () async {
    expect(dbPath, isNotEmpty, reason: 'pass --dart-define=POS_DB=<path>');
    expect(File(dbPath).existsSync(), isTrue, reason: 'no database at $dbPath');
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase(File(dbPath)));
    addTearDown(db.close);

    final activity = ActivityRepository(db);
    final tasks = TaskRepository(db, activity);
    final projects = ProjectRepository(db, activity);
    final tags = TagRepository(db);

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

    final count = (await tasks.fetch(const TaskQuery(includeArchived: true)))
        .length;
    // ignore: avoid_print
    print('Seeded: $count tasks, 5 projects, 6 tags.');
  });
}
