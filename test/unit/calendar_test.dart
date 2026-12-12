import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/calendar/application/calendar.dart';
import 'package:personal_os/features/calendar/presentation/calendar_screen.dart';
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

  group('day layout', () {
    final day = DateTime(2026, 12, 14);
    CalendarItem at(
      String id,
      DateTime start,
      DateTime? end, {
      CalendarItemKind kind = CalendarItemKind.event,
      bool allDay = false,
    }) => CalendarItem(
      kind: kind,
      id: id,
      title: id,
      environment: LifeEnvironment.work,
      start: start,
      end: end,
      allDay: allDay,
    );
    DateTime h(int hour, [int min = 0]) => DateTime(2026, 12, 14, hour, min);

    test('overlapping items share the width; others get all of it', () {
      final slots = layoutDay([
        at('a', h(9), h(10)),
        at('b', h(9, 30), h(11)),
        at('c', h(10), h(10, 30)), // a has ended: back to lane 0
        at('d', h(13), h(14)), // alone
        at('allday', day, day.addDays(1), allDay: true),
      ], day);
      final by = {for (final s in slots) s.item.id: s};
      expect(by.keys, isNot(contains('allday')));
      expect((by['a']!.lane, by['a']!.lanes), (0, 2));
      expect((by['b']!.lane, by['b']!.lanes), (1, 2));
      expect((by['c']!.lane, by['c']!.lanes), (0, 2));
      expect((by['d']!.lane, by['d']!.lanes), (0, 1));
      expect((by['a']!.top, by['a']!.bottom), (540, 600));
    });

    test('a chain of overlaps is one cluster', () {
      final slots = layoutDay([
        at('long', h(9), h(12)),
        at('short', h(9, 30), h(10)),
        at('later', h(11), h(11, 30)), // overlaps only 'long'
      ], day);
      final by = {for (final s in slots) s.item.id: s};
      expect(
        (by['long']!.lane, by['short']!.lane, by['later']!.lane),
        (0, 1, 1),
      );
      expect(slots.every((s) => s.lanes == 2), isTrue);
    });

    test('clamped to the day; short items get a readable height', () {
      final slots = layoutDay([
        // From the evening before to 1 AM; and from 11 PM past midnight.
        at('night', DateTime(2026, 12, 13, 22), h(1)),
        at('late', h(23), DateTime(2026, 12, 15, 2)),
        // A deadline at 23:50 (no end): still fits inside the day.
        at('due', h(23, 50), null, kind: CalendarItemKind.task),
      ], day);
      final by = {for (final s in slots) s.item.id: s};
      expect((by['night']!.top, by['night']!.bottom), (0, 60));
      expect((by['late']!.top, by['late']!.bottom), (1380, 1440));
      expect(
        (by['due']!.top, by['due']!.bottom),
        (1430, 1460),
        reason: 'at its real time, hanging past midnight',
      );
    });
  });

  test('days shown per view', () {
    final focus = DateTime(2026, 12, 16); // Wednesday
    expect(
      daysShown(CalendarView.month, focus, DateTime.monday),
      hasLength(42),
    );
    final week = daysShown(CalendarView.week, focus, DateTime.monday);
    expect(
      (week.first, week.last),
      (DateTime(2026, 12, 14), DateTime(2026, 12, 20)),
    );
    expect(daysShown(CalendarView.day, focus, DateTime.monday), [focus]);
  });

  test('the agenda: four weeks, only days with something, in order', () {
    final focus = DateTime(2026, 12, 12);
    final days = daysShown(CalendarView.agenda, focus, DateTime.monday);
    expect(
      (days.length, days.first, days.last),
      (28, focus, DateTime(2027, 1, 8)),
    );
    CalendarItem item(String id, DateTime d) => CalendarItem(
      kind: CalendarItemKind.event,
      id: id,
      title: id,
      environment: LifeEnvironment.work,
      start: d,
    );
    final byDay = {
      dayKey(DateTime(2026, 12, 20)): [item('b', DateTime(2026, 12, 20, 9))],
      dayKey(DateTime(2026, 12, 13)): [item('a', DateTime(2026, 12, 13, 9))],
      dayKey(DateTime(2026, 12, 14)): <CalendarItem>[],
      // Outside the four weeks.
      dayKey(DateTime(2027, 1, 20)): [item('c', DateTime(2027, 1, 20, 9))],
    };
    expect(agendaOf(byDay, days).map((d) => d.items.single.id), ['a', 'b']);
    // Today (the focus here) is always listed, even with nothing on it.
    final withToday = agendaOf(byDay, days, always: focus);
    expect(withToday.first.day, focus);
    expect(withToday.first.items, isEmpty);
    expect(withToday, hasLength(3));
  });

  test('period labels stay short', () {
    List<DateTime> days(DateTime a, int n) => [
      for (var i = 0; i < n; i++) a.addDays(i),
    ];
    final w = days(DateTime(2026, 12, 14), 7);
    expect(periodLabel(CalendarView.week, w.first, w), '14 – 20 Dec 2026');
    final x = days(DateTime(2026, 12, 28), 7);
    expect(periodLabel(CalendarView.week, x.first, x), '28 Dec – 3 Jan 2027');
    final ag = days(DateTime(2026, 12, 22), 28);
    expect(
      periodLabel(CalendarView.agenda, ag.first, ag),
      '22 Dec – 18 Jan 2027',
    );
  });

  group('repeating reminders', () {
    Reminder daily(String id, DateTime first) => Reminder(
      id: id,
      title: 'Stretch',
      notes: '',
      environment: LifeEnvironment.personal,
      type: ReminderType.custom,
      status: ReminderStatus.active,
      remindAt: first,
      recurrence: const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
      ).encode(),
      seriesStart: first,
      createdAt: first,
      updatedAt: first,
    );

    test('only what will go off: after the armed one, after now, after a '
        'snooze', () {
      // Daily at 15:00; the next armed is the 15th (the queue shows it).
      final r = daily(
        'r',
        DateTime(2026, 12, 1, 15),
      ).copyWith(remindAt: DateTime(2026, 12, 15, 15));
      List<int> days(Reminder x, DateTime now) => repeatingOccurrences(
        [x],
        DateTime(2026, 12, 13),
        DateTime(2026, 12, 20),
        now,
      ).map((o) => o.at.day).toList();
      final now = DateTime(2026, 12, 14, 16);
      expect(days(r, now), [16, 17, 18, 19], reason: 'no past days as sent');
      expect(
        repeatingOccurrences(
          [r],
          DateTime(2026, 12, 13),
          DateTime(2026, 12, 20),
          now,
        ).every((o) => !o.delivered),
        isTrue,
      );
      // Snoozed into the 17th after its time: the 16th and 17th are skipped
      // by the scheduler, so they aren't shown.
      final snoozed = r.copyWith(
        snoozedUntil: Value(DateTime(2026, 12, 17, 16)),
      );
      expect(days(snoozed, now), [18, 19]);
    });

    test('past occurrences stay on the calendar (a snooze hides only the '
        "same day's)", () {
      DayReminder at(int day, {required bool sent}) => (
        reminderId: 'r',
        title: 'Stretch',
        at: DateTime(2026, 12, day, 15),
        taskId: null,
        eventId: null,
        environment: LifeEnvironment.personal,
        delivered: sent,
      );
      final days = itemsByDay(
        events: const [],
        tasks: const [],
        reminders: [at(13, sent: true), at(14, sent: false)],
      );
      expect(days[dayKey(DateTime(2026, 12, 13))], hasLength(1));
      expect(days[dayKey(DateTime(2026, 12, 14))], hasLength(1));
    });
  });

  test("an event's colour: its own, else its category's", () {
    Event e({int? color, String? category}) => Event(
      id: 'e',
      title: 'e',
      description: '',
      environment: LifeEnvironment.work,
      location: '',
      category: category,
      color: color,
      startAt: DateTime(2026),
      endAt: DateTime(2026, 1, 1, 1),
      allDay: false,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    const colors = {'meeting': 0xFF14B8A6};
    expect(eventColor(e(category: ' Meeting '), colors), 0xFF14B8A6);
    expect(eventColor(e(category: 'meeting', color: 1), colors), 1);
    expect(eventColor(e(category: 'Travel'), colors), isNull);
    expect(eventColor(e(), colors), isNull);
    expect(categoryKey('  '), isNull);
  });
}
