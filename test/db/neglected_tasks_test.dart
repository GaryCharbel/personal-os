import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;

  setUp(() {
    db = newTestDatabase();
    tasks = TaskRepository(db, ActivityRepository(db));
  });
  tearDown(() => db.close());

  // The cutoff for a fixed "today" (31 Mar 2026): fourteen days before.
  final cutoff = DateTime(2026, 3, 17);

  /// A task last changed at [touched]. update() stamps the real time, so
  /// the time is written straight to the row.
  Future<String> task(
    String title,
    DateTime touched, {
    LifeEnvironment environment = LifeEnvironment.work,
    TaskStatus status = TaskStatus.todo,
  }) async {
    final id = await tasks.create(
      title: title,
      environment: environment,
      status: status,
    );
    await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
      TasksCompanion(updatedAt: Value(touched)),
    );
    return id;
  }

  Future<List<String>> titles({LifeEnvironment? environment}) async =>
      (await tasks.watchNeglected(cutoff, environment: environment).first).tasks
          .map((t) => t.title)
          .toList();

  test('only tasks last changed before the cutoff, to the second', () async {
    await task('A second before', cutoff.subtract(const Duration(seconds: 1)));
    await task('At the cutoff', cutoff);
    await task('The day before', DateTime(2026, 3, 16, 12));
    await task('The cutoff day itself', DateTime(2026, 3, 17, 23, 59));
    await task('Yesterday', DateTime(2026, 3, 30));
    expect(await titles(), ['The day before', 'A second before']);
  });

  test('completed, archived and deleted tasks are left out; Waiting and '
      'Inbox count', () async {
    final old = DateTime(2026, 2, 1);
    await task('Done', old, status: TaskStatus.completed);
    await task('Archived', old, status: TaskStatus.archived);
    final deleted = await task('Deleted', old);
    await tasks.softDelete([deleted]);
    // softDelete stamps the time too: put it back in the past.
    await (db.update(db.tasks)..where((t) => t.id.equals(deleted))).write(
      TasksCompanion(updatedAt: Value(old)),
    );
    await task('Waiting on someone', old, status: TaskStatus.waiting);
    await task('In the inbox', old, status: TaskStatus.inbox);
    await task('Started', old, status: TaskStatus.inProgress);
    expect(
      await titles(),
      unorderedEquals(['Waiting on someone', 'In the inbox', 'Started']),
    );
  });

  test('follows the Work/Personal view', () async {
    final old = DateTime(2026, 2, 1);
    await task('Work one', old);
    await task('Home one', old, environment: LifeEnvironment.personal);
    expect(await titles(environment: LifeEnvironment.work), ['Work one']);
    expect(await titles(environment: LifeEnvironment.personal), ['Home one']);
    expect(await titles(), unorderedEquals(['Work one', 'Home one']));
  });

  test('oldest first', () async {
    await task('Middle', DateTime(2026, 2, 10));
    await task('Oldest', DateTime(2025, 11, 2));
    await task('Newest', DateTime(2026, 3, 1));
    expect(await titles(), ['Oldest', 'Middle', 'Newest']);
  });

  test('lists at most the cap, oldest first, and counts them all', () async {
    for (var i = 0; i < 25; i++) {
      await task('Task $i', DateTime(2026, 1, 1 + i));
    }
    final n = await tasks.watchNeglected(cutoff).first;
    expect(n.total, 25);
    expect(n.tasks, hasLength(TaskRepository.neglectedLimit));
    expect(n.tasks.first.title, 'Task 0');
    expect(n.tasks.last.title, 'Task ${TaskRepository.neglectedLimit - 1}');

    final few = await tasks.watchNeglected(cutoff, limit: 3).first;
    expect(few.total, 25);
    expect(few.tasks.map((t) => t.title), ['Task 0', 'Task 1', 'Task 2']);
  });

  test('a task touched again leaves the list', () async {
    final id = await task('Old one', DateTime(2026, 1, 5));
    expect(await titles(), ['Old one']);
    // Putting it on a day's list is a change like any other.
    await tasks.setMyDay([id], '2026-03-31');
    expect(await titles(), isEmpty);
    expect((await tasks.watchNeglected(cutoff).first).total, 0);
  });

  group('a checklist change counts as touching the task', () {
    Future<(String, String)> withItem() async {
      final id = await tasks.create(
        title: 'With a checklist',
        environment: LifeEnvironment.work,
      );
      await tasks.addSubtask(id, 'First step');
      final item = (await tasks.watchSubtasks(id).first).single.id;
      await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(updatedAt: Value(DateTime(2026, 1, 5))),
      );
      expect(await titles(), ['With a checklist']);
      return (id, item);
    }

    test('ticking an item', () async {
      final (_, item) = await withItem();
      await tasks.toggleSubtask(item, true);
      expect(await titles(), isEmpty);
    });

    test('renaming an item', () async {
      final (_, item) = await withItem();
      await tasks.renameSubtask(item, 'Better first step');
      expect(await titles(), isEmpty);
    });

    test('removing an item', () async {
      final (_, item) = await withItem();
      await tasks.deleteSubtask(item);
      expect(await titles(), isEmpty);
    });

    test('reordering the items', () async {
      final (id, _) = await withItem();
      await tasks.addSubtask(id, 'Second step');
      await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(updatedAt: Value(DateTime(2026, 1, 5))),
      );
      final ids = (await tasks.watchSubtasks(id).first).map((s) => s.id);
      await tasks.reorderSubtasks(ids.toList().reversed.toList());
      expect(await titles(), isEmpty);
    });

    test('an item that is gone changes nothing', () async {
      await withItem();
      await tasks.toggleSubtask('no-such-item', true);
      expect(await titles(), ['With a checklist']);
    });
  });
}
