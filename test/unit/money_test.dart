import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/money.dart';

void main() {
  group('parseMinor', () {
    test('whole amounts, one or two decimals, thousands, a leading point', () {
      expect(parseMinor('12'), 1200);
      expect(parseMinor('12.5'), 1250);
      expect(parseMinor('12.05'), 1205);
      expect(parseMinor('1,234.56'), 123456);
      expect(parseMinor('1,234,567'), 123456700);
      expect(parseMinor('.5'), 50);
      expect(parseMinor('0.01'), 1);
      expect(parseMinor('12.'), 1200);
      expect(parseMinor('  40  '), 4000);
      expect(parseMinor('0'), 0);
    });

    test('exact for amounts a double would round', () {
      expect(parseMinor('0.29'), 29);
      expect(parseMinor('1.15'), 115);
      expect(parseMinor('4.35'), 435);
      expect(parseMinor('19,999,999.99'), 1999999999);
    });

    test('rejects three decimals, letters, negatives, empty, bad grouping', () {
      for (final bad in [
        '',
        '   ',
        '12.345',
        '12a',
        'abc',
        '-5',
        '+5',
        '1 000',
        '1,23',
        '12,3456',
        ',123',
        '1.2.3',
        '.',
        '1e5',
        '١٢',
      ]) {
        expect(parseMinor(bad), isNull, reason: bad);
      }
    });

    test('rejects amounts too big to keep', () {
      expect(parseMinor('9,999,999,999,999.99'), 999999999999999);
      expect(parseMinor('10,000,000,000,000'), isNull);
      expect(parseMinor('99999999999999999999999'), isNull);
    });

    test('zero-decimal currencies take whole amounts only', () {
      expect(parseMinor('1,500', decimals: 0), 1500);
      expect(parseMinor('1500.', decimals: 0), 1500);
      expect(parseMinor('15.5', decimals: 0), isNull);
    });

    test('three-decimal currencies take three', () {
      expect(parseMinor('1.234', decimals: 3), 1234);
      expect(parseMinor('1.5', decimals: 3), 1500);
      expect(parseMinor('1.2345', decimals: 3), isNull);
      // "1,500" could mean one and a half here: not read as either.
      expect(parseMinor('1,500', decimals: 3), isNull);
      expect(parseMinor('1,500.5', decimals: 3), 1500500);
    });
  });

  group('formatMinor', () {
    test('thousands, two decimals and the code after the figure', () {
      expect(formatMinor(0, 'USD'), '0.00 USD');
      expect(formatMinor(5, 'USD'), '0.05 USD');
      expect(formatMinor(1250, 'EUR'), '12.50 EUR');
      expect(formatMinor(123456789, 'USD'), '1,234,567.89 USD');
    });

    test('a negative sign for a net below zero', () {
      expect(formatMinor(-1250, 'USD'), '-12.50 USD');
      expect(formatMinor(-123456789, 'USD'), '-1,234,567.89 USD');
    });

    test('zero and three decimals', () {
      expect(formatMinor(1500000, 'JPY', decimals: 0), '1,500,000 JPY');
      expect(formatMinor(1234, 'KWD', decimals: 3), '1.234 KWD');
    });
  });

  group('currencies', () {
    test('how many decimals a currency has', () {
      expect(currencyDecimals('USD'), 2);
      expect(currencyDecimals('JPY'), 0);
      expect(currencyDecimals('krw'), 0);
      expect(currencyDecimals('KWD'), 3);
      expect(currencyDecimals('XYZ'), 2);
    });

    test('a code is three letters, kept in capitals', () {
      expect(normalizeCurrency(' eur '), 'EUR');
      expect(normalizeCurrency('US'), isNull);
      expect(normalizeCurrency('USDT'), isNull);
      expect(normalizeCurrency('U5D'), isNull);
      expect(normalizeCurrency(''), isNull);
    });

    test('amounts in a currency use its decimals', () {
      expect(parseAmount('1,500', 'JPY'), 1500);
      expect(parseAmount('15.5', 'JPY'), isNull);
      expect(formatAmount(1500, 'JPY'), '1,500 JPY');
      expect(formatAmount(1500, 'USD'), '15.00 USD');
    });
  });
}
