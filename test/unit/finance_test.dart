import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/features/finance/application/finance.dart';

MoneyTransaction tx(
  String id,
  String day, {
  int amount = 100,
  MoneyDirection direction = MoneyDirection.expense,
  DateTime? createdAt,
}) => MoneyTransaction(
  id: id,
  createdAt: createdAt ?? DateTime(2026, 3, 1),
  updatedAt: DateTime(2026, 3, 1),
  environment: LifeEnvironment.personal,
  direction: direction,
  amountMinor: amount,
  currency: 'USD',
  category: 'General',
  description: '',
  day: day,
);

void main() {
  group('monthRange', () {
    test('the first day up to the next month’s first day', () {
      expect(monthRange(DateTime(2026, 3, 15)), (
        from: '2026-03-01',
        to: '2026-04-01',
      ));
      expect(monthRange(DateTime(2026, 3, 1)), (
        from: '2026-03-01',
        to: '2026-04-01',
      ));
      expect(monthRange(DateTime(2026, 3, 31, 23, 59)), (
        from: '2026-03-01',
        to: '2026-04-01',
      ));
    });

    test('December runs into January', () {
      expect(monthRange(DateTime(2026, 12, 22)), (
        from: '2026-12-01',
        to: '2027-01-01',
      ));
    });

    test('February in a leap year and not', () {
      expect(monthRange(DateTime(2028, 2, 29)).to, '2028-03-01');
      expect(monthRange(DateTime(2027, 2, 10)).to, '2027-03-01');
    });

    test('moving by months crosses years both ways', () {
      expect(addMonths(DateTime(2026, 12), 1), DateTime(2027, 1));
      expect(addMonths(DateTime(2026, 1), -1), DateTime(2025, 12));
      expect(addMonths(DateTime(2026, 3, 31), 1), DateTime(2026, 4));
      expect(isSameMonth(DateTime(2026, 3, 1), DateTime(2026, 3, 31)), isTrue);
      expect(isSameMonth(DateTime(2026, 3, 1), DateTime(2025, 3, 1)), isFalse);
    });
  });

  test('grouped by day, newest day first, latest added first', () {
    final groups = groupByDay([
      tx('a', '2026-03-05', createdAt: DateTime(2026, 3, 5, 9)),
      tx('b', '2026-03-20'),
      tx('c', '2026-03-05', createdAt: DateTime(2026, 3, 5, 18)),
      tx('d', '2026-03-01'),
    ]);
    expect(groups.map((g) => g.day), [
      '2026-03-20',
      '2026-03-05',
      '2026-03-01',
    ]);
    expect(groups[1].items.map((t) => t.id), ['c', 'a']);
    expect(groupByDay([]), isEmpty);
    // Added in the same second: the order given (by insertion) stays.
    final same = DateTime(2026, 3, 5, 9);
    expect(
      groupByDay([
        tx('y', '2026-03-05', createdAt: same),
        tx('x', '2026-03-05', createdAt: same),
      ]).single.items.map((t) => t.id),
      ['y', 'x'],
    );
  });

  group('summaries', () {
    test('income, expenses and net per currency, never mixed', () {
      final rows = summarize([
        (direction: MoneyDirection.income, currency: 'USD', totalMinor: 500000),
        (
          direction: MoneyDirection.expense,
          currency: 'USD',
          totalMinor: 125050,
        ),
        (direction: MoneyDirection.expense, currency: 'EUR', totalMinor: 4000),
      ], first: 'USD');
      expect(rows.map((r) => r.currency), ['USD', 'EUR']);
      expect(rows[0].income, 500000);
      expect(rows[0].expenses, 125050);
      expect(rows[0].net, 374950);
      expect(rows[1].income, 0);
      expect(rows[1].net, -4000);
    });

    test('the default currency first, the others by code', () {
      final rows = summarize([
        (direction: MoneyDirection.income, currency: 'USD', totalMinor: 1),
        (direction: MoneyDirection.income, currency: 'GBP', totalMinor: 1),
        (direction: MoneyDirection.income, currency: 'EUR', totalMinor: 1),
      ], first: 'GBP');
      expect(rows.map((r) => r.currency), ['GBP', 'EUR', 'USD']);
    });

    test('nothing yet: one empty line in the default currency', () {
      final rows = summarize([], first: 'USD');
      expect(rows.single.currency, 'USD');
      expect(rows.single.net, 0);
    });
  });

  group('category suggestions', () {
    final used = <CategoryUse>[
      (category: 'Groceries', uses: 5),
      (category: 'groceries', uses: 1),
      (category: 'Rent', uses: 2),
      (category: 'Restaurants', uses: 3),
      (category: 'Gifts', uses: 1),
      (category: 'Électricité', uses: 1),
    ];

    test('nothing typed: the most used first, spellings merged', () {
      expect(categorySuggestions(used, ''), [
        'Groceries',
        'Restaurants',
        'Rent',
        'Gifts',
        'Électricité',
      ]);
    });

    test('typed: what starts with it first, any case', () {
      expect(categorySuggestions(used, 're'), ['Restaurants', 'Rent']);
      expect(categorySuggestions(used, 'GR'), ['Groceries']);
      expect(categorySuggestions(used, 'ies'), ['Groceries']);
      expect(categorySuggestions(used, 'élec'), ['Électricité']);
    });

    test('what is already typed in full is not suggested again', () {
      expect(categorySuggestions(used, 'rent'), isEmpty);
    });
  });

  group('the editor’s draft', () {
    TransactionDraft draft({
      String amount = '12.50',
      String currency = 'USD',
      LifeEnvironment? env = LifeEnvironment.personal,
    }) => TransactionDraft(
      environment: env,
      direction: MoneyDirection.expense,
      amount: amount,
      currency: currency,
      category: 'Food',
      note: '',
      day: DateTime(2026, 3, 10),
    );

    test('reads the amount in the currency’s decimals', () {
      expect(draft().problem, isNull);
      expect(draft().amountMinor, 1250);
      expect(draft(amount: '1,500', currency: 'jpy').amountMinor, 1500);
      expect(draft(amount: '15.5', currency: 'JPY').amountMinor, isNull);
    });

    test('says what to fix', () {
      expect(draft(amount: '').problem, contains('how much'));
      expect(draft(amount: 'abc').problem, contains('isn’t an amount'));
      expect(draft(amount: '12.345').problem, contains('2 decimals'));
      expect(
        draft(amount: '15.5', currency: 'JPY').problem,
        contains('whole amounts'),
      );
      expect(draft(amount: '0').problem, contains('above zero'));
      expect(draft(currency: 'US').problem, contains('three letters'));
      expect(draft(env: null).problem, contains('Work or Personal'));
    });

    test('knows when something was typed', () {
      final fresh = TransactionDraft.fresh(
        environment: LifeEnvironment.work,
        currency: 'USD',
        today: DateTime(2026, 3, 10),
      );
      expect(fresh.differsFrom(fresh), isFalse);
      expect(fresh.copyWith(amount: '5').differsFrom(fresh), isTrue);
      expect(fresh.copyWith(note: ' ').differsFrom(fresh), isFalse);
    });

    test('starts from a transaction as it is', () {
      final d = TransactionDraft.of(
        tx('a', '2026-03-05', amount: 123456, direction: MoneyDirection.income),
      );
      expect(d.amount, '1234.56');
      expect(d.day, DateTime(2026, 3, 5));
      expect(d.direction, MoneyDirection.income);
      expect(d.environment, LifeEnvironment.personal);
    });
  });
}
