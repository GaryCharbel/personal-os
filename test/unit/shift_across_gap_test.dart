import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/domain/services/day_arithmetic.dart';

import '../helpers/gap_zone.dart';

/// Moving a series' skipped occurrences, or a task, by whole days in fake
/// zones whose clocks go forward (29 Mar 2026: at midnight, so that day
/// starts at 01:00, unless a test says otherwise), checked on any machine.
void main() {
  const daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);
  const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
  const monthly = RecurrenceRule(frequency: RecurrenceFrequency.monthly);

  /// The keys of [rule]'s occurrences from [start] on [days] ((y, m, d)),
  /// exactly as [EventRepository.expand] names them.
  List<String> keysOn(
    RecurrenceRule rule,
    DateTime start,
    List<(int, int, int)> days,
    WallClock zone,
  ) => [
    for (final (y, m, d) in days)
      EventRepository.occurrenceKey(
        rule
            .between(start, zone(y, m, d), zone(y, m, d + 1), local: zone)
            .single,
      ),
  ];

  List<String> decode(String? raw) =>
      raw == null ? const [] : (jsonDecode(raw) as List).cast<String>();

  /// Skips [rule]'s occurrences on [days] of the series from [from], moves
  /// the series to [to], and returns (what the keys became, the keys of
  /// the moved series' occurrences on the same days moved along).
  (List<String>, List<String>) move(
    RecurrenceRule rule,
    DateTime from,
    DateTime to,
    List<(int, int, int)> days, {
    WallClock zone = gapAtMidnight,
  }) {
    final shift = DateTime.utc(
      to.year,
      to.month,
      to.day,
    ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
    final raw = jsonEncode(keysOn(rule, from, days, zone));
    return (
      decode(EventRepository.shiftSkipped(raw, from, to, local: zone)),
      keysOn(rule, to, [
        for (final (y, m, d) in days)
          (
            DateTime.utc(y, m, d + shift).year,
            DateTime.utc(y, m, d + shift).month,
            DateTime.utc(y, m, d + shift).day,
          ),
      ], zone)..sort(),
    );
  }

  void expectFollows((List<String>, List<String>) r) =>
      expect(r.$1, r.$2, reason: 'each key lands on an occurrence');

  const z = gapAtMidnight;

  // An all-day series has its occurrences at its start's clock time, so one
  // starting on 29 Mar (01:00, that day's start) has them at 01:00 every
  // day, and one starting on another day at 00:00, except 29 Mar's.
  group('skipped occurrences of an all-day series', () {
    test('moved by days across the day with no midnight', () {
      expectFollows(
        move(daily, z(2026, 3, 28), z(2026, 3, 30), [
          (2026, 3, 29),
          (2026, 4, 1),
        ]),
      );
    });

    test('moved onto it, they land on its 01:00 occurrences', () {
      expectFollows(
        move(daily, z(2026, 3, 28), z(2026, 3, 29), [
          (2026, 3, 28),
          (2026, 3, 29),
          (2026, 3, 31),
        ]),
      );
    });

    test('regression guard: moved off it', () {
      expectFollows(
        move(daily, z(2026, 3, 29), z(2026, 3, 30), [
          (2026, 3, 29),
          (2026, 4, 2),
        ]),
      );
    });

    test('regression guard: moved back across it', () {
      expectFollows(
        move(daily, z(2026, 3, 30), z(2026, 3, 27), [
          (2026, 4, 1),
          (2026, 4, 5),
        ]),
      );
    });

    test('weekly, moved a day: Sundays to Mondays', () {
      expectFollows(
        move(weekly, z(2026, 3, 22), z(2026, 3, 23), [
          (2026, 3, 29),
          (2026, 4, 5),
        ]),
      );
    });

    test('monthly, moved a day: the 29th to the 30th', () {
      expectFollows(
        move(monthly, z(2026, 1, 29), z(2026, 1, 30), [
          (2026, 3, 29),
          (2026, 4, 29),
        ]),
      );
    });

    test('made timed on the same day', () {
      expectFollows(
        move(daily, z(2026, 3, 28), z(2026, 3, 28, 9), [
          (2026, 3, 29),
          (2026, 3, 30),
        ]),
      );
    });

    test('regression guard: a timed series made all-day on the same day', () {
      expectFollows(
        move(daily, z(2026, 3, 28, 9), z(2026, 3, 28), [
          (2026, 3, 29),
          (2026, 3, 31),
        ]),
      );
    });

    test('regression guard: same day, start moved to the day start', () {
      // An all-day series stored at 00:30 (days 0, minutes -30).
      expectFollows(
        move(daily, z(2026, 3, 28, 0, 30), z(2026, 3, 28), [
          (2026, 3, 29),
          (2026, 3, 30),
        ]),
      );
    });
  });

  test('a timed series whose key fell in a skipped hour', () {
    // Clocks forward at 02:00 on 29 Mar: that day's 02:30 occurrence is at
    // 03:30. Moved a day, it is a normal day's 02:30.
    expectFollows(
      move(daily, z(2026, 3, 27, 2, 30), z(2026, 3, 28, 2, 30), [
        (2026, 3, 29),
        (2026, 3, 30),
      ], zone: clocksForwardAt(2026, 3, 29, 2)),
    );
  });

  test('wherever no key is in a skipped hour, keys move as they always '
      'did', () {
    final zones = <WallClock>[DateTime.utc, clocksForwardAt(2026, 3, 29, 2)];
    const dates = [(2026, 1, 31), (2026, 3, 27), (2026, 3, 29), (2026, 10, 24)];
    const times = [(0, 0), (0, 30), (1, 0), (9, 15), (23, 45)];
    const moves = [-3, -1, 0, 1, 2, 8];
    const newTimes = [(0, 0), (1, 0), (2, 30), (13, 0), (23, 59)];
    var cases = 0;
    for (final zone in zones) {
      for (final rule in [daily, weekly, monthly]) {
        for (final (y, m, d) in dates) {
          for (final (h, mi) in times) {
            final from = zone(y, m, d, h, mi);
            final keys = [
              for (final o in rule.between(
                from,
                from,
                from.add(const Duration(days: 70)),
                local: zone,
              ))
                EventRepository.occurrenceKey(o),
            ];
            final raw = jsonEncode(keys);
            for (final days in moves) {
              for (final (h2, mi2) in newTimes) {
                final to = zone(y, m, d + days, h2, mi2);
                expect(
                  decode(
                    EventRepository.shiftSkipped(raw, from, to, local: zone),
                  ),
                  decode(_oldShift(raw, from, to, zone)),
                  reason: '$rule from $from to $to',
                );
                cases++;
              }
            }
          }
        }
      }
    }
    expect(cases, 3600);
  });

  group('a task moved by days', () {
    test('without a due time it lands on the new day\'s start', () {
      final due = gapAtMidnight(2026, 3, 29); // 01:00: that day's start
      expect(
        TaskRepository.shiftDate(due, 1, timed: false, local: gapAtMidnight),
        gapAtMidnight(2026, 3, 30),
      );
      expect(
        TaskRepository.shiftDate(due, 4, timed: false, local: gapAtMidnight),
        gapAtMidnight(2026, 4, 2),
      );
    });

    test('regression guard: without a due time, moved onto the day it starts '
        'at 01:00', () {
      final due = gapAtMidnight(2026, 3, 27);
      expect(
        TaskRepository.shiftDate(due, 2, timed: false, local: gapAtMidnight),
        gapAtMidnight(2026, 3, 29),
      );
    });

    test('regression guard: with a due time it keeps its time, 01:00 too', () {
      final due = gapAtMidnight(2026, 3, 29, 1);
      expect(
        TaskRepository.shiftDate(due, 1, timed: true, local: gapAtMidnight),
        gapAtMidnight(2026, 3, 30, 1),
      );
    });
  });
}

/// How keys moved before this fix: by the days and the clock difference
/// of the move, the key's own hour kept. Kept to show the new rule agrees
/// wherever no key sits in a skipped hour.
String? _oldShift(String raw, DateTime from, DateTime to, WallClock local) {
  final days = DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
  final minutes = (to.hour * 60 + to.minute) - (from.hour * 60 + from.minute);
  final keys = <String>{
    for (final k in (jsonDecode(raw) as List).cast<String>())
      // Read as written: parsed as local time, a key in this machine's
      // skipped hour would come back an hour later.
      if (DateTime.tryParse('${k}Z') case final t?)
        EventRepository.occurrenceKey(
          local(t.year, t.month, t.day + days, t.hour, t.minute + minutes),
        ),
  };
  return keys.isEmpty ? null : jsonEncode(keys.toList()..sort());
}
