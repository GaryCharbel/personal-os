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
    const work = LifeEnvironment.work, personal = LifeEnvironment.personal;
    MoneyTotal t(
      LifeEnvironment env,
      MoneyDirection d,
      String currency,
      int minor,
    ) =>
        (environment: env, direction: d, currency: currency, totalMinor: minor);
    const inc = MoneyDirection.income, exp = MoneyDirection.expense;

    test('income, expenses and net per side and currency, never mixed', () {
      final rows = summarize(
        [
          t(personal, inc, 'USD', 500000),
          t(personal, exp, 'USD', 125050),
          t(work, inc, 'USD', 100000),
          t(personal, exp, 'EUR', 4000),
        ],
        first: 'USD',
        sides: const [work, personal],
      );
      expect(rows.map((r) => '${r.environment.label} ${r.currency}'), [
        'Work USD',
        'Personal USD',
        'Personal EUR',
      ]);
      expect(rows[0].income, 100000);
      expect(rows[0].net, 100000);
      expect(rows[1].income, 500000);
      expect(rows[1].expenses, 125050);
      expect(rows[1].net, 374950);
      expect(rows[2].income, 0);
      expect(rows[2].net, -4000);
    });

    test('within a side: the default currency first, the others by code', () {
      final rows = summarize(
        [
          t(work, inc, 'USD', 1),
          t(work, inc, 'GBP', 1),
          t(work, inc, 'EUR', 1),
        ],
        first: 'GBP',
        sides: const [work],
      );
      expect(rows.map((r) => r.currency), ['GBP', 'EUR', 'USD']);
    });

    test('a side with nothing: one empty line in the default currency', () {
      final both = summarize(
        [t(personal, exp, 'EUR', 5)],
        first: 'USD',
        sides: const [work, personal],
      );
      expect(both.map((r) => '${r.environment.label} ${r.currency}'), [
        'Work USD',
        'Personal EUR',
      ]);
      expect(both.first.net, 0);
      final one = summarize([], first: 'USD', sides: const [personal]);
      expect(one.single.environment, personal);
      expect(one.single.currency, 'USD');
    });

    test('a side not shown is left out', () {
      final rows = summarize(
        [t(work, inc, 'USD', 9), t(personal, inc, 'USD', 1)],
        first: 'USD',
        sides: const [personal],
      );
      expect(rows.single.income, 1);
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

    test('pasted text is explained, not cleaned up', () {
      expect(draft(amount: '-12.50').problem, contains('without a sign'));
      expect(draft(amount: '+12.50').problem, contains('without a sign'));
      expect(draft(amount: '1e3').problem, contains('isn’t an amount'));
      expect(draft(amount: '1O0').problem, contains('isn’t an amount'));
      expect(draft(amount: '1e3').amountMinor, isNull);
    });

    test('too many digits says it is too large', () {
      expect(draft(amount: '1' * 16).problem, contains('too large'));
      expect(
        draft(amount: '10,000,000,000,000').problem,
        contains('too large'),
      );
      expect(draft(amount: '${'9' * 14}.5').problem, contains('too large'));
      expect(draft(amount: '9,999,999,999,999.99').problem, isNull);
    });

    test('a comma alone is not read as decimals where it could be', () {
      expect(
        draft(amount: '1,500', currency: 'KWD').problem,
        contains('point'),
      );
      expect(draft(amount: '1,500.250', currency: 'KWD').problem, isNull);
      expect(draft(amount: '1500', currency: 'KWD').amountMinor, 1500000);
      // Two decimals: a comma between thousands is plain.
      expect(draft(amount: '1,500').amountMinor, 150000);
    });

    test('previews what will be saved', () {
      expect(draft(amount: '1,500').preview, 'Saves as 1,500.00 USD');
      expect(
        draft(amount: '1500', currency: 'jpy').preview,
        'Saves as 1,500 JPY',
      );
      expect(
        draft(amount: '1.5', currency: 'KWD').preview,
        'Saves as 1.500 KWD',
      );
      expect(draft(amount: '').preview, isNull);
      expect(draft(amount: 'abc').preview, isNull);
      expect(draft(amount: '0').preview, isNull);
      expect(draft(currency: 'US').preview, isNull);
    });

    test('switching currency re-reads the same text', () {
      expect(draft(amount: '12.50', currency: 'JPY').problem, isNotNull);
      expect(draft(amount: '1250', currency: 'JPY').amountMinor, 1250);
      expect(draft(amount: '1250').amountMinor, 125000);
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
