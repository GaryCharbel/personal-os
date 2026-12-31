import 'package:drift/drift.dart';

import '../../core/utils/dates.dart';
import '../../core/utils/money.dart';
import '../../domain/models/recurrence_rule.dart';
import '../db/app_database.dart';
import 'finance_repository.dart';

/// The longest bill name kept (the table's limit).
const maxBillNameLength = 120;

/// The most units between two payments ("every 99 months").
const maxBillInterval = 99;

/// Why a bill with these values can't be saved, said so it can be fixed;
/// null when it can. Values left out aren't checked (the editor asks for
/// them one at a time). Amounts follow the same bounds as transactions.
/// Pure.
String? billProblem({
  required String name,
  int? amountMinor,
  String? currency,
  String category = '',
  RecurrenceRule? rule,
}) {
  final n = name.trim();
  if (n.isEmpty) {
    return 'Give the bill a name, for example Rent or Internet.';
  }
  if (n.length > maxBillNameLength) {
    return 'The name is too long. Keep it under $maxBillNameLength '
        'characters.';
  }
  if (currency != null && normalizeCurrency(currency) == null) {
    return '“${currency.trim()}” isn’t a currency code. Use three letters, '
        'for example USD or EUR.';
  }
  if (amountMinor != null) {
    final problem = transactionProblem(
      amountMinor: amountMinor,
      currency: currency ?? 'USD',
      day: '2000-01-01',
      category: category,
    );
    if (problem != null) return problem;
  } else if (category.trim().length > maxCategoryLength) {
    return 'The category is too long. Keep it under $maxCategoryLength '
        'characters.';
  }
  if (rule != null) {
    if (rule.interval < 1 || rule.interval > maxBillInterval) {
      return 'Every 1 to $maxBillInterval weeks, months or years: type how '
          'often it repeats.';
    }
    if (rule.count != null || rule.until != null) {
      return 'A bill repeats until it’s paused or deleted: leave out an end '
          'date or a number of times.';
    }
  }
  return null;
}

/// What marking a bill paid did, for its Undo: the bill and its payment
/// exactly as marking left them, and the due day the payment was recorded
/// on (the bill's due date before it moved on).
class BillPayment {
  const BillPayment({
    required this.bill,
    required this.transaction,
    required this.paidDue,
  });

  final RecurringItem bill;
  final MoneyTransaction transaction;
  final DateTime paidDue;
}

/// Bills and income that repeat (the RecurringItems table). Amounts are
/// whole minor units of their own currency. Due dates are instants at
/// local midnight (never day keys); the next one is always worked out
/// from the series' start, so a bill on the 31st stays on the 31st after
/// a short month.
class RecurringRepository {
  RecurringRepository(this._db);
  final AppDatabase _db;

  $RecurringItemsTable get _r => _db.recurringItems;
  $MoneyTransactionsTable get _t => _db.moneyTransactions;

  /// The bills that aren't deleted (paused ones included, so they can be
  /// resumed) on [env]'s side, or both when null; the soonest due first.
  Stream<List<RecurringItem>> watchActive(LifeEnvironment? env) {
    final s = _db.select(_r)..where((r) => r.deletedAt.isNull());
    if (env != null) s.where((r) => r.environment.equalsValue(env));
    s.orderBy([
      (r) => OrderingTerm.asc(r.nextDue),
      (r) => OrderingTerm.asc(r.name),
    ]);
    return s.watch();
  }

  Future<RecurringItem?> getBill(String id) =>
      (_db.select(_r)..where((r) => r.id.equals(id))).getSingleOrNull();

  /// Bill [id] when it's there to change (not deleted).
  Future<RecurringItem?> _live(String id) async {
    final b = await getBill(id);
    return b == null || b.deletedAt != null ? null : b;
  }

  /// Throws a [FinanceException] saying what to fix when these values
  /// can't be saved.
  static void _check(
    String name,
    int amountMinor,
    String currency,
    String category,
    RecurrenceRule rule,
  ) {
    final problem = billProblem(
      name: name,
      amountMinor: amountMinor,
      currency: currency,
      category: category,
      rule: rule,
    );
    if (problem != null) throw FinanceException(problem);
  }

  static String _category(String category) {
    final c = category.trim();
    return c.isEmpty ? 'Bills' : c;
  }

  /// [d]'s day at local midnight: how due dates are kept.
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// The last instant of [d]'s day. The next date is looked for after the
  /// whole due day, not after its midnight: a series that started on a day
  /// whose midnight is skipped (a zone whose clocks go forward at
  /// midnight) keeps 01:00 for every later date, and that day's 01:00 is
  /// after its 00:00, so the same day would come back.
  static DateTime _endOfDay(DateTime d) =>
      DateTime(d.year, d.month, d.day + 1).subtract(const Duration(seconds: 1));

