import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/my_day/application/my_day.dart';

void main() {
  var n = 0;
  Task task({TaskStatus status = TaskStatus.todo, int? minutes}) {
    n++;
    return Task(
      id: 't$n',
      title: 't$n',
      description: '',
      notes: '',
      environment: LifeEnvironment.work,
      status: status,
      priority: Priority.none,
      hasDueTime: false,
      estimatedMinutes: minutes,
      sortOrder: n.toDouble(),
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );
  }

  test('no estimates: no time left (not "0m")', () {
    final p = myDayProgressOf([task(), task(status: TaskStatus.completed)]);
    expect((p.done, p.total, p.minutesLeft), (1, 2, null));
  });

  test("completed tasks' estimates don't count as left", () {
    final p = myDayProgressOf([
      task(minutes: 30),
      task(minutes: 45, status: TaskStatus.completed),
      task(),
    ]);
    expect((p.done, p.total, p.minutesLeft), (1, 3, 30));
  });

  test('empty list', () {
    final p = myDayProgressOf(const []);
    expect((p.done, p.total, p.minutesLeft), (0, 0, null));
  });

  test(
    "Waiting tasks' estimates aren't time left (they're on someone else)",
    () {
      final p = myDayProgressOf([
        task(minutes: 30),
        task(minutes: 120, status: TaskStatus.waiting),
      ]);
      expect((p.done, p.total, p.minutesLeft), (0, 2, 30));
    },
  );
}
