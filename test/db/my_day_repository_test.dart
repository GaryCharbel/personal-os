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

  const today = '2026-12-12';
  const yesterday = '2026-12-11';

  Future<String> task(
    String title, {
    Priority priority = Priority.none,
    TaskStatus status = TaskStatus.todo,
    DateTime? dueAt,
  }) => tasks.create(
    title: title,
    environment: LifeEnvironment.work,
    priority: priority,
    status: status,
    dueAt: dueAt,
  );

  Future<List<String>> titles(String day) async =>
      (await tasks.watchMyDay(day).first).map((t) => t.title).toList();

  test('adding and removing a task', () async {
    final id = await task('Write report');
    await tasks.setMyDay([id], today);
    expect(await titles(today), ['Write report']);
    await tasks.setMyDay([id], null);
    expect(await titles(today), isEmpty);
  });

  test("yesterday's picks aren't on today's list", () async {
    final old = await task('Old pick');
    final now = await task('New pick');
    await tasks.setMyDay([old], yesterday);
    await tasks.setMyDay([now], today);
    expect(await titles(today), ['New pick']);
    expect(await titles(yesterday), ['Old pick']);
  });

  test('archived and deleted tasks are left out', () async {
    final archived = await task('Archived', status: TaskStatus.archived);
    final deleted = await task('Deleted');
    final kept = await task('Kept');
    await tasks.setMyDay([archived, deleted, kept], today);
    await tasks.softDelete([deleted]);
    expect(await titles(today), ['Kept']);
  });

  test('open tasks by priority then due date; completed last', () async {
    final ids = [
      await task('Low', priority: Priority.low),
      await task(
        'Done critical',
        priority: Priority.critical,
        status: TaskStatus.completed,
      ),
      await task('Critical', priority: Priority.critical),
      await task(
        'High later',
        priority: Priority.high,
        dueAt: DateTime(2026, 12, 12, 17),
      ),
      await task(
        'High sooner',
        priority: Priority.high,
        dueAt: DateTime(2026, 12, 12, 9),
      ),
      await task('No priority'),
    ];
    await tasks.setMyDay(ids, today);
    expect(await titles(today), [
      'Critical',
      'High sooner',
      'High later',
      'Low',
      'No priority',
      'Done critical',
    ]);
  });

  test('suggestion candidates: open and actionable, not on today', () async {
    await task('Waiting on someone', status: TaskStatus.waiting);
    await task('Done', status: TaskStatus.completed);
    final picked = await task('Already today');
    await tasks.setMyDay([picked], today);
    await task('Free');
    final c = await tasks.watchMyDayCandidates(today).first;
    expect(c.map((t) => t.title), ['Free']);
  });

  test('undoing Add all restores only what is still on today', () async {
    final a = await task('A');
    final b = await task('B');
    await tasks.setMyDay([b], yesterday);
    final before = {a: null, b: yesterday};
    await tasks.setMyDay([a, b], today);
    await tasks.setMyDay([a], null); // removed by hand since
    await tasks.restoreMyDay(before, today);
    expect((await tasks.getTask(a))!.myDayDate, isNull);
    expect((await tasks.getTask(b))!.myDayDate, yesterday);
  });
}