  /// Where a series due next on [due] starts when only its [rule] changed:
  /// on a day of the month the old series kept ([seriesDay]) when [due] was
  /// pulled back to a shorter month's last day, so a bill on the 31st now
  /// due on the 28th stays on the 31st. The start is the latest month
  /// before [due], a whole number of periods back, that has that day and
  /// from which [due] is still a date of the series; otherwise [due]
  /// itself.
  static DateTime _restartAt(DateTime due, int seriesDay, RecurrenceRule rule) {
    final months = switch (rule.frequency) {
      RecurrenceFrequency.monthly => rule.interval,
      RecurrenceFrequency.yearly => rule.interval * 12,
      _ => 0,
    };
    if (months < 1 || seriesDay <= due.day) return due;
    for (var k = 1; k <= 48; k++) {
      final first = DateTime(due.year, due.month - k * months);
      if (DateTime(first.year, first.month + 1, 0).day < seriesDay) continue;
      final start = DateTime(first.year, first.month, seriesDay);
      final hit = rule.between(start, due, due.add(const Duration(days: 1)));
      if (hit.isNotEmpty && hit.first.isSameDay(due)) return start;
    }
    return due;
  }

  /// Adds a bill first due on [firstDue]'s day and returns its id. An
  /// empty [category] is "Bills". Throws a [FinanceException] when a value
  /// can't be saved.
  Future<String> create({
    required LifeEnvironment environment,
    MoneyDirection direction = MoneyDirection.expense,
    required String name,
    required int amountMinor,
    required String currency,
    String category = '',
    required RecurrenceRule rule,
    required DateTime firstDue,
    bool isSubscription = false,
  }) async {
    _check(name, amountMinor, currency, category, rule);
    final id = newId();
    final due = _day(firstDue);
    await _db
        .into(_r)
        .insert(
          RecurringItemsCompanion.insert(
            id: Value(id),
            environment: environment,
            direction: Value(direction),
            name: name.trim(),
            amountMinor: amountMinor,
            currency: Value(normalizeCurrency(currency)!),
            category: Value(_category(category)),
            recurrence: rule.encode(),
            seriesStart: due,
            nextDue: due,
            isSubscription: Value(isSubscription),
          ),
        );
    return id;
  }

  /// Changes bill [id] to these values, due next on [nextDue]'s day. A new
  /// date starts the series again on it; a new rule alone keeps the
  /// series' day of the month, and a change of anything else keeps the
  /// series (either way a bill on the 31st now due on 28 February stays on
  /// the 31st). False when it's gone or deleted;
  /// throws a [FinanceException] when a value can't be saved.
  Future<bool> update(
    String id, {
    required LifeEnvironment environment,
    required MoneyDirection direction,
    required String name,
    required int amountMinor,
    required String currency,
    required String category,
    required RecurrenceRule rule,
    required DateTime nextDue,
    required bool isSubscription,
  }) async {
    _check(name, amountMinor, currency, category, rule);
    final due = _day(nextDue);
    final encoded = rule.encode();
    return _db.transaction(() async {
      final was = await _live(id);
      if (was == null) return false;
      final sameDay = was.nextDue.isSameDay(due);
      final ruleChanged = RecurrenceRule.decode(was.recurrence) != rule;
      // A new date starts the series on it; a new rule alone keeps the
      // series' day of the month.
      final DateTime? start = !sameDay
          ? due
          : ruleChanged
          ? _restartAt(due, was.seriesStart.day, rule)
          : null;
      await (_db.update(_r)..where((r) => r.id.equals(id))).write(
        RecurringItemsCompanion(
          environment: Value(environment),
          direction: Value(direction),
          name: Value(name.trim()),
          amountMinor: Value(amountMinor),
          currency: Value(normalizeCurrency(currency)!),
          category: Value(_category(category)),
          recurrence: Value(encoded),
          nextDue: Value(due),
          seriesStart: start == null ? const Value.absent() : Value(start),
          isSubscription: Value(isSubscription),
          updatedAt: Value(DateTime.now()),
        ),
      );
      return true;
    });
  }

