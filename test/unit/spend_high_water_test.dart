import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/spend_high_water.dart';

void main() {
  String file(Object? months, {Object? version = spendFileVersion}) =>
      jsonEncode({'version': version, 'months': months});

  group('spendMonthKey', () {
    test('is the year and the month, padded', () {
      expect(spendMonthKey(DateTime(2027, 1)), '2027-01');
      expect(spendMonthKey(DateTime(2026, 12, 31, 23, 59)), '2026-12');
      expect(spendMonthKey(DateTime(987, 3)), '0987-03');
    });

    test('the month before January is December of the year before', () {
      expect(previousMonthKey('2027-01'), '2026-12');
      expect(previousMonthKey('2027-03'), '2027-02');
    });
  });

  group('readSpendFile', () {
    test('reads every month it holds', () {
      expect(readSpendFile(file({'2027-01': 4200000, '2026-12': 9})), {
        '2027-01': 4200000,
        '2026-12': 9,
      });
    });

    test('a missing, empty or damaged file is zero, never an error', () {
      for (final text in [null, '', '   ', 'not json', '[1, 2]', '{"ver']) {
        expect(readSpendFile(text), isEmpty, reason: '$text');
      }
    });

    test('another format version, or no months, counts as zero', () {
      expect(readSpendFile(file({'2027-01': 5}, version: 2)), isEmpty);
      expect(readSpendFile(file({'2027-01': 5}, version: '1')), isEmpty);
      expect(readSpendFile(file(null)), isEmpty);
      expect(readSpendFile(file(['2027-01', 5])), isEmpty);
    });

    test('a negative, absurd or non-whole figure is left out, the rest '
        'kept', () {
      expect(
        readSpendFile(
          file({
            '2027-01': -1,
            '2026-12': maxBelievableMonthMicros + 1,
            '2026-11': 1.5,
            '2026-10': '700',
            '2026-09': null,
            '2026-08': 300,
          }),
        ),
        {'2026-08': 300},
      );
      expect(readSpendFile(file({'2027-01': maxBelievableMonthMicros})), {
        '2027-01': maxBelievableMonthMicros,
      });
    });

    test('a key that is not a month is left out', () {
      expect(
        readSpendFile(
          file({
            '2027-13': 1,
            '2027-00': 2,
            '27-01': 3,
            '2027-1': 4,
            'january': 5,
            '2027-02': 6,
          }),
        ),
        {'2027-02': 6},
      );
    });
  });

  group('raiseSpend', () {
    test('keeps the higher figure: it never goes down', () {
      final once = raiseSpend({}, '2027-01', 5000000);
      expect(once, {'2027-01': 5000000});
      expect(raiseSpend(once, '2027-01', 3000000), {'2027-01': 5000000});
      expect(raiseSpend(once, '2027-01', 7000000), {'2027-01': 7000000});
    });

    test('keeps this month and the one before; older months go', () {
      expect(
        raiseSpend(
          {'2026-10': 1, '2026-11': 2, '2026-12': 3, '2027-01': 4},
          '2027-01',
          4,
        ),
        {'2026-12': 3, '2027-01': 4},
      );
    });

    test('keeps a later month (the clock was ahead) without using it', () {
      final months = raiseSpend({'2027-02': 9000000}, '2027-01', 100);
      expect(months, {'2027-01': 100, '2027-02': 9000000});
      expect(highWaterFor(months, '2027-01'), 100);
    });

    test('a negative figure is stored as zero, an absurd one at the most '
        'believable', () {
      expect(raiseSpend({}, '2027-01', -5), {'2027-01': 0});
      expect(raiseSpend({}, '2027-01', maxBelievableMonthMicros * 3), {
        '2027-01': maxBelievableMonthMicros,
      });
    });

    test('does not change the map it was given', () {
      final months = {'2027-01': 1};
      raiseSpend(months, '2027-01', 5);
      expect(months, {'2027-01': 1});
    });
  });

  group('highWaterFor', () {
    test('is the month the clock shows, or zero', () {
      final months = {'2026-12': 7, '2027-02': 9};
      expect(highWaterFor(months, '2026-12'), 7);
      expect(highWaterFor(months, '2027-01'), 0);
    });
  });

  test('writeSpendFile holds only the version and whole numbers, and reads '
      'back the same', () {
    final months = {'2027-01': 4200000, '2026-12': 9};
    final text = writeSpendFile(months);
    expect(jsonDecode(text), {
      'version': spendFileVersion,
      'months': {'2026-12': 9, '2027-01': 4200000},
    });
    expect(readSpendFile(text), months);
  });
}
