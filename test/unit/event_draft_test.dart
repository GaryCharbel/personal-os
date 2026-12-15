import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/calendar/application/event_actions.dart';

void main() {
  const work = LifeEnvironment.work;

  test('a new event: the next whole hour today, 9 to 10 on other days', () {
    final now = DateTime(2026, 12, 12, 14, 20);
    final today = EventDraft.on(DateTime(2026, 12, 12), work, now: now);
    expect(
      (today.start, today.end),
      (DateTime(2026, 12, 12, 15), DateTime(2026, 12, 12, 16)),
    );
    final other = EventDraft.on(DateTime(2026, 12, 20), work, now: now);
    expect(
      (other.start, other.end),
      (DateTime(2026, 12, 20, 9), DateTime(2026, 12, 20, 10)),
    );
    // Late at night: the day's last hour, ending at midnight (not 9 AM,
    // already past).
    final late = EventDraft.on(
      DateTime(2026, 12, 12),
      work,
      now: DateTime(2026, 12, 12, 22, 30),
    );
    expect(
      (late.start, late.end),
      (DateTime(2026, 12, 12, 23), DateTime(2026, 12, 13)),
    );
    expect(late.validate(), contains('title'), reason: 'times are valid');
  });

  test('all-day events end at the midnight after their last day', () {
    final d = EventDraft(
      environment: work,
      allDay: true,
      startDay: DateTime(2026, 12, 21),
      endDay: DateTime(2026, 12, 23),
    );
    expect(d.start, DateTime(2026, 12, 21));
    expect(d.end, DateTime(2026, 12, 24));
    final back = EventDraft.of(
      Event(
        id: 'e',
        title: 'Offsite',
        description: '',
        environment: work,
        location: '',
        startAt: d.start,
        endAt: d.end,
        allDay: true,
        createdAt: d.start,
        updatedAt: d.start,
      ),
    );
    expect(back.endDay, DateTime(2026, 12, 23), reason: 'shown as last day');
  });

  test('moving the start keeps the length', () {
    final d = EventDraft(
      environment: work,
      startDay: DateTime(2026, 12, 14),
      startHour: 9,
      endDay: DateTime(2026, 12, 14),
      endHour: 10,
      endMinute: 30,
    );
    final moved = d.withStart(DateTime(2026, 12, 15), 23, 0);
    expect(moved.start, DateTime(2026, 12, 15, 23));
    expect(moved.end, DateTime(2026, 12, 16, 0, 30), reason: 'past midnight');
    final allDay = EventDraft(
      environment: work,
      allDay: true,
      startDay: DateTime(2026, 12, 21),
      endDay: DateTime(2026, 12, 23),
    ).withStart(DateTime(2026, 12, 28), 0, 0);
    expect(allDay.endDay, DateTime(2026, 12, 30));
  });

  test('says what to fix', () {
    final ok = EventDraft(
      title: 'Standup',
      environment: work,
      startDay: DateTime(2026, 12, 14),
      endDay: DateTime(2026, 12, 14),
    );
    expect(ok.validate(), isNull);
    expect(ok.copyWith(title: '  ').validate(), contains('title'));
    expect(ok.copyWith(title: 'x' * 301).validate(), contains('limit is 300'));
    expect(ok.copyWith(endHour: 9).validate(), contains('end after it starts'));
    expect(
      ok.copyWith(allDay: true, endDay: DateTime(2026, 12, 13)).validate(),
      contains("last day can't be before"),
    );
  });

  test('saved values are trimmed; an empty category is none', () {
    final c = EventDraft(
      title: '  Standup ',
      environment: work,
      startDay: DateTime(2026, 12, 14),
      endDay: DateTime(2026, 12, 14),
      category: '  ',
      location: ' Room 4 ',
    ).toCompanion();
    expect(c.title.value, 'Standup');
    expect(c.category.value, isNull);
    expect(c.location.value, 'Room 4');
  });

  test('moving a multi-day all-day event counts calendar days', () {
    // Spans the late-March clock change in many zones.
    final d = EventDraft(
      environment: work,
      allDay: true,
      startDay: DateTime(2030, 3, 24),
      endDay: DateTime(2030, 3, 31),
    ).withStart(DateTime(2030, 4, 1), 0, 0);
    expect(d.endDay, DateTime(2030, 4, 8));
  });

  test('turning all-day off gives it real times', () {
    final d = EventDraft(
      environment: work,
      allDay: true,
      startDay: DateTime(2026, 12, 21),
      endDay: DateTime(2026, 12, 23),
    ).withAllDay(false);
    expect(
      (d.start, d.end),
      (DateTime(2026, 12, 21, 9), DateTime(2026, 12, 21, 10)),
    );
  });

  test('turning all-day on covers the days it ran on: ending at midnight '
      'ends with the day before', () {
    // Made late in the evening: 23:00 to midnight is one day, not two.
    final late = EventDraft.on(
      DateTime(2026, 12, 12),
      work,
      now: DateTime(2026, 12, 12, 22, 30),
    ).withAllDay(true);
    expect(
      (late.startDay, late.endDay),
      (DateTime(2026, 12, 12), DateTime(2026, 12, 12)),
    );
    // Monday 10:00 to Wednesday midnight: Monday and Tuesday.
    final long = EventDraft(
      environment: work,
      startDay: DateTime(2026, 12, 21),
      startHour: 10,
      endDay: DateTime(2026, 12, 23),
      endHour: 0,
    ).withAllDay(true);
    expect(long.endDay, DateTime(2026, 12, 22));
    // Past midnight, it did run on the next day.
    final over = EventDraft(
      environment: work,
      startDay: DateTime(2026, 12, 21),
      startHour: 23,
      endDay: DateTime(2026, 12, 22),
      endHour: 0,
      endMinute: 30,
    ).withAllDay(true);
    expect(over.endDay, DateTime(2026, 12, 22));
    // Stored exactly as a one-day all-day event made directly.
    final direct = EventDraft(
      environment: work,
      allDay: true,
      startDay: DateTime(2026, 12, 12),
      endDay: DateTime(2026, 12, 12),
    );
    expect((late.start, late.end), (direct.start, direct.end));
    expect(late.end, DateTime(2026, 12, 13));
    // Midnight to midnight (24 hours): that one day.
    final wholeDay = EventDraft(
      environment: work,
      startDay: DateTime(2026, 12, 21),
      startHour: 0,
      endDay: DateTime(2026, 12, 22),
      endHour: 0,
    ).withAllDay(true);
    expect(wholeDay.endDay, DateTime(2026, 12, 21));
    // Ending the next morning, it ran on both days.
    final overnight = EventDraft(
      environment: work,
      startDay: DateTime(2026, 12, 21),
      startHour: 20,
      endDay: DateTime(2026, 12, 22),
      endHour: 10,
    ).withAllDay(true);
    expect(overnight.endDay, DateTime(2026, 12, 22));
    // Off and on again holds at one day.
    final again = late.withAllDay(false).withAllDay(true);
    expect((again.startDay, again.endDay), (late.startDay, late.endDay));
    // An ordinary one stays on its day.
    final plain = EventDraft(
      environment: work,
      startDay: DateTime(2026, 12, 21),
      startHour: 9,
      endDay: DateTime(2026, 12, 21),
      endHour: 10,
    ).withAllDay(true);
    expect(plain.endDay, DateTime(2026, 12, 21));
  });

  test('moving a series moves its weekdays and end date with it', () {
    final rule = RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      weekdays: const [1, 3],
      until: DateTime(2027, 1, 29),
    );
    final r = shiftRule(rule, 1);
    expect(r.weekdays, [2, 4]);
    expect(r.until, DateTime(2027, 1, 30));
    // Across the week's end: Fri/Sun + 2 = Sun/Tue.
    expect(shiftRule(rule.copyWith(weekdays: const [5, 7]), 2).weekdays, [
      2,
      7,
    ]);
    expect(shiftRule(rule, -1).weekdays, [2, 7]);
    expect(shiftRule(rule, 0), rule);
  });
}