  /// Pauses bill [id] ([active] false: it stops being due) or resumes it.
  /// Resuming a bill whose date has passed moves it to its next date from
  /// [today] on (today included): anything due before that, also what was
  /// overdue before the pause, is not counted. False when it's gone or deleted.
  Future<bool> setActive(String id, bool active, {required DateTime today}) =>
      _db.transaction(() async {
        final was = await _live(id);
        if (was == null) return false;
        var due = was.nextDue;
        final day = _day(today);
        if (active && !was.active && due.isBefore(day)) {
          final rule = RecurrenceRule.decode(was.recurrence);
          // Strictly after the instant before today: today's date counts.
          final next = rule?.nextAfter(
            was.seriesStart,
            day.subtract(const Duration(seconds: 1)),
          );
          if (next != null) due = _day(next);
        }
        await (_db.update(_r)..where((r) => r.id.equals(id))).write(
          RecurringItemsCompanion(
            active: Value(active),
            nextDue: Value(due),
            updatedAt: Value(DateTime.now()),
          ),
        );
        return true;
      });

  /// Deletes bill [id] (it can be restored). Its past payments stay as
  /// they are. False when it's already gone or deleted.
  Future<bool> softDelete(String id) => _db.transaction(() async {
    if (await _live(id) == null) return false;
    await (_db.update(_r)..where((r) => r.id.equals(id))).write(
      RecurringItemsCompanion(deletedAt: Value(DateTime.now())),
    );
    return true;
  });

  /// Brings a deleted bill back. False when it isn't deleted: then nothing
  /// is written.
  Future<bool> restore(String id) async {
    final n =
        await (_db.update(_r)
              ..where((r) => r.id.equals(id) & r.deletedAt.isNotNull()))
            .write(const RecurringItemsCompanion(deletedAt: Value(null)));
    return n > 0;
  }

  /// Records one payment of bill [id] and moves the bill to its next date,
  /// in one transaction: a transaction of the bill's amount, currency,
  /// direction, category and side, with the bill's name as its note, on
  /// the bill's due day (not today), linked to the bill. A bill several
  /// payments behind moves one date: each missed payment is marked on its
  /// own. Null when the bill is gone or deleted (nothing written); throws a
  /// [FinanceException] when it's paused or its repeats can't be read.
  Future<BillPayment?> markPaid(String id) => _db.transaction(() async {
    final b = await _live(id);
    if (b == null) return null;
    if (!b.active) {
      throw FinanceException(
        '${b.name} is paused, so nothing was recorded. Resume it first, '
        'or add the payment in the Month view.',
      );
    }
    final rule = RecurrenceRule.decode(b.recurrence);
    final paidDue = _day(b.nextDue);
    final next = rule?.nextAfter(b.seriesStart, _endOfDay(paidDue));
    // Guard: the bill must move to a later day, or every press would record
    // the same payment again.
    if (next == null || !_day(next).isAfter(paidDue)) {
      throw FinanceException(
        'Couldn’t work out when ${b.name} is due next, so nothing was '
        'recorded. Edit the bill, check its next due date and how often it '
        'repeats, then try again.',
      );
    }
    final txId = newId();
    await _db
        .into(_t)
        .insert(
          MoneyTransactionsCompanion.insert(
            id: Value(txId),
            environment: b.environment,
            direction: b.direction,
            amountMinor: b.amountMinor,
            currency: Value(b.currency),
            category: Value(b.category),
            description: Value(b.name),
            day: dayKey(paidDue),
            recurringId: Value(b.id),
          ),
        );
    await (_db.update(_r)..where((r) => r.id.equals(id))).write(
      RecurringItemsCompanion(
        nextDue: Value(_day(next)),
        updatedAt: Value(DateTime.now()),
      ),
    );
    // Read back as stored, so Undo can tell whether either changed since.
    final tx = await (_db.select(
      _t,
    )..where((t) => t.id.equals(txId))).getSingle();
    return BillPayment(
      bill: (await getBill(id))!,
      transaction: tx,
      paidDue: paidDue,
    );
  });

  /// Undoes [p]: deletes exactly the payment it recorded (for good: it
  /// never goes to the Archive) and puts the bill's due date back, in one
  /// transaction. Only when neither was changed since (the payment edited
  /// or deleted, the bill edited, paid again, paused or deleted): then
  /// nothing is written and the result is false.
  Future<bool> undoMarkPaid(BillPayment p) => _db.transaction(() async {
    final bill = await getBill(p.bill.id);
    final tx = await (_db.select(
      _t,
    )..where((t) => t.id.equals(p.transaction.id))).getSingleOrNull();
    if (bill != p.bill || tx != p.transaction) return false;
    // A Finance entry has nothing of its own today. If entries ever get
    // attachments or history, this delete must go through the Archive's
    // purge (ArchivePurgeRepository) so those go with it.
    await (_db.delete(_t)..where((t) => t.id.equals(tx!.id))).go();
    await (_db.update(_r)..where((r) => r.id.equals(bill!.id))).write(
      RecurringItemsCompanion(
        nextDue: Value(p.paidDue),
        updatedAt: Value(DateTime.now()),
      ),
    );
    return true;
  });
}
