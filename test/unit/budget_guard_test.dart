import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/ai_limits.dart';
import 'package:personal_os/domain/services/budget_guard.dart';

import '../helpers/gap_zone.dart';

/// $1 in micro-dollars.
const _dollar = 1000000;

void main() {
  const limits = AiLimits(warnAtCents: 4000, stopAtCents: 5000);
  final jan = DateTime(2027, 1, 20, 15);

  BudgetCheck check({
    int spent = 0,
    int pending = 0,
    int next = 0,
    AiLimits l = limits,
    bool locked = false,
    bool dayFirst = true,
    DateTime? now,
  }) => checkBudget(
    spentMicros: spent,
    pendingMicros: pending,
    nextCostMicros: next,
    limits: l,
    billingLocked: locked,
    now: now ?? jan,
    dayFirst: dayFirst,
  );

  group('the stop amount', () {
    test('a request that lands exactly on the limit is allowed', () {
      final c = check(spent: 49 * _dollar, next: _dollar);
      expect(c.verdict, isNot(BudgetVerdict.refused));
    });

    test('one micro-dollar over the limit is refused', () {
      final c = check(spent: 49 * _dollar, next: _dollar + 1);
      expect(c.verdict, BudgetVerdict.refused);
      expect(c.refusal, BudgetRefusal.wouldExceed);
      expect(c.message, contains(r'$50.00'));
      expect(c.message, contains('Max reply length'));
    });

    test('spend at the limit refuses even a free request, and says when '
        'it resets', () {
      final c = check(spent: 50 * _dollar);
      expect(c.verdict, BudgetVerdict.refused);
      expect(c.refusal, BudgetRefusal.limitReached);
      expect(
        c.message,
        "This month's AI spend has reached the \$50.00 limit. It resets on "
        '1 February.',
      );
    });

    test(r'below the $50 cap, the refusal says the limit can be raised', () {
      final c = check(
        spent: 20 * _dollar,
        l: const AiLimits(warnAtCents: 1000, stopAtCents: 2000),
      );
      expect(c.refusal, BudgetRefusal.limitReached);
      expect(c.message, contains(r'$20.00'));
      expect(c.message, contains('Settings › AI'));
      expect(c.message, contains(r'up to $50.00'));
    });

    test('the reset day follows the date format', () {
      final c = check(spent: 50 * _dollar, dayFirst: false);
      expect(c.message, contains('February 1'));
    });

    test('pending requests count at their reserved cost', () {
      // $30 settled + $19.50 still running + $0.60 next = $50.10.
      final c = check(
        spent: 30 * _dollar,
        pending: 19 * _dollar + _dollar ~/ 2,
        next: 600000,
      );
      expect(c.verdict, BudgetVerdict.refused);
      expect(c.refusal, BudgetRefusal.wouldExceed);
      // Without the pending one it would have gone through.
      expect(
        check(spent: 30 * _dollar, next: 600000).verdict,
        BudgetVerdict.allowed,
      );
    });

    test('pending spend alone can reach the limit', () {
      final c = check(pending: 50 * _dollar);
      expect(c.refusal, BudgetRefusal.limitReached);
    });
  });

  group('the warning', () {
    test('under the warn amount nothing is said', () {
      final c = check(spent: 10 * _dollar, next: _dollar);
      expect(c.verdict, BudgetVerdict.allowed);
      expect(c.message, isNull);
    });

    test('a request that reaches the warn amount goes through with a '
        'warning', () {
      final c = check(spent: 39 * _dollar, next: _dollar);
      expect(c.verdict, BudgetVerdict.warn);
      expect(c.message, contains(r'$40.00'));
      expect(c.message, contains(r'$50.00'));
    });

    test('one micro-dollar short of the warn amount is still quiet', () {
      final c = check(spent: 39 * _dollar, next: _dollar - 1);
      expect(c.verdict, BudgetVerdict.allowed);
    });
  });

  group('the billing lock', () {
    test('refuses whatever the spend, with what to do', () {
      final c = check(locked: true);
      expect(c.verdict, BudgetVerdict.refused);
      expect(c.refusal, BudgetRefusal.billingLocked);
      expect(c.message, contains('Claude Console'));
      expect(c.message, contains('Settings › AI'));
    });
  });

  group('spendMonth', () {
    test('runs from the first of the month to the first of the next, '
        'local midnight', () {
      final (from, to) = spendMonth(DateTime(2027, 1, 31, 23, 59));
      expect(from, DateTime(2027, 1, 1));
      expect(to, DateTime(2027, 2, 1));
    });

    test('December rolls into the next year', () {
      final (from, to) = spendMonth(DateTime(2026, 12, 31, 12));
      expect(from, DateTime(2026, 12, 1));
      expect(to, DateTime(2027, 1, 1));
    });

    test('a month whose first midnight is skipped by a clock change '
        'starts at the first instant of that day', () {
      // A zone whose clocks go forward at 00:00 on 1 April 2027.
      final zone = clocksForwardAt(2027, 4, 1, 0);
      final (from, to) = spendMonth(
        DateTime.utc(2027, 3, 31, 23, 59),
        local: zone,
      );
      expect(from, DateTime.utc(2027, 3, 1));
      expect(to, DateTime.utc(2027, 4, 1, 1));
      // The new month starts there: the first minute of April is in it.
      final (aprFrom, _) = spendMonth(DateTime.utc(2027, 4, 1, 1), local: zone);
      expect(aprFrom, to);
    });

    test('the spend resets when the month turns', () {
      // $50 spent in January doesn't count on 1 February: the caller sums
      // the new month, which is empty.
      final lateJan = check(
        spent: 50 * _dollar,
        now: DateTime(2027, 1, 31, 23),
      );
      expect(lateJan.verdict, BudgetVerdict.refused);
      final feb = check(now: DateTime(2027, 2, 1), next: _dollar);
      expect(feb.verdict, BudgetVerdict.allowed);
      expect(
        check(spent: 50 * _dollar, now: DateTime(2027, 2, 1)).message,
        contains('1 March'),
      );
    });
  });
}
