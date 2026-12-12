import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/overview/application/overview.dart';

void main() {
  test('greeting by the hour', () {
    String g(int h) => greetingFor(DateTime(2026, 12, 12, h));
    expect(
      [g(5), g(11), g(12), g(16), g(17), g(21), g(22), g(2)],
      [
        'Good morning',
        'Good morning',
        'Good afternoon',
        'Good afternoon',
        'Good evening',
        'Good evening',
        'Good night',
        'Good night',
      ],
    );
  });

  group('today’s numbers', () {
    final today = DateTime(2026, 12, 12);
    var n = 0;
    Task task({
      TaskStatus status = TaskStatus.todo,
      DateTime? dueAt,
      String? myDayDate,
    }) {
      n++;
      return Task(
        id: 't$n',
        title: 't$n',
        description: '',
        notes: '',
        environment: LifeEnvironment.work,
        status: status,
        priority: Priority.none,
        dueAt: dueAt,
        hasDueTime: false,
        myDayDate: myDayDate,
        sortOrder: n.toDouble(),
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
      );
    }

    test('completed, remaining, overdue and the percentage', () {
      final s = todayStatsOf([
        task(status: TaskStatus.completed),
        task(status: TaskStatus.completed),
        task(dueAt: DateTime(2026, 12, 12, 15)), // due today
        task(myDayDate: '2026-12-12'), // on My Day, no date
        task(dueAt: DateTime(2026, 12, 10)), // overdue
      ], today);
      expect((s.completed, s.remaining, s.overdue, s.percent), (2, 2, 1, 40));
    });

    test('overdue counts against 100%', () {
      final s = todayStatsOf([
        task(status: TaskStatus.completed),
        task(dueAt: DateTime(2026, 12, 1)),
      ], today);
      expect(s.percent, 50);
    });

    test('nothing today: 0%, not a division error', () {
      final s = todayStatsOf(const [], today);
      expect((s.completed, s.remaining, s.overdue, s.percent), (0, 0, 0, 0));
    });
  });
}
