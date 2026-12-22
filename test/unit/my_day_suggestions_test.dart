import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/my_day/application/suggestions.dart';

void main() {
  final today = DateTime(2026, 12, 12);
  var n = 0;

  Task task(
    String title, {
    DateTime? dueAt,
    Priority priority = Priority.none,
    String? myDayDate,
    DateTime? startDate,
  }) {
    n++;
    return Task(
      id: 't$n',
      title: title,
      description: '',
      notes: '',
      environment: LifeEnvironment.work,
      status: TaskStatus.todo,
      priority: priority,
      dueAt: dueAt,
      hasDueTime: dueAt != null,
      myDayDate: myDayDate,
      startDate: startDate,
      sortOrder: n.toDouble(),
      createdAt: DateTime(2026, 12, 1, 0, n),
      updatedAt: DateTime(2026, 12, 1),
    );
  }

  List<String> titles(List<MyDaySuggestion> s) => [
    for (final x in s) '${x.task.title}:${x.reason.name}',
  ];

  test('reasons, most pressing first', () {
    final s = suggestForMyDay([
      task('High', priority: Priority.high),
      task('Due today', dueAt: DateTime(2026, 12, 12, 17)),
      task('Plain'),
      task('Overdue', dueAt: DateTime(2026, 12, 10)),
      task('Carried', myDayDate: '2026-12-11'),
      task('Due tomorrow', dueAt: DateTime(2026, 12, 13, 9)),
    ], today);
    expect(titles(s), [
      'Overdue:overdue',
      'Due today:dueToday',
      'Carried:carriedOver',
      'High:highPriority',
    ]);
  });

  test('a time earlier today is still "due today", not overdue', () {
    final s = suggestForMyDay([
      task('This morning', dueAt: DateTime(2026, 12, 12, 8)),
    ], today);
    expect(titles(s), ['This morning:dueToday']);
  });

  test('within a reason: priority, then due time', () {
    final s = suggestForMyDay([
      task('Low late', dueAt: DateTime(2026, 12, 12, 18)),
      task(
        'Critical',
        dueAt: DateTime(2026, 12, 12, 20),
        priority: Priority.critical,
      ),
      task('Low early', dueAt: DateTime(2026, 12, 12, 9)),
    ], today);
    expect(titles(s), [
      'Critical:dueToday',
      'Low early:dueToday',
      'Low late:dueToday',
    ]);
  });

  test('a limit keeps the most pressing', () {
    final s = suggestForMyDay(
      [
        for (var i = 0; i < 5; i++) task('High $i', priority: Priority.high),
        task('Overdue', dueAt: DateTime(2026, 12, 1)),
      ],
      today,
      limit: 3,
    );
    expect(s.first.task.title, 'Overdue');
    expect(s, hasLength(3));
  });

  test('nothing pressing: nothing suggested', () {
    expect(
      suggestForMyDay([
        task('Someday'),
        task('Low', priority: Priority.low),
      ], today),
      isEmpty,
    );
  });

  group('review regressions', () {
    test('blocked tasks are never suggested', () {
      final b = task('Blocked overdue', dueAt: DateTime(2026, 12, 1));
      final s = suggestForMyDay([b], today, blocked: {b.id});
      expect(s, isEmpty);
    });

    test('a task that only starts later is not for today (unless overdue)', () {
      final s = suggestForMyDay([
        task(
          'Starts next week',
          priority: Priority.high,
          startDate: DateTime(2026, 12, 19),
        ),
        task(
          'Overdue though',
          dueAt: DateTime(2026, 12, 1),
          startDate: DateTime(2026, 12, 19),
        ),
        task(
          'Started',
          priority: Priority.high,
          startDate: DateTime(2026, 12, 10),
        ),
      ], today);
      expect(titles(s), ['Overdue though:overdue', 'Started:highPriority']);
    });

    test('high priority only within a week or with no due date', () {
      final s = suggestForMyDay([
        task(
          'Due in 3 months',
          priority: Priority.critical,
          dueAt: DateTime(2027, 3, 12),
        ),
        task(
          'Due in 5 days',
          priority: Priority.high,
          dueAt: DateTime(2026, 12, 17),
        ),
        task('No date', priority: Priority.high),
      ], today);
      expect(titles(s), ['Due in 5 days:highPriority', 'No date:highPriority']);
    });
  });

  test('a task picked for a later day is not suggested for today', () {
    final s = suggestForMyDay([
      task(
        'Carried to tomorrow',
        priority: Priority.high,
        myDayDate: '2026-12-13',
      ),
      task(
        'Overdue, picked for next week',
        dueAt: DateTime(2026, 12, 1),
        myDayDate: '2026-12-19',
      ),
      task('Picked yesterday', myDayDate: '2026-12-11'),
    ], today);
    expect(titles(s), ['Picked yesterday:carriedOver']);
  });
}
