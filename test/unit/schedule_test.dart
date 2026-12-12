import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/overview/application/schedule.dart';

void main() {
  final today = DateTime(2026, 12, 12);
  var n = 0;

  Task task(
    String title,
    DateTime? due, {
    bool timed = true,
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
      priority: Priority.none,
      dueAt: due,
      hasDueTime: timed,
      sortOrder: n.toDouble(),
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );
  }

  DayReminder reminder(
    String title,
    DateTime at, {
    String? taskId,
    bool delivered = false,
    String? id,
  }) => (
    reminderId: id ?? title,
    title: title,
    at: at,
    taskId: taskId,
    eventId: null,
    environment: LifeEnvironment.work,
    delivered: delivered,
  );

  List<String> lines(List<ScheduleEntry> s) => [
    for (final e in s)
      '${e.at == null ? 'all-day' : '${e.at!.hour}:${e.at!.minute}'} '
          '${e.kind.name} ${e.title}${e.done ? ' (done)' : ''}',
  ];

  test('all-day first, then in time order; tasks and reminders mixed', () {
    final s = scheduleFor(
      [
        task('Review', DateTime(2026, 12, 12, 15)),
        task('Report due', DateTime(2026, 12, 12), timed: false),
        task('Standup', DateTime(2026, 12, 12, 9, 30)),
      ],
      [reminder('Stretch', DateTime(2026, 12, 12, 11))],
      today,
    );
    expect(lines(s), [
      'all-day task Report due',
      '9:30 task Standup',
      '11:0 reminder Stretch',
      '15:0 task Review',
    ]);
  });

  test("a task's own reminder isn't listed twice", () {
    final s = scheduleFor(
      [task('Call client', DateTime(2026, 12, 12, 10))],
      [
        reminder(
          'Call client',
          DateTime(2026, 12, 12, 9, 50),
          taskId: 'Call client',
        ),
        reminder('Water plants', DateTime(2026, 12, 12, 8)),
      ],
      today,
    );
    expect(lines(s), ['8:0 reminder Water plants', '10:0 task Call client']);
  });

  test('other days and undated tasks are left out; done is marked', () {
    final s = scheduleFor(
      [
        task('Yesterday', DateTime(2026, 12, 11, 9)),
        task('Tomorrow', DateTime(2026, 12, 13, 9)),
        task('Undated', null),
        task(
          'Finished',
          DateTime(2026, 12, 12, 8),
          status: TaskStatus.completed,
        ),
      ],
      [reminder('Went off', DateTime(2026, 12, 12, 7), delivered: true)],
      today,
    );
    expect(lines(s), [
      '7:0 reminder Went off (done)',
      '8:0 task Finished (done)',
    ]);
  });

  test('a snoozed reminder is listed once, at its new time', () {
    final s = scheduleFor(const [], [
      reminder('Stretch', DateTime(2026, 12, 12, 9), delivered: true),
      reminder('Stretch', DateTime(2026, 12, 12, 9, 15)),
    ], today);
    expect(lines(s), ['9:15 reminder Stretch']);
  });
}
