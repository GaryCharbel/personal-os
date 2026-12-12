import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/overview/application/priority.dart';

void main() {
  final now = DateTime(2026, 12, 12, 10);
  var n = 0;
  Task task(
    String title, {
    Priority priority = Priority.none,
    DateTime? dueAt,
    bool timed = false,
    String? myDayDate,
    TaskStatus status = TaskStatus.todo,
  }) {
    n++;
    return Task(
      id: title,
      title: title,
      description: '',
      notes: '',
      environment: LifeEnvironment.work,
      status: status,
      priority: priority,
      dueAt: dueAt,
      hasDueTime: timed,
      myDayDate: myDayDate,
      sortOrder: n.toDouble(),
      createdAt: DateTime(2026, 12, 1, 0, n),
      updatedAt: DateTime(2026, 12, 1),
    );
  }

  test("today's work by priority: overdue, due today, My Day only", () {
    final p = priorityTasksOf([
      task('Low today', priority: Priority.low, dueAt: DateTime(2026, 12, 12)),
      task(
        'Critical overdue',
        priority: Priority.critical,
        dueAt: DateTime(2026, 12, 9),
      ),
      task('High on My Day', priority: Priority.high, myDayDate: '2026-12-12'),
      task(
        'Critical next week',
        priority: Priority.critical,
        dueAt: DateTime(2026, 12, 19),
      ),
      task('Undated'),
      task(
        'Done today',
        priority: Priority.critical,
        dueAt: DateTime(2026, 12, 12),
        status: TaskStatus.completed,
      ),
    ], now);
    expect(p.map((t) => t.title), [
      'Critical overdue',
      'High on My Day',
      'Low today',
    ]);
  });

  test('at most five', () {
    final p = priorityTasksOf([
      for (var i = 0; i < 8; i++)
        task('T$i', dueAt: DateTime(2026, 12, 12, 12 + i), timed: true),
    ], now);
    expect(p, hasLength(5));
    expect(p.first.title, 'T0', reason: 'soonest first within a priority');
  });

  test('grouped by day, in order, priority first within a day', () {
    final g = groupByDay([
      task('Thu low', dueAt: DateTime(2026, 12, 17, 9), timed: true),
      task('Mon', dueAt: DateTime(2026, 12, 14)),
      task(
        'Thu high',
        priority: Priority.high,
        dueAt: DateTime(2026, 12, 17, 15),
      ),
    ]);
    expect(g.map((d) => d.day.day), [14, 17]);
    expect(g.last.tasks.map((t) => t.title), ['Thu high', 'Thu low']);
  });

  test('ties keep a stable order (created, then id)', () {
    final a = task('B task', dueAt: DateTime(2026, 12, 12));
    final b = task('A task', dueAt: DateTime(2026, 12, 12));
    expect(priorityTasksOf([b, a], now).map((t) => t.title), [
      'B task',
      'A task',
    ], reason: 'created first comes first, whatever the input order');
  });

  test('upcoming leaves out what Priority tasks already shows', () {
    final g = groupByDay(
      [
        task('Shown above', dueAt: DateTime(2026, 12, 14)),
        task('Only here', dueAt: DateTime(2026, 12, 14)),
      ],
      exclude: {'Shown above'},
    );
    expect(g.single.tasks.map((t) => t.title), ['Only here']);
  });
}
