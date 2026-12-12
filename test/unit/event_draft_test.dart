import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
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
    // Too late for a whole hour today: 9 to 10.
    final late = EventDraft.on(
      DateTime(2026, 12, 12),
      work,
      now: DateTime(2026, 12, 12, 22, 30),
    );
    expect(late.start.hour, 9);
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
}
