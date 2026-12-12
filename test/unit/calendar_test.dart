import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/calendar/application/calendar.dart';
import 'package:personal_os/features/overview/application/schedule.dart';

void main() {
  Event event(
    String title,
    DateTime start,
    DateTime end, {
    bool allDay = false,
  }) => Event(
    id: title,
    title: title,
    description: '',
    environment: LifeEnvironment.work,
    location: '',
    startAt: start,
    endAt: end,
    allDay: allDay,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
  EventOccurrence occ(Event e) =>
      EventOccurrence(event: e, start: e.startAt, end: e.endAt);

  Task task(
    String title,
    DateTime due, {
    bool timed = false,
    bool done = false,
  }) => Task(
    id: title,
    title: title,
    description: '',
    notes: '',
    environment: LifeEnvironment.personal,
    status: done ? TaskStatus.completed : TaskStatus.todo,
    priority: Priority.none,
    dueAt: due,
    hasDueTime: timed,
    sortOrder: 1,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  test('six whole weeks from the week start, covering the month', () {
    final grid = monthGrid(DateTime(2026, 12), DateTime.monday);
    expect(grid, hasLength(42));
    expect(grid.first, DateTime(2026, 11, 30), reason: 'the Monday before');
    expect(grid.first.weekday, DateTime.monday);
    expect(grid.any((d) => d == DateTime(2026, 12, 31)), isTrue);
    final sunday = monthGrid(DateTime(2026, 12), DateTime.sunday);
    expect(sunday.first, DateTime(2026, 11, 29));
  });

  test('a multi-day event is on each of its days, not past its end', () {
    final days = itemsByDay(
      events: [
        occ(
          event('Trip', DateTime(2026, 12, 14, 9), DateTime(2026, 12, 16, 12)),
        ),
        // All-day: ends at the midnight after its last day (exclusive).
        occ(
          event(
            'Conference',
            DateTime(2026, 12, 21),
            DateTime(2026, 12, 23),
            allDay: true,
          ),
        ),
      ],
      tasks: const [],
      reminders: const [],
    );
    String? on(int d) => days[dayKey(DateTime(2026, 12, d))]?.single.title;
    expect([on(14), on(15), on(16), on(17)], ['Trip', 'Trip', 'Trip', null]);
    expect([on(21), on(22), on(23)], ['Conference', 'Conference', null]);
  });

  test('a day: all-day first, then by time; deadlines and reminders too', () {
    final days = itemsByDay(
      events: [
        occ(
          event(
            'Standup',
            DateTime(2026, 12, 14, 9),
            DateTime(2026, 12, 14, 9, 15),
          ),
        ),
      ],
      tasks: [
        task('Report', DateTime(2026, 12, 14)),
        task('Call', DateTime(2026, 12, 14, 8), timed: true, done: true),
      ],
      reminders: [
        (
          reminderId: 'r',
          title: 'Stretch',
          at: DateTime(2026, 12, 14, 9),
          taskId: null,
          eventId: null,
          environment: LifeEnvironment.personal,
          delivered: false,
        ),
      ],
    );
    final day = days[dayKey(DateTime(2026, 12, 14))]!;
    expect(day.map((i) => i.title), ['Report', 'Call', 'Standup', 'Stretch']);
    expect(day[0].allDay, isTrue);
    expect(day[1].done, isTrue);
    expect(day[3].kind, CalendarItemKind.reminder);
  });

  test('compact times follow the 12/24-hour setting', () {
    const f12 = DateFormats(), f24 = DateFormats(use24h: true);
    expect(f12.compactTime(DateTime(2026, 1, 1, 9)), '9am');
    expect(f12.compactTime(DateTime(2026, 1, 1, 21, 30)), '9:30pm');
    expect(f24.compactTime(DateTime(2026, 1, 1, 21, 30)), '21:30');
  });

  test("a reminder isn't shown again next to its task or event", () {
    DayReminder rem(
      String id,
      DateTime at, {
      String? taskId,
      String? eventId,
      bool delivered = false,
    }) => (
      reminderId: id,
      title: id,
      at: at,
      taskId: taskId,
      eventId: eventId,
      environment: LifeEnvironment.work,
      delivered: delivered,
    );
    final days = itemsByDay(
      events: [
        occ(
          event(
            'Standup',
            DateTime(2026, 12, 14, 9),
            DateTime(2026, 12, 14, 10),
          ),
        ),
        occ(
          event(
            'Holiday',
            DateTime(2026, 12, 15),
            DateTime(2026, 12, 16),
            allDay: true,
          ),
        ),
      ],
      tasks: [task('Report', DateTime(2026, 12, 14))],
      reminders: [
        rem(
          'standup-reminder',
          DateTime(2026, 12, 14, 8, 50),
          eventId: 'Standup',
        ),
        rem('report-reminder', DateTime(2026, 12, 14, 8), taskId: 'Report'),
        // The day before its all-day event: shown (nothing else that day).
        rem('holiday-reminder', DateTime(2026, 12, 14, 18), eventId: 'Holiday'),
        // Snoozed: went off at 7, comes back at 12 – only the 12 o'clock.
        rem('snoozed', DateTime(2026, 12, 14, 7), delivered: true),
        rem('snoozed', DateTime(2026, 12, 14, 12)),
      ],
    );
    final day = days[dayKey(DateTime(2026, 12, 14))]!;
    expect(day.map((i) => i.id), [
      'Report',
      'Standup',
      'snoozed',
      'holiday-reminder',
    ]);
    expect(day.firstWhere((i) => i.id == 'snoozed').start.hour, 12);
  });

  test('a repeating all-day event stays on its day across a clock change', () {
    // Whatever the machine's zone, a day of 23 or 25 hours must not make a
    // one-day event spill over: it lasts exactly one calendar day.
    final e =
        event(
          'Birthday',
          DateTime(2026, 1, 1),
          DateTime(2026, 1, 2),
          allDay: true,
        ).copyWith(
          recurrence: Value(
            const RecurrenceRule(frequency: RecurrenceFrequency.daily).encode(),
          ),
        );
    final occ = EventRepository.expand(
      [e],
      DateTime(2026, 1, 1),
      DateTime(2027, 1, 1),
    );
    expect(occ, isNotEmpty);
    for (final o in occ) {
      expect(o.end, DateTime(o.start.year, o.start.month, o.start.day + 1));
    }
  });
}
