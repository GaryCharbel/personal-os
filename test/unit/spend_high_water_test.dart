import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/spend_high_water.dart';

void main() {
  String file(Object? months, {Object? version = spendFileVersion}) =>
      jsonEncode({'version': version, 'months': months});
  const usd = 1000000;
  MonthHighWater kept(int high, int carry) =>
      MonthHighWater(high: high, carry: carry);

  group('spendMonthKey', () {
    test('is the year and the month, padded', () {
      expect(spendMonthKey(DateTime(2027, 1)), '2027-01');
      expect(spendMonthKey(DateTime(2026, 12, 31, 23, 59)), '2026-12');
      expect(spendMonthKey(DateTime(987, 3)), '0987-03');
    });
  });

  group('countMonth (the carried offset that ratchets)', () {
    test('the worked example: \$45 spent, a \$10 backup restored, then a '
        '\$3 request: the figure is \$48', () {
      var c = countMonth(null, 45 * usd);
      expect(c.figure, 45 * usd);
      expect(c.next, kept(45 * usd, 0));
      // The restore: the database now holds \$10.
      c = countMonth(c.next, 10 * usd);
      expect(c.figure, 45 * usd);
      expect(c.next, kept(45 * usd, 35 * usd));
      // A new \$3 request settles: every settled dollar counts.
      c = countMonth(c.next, 13 * usd);
      expect(c.figure, 48 * usd);
      expect(c.next, kept(48 * usd, 35 * usd));
    });

    test('a table of sequences of database totals', () {
      // Each case: the database totals counted in order (in dollars) and
      // the figure after each.
      const cases = <(List<int>, List<int>)>[
        ([0, 5, 9], [0, 5, 9]),
        ([20, 0, 0, 4], [20, 20, 20, 24]),
        ([45, 10, 13, 13, 20], [45, 45, 48, 48, 55]),
        // Rows lost twice: the carry grows each time.
        ([10, 2, 6, 1, 3], [10, 10, 14, 14, 16]),
        // The database goes back up past the figure (rows came back): the
        // carry stays, so the figure counts them on top (the safe side).
        ([30, 0, 30], [30, 30, 60]),
        ([7, 7, 7], [7, 7, 7]),
      ];
      for (final (totals, figures) in cases) {
        MonthHighWater? k;
        final seen = <int>[];
        for (final t in totals) {
          final c = countMonth(k, t * usd);
          k = c.next;
          seen.add(c.figure ~/ usd);
        }
        expect(seen, figures, reason: '$totals');
      }
    });

    test('the figure never goes down within a month, whatever the database '
        'totals do (every sequence of 0..4 of length 6, and 2,000 random '
        'ones)', () {
      void check(List<int> totals) {
        MonthHighWater? k;
        var last = 0;
        for (final t in totals) {
          final c = countMonth(k, t);
          expect(c.figure, greaterThanOrEqualTo(last), reason: '$totals');
          expect(c.figure, greaterThanOrEqualTo(t), reason: '$totals');
          expect(c.figure, c.next.carry + t, reason: '$totals');
          expect(c.next.high, greaterThanOrEqualTo(c.figure));
          last = c.figure;
          k = c.next;
        }
      }

      void every(List<int> prefix) {
        if (prefix.length == 6) return check(prefix);
        for (var v = 0; v <= 4; v++) {
          every([...prefix, v]);
        }
      }

      every([]);
      final random = Random(159);
      for (var i = 0; i < 2000; i++) {
        check([for (var j = 0; j < 12; j++) random.nextInt(60 * usd)]);
      }
    });

    test('a negative database total counts as zero; stored figures stay '
        'within the believable bound', () {
      expect(countMonth(null, -5).figure, 0);
      final c = countMonth(null, maxBelievableMonthMicros * 3);
      expect(c.next.high, maxBelievableMonthMicros);
      expect(c.figure, maxBelievableMonthMicros * 3);
    });
  });

  group('keptForMonth and countKeptMonth (months counted with the clock '
      'set back)', () {
    // A ledger in a map: counts [month] at [settled] and keeps the result.
    int count(Map<String, MonthHighWater> months, String month, int settled) {
      final c = countKeptMonth(months, month, settled);
      months[month] = c.own;
      return c.figure;
    }

    void restore(
      Map<String, MonthHighWater> months,
      String month, {
      required int before,
      required int after,
    }) => months[month] = restoredMonth(
      months,
      month,
      figureBefore: before,
      settledAfter: after,
    );

    test('is the month\'s own entry when no later month is kept', () {
      expect(keptForMonth({'2027-01': kept(5, 1)}, '2027-01'), kept(5, 1));
      expect(keptForMonth({'2026-12': kept(9, 9)}, '2027-01'), isNull);
    });

    test('takes the largest high and the SUM of the carries from the month '
        'onward: each month\'s lost rows are missing from earlier months '
        'too', () {
      final months = {
        '2026-11': kept(70, 70),
        '2026-12': kept(20, 0),
        '2027-01': kept(45, 45),
        '2027-02': kept(30, 2),
      };
      expect(keptForMonth(months, '2026-12'), kept(45, 47));
      expect(keptForMonth(months, '2027-01'), kept(45, 47));
      expect(keptForMonth(months, '2027-02'), kept(30, 2));
      expect(laterCarry(months, '2026-12'), 47);
      expect(laterCarry(months, '2027-02'), 0);
      // A month with no entry of its own, behind a kept one.
      expect(keptForMonth({'2027-02': kept(30, 2)}, '2027-01'), kept(30, 2));
    });

    test('December \$20 and January \$45, a 31 December backup restored, '
        'the clock set to 15 December: the figure is \$65', () {
      final months = <String, MonthHighWater>{};
      expect(count(months, '2026-12', 20 * usd), 20 * usd);
      expect(count(months, '2027-01', 45 * usd), 45 * usd);
      restore(months, '2027-01', before: 45 * usd, after: 0);
      expect(count(months, '2026-12', 20 * usd), 65 * usd);
    });

    test('with no restore at all, the clock set back counts \$65, not '
        '\$85', () {
      final months = <String, MonthHighWater>{};
      expect(count(months, '2026-12', 20 * usd), 20 * usd);
      expect(count(months, '2027-01', 45 * usd), 45 * usd);
      expect(count(months, '2026-12', 65 * usd), 65 * usd);
    });

    test('two restores in different months, then the clock set back: '
        '\$45', () {
      final months = <String, MonthHighWater>{};
      // December: \$20 spent, a restore leaves \$8.
      expect(count(months, '2026-12', 20 * usd), 20 * usd);
      restore(months, '2026-12', before: 20 * usd, after: 8 * usd);
      expect(count(months, '2026-12', 8 * usd), 20 * usd);
      // January: \$25 spent, a restore leaves \$5 of it.
      expect(count(months, '2027-01', 25 * usd), 25 * usd);
      restore(months, '2027-01', before: 25 * usd, after: 5 * usd);
      expect(count(months, '2027-01', 5 * usd), 25 * usd);
      // Back to December: \$13 in the database from December on.
      expect(count(months, '2026-12', 13 * usd), 45 * usd);
    });

    test('a round trip December, January, December, January, December with '
        'nothing spent or lost does not grow the figure', () {
      final months = <String, MonthHighWater>{};
      count(months, '2026-12', 20 * usd);
      restore(months, '2026-12', before: 20 * usd, after: 8 * usd);
      count(months, '2027-01', 25 * usd);
      restore(months, '2027-01', before: 25 * usd, after: 5 * usd);
      final seen = [
        for (var i = 0; i < 3; i++) ...[
          count(months, '2026-12', 13 * usd),
          count(months, '2027-01', 5 * usd),
        ],
      ];
      expect(seen, [
        for (var i = 0; i < 3; i++) ...[45 * usd, 25 * usd],
      ]);
      // Only December's own part is stored in December.
      expect(months['2026-12']!.carry, 12 * usd);
    });

    test('with a later month kept, the figure still never goes down within '
        'a month (every sequence of 0..4 of length 6)', () {
      void check(List<int> totals) {
        final months = {'2027-02': kept(3, 2)};
        var last = 0;
        for (final t in totals) {
          final c = countKeptMonth(months, '2027-01', t);
          expect(c.figure, greaterThanOrEqualTo(last), reason: '$totals');
          expect(c.figure, greaterThanOrEqualTo(t + 2), reason: '$totals');
          expect(c.own.carry, greaterThanOrEqualTo(0));
          months['2027-01'] = c.own;
          last = c.figure;
        }
      }

      void every(List<int> prefix) {
        if (prefix.length == 6) return check(prefix);
        for (var v = 0; v <= 4; v++) {
          every([...prefix, v]);
        }
      }

      every([]);
    });
  });

  group('afterRestore', () {
    test('right after a restore the figure is what it was just before', () {
      // Older backup restored (\$10 of \$45): the carry makes up the rest.
      expect(
        afterRestore(figureBefore: 45 * usd, settledAfter: 10 * usd),
        kept(45 * usd, 35 * usd),
      );
      // The newer one restored again: its rows are back, no carry needed,
      // so they are not counted twice.
      final back = afterRestore(figureBefore: 45 * usd, settledAfter: 45 * usd);
      expect(back, kept(45 * usd, 0));
      expect(countMonth(back, 45 * usd).figure, 45 * usd);
    });

    test('a backup holding more than the figure counts all of it', () {
      expect(
        afterRestore(figureBefore: 5 * usd, settledAfter: 8 * usd),
        kept(8 * usd, 0),
      );
    });

    test('stays within the believable bound', () {
      expect(
        afterRestore(
          figureBefore: maxBelievableMonthMicros * 2,
          settledAfter: 0,
        ),
        kept(maxBelievableMonthMicros, maxBelievableMonthMicros),
      );
      expect(afterRestore(figureBefore: -3, settledAfter: -1), kept(0, 0));
    });
  });

  group('readSpendFile', () {
    test('reads every month it holds, with its carry', () {
      final read = readSpendFile(
        file({
          '2027-01': {'high': 4200000, 'carry': 100},
          '2026-12': {'high': 9, 'carry': 0},
        }),
      );
      expect(read.months, {
        '2027-01': kept(4200000, 100),
        '2026-12': kept(9, 0),
      });
      expect(read.outdated, isFalse);
    });

    test('a version-1 file is read as the highest figure with no carry, and '
        'marked for rewriting', () {
      final read = readSpendFile(
        file({'2027-01': 4200000, '2026-12': 9, '2026-11': -1}, version: 1),
      );
      expect(read.months, {'2027-01': kept(4200000, 0), '2026-12': kept(9, 0)});
      expect(read.outdated, isTrue);
    });

    test('a missing, empty or damaged file is zero, never an error', () {
      for (final text in [null, '', '   ', 'not json', '[1, 2]', '{"ver']) {
        expect(readSpendFile(text).months, isEmpty, reason: '$text');
      }
    });

    test('another format version, or no months, counts as zero', () {
      expect(readSpendFile(file({'2027-01': 5}, version: 9)).months, isEmpty);
      expect(readSpendFile(file({'2027-01': 5}, version: '2')).months, isEmpty);
      expect(readSpendFile(file(null)).months, isEmpty);
      expect(readSpendFile(file(['2027-01', 5])).months, isEmpty);
    });

    test('a bad high or carry is left out for that field alone; a month with '
        'neither is left out', () {
      expect(
        readSpendFile(
          file({
            '2027-01': {'high': -1, 'carry': 300},
            '2026-12': {'high': 700, 'carry': maxBelievableMonthMicros + 1},
            '2026-11': {'high': 1.5, 'carry': '2'},
            '2026-10': 700,
            '2026-09': null,
            '2026-08': {'high': maxBelievableMonthMicros, 'carry': 0},
          }),
        ).months,
        {
          '2027-01': kept(0, 300),
          '2026-12': kept(700, 0),
          '2026-08': kept(maxBelievableMonthMicros, 0),
        },
      );
    });

    test('a key that is not a month is left out', () {
      final entry = {'high': 1, 'carry': 0};
      expect(
        readSpendFile(
          file({
            '2027-13': entry,
            '2027-00': entry,
            '27-01': entry,
            '2027-1': entry,
            'january': entry,
            '2027-02': entry,
          }),
        ).months.keys,
        ['2027-02'],
      );
    });
  });

  group('keepMonth', () {
    test('sets the month and keeps the three newest months', () {
      expect(
        keepMonth(
          {'2026-10': kept(1, 0), '2026-11': kept(2, 0), '2026-12': kept(3, 0)},
          '2027-01',
          kept(4, 1),
        ),
        {'2026-11': kept(2, 0), '2026-12': kept(3, 0), '2027-01': kept(4, 1)},
      );
    });

    test('a clock that jumps two months ahead and back keeps this month', () {
      var months = keepMonth({}, '2027-01', kept(45, 0));
      months = keepMonth(months, '2027-03', kept(2, 0));
      months = keepMonth(months, '2027-01', kept(46, 0));
      expect(months['2027-01'], kept(46, 0));
      expect(months['2027-03'], kept(2, 0));
    });

    test('the month being kept is never pruned, even behind three later '
        'ones', () {
      final months = keepMonth(
        {'2027-02': kept(1, 0), '2027-03': kept(1, 0), '2027-04': kept(1, 0)},
        '2027-01',
        kept(9, 0),
      );
      expect(months['2027-01'], kept(9, 0));
    });

    test('does not change the map it was given', () {
      final months = {'2027-01': kept(1, 0)};
      keepMonth(months, '2027-01', kept(5, 0));
      expect(months, {'2027-01': kept(1, 0)});
    });
  });

  test('writeSpendFile holds only the version and whole numbers, and reads '
      'back the same', () {
    final months = {'2027-01': kept(4200000, 200), '2026-12': kept(9, 0)};
    final text = writeSpendFile(months);
    expect(jsonDecode(text), {
      'version': spendFileVersion,
      'months': {
        '2026-12': {'high': 9, 'carry': 0},
        '2027-01': {'high': 4200000, 'carry': 200},
      },
    });
    expect(spendFileVersion, 2);
    expect(readSpendFile(text).months, months);
  });
}
