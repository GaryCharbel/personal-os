import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/archive_purge_repository.dart';
import 'package:personal_os/data/repositories/attachment_repository.dart';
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

  Future<String> add(
    int amountMinor, {
    MoneyDirection direction = MoneyDirection.expense,
    String currency = 'USD',
    String day = '2026-03-10',
    LifeEnvironment env = LifeEnvironment.personal,
    String category = 'Groceries',
    String note = '',
  }) => finance.create(
    environment: env,
    direction: direction,
    amountMinor: amountMinor,
    currency: currency,
    day: day,
    category: category,
    note: note,
  );

  Future<List<MoneyTotal>> totals([LifeEnvironment? env]) =>
      finance.watchTotals('2026-03-01', '2026-04-01', env).first;

  Future<List<MoneyTransaction>> month([LifeEnvironment? env]) =>
      finance.watchMonth('2026-03-01', '2026-04-01', env).first;

  test('a new transaction is saved cleaned up', () async {
    final id = await add(
      1250,
      currency: ' eur ',
      category: '  Travel ',
      note: ' Train ',
    );
    final t = (await finance.getTransaction(id))!;
    expect(t.amountMinor, 1250);
    expect(t.currency, 'EUR');
    expect(t.category, 'Travel');
    expect(t.description, 'Train');
    expect(t.day, '2026-03-10');
    expect(t.direction, MoneyDirection.expense);
  });

  test('no category is General', () async {
    final id = await add(500, category: '  ');
    expect((await finance.getTransaction(id))!.category, 'General');
  });

  test('what can’t be saved says what to fix', () async {
    Future<void> rejects(Future<Object?> Function() op, String says) =>
        expectLater(
          op,
          throwsA(
            isA<FinanceException>().having(
              (e) => e.message,
              'message',
              contains(says),
            ),
          ),
        );
    await rejects(() => add(0), 'above zero');
    await rejects(() => add(-100), 'above zero');
    await rejects(() => add(100, currency: 'US'), 'three letters');
    await rejects(() => add(100, currency: 'U5D'), 'three letters');
    await rejects(() => add(100, day: ''), 'day');
    await rejects(() => add(100, day: '2026-02-30'), 'day');
    await rejects(() => add(100, day: '10/03/2026'), 'day');
    await rejects(() => add(100, category: 'x' * 61), 'too long');
    expect(await db.select(db.moneyTransactions).get(), isEmpty);
  });

  test('totals per currency and side, added up by SQL', () async {
    await add(10000, direction: MoneyDirection.income);
    await add(5000, direction: MoneyDirection.income, day: '2026-03-31');
    await add(1999);
    await add(1);
    await add(300000, currency: 'JPY');
    await add(2000, currency: 'EUR', direction: MoneyDirection.income);
    const p = LifeEnvironment.personal;
    expect(
      await totals(),
      unorderedEquals([
        (
          environment: p,
          direction: MoneyDirection.income,
          currency: 'EUR',
          totalMinor: 2000,
        ),
        (
          environment: p,
          direction: MoneyDirection.expense,
          currency: 'JPY',
          totalMinor: 300000,
        ),
        (
          environment: p,
          direction: MoneyDirection.income,
          currency: 'USD',
          totalMinor: 15000,
        ),
        (
          environment: p,
          direction: MoneyDirection.expense,
          currency: 'USD',
          totalMinor: 2000,
        ),
      ]),
    );
  });

  test('the month is its first day up to, not including, the next', () async {
    await add(100, day: '2026-02-28');
    final first = await add(200, day: '2026-03-01');
    final last = await add(300, day: '2026-03-31');
    await add(400, day: '2026-04-01');
    expect((await month()).map((t) => t.id), [last, first]);
    expect((await totals()).single.totalMinor, 500);
  });

  test('newest day first; within a day the latest added first', () async {
    final a = await add(100, day: '2026-03-05');
    final b = await add(200, day: '2026-03-20');
    final c = await add(300, day: '2026-03-05');
    await (db.update(db.moneyTransactions)..where((t) => t.id.equals(a))).write(
      MoneyTransactionsCompanion(createdAt: Value(DateTime(2026, 3, 5, 9))),
    );
    await (db.update(db.moneyTransactions)..where((t) => t.id.equals(c))).write(
      MoneyTransactionsCompanion(createdAt: Value(DateTime(2026, 3, 5, 18))),
    );
    expect((await month()).map((t) => t.id), [b, c, a]);
  });

  test('added in the same second: the later one first', () async {
    final at = Value(DateTime(2026, 3, 9, 12));
    final first = await add(100, day: '2026-03-09');
    final second = await add(200, day: '2026-03-09');
    await db
        .update(db.moneyTransactions)
        .write(MoneyTransactionsCompanion(createdAt: at));
    expect((await month()).map((t) => t.id), [second, first]);
  });

  test('work and personal are kept apart', () async {
    await add(1000, env: LifeEnvironment.work);
    await add(250);
    expect((await month(LifeEnvironment.work)).single.amountMinor, 1000);
    expect((await totals(LifeEnvironment.personal)).single.totalMinor, 250);
    // Both sides shown: still one line per side, never added together.
    final both = await totals();
    expect(
      {for (final t in both) t.environment: t.totalMinor},
      {LifeEnvironment.work: 1000, LifeEnvironment.personal: 250},
    );
  });

  test('a deleted transaction leaves the list and the totals', () async {
    final keep = await add(1000);
    final gone = await add(250);
    expect(await finance.softDelete(gone), isTrue);
    expect(await finance.softDelete(gone), isFalse);
    expect((await month()).single.id, keep);
    expect((await totals()).single.totalMinor, 1000);
    expect((await finance.watchDeleted().first).single.id, gone);
    expect(await finance.restore(gone), isTrue);
    expect((await totals()).single.totalMinor, 1250);
    expect(await finance.watchDeleted().first, isEmpty);
  });

  test('deleted ones are listed most recently deleted first', () async {
    final a = await add(100);
    final b = await add(200);
    await finance.softDelete(a);
    await finance.softDelete(b);
    await (db.update(db.moneyTransactions)..where((t) => t.id.equals(a))).write(
      MoneyTransactionsCompanion(deletedAt: Value(DateTime(2026, 3, 2))),
    );
    await (db.update(db.moneyTransactions)..where((t) => t.id.equals(b))).write(
      MoneyTransactionsCompanion(deletedAt: Value(DateTime(2026, 3, 1))),
    );
    expect((await finance.watchDeleted().first).map((t) => t.id), [a, b]);
  });

  test('update changes it; nothing to change is fine; gone is false', () async {
    final id = await add(1000);
    final before = (await finance.getTransaction(id))!;
    expect(
      await finance.update(
        id,
        environment: LifeEnvironment.work,
        direction: MoneyDirection.income,
        amountMinor: 4200,
        currency: 'gbp',
        day: '2026-03-12',
        category: 'Salary',
        note: 'March',
      ),
      isTrue,
    );
    final t = (await finance.getTransaction(id))!;
    expect(t.environment, LifeEnvironment.work);
    expect(t.direction, MoneyDirection.income);
    expect(t.amountMinor, 4200);
    expect(t.currency, 'GBP');
    expect(t.day, '2026-03-12');
    expect(t.category, 'Salary');
    expect(t.description, 'March');
    expect(t.createdAt, before.createdAt);

    await finance.softDelete(id);
    expect(
      await finance.update(
        id,
        environment: LifeEnvironment.work,
        direction: MoneyDirection.income,
        amountMinor: 1,
        currency: 'GBP',
        day: '2026-03-12',
      ),
      isFalse,
    );
    expect(
      () => finance.update(
        id,
        environment: LifeEnvironment.work,
        direction: MoneyDirection.income,
        amountMinor: 0,
        currency: 'GBP',
        day: '2026-03-12',
      ),
      throwsA(isA<FinanceException>()),
    );
  });

  test(
    'deleted forever from the Archive; restoring it then is false',
    () async {
      final id = await add(100);
      await finance.softDelete(id);
      await ArchivePurgeRepository(
        db,
        AttachmentRepository(db, () async => Directory.systemTemp),
      ).purge(EntityType.finance, id);
      expect(await finance.getTransaction(id), isNull);
      expect(await finance.restore(id), isFalse);
    },
  );

  test('categories used, with how often, deleted ones left out', () async {
    await add(100, category: 'Groceries');
    await add(100, category: 'Groceries');
    await add(100, category: 'Rent', env: LifeEnvironment.work);
    final gone = await add(100, category: 'Old');
    await finance.softDelete(gone);
    final all = await finance.watchCategories(null).first;
    expect(
      {for (final c in all) c.category: c.uses},
      {'Groceries': 2, 'Rent': 1},
    );
    final work = await finance.watchCategories(LifeEnvironment.work).first;
    expect(work.single.category, 'Rent');
  });
}
