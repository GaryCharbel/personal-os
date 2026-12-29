import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/gap_zone.dart';

void main() {
  group('RecurrenceRule.occurrences', () {
    test('daily with interval', () {
      const rule = RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        interval: 2,
      );
      final anchor = DateTime(2026, 3, 1, 9, 30);
      expect(rule.occurrences(anchor).take(3).toList(), [
        DateTime(2026, 3, 1, 9, 30),
        DateTime(2026, 3, 3, 9, 30),
        DateTime(2026, 3, 5, 9, 30),
      ]);
    });

    test('weekly on specific weekdays skips days before the anchor', () {
      const rule = RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        weekdays: [1, 3, 5], // Mon, Wed, Fri
      );
      // Wednesday 2026-12-09
      final anchor = DateTime(2026, 12, 9, 8);
      expect(rule.occurrences(anchor).take(4).toList(), [
        DateTime(2026, 12, 9, 8),
        DateTime(2026, 12, 11, 8),
        DateTime(2026, 12, 14, 8),
        DateTime(2026, 12, 16, 8),
      ]);
    });

    test('weekly with no weekdays uses the anchor weekday', () {
      const rule = RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        interval: 2,
      );
      final anchor = DateTime(2026, 12, 10, 18); // Thursday
      expect(rule.occurrences(anchor).take(2).toList(), [
        DateTime(2026, 12, 10, 18),
        DateTime(2026, 12, 24, 18),
      ]);
    });

    test('monthly on the 31st clamps to month end without drifting', () {
      const rule = RecurrenceRule(frequency: RecurrenceFrequency.monthly);
      final anchor = DateTime(2026, 1, 31, 12);
      expect(rule.occurrences(anchor).take(4).toList(), [
        DateTime(2026, 1, 31, 12),
        DateTime(2026, 2, 28, 12),
        DateTime(2026, 3, 31, 12),
        DateTime(2026, 4, 30, 12),
      ]);
    });

    test('yearly on Feb 29 falls back to Feb 28', () {
      const rule = RecurrenceRule(frequency: RecurrenceFrequency.yearly);
      final anchor = DateTime(2028, 2, 29);
      expect(rule.occurrences(anchor).take(2).toList(), [
        DateTime(2028, 2, 29),
        DateTime(2029, 2, 28),
      ]);
    });

    test('count and until limit the series', () {
      const counted = RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 3,
      );
      expect(counted.occurrences(DateTime(2026)).length, 3);

      final until = RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        until: DateTime(2026, 1, 5, 23, 59),
      );
      expect(until.occurrences(DateTime(2026)).length, 5);
    });
  });

  group('RecurrenceRule.nextAfter', () {
    test('finds the next occurrence far in the future (fast-forward)', () {
      const rule = RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        weekdays: [2, 4],
      );
      final anchor = DateTime(2020, 1, 7, 7); // Tuesday
      final next = rule.nextAfter(anchor, DateTime(2026, 12, 10, 12));
      expect(next, DateTime(2026, 12, 15, 7)); // following Tuesday
    });

    test('occurrences keep their local time across daylight-saving changes', () {
      // Mar 28 2027 and Oct 31 2027 are DST change days in the EU/EU zones.
      // On machines in such a zone this crosses both transitions; elsewhere it
      // still checks that wall-clock time is preserved day by day.
      const rule = RecurrenceRule(frequency: RecurrenceFrequency.daily);
      final occurrences = rule.between(
        DateTime(2027, 3, 25, 9),
        DateTime(2027, 3, 25),
        DateTime(2027, 11, 3),
      );
      expect(occurrences, isNotEmpty);
      expect(
        occurrences.every((d) => d.hour == 9 && d.minute == 0),
        isTrue,
        reason: 'every occurrence stays at 9:00 local time',
      );
    });

    test('fast-forward keeps the implied weekday for plain weekly rules', () {
      const rule = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
      final anchor = DateTime(2024, 1, 4, 10); // Thursday
      final next = rule.nextAfter(anchor, DateTime(2026, 12, 7));
      expect(next, DateTime(2026, 12, 10, 10));
      expect(next!.weekday, DateTime.thursday);
    });

    test('is strictly after the reference instant', () {
      final anchor = DateTime(2026, 12, 10, 9);
      expect(
        RecurrenceRule.daily.nextAfter(anchor, anchor),
        DateTime(2026, 12, 11, 9),
      );
    });

    test('returns null when the series has ended', () {
      const rule = RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 2,
      );
      final anchor = DateTime(2026, 12, 1);
      expect(rule.nextAfter(anchor, DateTime(2026, 12, 5)), isNull);
    });
  });

  test('between returns occurrences in a window', () {
    const rule = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
    final anchor = DateTime(2026, 11, 2, 10); // Monday
    final hits = rule.between(
      anchor,
      DateTime(2026, 12, 1),
      DateTime(2027, 1, 1),
    );
    expect(hits, [
      DateTime(2026, 12, 7, 10),
      DateTime(2026, 12, 14, 10),
      DateTime(2026, 12, 21, 10),
      DateTime(2026, 12, 28, 10),
    ]);
  });

  test('encode/decode round-trips and tolerates garbage', () {
    final rule = RecurrenceRule(
      frequency: RecurrenceFrequency.weekly,
      interval: 2,
      weekdays: const [1, 5],
      until: DateTime(2027, 6, 1),
    );
    expect(RecurrenceRule.decode(rule.encode()), rule);
    expect(RecurrenceRule.decode('not json'), isNull);
    expect(RecurrenceRule.decode(null), isNull);
  });

  test('describe is human readable', () {
    expect(RecurrenceRule.weekdaysOnly.describe(), 'Every weekday');
    expect(
      const RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        interval: 2,
        weekdays: [1, 4],
      ).describe(),
      'Every 2 weeks on Mon, Thu',
    );
    expect(
      const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 5,
      ).describe(),
      'Every day, 5 times',
    );
  });

  // A fake zone that skips midnight on Sunday 29 Mar 2026 (see gap_zone):
  // these run the same on any machine, CI included.
  group('across a day that starts at 01:00', () {
    const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
    const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
    DateTime at(int month, int day, [int hour = 0, int minute = 0]) =>
        DateTime.utc(2026, month, day, hour, minute);

    test('a daily 01:00 series stays at 01:00 after a jump ahead', () {
      final anchor = at(3, 1, 1);
      expect(
        daily.nextAfter(
          anchor,
          at(3, 30, 1, 0).add(const Duration(seconds: 30)),
          local: gapAtMidnight,
        ),
        at(3, 31, 1),
      );
      expect(daily.between(anchor, at(3, 28), at(4, 2), local: gapAtMidnight), [
        at(3, 28, 1),
        at(3, 29, 1),
        at(3, 30, 1),
        at(3, 31, 1),
        at(4, 1, 1),
      ]);
    });

    test('a daily 01:00 series starting that day stays at 01:00', () {
      expect(daily.occurrences(at(3, 29, 1), local: gapAtMidnight).take(3), [
        at(3, 29, 1),
        at(3, 30, 1),
        at(3, 31, 1),
      ]);
    });

    test('a weekly Sunday 01:00 series stays at 01:00', () {
      // Starting on that Sunday (its week counted from the Monday before).
      expect(weekly.occurrences(at(3, 29, 1), local: gapAtMidnight).take(3), [
        at(3, 29, 1),
        at(4, 5, 1),
        at(4, 12, 1),
      ]);
      // From four weeks earlier, jumping ahead past that Sunday.
      expect(
        weekly.nextAfter(at(3, 1, 1), at(4, 5, 12), local: gapAtMidnight),
        at(4, 12, 1),
      );
    });

    test('an all-day series from midnight stays at each day\'s start', () {
      expect(
        daily.nextAfter(at(3, 1), at(3, 30, 12), local: gapAtMidnight),
        at(3, 31),
      );
      expect(
        daily.between(at(3, 1), at(3, 28), at(4, 1), local: gapAtMidnight),
        [at(3, 28), at(3, 29, 1), at(3, 30), at(3, 31)],
      );
    });

    test('an all-day series that starts that day keeps 01:00 (accepted)', () {
      // Its start is stored at 01:00, that day's first instant, and the
      // series can't tell it from a 01:00 time. All-day consumers read
      // only the day (startOfDay, dayKey), so nothing shows.
      expect(daily.occurrences(at(3, 29, 1), local: gapAtMidnight).take(2), [
        at(3, 29, 1),
        at(3, 30, 1),
      ]);
    });

    test('a weekly series whose week starts on a day with no midnight keeps '
        'its time', () {
      // Here the skipped midnight is on Monday 30 Mar, the day weekly
      // series count their weeks from.
      final zone = clocksForwardAt(2026, 3, 30, 0);
      const weekly = RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        weekdays: [1, 3],
      );
      final wed = zone(2026, 4, 1); // midnight, as stored
      expect(weekly.occurrences(wed, local: zone).take(3), [
        zone(2026, 4, 1),
        zone(2026, 4, 6),
        zone(2026, 4, 8),
      ]);
      final wedAt0030 = zone(2026, 4, 1, 0, 30);
      expect(weekly.occurrences(wedAt0030, local: zone).first, wedAt0030);
    });
  });
}
