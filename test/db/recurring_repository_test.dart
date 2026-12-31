import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/money.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/finance_repository.dart';
import 'package:personal_os/data/repositories/recurring_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late RecurringRepository bills;
  late FinanceRepository finance;

  setUp(() {
    db = newTestDatabase();
    bills = RecurringRepository(db);
    finance = FinanceRepository(db);
  });
  tearDown(() => db.close());

  const monthly = RecurrenceRule(frequency: RecurrenceFrequency.monthly);
  const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);
  const yearly = RecurrenceRule(frequency: RecurrenceFrequency.yearly);

  Future<String> add({
    String name = 'Rent',
    int amountMinor = 120000,
    String currency = 'USD',
    String category = 'Housing',
    LifeEnvironment env = LifeEnvironment.personal,
    MoneyDirection direction = MoneyDirection.expense,
    RecurrenceRule rule = monthly,
    DateTime? firstDue,
    bool isSubscription = false,
  }) => bills.create(
    environment: env,
    direction: direction,
    name: name,
    amountMinor: amountMinor,
    currency: currency,
    category: category,
    rule: rule,
    firstDue: firstDue ?? DateTime(2026, 3, 1),
    isSubscription: isSubscription,
  );

  Future<RecurringItem> bill(String id) async => (await bills.getBill(id))!;

  Future<List<MoneyTransaction>> transactions() =>
      db.select(db.moneyTransactions).get();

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

  group('create and update', () {
    test('a new bill is saved cleaned up, due at local midnight', () async {
      final id = await add(
        name: '  Internet ',
        currency: ' eur ',
        category: ' Utilities ',
        firstDue: DateTime(2026, 3, 5, 14, 30),
        isSubscription: true,
      );
      final b = await bill(id);
      expect(b.name, 'Internet');
      expect(b.currency, 'EUR');
      expect(b.category, 'Utilities');
      expect(b.nextDue, DateTime(2026, 3, 5));
      expect(b.seriesStart, DateTime(2026, 3, 5));
      expect(b.isSubscription, isTrue);
      expect(b.active, isTrue);
      expect(RecurrenceRule.decode(b.recurrence), monthly);
    });

    test('no category is Bills', () async {
      final id = await add(category: '   ');
      expect((await bill(id)).category, 'Bills');
    });

    test('what can’t be saved says what to fix', () async {
      await rejects(() => add(name: '  '), 'Give the bill a name');
      await rejects(() => add(name: 'x' * 121), 'name is too long');
      await rejects(() => add(amountMinor: 0), 'above zero');
      await rejects(() => add(amountMinor: maxMinor + 1), 'too large');
      await rejects(() => add(currency: 'US'), 'currency code');
      await rejects(() => add(category: 'x' * 61), 'category is too long');
      await rejects(
        () => add(rule: monthly.copyWith(count: 3)),
        'repeats until',
      );
      await rejects(
        () => add(rule: monthly.copyWith(interval: 0)),
        'Every 1 to 99',
      );
      expect(await bills.watchActive(null).first, isEmpty);
    });

    test('update changes the values; a new date or rule starts the series '
        'there, a rename keeps it', () async {
      final id = await add(firstDue: DateTime(2026, 1, 31));
      await bills.markPaid(id); // now due 28 Feb, series from 31 Jan
      expect(
        await bills.update(
          id,
          environment: LifeEnvironment.work,
          direction: MoneyDirection.expense,
          name: 'Office rent',
          amountMinor: 150000,
          currency: 'USD',
          category: 'Office',
          rule: monthly,
          nextDue: DateTime(2026, 2, 28),
          isSubscription: false,
        ),
        isTrue,
      );
      var b = await bill(id);
      expect(b.name, 'Office rent');
      expect(b.environment, LifeEnvironment.work);
      expect(b.amountMinor, 150000);
      // Same date and rule: still the 31st's series (March is the 31st).
      expect(b.seriesStart, DateTime(2026, 1, 31));
      await bills.markPaid(id);
      expect((await bill(id)).nextDue, DateTime(2026, 3, 31));

      await bills.update(
        id,
        environment: LifeEnvironment.work,
        direction: MoneyDirection.expense,
        name: 'Office rent',
        amountMinor: 150000,
        currency: 'USD',
        category: 'Office',
        rule: monthly,
        nextDue: DateTime(2026, 4, 15, 9),
        isSubscription: false,
      );
      b = await bill(id);
      expect(b.nextDue, DateTime(2026, 4, 15));
      expect(b.seriesStart, DateTime(2026, 4, 15));
    });

    test('changing only the rule of a bill on the 31st now due on the 28th '
        'keeps it on the 31st', () async {
      final id = await add(firstDue: DateTime(2026, 1, 31));
      await bills.markPaid(id); // due 28 Feb
      await bills.update(
        id,
        environment: LifeEnvironment.personal,
        direction: MoneyDirection.expense,
        name: 'Rent',
        amountMinor: 120000,
        currency: 'USD',
        category: 'Housing',
        rule: monthly.copyWith(interval: 2),
        nextDue: DateTime(2026, 2, 28),
        isSubscription: false,
      );
      expect((await bill(id)).nextDue, DateTime(2026, 2, 28));
      await bills.markPaid(id);
      // Every two months on the 31st: April has 30 days.
      expect((await bill(id)).nextDue, DateTime(2026, 4, 30));
      await bills.markPaid(id);
      expect((await bill(id)).nextDue, DateTime(2026, 6, 30));
    });

    test('update of a bill that is gone is false and validates', () async {
      Future<bool> change(String id, {String name = 'Rent'}) => bills.update(
        id,
        environment: LifeEnvironment.personal,
        direction: MoneyDirection.expense,
        name: name,
        amountMinor: 100,
        currency: 'USD',
        category: '',
        rule: monthly,
        nextDue: DateTime(2026, 3, 1),
        isSubscription: false,
      );
      expect(await change('nope'), isFalse);
      final id = await add();
      await rejects(() => change(id, name: ''), 'Give the bill a name');
      await bills.softDelete(id);
      expect(await change(id), isFalse);
    });
  });

  group('mark paid', () {
    test('records the payment on the due day and moves the bill on', () async {
      final id = await add(
        name: 'Internet',
        amountMinor: 6000,
        currency: 'EUR',
        category: 'Utilities',
        env: LifeEnvironment.work,
      );
      final paid = (await bills.markPaid(id))!;
      final t = (await transactions()).single;
      expect(t.id, paid.transaction.id);
      expect(t.day, '2026-03-01');
      expect(t.amountMinor, 6000);
      expect(t.currency, 'EUR');
      expect(t.category, 'Utilities');
      expect(t.description, 'Internet');
      expect(t.environment, LifeEnvironment.work);
      expect(t.direction, MoneyDirection.expense);
      expect(t.recurringId, id);
      expect(paid.paidDue, DateTime(2026, 3, 1));
      expect((await bill(id)).nextDue, DateTime(2026, 4, 1));
      // It is an ordinary entry of its month.
      final march = await finance
          .watchMonth('2026-03-01', '2026-04-01', LifeEnvironment.work)
          .first;
      expect(march.single.id, t.id);
    });

    test('an income bill records income', () async {
      final id = await add(name: 'Retainer', direction: MoneyDirection.income);
      await bills.markPaid(id);
      expect((await transactions()).single.direction, MoneyDirection.income);
    });

    test('monthly on the 31st through a leap February: 31 Jan, 29 Feb, '
        '31 Mar, 30 Apr, 31 May', () async {
      final id = await add(firstDue: DateTime(2028, 1, 31));
      final dues = <DateTime>[];
      for (var i = 0; i < 4; i++) {
        await bills.markPaid(id);
        dues.add((await bill(id)).nextDue);
      }
      expect(dues, [
        DateTime(2028, 2, 29),
        DateTime(2028, 3, 31),
        DateTime(2028, 4, 30),
        DateTime(2028, 5, 31),
      ]);
      expect((await transactions()).map((t) => t.day).toList()..sort(), [
        '2028-01-31',
        '2028-02-29',
        '2028-03-31',
        '2028-04-30',
      ]);
    });

    test('monthly on the 31st through a common February: 28 Feb then back '
        'to the 31st', () async {
      final id = await add(firstDue: DateTime(2027, 1, 31));
      await bills.markPaid(id);
      expect((await bill(id)).nextDue, DateTime(2027, 2, 28));
      await bills.markPaid(id);
      expect((await bill(id)).nextDue, DateTime(2027, 3, 31));
    });

    test('weekly moves a week, every two weeks two', () async {
      final id = await add(rule: weekly, firstDue: DateTime(2026, 3, 2));
      await bills.markPaid(id);
      expect((await bill(id)).nextDue, DateTime(2026, 3, 9));
      final other = await add(
        rule: weekly.copyWith(interval: 2),
        firstDue: DateTime(2026, 3, 2),
      );
      await bills.markPaid(other);
      expect((await bill(other)).nextDue, DateTime(2026, 3, 16));
    });

    test('yearly on 29 February: 28 February in the years without one, '
        'back on the 29th in the next leap year', () async {
      final id = await add(rule: yearly, firstDue: DateTime(2028, 2, 29));
      final dues = <DateTime>[];
      for (var i = 0; i < 4; i++) {
        await bills.markPaid(id);
        dues.add((await bill(id)).nextDue);
      }
      expect(dues, [
        DateTime(2029, 2, 28),
        DateTime(2030, 2, 28),
        DateTime(2031, 2, 28),
        DateTime(2032, 2, 29),
      ]);
    });

    test('several periods overdue: each mark moves one period', () async {
      final id = await add(firstDue: DateTime(2026, 1, 10));
      await bills.markPaid(id);
      expect((await bill(id)).nextDue, DateTime(2026, 2, 10));
      await bills.markPaid(id);
      expect((await bill(id)).nextDue, DateTime(2026, 3, 10));
      expect((await transactions()).map((t) => t.day).toList()..sort(), [
        '2026-01-10',
        '2026-02-10',
      ]);
    });

    test('a series anchored at 01:00 (it started on a day whose midnight a '
        'zone whose clocks go forward at midnight skips) still moves on each '
        'time: two payments on two days', () async {
      final id = await add(rule: weekly, firstDue: DateTime(2026, 3, 2));
      // As such a series is kept: its start at 01:00, its next date at the
      // day's 00:00.
      await (db.update(db.recurringItems)..where((r) => r.id.equals(id))).write(
        RecurringItemsCompanion(
          seriesStart: Value(DateTime(2026, 3, 2, 1)),
          nextDue: Value(DateTime(2026, 3, 9)),
        ),
      );
      final first = (await bills.markPaid(id))!;
      expect(first.transaction.day, '2026-03-09');
      expect((await bill(id)).nextDue, DateTime(2026, 3, 16));
      final second = (await bills.markPaid(id))!;
      expect(second.transaction.day, '2026-03-16');
      expect((await bill(id)).nextDue, DateTime(2026, 3, 23));
      expect((await transactions()).map((t) => t.day).toSet(), hasLength(2));
    });

    test('a deleted bill is null and writes nothing; a paused one says to '
        'resume it', () async {
      final id = await add();
      await bills.setActive(id, false, today: DateTime(2026, 3, 1));
      await rejects(() => bills.markPaid(id), 'Resume');
      await bills.softDelete(id);
      expect(await bills.markPaid(id), isNull);
      expect(await bills.markPaid('nope'), isNull);
      expect(await transactions(), isEmpty);
    });

    test('one transaction: a failure part-way changes nothing', () async {
      final id = await add();
      final before = await bill(id);
      // The bill's move fails after the payment was written.
      await db.customStatement(
        'CREATE TRIGGER fail_bill BEFORE UPDATE ON recurring_items '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await expectLater(bills.markPaid(id), throwsA(anything));
      expect(await transactions(), isEmpty);
      expect(await bill(id), before);
    });

    test('deleting the payment later leaves the bill where it is', () async {
      final id = await add();
      final paid = (await bills.markPaid(id))!;
      expect(await finance.softDelete(paid.transaction.id), isTrue);
      final b = await bill(id);
      expect(b.nextDue, DateTime(2026, 4, 1));
      expect(b.deletedAt, isNull);
      // And it can still be paid.
      expect(await bills.markPaid(id), isNotNull);
    });
  });

  group('undo mark paid', () {
    test('removes exactly that payment and puts the date back', () async {
      final id = await add();
      final other = await finance.create(
        environment: LifeEnvironment.personal,
        direction: MoneyDirection.expense,
        amountMinor: 500,
        currency: 'USD',
        day: '2026-03-01',
      );
      final before = await bill(id);
      final paid = (await bills.markPaid(id))!;
      expect(await bills.undoMarkPaid(paid), isTrue);
      expect((await transactions()).map((t) => t.id), [other]);
      final b = await bill(id);
      expect(b.nextDue, before.nextDue);
      expect(b.seriesStart, before.seriesStart);
      // Paid again: the same day as the first time.
      final again = (await bills.markPaid(id))!;
      expect(again.transaction.day, '2026-03-01');
    });

    test('refuses when the payment was changed or deleted since', () async {
      final id = await add();
      final paid = (await bills.markPaid(id))!;
      await finance.update(
        paid.transaction.id,
        environment: LifeEnvironment.personal,
        direction: MoneyDirection.expense,
        amountMinor: 999,
        currency: 'USD',
        day: '2026-03-01',
        category: 'Housing',
        note: 'Rent',
      );
      expect(await bills.undoMarkPaid(paid), isFalse);
      expect(await transactions(), hasLength(1));
      expect((await bill(id)).nextDue, DateTime(2026, 4, 1));

      final second = (await bills.markPaid(id))!;
      await finance.softDelete(second.transaction.id);
      expect(await bills.undoMarkPaid(second), isFalse);
      expect((await bill(id)).nextDue, DateTime(2026, 5, 1));
    });

    test('refuses when the bill was changed, paid again or deleted '
        'since', () async {
      final id = await add();
      final first = (await bills.markPaid(id))!;
      await bills.markPaid(id);
      expect(await bills.undoMarkPaid(first), isFalse);
      expect(await transactions(), hasLength(2));

      final other = await add(name: 'Internet');
      final paid = (await bills.markPaid(other))!;
      await bills.update(
        other,
        environment: LifeEnvironment.personal,
        direction: MoneyDirection.expense,
        name: 'Fibre internet',
        amountMinor: 120000,
        currency: 'USD',
        category: 'Housing',
        rule: monthly,
        nextDue: DateTime(2026, 4, 1),
        isSubscription: false,
      );
      expect(await bills.undoMarkPaid(paid), isFalse);

      final third = await add(name: 'Phone');
      final paidThird = (await bills.markPaid(third))!;
      await bills.softDelete(third);
      expect(await bills.undoMarkPaid(paidThird), isFalse);
      expect(await transactions(), hasLength(4));
    });
  });

  group('delete, pause and sides', () {
    test('soft delete hides it; restore brings it back', () async {
      final id = await add();
      expect(await bills.softDelete(id), isTrue);
      expect(await bills.softDelete(id), isFalse);
      expect(await bills.watchActive(null).first, isEmpty);
      expect(await bills.restore(id), isTrue);
      expect(await bills.restore(id), isFalse);
      expect((await bills.watchActive(null).first).single.id, id);
    });

    test('pause keeps the date; resume moves a past date to the next one '
        'from today', () async {
      final id = await add(firstDue: DateTime(2026, 1, 10));
      expect(
        await bills.setActive(id, false, today: DateTime(2026, 1, 1)),
        isTrue,
      );
      var b = await bill(id);
      expect(b.active, isFalse);
      expect(b.nextDue, DateTime(2026, 1, 10));
      // Paused ones are still listed, so they can be resumed.
      expect((await bills.watchActive(null).first).single.id, id);
      expect(
        await bills.setActive(id, true, today: DateTime(2026, 3, 15)),
        isTrue,
      );
      b = await bill(id);
      expect(b.active, isTrue);
      expect(b.nextDue, DateTime(2026, 4, 10));
      // Due today stays today.
      await bills.setActive(id, false, today: DateTime(2026, 4, 10));
      await bills.setActive(id, true, today: DateTime(2026, 4, 10));
      expect((await bill(id)).nextDue, DateTime(2026, 4, 10));
      expect(
        await bills.setActive('nope', true, today: DateTime(2026, 4, 10)),
        isFalse,
      );
    });

    test('Work, Personal and All', () async {
      final work = await add(name: 'Software', env: LifeEnvironment.work);
      final home = await add(name: 'Rent');
      Future<List<String>> ids(LifeEnvironment? env) async => [
        for (final b in await bills.watchActive(env).first) b.id,
      ];
      expect(await ids(LifeEnvironment.work), [work]);
      expect(await ids(LifeEnvironment.personal), [home]);
      expect(await ids(null), unorderedEquals([work, home]));
    });
  });
}
