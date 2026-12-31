import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/money.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late FinanceRepository finance;

  setUp(() {
    db = newTestDatabase();
    finance = FinanceRepository(db);
  });
  tearDown(() => db.close());

  const work = LifeEnvironment.work;
  const personal = LifeEnvironment.personal;
  const expense = MoneyDirection.expense;
  const income = MoneyDirection.income;

  Future<String> add(
    int amountMinor, {
    MoneyDirection direction = expense,
    String currency = 'USD',
    String day = '2026-03-10',
    LifeEnvironment env = personal,
    String category = 'Groceries',
  }) => finance.create(
    environment: env,
    direction: direction,
    amountMinor: amountMinor,
    currency: currency,
    day: day,
    category: category,
  );

  /// Writes a row as it could come back from an old backup: past the
  /// checks [FinanceRepository.create] makes (an empty category, a zero
  /// or negative amount).
  Future<void> addRaw(
    int amountMinor, {
    String category = '',
    String day = '2026-03-10',
    LifeEnvironment env = personal,
    String currency = 'USD',
  }) => db
      .into(db.moneyTransactions)
      .insert(
        MoneyTransactionsCompanion.insert(
          environment: env,
          direction: expense,
          amountMinor: amountMinor,
          currency: Value(currency),
          category: Value(category),
          day: day,
        ),
      );

  Future<List<CategoryTotal>> categories([
    LifeEnvironment? env,
    String from = '2026-03-01',
    String to = '2026-04-01',
  ]) => finance.watchCategoryTotals(from, to, env).first;

  Future<List<MonthTotal>> months([
    LifeEnvironment? env,
    String from = '2026-01-01',
    String to = '2026-07-01',
  ]) => finance.watchMonthlyTotals(from, to, env).first;

  group('category totals', () {
    test(
      'per side, currency, direction and category, added up by SQL',
      () async {
        await add(1200, category: 'Groceries');
        await add(800, category: 'Groceries');
        await add(5000, category: 'Rent');
        await add(300000, direction: income, category: 'Salary');
        await add(1500, currency: 'EUR', category: 'Groceries');
        await add(700, env: work, category: 'Groceries');

        expect(await categories(), [
          (
            environment: work,
            direction: expense,
            currency: 'USD',
            category: 'Groceries',
            totalMinor: 700,
            count: 1,
          ),
          (
            environment: personal,
            direction: expense,
            currency: 'EUR',
            category: 'Groceries',
            totalMinor: 1500,
            count: 1,
          ),
          (
            environment: personal,
            direction: expense,
            currency: 'USD',
            category: 'Groceries',
            totalMinor: 2000,
            count: 2,
          ),
          (
            environment: personal,
            direction: expense,
            currency: 'USD',
            category: 'Rent',
            totalMinor: 5000,
            count: 1,
          ),
          (
            environment: personal,
            direction: income,
            currency: 'USD',
            category: 'Salary',
            totalMinor: 300000,
            count: 1,
          ),
        ]);
      },
    );

    test('one side, or both kept apart in the All view', () async {
      await add(700, env: work);
      await add(300, env: personal);
      expect((await categories(work)).single.totalMinor, 700);
      expect((await categories(personal)).single.totalMinor, 300);
      final both = await categories();
      expect(
        {for (final t in both) t.environment: t.totalMinor},
        {work: 700, personal: 300},
      );
    });

    test(
      'deleted entries don’t count, and count again when restored',
      () async {
        await add(1000);
        final gone = await add(250);
        await finance.softDelete(gone);
        expect((await categories()).single.totalMinor, 1000);
        await finance.restore(gone);
        expect((await categories()).single.totalMinor, 1250);
      },
    );

    test('an entry with no category is its own group, not dropped', () async {
      await addRaw(400, category: '');
      await addRaw(100, category: '   ');
      await add(900, category: 'General');
      final all = await categories();
      expect(all.map((t) => (t.category, t.totalMinor, t.count)), [
        (null, 500, 2),
        ('General', 900, 1),
      ]);
    });

    test('spaces around a category don’t split it; capitals do', () async {
      await addRaw(100, category: 'Travel ');
      await add(200, category: 'Travel');
      await add(50, category: 'travel');
      final all = await categories();
      expect(all.map((t) => (t.category, t.totalMinor)), [
        ('Travel', 300),
        ('travel', 50),
      ]);
    });

    test('the range takes its first day and stops before the last', () async {
      await add(1, day: '2026-02-28');
      await add(10, day: '2026-03-01');
      await add(100, day: '2026-03-31');
      await add(1000, day: '2026-04-01');
      expect((await categories()).single.totalMinor, 110);
    });

    test(
      'zero and negative amounts from old data are added as stored',
      () async {
        await add(1000, category: 'Fuel');
        await addRaw(-300, category: 'Fuel');
        await addRaw(0, category: 'Fuel');
        final fuel = (await categories()).single;
        expect(fuel.totalMinor, 700);
        expect(fuel.count, 3);
      },
    );

    test('each currency keeps its own minor units, never converted', () async {
      await add(1500, currency: 'JPY', category: 'Food');
      await add(1250, currency: 'KWD', category: 'Food');
      await add(999, currency: 'USD', category: 'Food');
      final all = await categories();
      expect(
        {for (final t in all) t.currency: t.totalMinor},
        {'JPY': 1500, 'KWD': 1250, 'USD': 999},
      );
    });

    test('very large sums stay exact (no floating point)', () async {
      for (var i = 0; i < 3; i++) {
        await add(maxMinor, category: 'Big');
      }
      await add(1, category: 'Big');
      // 2,999,999,999,999,998: past 2^53, where a double loses units.
      expect((await categories()).single.totalMinor, 3 * maxMinor + 1);
    });

    test('a later change reaches a watcher', () async {
      final seen = <int>[];
      final sub = finance
          .watchCategoryTotals('2026-03-01', '2026-04-01', null)
          .listen((all) => seen.add(all.fold(0, (s, t) => s + t.totalMinor)));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      await add(500);
      await pumpEventQueue();
      expect(seen, [0, 500]);
    });
  });

  group('monthly totals', () {
    test('per side, currency, direction and calendar month', () async {
      await add(1000, day: '2026-01-31');
      await add(500, day: '2026-01-01');
      await add(2000, day: '2026-02-01');
      await add(300000, direction: income, day: '2026-02-15');
      await add(4000, currency: 'EUR', day: '2026-02-03');
      await add(700, env: work, day: '2026-02-20');

      expect(await months(), [
        (
          environment: work,
          direction: expense,
          currency: 'USD',
          month: '2026-02',
          totalMinor: 700,
        ),
        (
          environment: personal,
          direction: expense,
          currency: 'EUR',
          month: '2026-02',
          totalMinor: 4000,
        ),
        (
          environment: personal,
          direction: expense,
          currency: 'USD',
          month: '2026-01',
          totalMinor: 1500,
        ),
        (
          environment: personal,
          direction: expense,
          currency: 'USD',
          month: '2026-02',
          totalMinor: 2000,
        ),
        (
          environment: personal,
          direction: income,
          currency: 'USD',
          month: '2026-02',
          totalMinor: 300000,
        ),
      ]);
    });

    test('across a year end, months stay apart by year', () async {
      await add(100, day: '2025-12-31');
      await add(200, day: '2026-01-01');
      await add(400, day: '2025-01-15');
      final all = await months(null, '2025-12-01', '2026-02-01');
      expect(all.map((t) => (t.month, t.totalMinor)), [
        ('2025-12', 100),
        ('2026-01', 200),
      ]);
    });

    test(
      'deleted entries don’t count; the All view keeps sides apart',
      () async {
        await add(100, env: work);
        await add(200, env: personal);
        await finance.softDelete(await add(5000, env: personal));
        final all = await months();
        expect(
          {for (final t in all) t.environment: t.totalMinor},
          {work: 100, personal: 200},
        );
        expect((await months(work)).single.totalMinor, 100);
      },
    );

    test('the range takes its first day and stops before the last', () async {
      await add(1, day: '2025-12-31');
      await add(10, day: '2026-01-01');
      await add(100, day: '2026-06-30');
      await add(1000, day: '2026-07-01');
      final all = await months();
      expect(all.map((t) => (t.month, t.totalMinor)), [
        ('2026-01', 10),
        ('2026-06', 100),
      ]);
    });
  });
}
