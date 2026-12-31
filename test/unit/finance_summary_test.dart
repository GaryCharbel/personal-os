import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/money.dart';
import 'package:personal_os/core/widgets/charts.dart' show niceAxisMax;
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/features/finance/application/finance_summary.dart';

const work = LifeEnvironment.work;
const personal = LifeEnvironment.personal;
const both = [work, personal];
const expense = MoneyDirection.expense;
const income = MoneyDirection.income;

MonthTotal m(
  String month,
  int totalMinor, {
  MoneyDirection direction = expense,
  String currency = 'USD',
  LifeEnvironment env = personal,
}) => (
  environment: env,
  direction: direction,
  currency: currency,
  month: month,
  totalMinor: totalMinor,
);

CategoryTotal c(
  String? category,
  int totalMinor, {
  MoneyDirection direction = expense,
  String currency = 'USD',
  LifeEnvironment env = personal,
  int count = 1,
}) => (
  environment: env,
  direction: direction,
  currency: currency,
  category: category,
  totalMinor: totalMinor,
  count: count,
);

void main() {
  group('monthsRange', () {
    test('from the first month’s first day up to the month after the last', () {
      expect(monthsRange(DateTime(2026, 1, 20), 6), (
        from: '2026-01-01',
        to: '2026-07-01',
      ));
    });

    test('across a year end', () {
      expect(monthsRange(DateTime(2025, 11), 3), (
        from: '2025-11-01',
        to: '2026-02-01',
      ));
    });

    test('lastMonths ends with the month of today', () {
      expect(lastMonths(DateTime(2026, 2, 14, 23, 30), 6), DateTime(2025, 9));
    });
  });

  group('monthlyTrend', () {
    test('every month of the range is there, empty months as zero', () {
      final trend = monthlyTrend(
        [m('2026-01', 1000), m('2026-03', 300, direction: income)],
        fromMonth: DateTime(2026),
        months: 4,
        first: 'USD',
        sides: const [personal],
      );
      final usd = trend.single;
      expect(usd.environment, personal);
      expect(usd.currency, 'USD');
      expect(usd.months, [
        (month: DateTime(2026), income: 0, expenses: 1000, net: -1000),
        (month: DateTime(2026, 2), income: 0, expenses: 0, net: 0),
        (month: DateTime(2026, 3), income: 300, expenses: 0, net: 300),
        (month: DateTime(2026, 4), income: 0, expenses: 0, net: 0),
      ]);
    });

    test('across a year end and a change of clocks, one entry per month', () {
      // March and October hold the daylight-saving changes in many zones.
      final trend = monthlyTrend(
        [m('2025-12', 5), m('2026-01', 7), m('2026-03', 9)],
        fromMonth: DateTime(2025, 10),
        months: 7,
        first: 'USD',
        sides: const [personal],
      );
      expect(
        [for (final f in trend.single.months) monthKey(f.month)],
        [
          '2025-10',
          '2025-11',
          '2025-12',
          '2026-01',
          '2026-02',
          '2026-03',
          '2026-04',
        ],
      );
      expect(
        [for (final f in trend.single.months) f.expenses],
        [0, 0, 5, 7, 0, 9, 0],
      );
    });

    test('months outside the range are left out', () {
      final trend = monthlyTrend(
        [m('2025-12', 5), m('2026-01', 7), m('2026-03', 9)],
        fromMonth: DateTime(2026),
        months: 2,
        first: 'USD',
        sides: const [personal],
      );
      expect([for (final f in trend.single.months) f.expenses], [7, 0]);
    });

    test('per currency and per side: never added together, never '
        'converted', () {
      final trend = monthlyTrend(
        [
          m('2026-01', 1000, env: work),
          m('2026-01', 400, env: personal),
          m('2026-01', 1500, currency: 'JPY', env: personal),
          m('2026-01', 1250, currency: 'KWD', env: personal),
        ],
        fromMonth: DateTime(2026),
        months: 1,
        first: 'USD',
        sides: both,
      );
      expect(
        [
          for (final t in trend)
            (t.environment, t.currency, t.months.single.expenses),
        ],
        [
          (work, 'USD', 1000),
          (personal, 'USD', 400),
          (personal, 'JPY', 1500),
          (personal, 'KWD', 1250),
        ],
      );
    });

    test('the default currency leads; a side with nothing shows zeros in '
        'it', () {
      final trend = monthlyTrend(
        [m('2026-01', 5, currency: 'EUR'), m('2026-01', 6, currency: 'USD')],
        fromMonth: DateTime(2026),
        months: 2,
        first: 'USD',
        sides: both,
      );
      expect(
        [for (final t in trend) (t.environment, t.currency)],
        [(work, 'USD'), (personal, 'USD'), (personal, 'EUR')],
      );
      expect(trend.first.months, [
        (month: DateTime(2026), income: 0, expenses: 0, net: 0),
        (month: DateTime(2026, 2), income: 0, expenses: 0, net: 0),
      ]);
    });

    test('large figures stay exact', () {
      final trend = monthlyTrend(
        [m('2026-01', 3 * maxMinor, direction: income), m('2026-01', maxMinor)],
        fromMonth: DateTime(2026),
        months: 1,
        first: 'USD',
        sides: const [personal],
      );
      expect(trend.single.months.single.net, 2 * maxMinor);
    });
  });

  group('topCategories', () {
    test('nothing spent: nothing to show', () {
      expect(
        topCategories(
          [c('Salary', 5000, direction: income)],
          first: 'USD',
          sides: both,
        ),
        isEmpty,
      );
    });

    test('a single entry is the whole of it', () {
      final top = topCategories(
        [c('Rent', 120000)],
        first: 'USD',
        sides: both,
      ).single;
      expect(top.environment, personal);
      expect(top.currency, 'USD');
      expect(top.totalMinor, 120000);
      expect(top.items, [
        (
          kind: CategoryKind.named,
          category: 'Rent',
          totalMinor: 120000,
          basisPoints: 10000,
          folded: 0,
        ),
      ]);
    });

    test('largest first, shares in basis points that add up to 100%', () {
      // Thirds: 3333 + 3333 + 3333 = 9999, so one point goes to the row
      // with the largest remainder; on a tie the row shown first.
      final top = topCategories(
        [c('B', 100), c('A', 100), c('C', 100)],
        first: 'USD',
        sides: const [personal],
      ).single;
      expect(
        [for (final i in top.items) (i.category, i.basisPoints)],
        [('A', 3334), ('B', 3333), ('C', 3333)],
      );
    });

    test('shares add up to 100% for awkward figures', () {
      final amounts = [7, 13, 29, 31, 101, 997, 1, 1, 3];
      final top = topCategories(
        [for (var i = 0; i < amounts.length; i++) c('Cat $i', amounts[i])],
        first: 'USD',
        sides: const [personal],
        limit: 20,
      ).single;
      expect(top.items.fold(0, (s, i) => s + i.basisPoints), 10000);
      // Largest remainder: no share is more than one point from exact.
      for (final i in top.items) {
        final exact = i.totalMinor * 10000 / top.totalMinor;
        expect((i.basisPoints - exact).abs(), lessThan(1));
      }
    });

    test('past the limit the rest is folded into Other, shown last', () {
      final top = topCategories(
        [
          c('Rent', 5000),
          c('Food', 3000),
          c('Fuel', 1000),
          c('Books', 600),
          c('Gifts', 400),
        ],
        first: 'USD',
        sides: const [personal],
        limit: 3,
      ).single;
      expect(
        [
          for (final i in top.items)
            (i.kind, i.category, i.totalMinor, i.basisPoints, i.folded),
        ],
        [
          (CategoryKind.named, 'Rent', 5000, 5000, 0),
          (CategoryKind.named, 'Food', 3000, 3000, 0),
          (CategoryKind.other, null, 2000, 2000, 3),
        ],
      );
    });

    test('up to the limit, nothing is folded', () {
      final top = topCategories(
        [c('Rent', 5000), c('Food', 3000), c('Fuel', 1000)],
        first: 'USD',
        sides: const [personal],
        limit: 3,
      ).single;
      expect(top.items.map((i) => i.kind), everyElement(CategoryKind.named));
      expect(top.items, hasLength(3));
    });

    test('uncategorised is its own row, after a named row of the same '
        'size', () {
      final top = topCategories(
        [c(null, 500), c('Zoo', 500), c('Rent', 900)],
        first: 'USD',
        sides: const [personal],
      ).single;
      expect(
        [for (final i in top.items) (i.kind, i.category)],
        [
          (CategoryKind.named, 'Rent'),
          (CategoryKind.named, 'Zoo'),
          (CategoryKind.uncategorised, null),
        ],
      );
    });

    test('ties keep one order whatever order they come in', () {
      final input = [c('beta', 10), c('Alpha', 10), c('alpha', 10)];
      String order(List<CategoryTotal> totals) => topCategories(
        totals,
        first: 'USD',
        sides: const [personal],
      ).single.items.map((i) => i.category).join(',');
      final once = order(input);
      expect(once, 'Alpha,alpha,beta');
      expect(order(input.reversed.toList()), once);
      expect(order([input[1], input[2], input[0]]), once);
    });

    test('a share is of that currency’s expenses on that side only', () {
      final top = topCategories(
        [
          c('Rent', 1000, env: work),
          c('Rent', 3000, env: personal),
          c('Food', 1000, env: personal),
          c('Food', 9000, currency: 'EUR', env: personal),
          c('Salary', 99999, direction: income, env: personal),
        ],
        first: 'USD',
        sides: both,
      );
      expect(
        [
          for (final t in top)
            (
              t.environment,
              t.currency,
              t.totalMinor,
              [
                for (final i in t.items) '${i.category} ${i.basisPoints}',
              ].join(', '),
            ),
        ],
        [
          (work, 'USD', 1000, 'Rent 10000'),
          (personal, 'USD', 4000, 'Rent 7500, Food 2500'),
          (personal, 'EUR', 9000, 'Food 10000'),
        ],
      );
    });

    test('a category with nothing spent (old zero or negative rows) is left '
        'out', () {
      final top = topCategories(
        [c('Rent', 3000), c('Refund', -500), c('Zero', 0)],
        first: 'USD',
        sides: const [personal],
      ).single;
      expect(top.totalMinor, 3000);
      expect(top.items.map((i) => i.category), ['Rent']);
    });

    test('shares of very large sums are worked out without overflow', () {
      final top = topCategories(
        [c('A', 2 * maxMinor), c('B', maxMinor)],
        first: 'USD',
        sides: const [personal],
      ).single;
      expect(top.totalMinor, 3 * maxMinor);
      expect([for (final i in top.items) i.basisPoints], [6667, 3333]);
    });
  });

  group('summaryWindow', () {
    test('six months by default end with the month of the day given', () {
      expect(SummaryPeriod.values.map((p) => p.months), [3, 6, 12]);
      final w = summaryWindow(DateTime(2026, 3, 15), SummaryPeriod.six);
      expect(w.fromMonth, DateTime(2025, 10));
      expect(w.months, 6);
      expect(w.range, (from: '2025-10-01', to: '2026-04-01'));
    });

    test('across a year end, on the last and the first day of a month', () {
      expect(summaryWindow(DateTime(2026, 12, 31), SummaryPeriod.three).range, (
        from: '2026-10-01',
        to: '2027-01-01',
      ));
      expect(summaryWindow(DateTime(2027, 1, 1), SummaryPeriod.three).range, (
        from: '2026-11-01',
        to: '2027-02-01',
      ));
      final year = summaryWindow(DateTime(2027, 1, 31), SummaryPeriod.twelve);
      expect(year.fromMonth, DateTime(2026, 2));
      expect(year.range, (from: '2026-02-01', to: '2027-02-01'));
    });

    test('a time of day on the day given changes nothing', () {
      expect(
        summaryWindow(DateTime(2026, 3, 31, 23, 59), SummaryPeriod.six).range,
        summaryWindow(DateTime(2026, 3, 1), SummaryPeriod.six).range,
      );
    });
  });

  group('mergeCategorySpellings', () {
    test('spellings that differ only in capitals become one, added up', () {
      final merged = mergeCategorySpellings([
        c('Food', 3000, count: 3),
        c('food', 500, count: 1),
        c('FOOD', 200, count: 1),
        c('Rent', 9000),
      ]);
      expect(merged, [
        (
          environment: personal,
          direction: expense,
          currency: 'USD',
          category: 'Food',
          totalMinor: 3700,
          count: 5,
        ),
        c('Rent', 9000),
      ]);
    });

    test('the spelling used most names it, whatever comes first', () {
      final merged = mergeCategorySpellings([
        c('Food', 3000, count: 1),
        c('food', 500, count: 4),
      ]);
      expect(merged.single.category, 'food');
      expect(merged.single.totalMinor, 3500);
    });

    test(
      'on a tie in uses, the spelling that sorts first (capitals first)',
      () {
        for (final order in [
          [c('food', 100, count: 2), c('Food', 100, count: 2)],
          [c('Food', 100, count: 2), c('food', 100, count: 2)],
        ]) {
          expect(mergeCategorySpellings(order).single.category, 'Food');
        }
      },
    );

    test('accented capitals merge too (matched in Dart, not SQL)', () {
      final merged = mergeCategorySpellings([
        c('Épicerie', 100, count: 2),
        c('épicerie', 50),
      ]);
      expect(merged.single.category, 'Épicerie');
      expect(merged.single.totalMinor, 150);
    });

    test('never across sides, currencies or directions; no category stays '
        'its own', () {
      final merged = mergeCategorySpellings([
        c('Food', 100),
        c('food', 100, env: work),
        c('FOOD', 100, currency: 'EUR'),
        c('food', 100, direction: income),
        c(null, 40),
        c(null, 60, env: work),
      ]);
      expect(merged.length, 6);
      expect(merged.map((t) => t.totalMinor), [100, 100, 100, 100, 40, 60]);
    });

    test('two spellings past the largest total: an error, not a wrong '
        'figure', () {
      const big = (1 << 62) + 1;
      expect(
        () => mergeCategorySpellings([c('Food', big), c('food', big)]),
        throwsA(isA<TotalTooLarge>()),
      );
    });
  });

  group('periodSummary', () {
    final window = summaryWindow(DateTime(2026, 3, 15), SummaryPeriod.three);

    MoneyTotal t(
      int totalMinor, {
      MoneyDirection direction = expense,
      String currency = 'USD',
      LifeEnvironment env = personal,
    }) => (
      environment: env,
      direction: direction,
      currency: currency,
      totalMinor: totalMinor,
    );

    test('per side and currency, never added together; default currency '
        'first', () {
      final sides = periodSummary(
        totals: [
          t(500000, direction: income, env: work),
          t(20000, env: work),
          t(9000, currency: 'EUR', env: work),
          t(300000, direction: income),
          t(120000),
        ],
        monthTotals: [
          m('2026-01', 500000, direction: income, env: work),
          m('2026-03', 20000, env: work),
          m('2026-02', 9000, currency: 'EUR', env: work),
          m('2026-03', 300000, direction: income),
          m('2026-03', 120000),
        ],
        categoryTotals: [
          c('Software', 20000, env: work),
          c('Travel', 9000, currency: 'EUR', env: work),
          c('Food', 100000, count: 3),
          c('food', 20000, count: 1),
        ],
        window: window,
        first: 'USD',
        sides: both,
      );
      expect(sides.map((s) => s.environment), [work, personal]);
      expect(sides.every((s) => s.hasEntries), isTrue);
      final w = sides.first.currencies;
      expect(w.map((b) => b.figures.currency), ['USD', 'EUR']);
      expect(w.first.figures.income, 500000);
      expect(w.first.figures.expenses, 20000);
      expect(w.first.figures.net, 480000);
      expect(w.first.months.map((f) => f.month), [
        DateTime(2026, 1),
        DateTime(2026, 2),
        DateTime(2026, 3),
      ]);
      expect(w.first.months.map((f) => f.income), [500000, 0, 0]);
      expect(w[1].figures.expenses, 9000);
      expect(w[1].months.map((f) => f.expenses), [0, 9000, 0]);
      expect(w[1].categories!.items.single.category, 'Travel');
      final p = sides.last.currencies.single;
      expect(p.figures.net, 180000);
      // "Food" and "food" are one category, under the spelling used most.
      expect(p.categories!.items.single.category, 'Food');
      expect(p.categories!.items.single.totalMinor, 120000);
      expect(p.categories!.items.single.basisPoints, 10000);
    });

    test('a side with nothing in the period says so, with zeros in the '
        'default currency and no categories', () {
      final sides = periodSummary(
        totals: [t(1000, env: work)],
        monthTotals: [m('2026-02', 1000, env: work)],
        categoryTotals: [c('Software', 1000, env: work)],
        window: window,
        first: 'EUR',
        sides: both,
      );
      expect(sides.first.hasEntries, isTrue);
      expect(sides.last.hasEntries, isFalse);
      final empty = sides.last.currencies.single;
      expect(empty.figures.currency, 'EUR');
      expect(empty.figures.net, 0);
      expect(empty.months.length, 3);
      expect(empty.categories, isNull);
    });

    test('only the side viewed', () {
      final sides = periodSummary(
        totals: [
          t(1000, env: work),
          t(2000),
        ],
        monthTotals: [
          m('2026-02', 1000, env: work),
          m('2026-02', 2000),
        ],
        categoryTotals: [
          c('A', 1000, env: work),
          c('B', 2000),
        ],
        window: window,
        first: 'USD',
        sides: const [work],
      );
      expect(sides.single.environment, work);
      expect(sides.single.currencies.single.figures.expenses, 1000);
    });

    test('income only: no categories (nothing was spent)', () {
      final sides = periodSummary(
        totals: [t(1000, direction: income)],
        monthTotals: [m('2026-03', 1000, direction: income)],
        categoryTotals: [c('Salary', 1000, direction: income)],
        window: window,
        first: 'USD',
        sides: const [personal],
      );
      expect(sides.single.currencies.single.categories, isNull);
    });
  });

  group('words and figures', () {
    test('shares as exact percentages', () {
      expect(shareText(10000), '100%');
      expect(shareText(4250), '42.5%');
      expect(shareText(3333), '33.33%');
      expect(shareText(5), '0.05%');
      expect(shareText(0), '0%');
    });

    test('compact axis figures in whole units of the currency', () {
      expect(compactAmount(0, 'USD'), '0');
      expect(compactAmount(95000, 'USD'), '950');
      expect(compactAmount(150000, 'USD'), '1.5k');
      expect(compactAmount(1200000, 'JPY'), '1.2M');
      expect(compactAmount(2000000, 'USD'), '20k');
      expect(compactAmount(1500000000000, 'USD'), '15B');
      expect(compactAmount(1000000, 'KWD'), '1k');
      expect(compactAmount(-150000, 'USD'), '-1.5k');
    });

    test('below 1,000 units a figure that is not whole keeps the '
        'currency\'s decimals', () {
      expect(compactAmount(150, 'USD'), '1.50');
      expect(compactAmount(1500, 'KWD'), '1.500');
      expect(compactAmount(50, 'USD'), '0.50');
      expect(compactAmount(-150, 'USD'), '-1.50');
      for (final code in ['USD', 'KWD', 'JPY']) {
        expect(compactAmount(0, code), '0', reason: code);
      }
      expect(compactAmount(99999, 'USD'), '999.99');
      expect(compactAmount(999999, 'KWD'), '999.999');
      expect(compactAmount(999, 'JPY'), '999');
      // Whole figures stay whole.
      expect(compactAmount(100, 'USD'), '1');
      expect(compactAmount(250000, 'KWD'), '250');
    });

    test('1,000 units and up are short, in each currency', () {
      expect(compactAmount(100000, 'USD'), '1k');
      expect(compactAmount(1000000, 'KWD'), '1k');
      expect(compactAmount(1000, 'JPY'), '1k');
      expect(compactAmount(150000, 'USD'), '1.5k');
      expect(compactAmount(1500000, 'KWD'), '1.5k');
      expect(compactAmount(1500, 'JPY'), '1.5k');
      // Cut, never rounded up past the figure.
      expect(compactAmount(199999, 'USD'), '1.9k');
    });

    test('every scale top the chart can pick reads back exactly', () {
      /// [label] of [code] back in minor units.
      int readBack(String label, String code) {
        const sizes = {
          'k': 1000,
          'M': 1000000,
          'B': 1000000000,
          'T': 1000000000000,
        };
        final suffix = label.substring(label.length - 1);
        final size = sizes[suffix];
        if (size == null) return parseAmount(label, code)!;
        final units = label.substring(0, label.length - 1);
        final parts = units.split('.');
        final tenths =
            int.parse(parts[0]) * 10 +
            (parts.length == 2 ? int.parse(parts[1]) : 0);
        expect(parts.length < 2 || parts[1].length == 1, isTrue);
        var unit = 1;
        for (var i = 0; i < currencyDecimals(code); i++) {
          unit *= 10;
        }
        return tenths * size ~/ 10 * unit;
      }

      for (final code in ['USD', 'KWD', 'JPY']) {
        for (var top = 1; top < 100000000000000; top = top * 3 + 1) {
          final scale = niceAxisMax(top);
          expect(
            readBack(compactAmount(scale, code), code),
            scale,
            reason: '$scale $code reads ${compactAmount(scale, code)}',
          );
        }
      }
    });

    test('the trend as a screen reader hears it: every month and figure', () {
      final text = trendDescription(personal, 'USD', [
        (
          month: DateTime(2026, 12),
          income: 150000,
          expenses: 20000,
          net: 130000,
        ),
        (month: DateTime(2027, 1), income: 0, expenses: 5050, net: -5050),
      ]);
      expect(
        text,
        'Personal, USD, month by month: '
        'December 2026: income 1,500.00 USD, expenses 200.00 USD, '
        'net 1,300.00 USD. '
        'January 2027: income 0.00 USD, expenses 50.50 USD, net -50.50 USD.',
      );
    });

    test('a sum too large to add up says what can be done', () {
      for (final e in [
        const TotalTooLarge(),
        Exception('SqliteException(1): integer overflow'),
      ]) {
        expect(isTotalTooLarge(e), isTrue);
        final twelve = summaryErrorText(e, period: SummaryPeriod.twelve);
        expect(twelve, contains('too large to add up'));
        expect(twelve, contains('shorter period (1 or 2)'));
        expect(twelve, contains('Month view'));
        expect(twelve, contains('far too many digits'));
        final six = summaryErrorText(e, period: SummaryPeriod.six);
        expect(six, contains('3 months (1)'));
        expect(six, isNot(contains('or 2')));
        // Nothing shorter than 3 months to offer.
        final three = summaryErrorText(e, period: SummaryPeriod.three);
        expect(three, contains('too large to add up'));
        expect(three, contains('Month view'));
        expect(three, isNot(contains('shorter')));
        expect(three, isNot(contains('months (')));
      }
      final locked = StateError('the database file is locked');
      expect(isTotalTooLarge(locked), isFalse);
      expect(
        summaryErrorText(locked, period: SummaryPeriod.three),
        contains('locked'),
      );
    });
  });
}
