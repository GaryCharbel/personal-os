import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/day_arithmetic.dart';

import '../helpers/gap_zone.dart';

// A fake zone that skips midnight on 29 Mar 2026 (see gap_zone): these
// run the same on any machine, CI included.

DateTime add(DateTime d, int n) => addCalendarDays(d, n, local: gapAtMidnight);

void main() {
  test('the fake zone has no midnight on its change day', () {
    expect(gapAtMidnight(2026, 3, 29), DateTime.utc(2026, 3, 29, 1));
    expect(gapAtMidnight(2026, 3, 30), DateTime.utc(2026, 3, 30));
  });

  test('a day loop from midnight stays on the start of each day', () {
    var d = DateTime.utc(2026, 3, 27);
    final seen = <DateTime>[];
    for (var i = 0; i < 5; i++) {
      seen.add(d);
      d = add(d, 1);
    }
    expect(seen, [
      DateTime.utc(2026, 3, 27),
      DateTime.utc(2026, 3, 28),
      DateTime.utc(2026, 3, 29, 1), // that day's start
      DateTime.utc(2026, 3, 30),
      DateTime.utc(2026, 3, 31),
    ]);
  });

  test('stepping back over the change day also lands on starts of day', () {
    var d = DateTime.utc(2026, 3, 31);
    final seen = <DateTime>[];
    for (var i = 0; i < 5; i++) {
      seen.add(d);
      d = add(d, -1);
    }
    expect(seen, [
      DateTime.utc(2026, 3, 31),
      DateTime.utc(2026, 3, 30),
      DateTime.utc(2026, 3, 29, 1),
      DateTime.utc(2026, 3, 28),
      DateTime.utc(2026, 3, 27),
    ]);
  });

  test('a timed value keeps its time of day', () {
    expect(
      add(DateTime.utc(2026, 3, 28, 15), 1),
      DateTime.utc(2026, 3, 29, 15),
    );
    expect(
      add(DateTime.utc(2026, 3, 28, 15), 3),
      DateTime.utc(2026, 3, 31, 15),
    );
    expect(
      add(DateTime.utc(2026, 3, 28, 9, 30, 15), 2),
      DateTime.utc(2026, 3, 30, 9, 30, 15),
    );
  });

  test('a time inside the missing hour moves past it, as DateTime does', () {
    expect(
      add(DateTime.utc(2026, 3, 28, 0, 30), 1),
      DateTime.utc(2026, 3, 29, 1, 30),
    );
  });

  test('01:00 on the change day counts as its start (trade-off)', () {
    // It is that day's first instant, so a 01:00 time can't be told from
    // the start of the day: one day on gives the next day's start, not
    // 01:00. Repeating items don't go through this (see RecurrenceRule).
    expect(add(DateTime.utc(2026, 3, 29, 1), 1), DateTime.utc(2026, 3, 30));
    expect(
      add(DateTime.utc(2026, 3, 29, 1, 0, 1), 1),
      DateTime.utc(2026, 3, 30, 1, 0, 1),
    );
  });
}
