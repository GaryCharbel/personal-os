import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/money.dart';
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
}) => (
  environment: env,
  direction: direction,
  currency: currency,
  category: category,
  totalMinor: totalMinor,
  count: 1,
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
}
