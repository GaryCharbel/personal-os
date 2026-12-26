import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/calendar/application/calendar.dart';

/// The first local day in 2026–2028 whose midnight doesn't exist on this
/// machine (the clocks go forward at 00:00), or null in a zone without one.
DateTime? hostMidnightGap() {
  for (var d = DateTime.utc(2026); d.year < 2029; d = d.add(_day)) {
    final local = DateTime(d.year, d.month, d.day);
    if (local.hour != 0) return local;
  }
  return null;
}

const _day = Duration(days: 1);

void main() {
  // These only bite on a machine whose time zone moves its clocks forward
  // at midnight (some do, on a Sunday in spring). In UTC (CI) there is
  // no such day and they are skipped.
  final gap = hostMidnightGap();
  final skip = gap == null
      ? 'this time zone has no day without a midnight'
      : false;

  group('in this machine\'s time zone', () {
    test('a day loop from a start of day stays on starts of day', () {
      var d = gap!.addDays(-2).startOfDay;
      final seen = <DateTime>[];
      for (var i = 0; i < 5; i++) {
        seen.add(d);
        d = d.addDays(1);
      }
      expect(seen, [for (final s in seen) s.startOfDay]);
      // One day after another, none stalled or skipped.
      expect(seen.map(dayKey), [
        for (var i = -2; i < 3; i++)
          dayKey(DateTime(gap.year, gap.month, gap.day + i)),
      ]);
    }, skip: skip);

    test('a timed value keeps its time across the change', () {
      final before = DateTime(gap!.year, gap.month, gap.day - 1, 15);
      expect(before.addDays(1), DateTime(gap.year, gap.month, gap.day, 15));
      expect(before.addDays(1).addDays(1).hour, 15);
    }, skip: skip);

    test('a multi-day event shows on every day it covers', () {
      final start = gap!.addDays(-1).startOfDay;
      final end = DateTime(gap.year, gap.month, gap.day + 3); // exclusive
      final e = Event(
        id: 'trip',
        title: 'Website relaunch trip',
        description: '',
        environment: LifeEnvironment.work,
        location: '',
        startAt: start,
        endAt: end,
        allDay: true,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final days = itemsByDay(
        events: [EventOccurrence(event: e, start: start, end: end)],
        tasks: const [],
        reminders: const [],
      );
      expect(days.keys, [
        for (var i = -1; i < 3; i++)
          dayKey(DateTime(gap.year, gap.month, gap.day + i)),
      ]);
    }, skip: skip);

    test('a daily all-day series stays at the start of each day', () {
      const rule = RecurrenceRule(frequency: RecurrenceFrequency.daily);
      final anchor = DateTime(gap!.year, gap.month - 1, gap.day);
      final after = DateTime(gap.year, gap.month, gap.day + 1, 12);
      final next = rule.nextAfter(anchor, after)!;
      expect(next, DateTime(gap.year, gap.month, gap.day + 2));
      expect(rule.between(anchor, gap.startOfDay, gap.addDays(4).startOfDay), [
        for (var i = 0; i < 4; i++) gap.addDays(i).startOfDay,
      ]);
    }, skip: skip);
  });
}
