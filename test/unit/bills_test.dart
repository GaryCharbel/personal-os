import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/finance/application/bills.dart';

void main() {
  /// A fixed "today": never the real date.
  final today = DateTime(2026, 3, 15);

  const monthly = RecurrenceRule(frequency: RecurrenceFrequency.monthly);
  const weekly = RecurrenceRule(frequency: RecurrenceFrequency.weekly);

  var n = 0;
  RecurringItem bill(
    String name,
    DateTime due, {
    int amount = 1000,
    String currency = 'USD',
    LifeEnvironment env = LifeEnvironment.personal,
    MoneyDirection direction = MoneyDirection.expense,
    RecurrenceRule rule = monthly,
    DateTime? start,
    bool active = true,
    DateTime? deletedAt,
  }) => RecurringItem(
    id: 'b${n++}',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    deletedAt: deletedAt,
    environment: env,
    direction: direction,
    name: name,
    amountMinor: amount,
    currency: currency,
    category: 'Bills',
    recurrence: rule.encode(),
    seriesStart: start ?? due,
    nextDue: due,
    isSubscription: false,
    active: active,
  );

  List<String> names(List<DueBill> l) => [for (final d in l) d.bill.name];

  group('dueWords', () {
    test('overdue, today, tomorrow and later, in words', () {
      expect(dueWords(DateTime(2026, 3, 12), today), 'overdue by 3 days');
      expect(dueWords(DateTime(2026, 3, 14), today), 'overdue by 1 day');
      expect(dueWords(DateTime(2026, 3, 15), today), 'due today');
      expect(dueWords(DateTime(2026, 3, 16), today), 'due tomorrow');
      expect(dueWords(DateTime(2026, 3, 20), today), 'in 5 days');
      // Across the end of a month and a year.
      expect(
        dueWords(DateTime(2027, 1, 2), DateTime(2026, 12, 30)),
        'in 3 days',
      );
    });

    test('a time of day does not change the day count', () {
      expect(dueWords(DateTime(2026, 3, 16, 23, 30), today), 'due tomorrow');
      expect(
        dueWords(DateTime(2026, 3, 15), DateTime(2026, 3, 15, 23, 59)),
        'due today',
      );
    });
  });

  group('upcomingBills', () {
    test('overdue first, oldest first; then today; then the next 30 days; '
        'then later; paused last by name', () {
      final o = upcomingBills([
        bill('Later', DateTime(2026, 4, 30)),
        bill('Soon', DateTime(2026, 3, 20)),
        bill('Today B', today),
        bill('Today A', today),
        bill('Overdue new', DateTime(2026, 3, 14)),
        bill('Overdue old', DateTime(2026, 2, 1)),
        bill('Paused z', DateTime(2026, 3, 1), active: false),
        bill('paused a', DateTime(2026, 3, 1), active: false),
        bill('Gone', today, deletedAt: DateTime(2026, 3, 1)),
      ], today);
      expect(names(o.overdue), ['Overdue old', 'Overdue new']);
      expect(names(o.dueToday), ['Today A', 'Today B']);
      expect(names(o.upcoming), ['Soon']);
      expect(names(o.later), ['Later']);
      expect([for (final b in o.paused) b.name], ['paused a', 'Paused z']);
      expect(o.overdue.first.daysAway, -42);
      expect(o.upcoming.single.daysAway, 5);
    });

    test('the window: today + 30 days is in, the day after is not', () {
      final o = upcomingBills([
        bill('Last day', DateTime(2026, 4, 14)),
        bill('Day after', DateTime(2026, 4, 15)),
      ], today);
      expect(names(o.upcoming), ['Last day']);
      expect(names(o.later), ['Day after']);
      expect(o.totals.single.totalMinor, 1000);
      expect(o.totals.single.payments, 1);
    });

    test('a weekly bill counts every payment in the window', () {
      final o = upcomingBills([
        bill('Cleaner', DateTime(2026, 3, 16), rule: weekly, amount: 2500),
      ], today);
      final d = o.upcoming.single;
      // 16, 23, 30 Mar, 6 and 13 Apr.
      expect(d.inWindow, 5);
      expect(d.windowMinor, 12500);
      expect(d.missed, 0);
      expect(o.totals.single.totalMinor, 12500);
    });

    test('a bill several periods behind: every missed payment counted', () {
      // Due 10 Jan, not paid since: 10 Jan, 10 Feb, 10 Mar missed, 10 Apr
      // coming in the window.
      final o = upcomingBills([
        bill('Phone', DateTime(2026, 1, 10), amount: 3000),
      ], today);
      final d = o.overdue.single;
      expect(d.missed, 3);
      expect(d.inWindow, 4);
      expect(o.totals.single.totalMinor, 12000);
    });

    test('a bill on the 31st after a short month is counted on its own '
        'dates', () {
      final o = upcomingBills([
        bill(
          'Rent',
          DateTime(2026, 2, 28),
          start: DateTime(2026, 1, 31),
          amount: 100000,
        ),
      ], today);
      final d = o.overdue.single;
      // 28 Feb missed, 31 Mar in the window (not 28 Mar).
      expect(d.missed, 1);
      expect(d.inWindow, 2);
    });

    test('a series anchored at 01:00 (a zone whose clocks go forward at '
        'midnight) counts each date once', () {
      final o = upcomingBills([
        bill(
          'Cleaner',
          DateTime(2026, 3, 16),
          rule: weekly,
          start: DateTime(2026, 3, 9, 1),
          amount: 2500,
        ),
      ], today);
      final d = o.upcoming.single;
      // 16, 23, 30 Mar, 6 and 13 Apr: the 9th (before the due date) is
      // left out, the 16th counted once.
      expect(d.inWindow, 5);
      expect(d.missed, 0);
    });

    test('totals per side, currency and direction: never added together, '
        'also when both sides are shown', () {
      final o = upcomingBills(
        [
          bill('Rent', DateTime(2026, 3, 20), amount: 100000),
          bill('Internet', DateTime(2026, 3, 22), amount: 5000),
          bill('Flat abroad', DateTime(2026, 3, 22), currency: 'EUR'),
          bill(
            'Software',
            DateTime(2026, 3, 18),
            env: LifeEnvironment.work,
            amount: 3000,
          ),
          bill(
            'Retainer',
            DateTime(2026, 3, 25),
            env: LifeEnvironment.work,
            direction: MoneyDirection.income,
            amount: 50000,
          ),
          bill('Paused', DateTime(2026, 3, 20), active: false),
          bill('Far off', DateTime(2026, 6, 1)),
        ],
        today,
        first: 'USD',
      );
      expect(
        [
          for (final t in o.totals)
            '${t.environment.name} ${t.currency} ${t.direction.name} '
                '${t.totalMinor} ${t.payments}',
        ],
        [
          'work USD expense 3000 1',
          'work USD income 50000 1',
          'personal USD expense 105000 2',
          'personal EUR expense 1000 1',
        ],
      );
    });

    test('the default currency leads within a side', () {
      final o = upcomingBills(
        [
          bill('A', DateTime(2026, 3, 20), currency: 'USD'),
          bill('B', DateTime(2026, 3, 20), currency: 'EUR'),
        ],
        today,
        first: 'EUR',
      );
      expect([for (final t in o.totals) t.currency], ['EUR', 'USD']);
    });

    test('nothing due: no totals', () {
      final o = upcomingBills([bill('Far', DateTime(2026, 9, 1))], today);
      expect(o.totals, isEmpty);
      expect(upcomingBills(const [], today).totals, isEmpty);
    });
  });

  group('BillDraft', () {
    BillDraft fresh() => BillDraft.fresh(
      environment: LifeEnvironment.personal,
      currency: 'USD',
      today: today,
    ).copyWith(name: 'Rent', amount: '1,200');

    test('a fresh one is a monthly expense on today', () {
      final d = BillDraft.fresh(
        environment: null,
        currency: 'EUR',
        today: DateTime(2026, 3, 15, 10, 30),
      );
      expect(d.due, DateTime(2026, 3, 15));
      expect(d.repeat, BillRepeat.monthly);
      expect(d.every, '1');
      expect(d.direction, MoneyDirection.expense);
      expect(d.isSubscription, isFalse);
    });

    test('problems say what to fix, one at a time', () {
      expect(fresh().problem, isNull);
      expect(fresh().copyWith(name: ' ').problem, contains('name'));
      expect(
        BillDraft.fresh(
          environment: null,
          currency: 'USD',
          today: today,
        ).copyWith(name: 'Rent', amount: '5').problem,
        contains('Work or Personal'),
      );
      expect(fresh().copyWith(amount: '').problem, contains('how much'));
      expect(
        fresh().copyWith(amount: '-5').problem,
        contains('without a sign'),
      );
      expect(fresh().copyWith(amount: '0').problem, contains('above zero'));
      expect(fresh().copyWith(currency: 'US').problem, contains('currency'));
      expect(fresh().copyWith(every: '0').problem, contains('1 to 99'));
      expect(fresh().copyWith(every: 'x').problem, contains('1 to 99'));
    });

    test('the rule and the preview follow what is chosen', () {
      final d = fresh().copyWith(repeat: BillRepeat.monthly, every: '3');
      expect(
        d.rule,
        const RecurrenceRule(
          frequency: RecurrenceFrequency.monthly,
          interval: 3,
        ),
      );
      expect(d.preview, 'Saves as 1,200.00 USD, every 3 months');
      expect(
        fresh().copyWith(repeat: BillRepeat.weekly).preview,
        'Saves as 1,200.00 USD, every week',
      );
      expect(fresh().copyWith(amount: '').preview, isNull);
    });

    test('a bill as it is, and whether anything changed', () {
      final b = bill(
        'Internet',
        DateTime(2026, 4, 3),
        amount: 6050,
        currency: 'EUR',
        rule: weekly.copyWith(interval: 2),
      );
      final d = BillDraft.of(b);
      expect(d.amount, '60.50');
      expect(d.repeat, BillRepeat.weekly);
      expect(d.every, '2');
      expect(d.due, DateTime(2026, 4, 3));
      expect(d.differsFrom(d.copyWith(name: ' Internet ')), isFalse);
      expect(d.differsFrom(d.copyWith(isSubscription: true)), isTrue);
      expect(d.differsFrom(d.copyWith(due: DateTime(2026, 4, 4))), isTrue);
    });

    test('how often in words', () {
      expect(billRepeatWords(monthly.encode()), 'Every month');
      expect(
        billRepeatWords(weekly.copyWith(interval: 2).encode()),
        'Every 2 weeks',
      );
      expect(billRepeatWords('not json'), 'Repeats: not readable');
    });
  });
}
