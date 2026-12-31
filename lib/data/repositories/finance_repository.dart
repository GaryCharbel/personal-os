import 'package:drift/drift.dart';

import '../../core/utils/money.dart';
import '../db/app_database.dart';

/// A transaction can't be saved as given: [message] says why and what to
/// do.
class FinanceException implements Exception {
  const FinanceException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// One line of a period's totals: everything of one [direction] in one
/// [currency] on one side ([environment]), added up by SQLite.
typedef MoneyTotal = ({
  LifeEnvironment environment,
  MoneyDirection direction,
  String currency,
  int totalMinor,
});

/// One category's total in a period: everything of one [direction] in one
/// [currency] on one side ([environment]) written under [category],
/// added up by SQLite, and how many entries ([count]) that is. [category]
/// is null for entries with no category (empty, or only spaces): they
/// form their own group rather than being left out.
typedef CategoryTotal = ({
  LifeEnvironment environment,
  MoneyDirection direction,
  String currency,
  String? category,
  int totalMinor,
  int count,
});

/// One calendar month's total: everything of one [direction] in one
/// [currency] on one side ([environment]) on the days of [month]
/// (yyyy-MM), added up by SQLite.
typedef MonthTotal = ({
  LifeEnvironment environment,
  MoneyDirection direction,
  String currency,
  String month,
  int totalMinor,
});

/// A category as it has been written, and how many transactions use it.
typedef CategoryUse = ({String category, int uses});

/// The longest category kept.
const maxCategoryLength = 60;

/// The longest note kept on a transaction.
const maxNoteLength = 500;

final _dayKey = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Why a transaction with these values can't be saved, said so it can be
/// fixed; null when it can. Pure.
String? transactionProblem({
  required int amountMinor,
  required String currency,
  required String day,
  String category = '',
}) {
  if (amountMinor <= 0) {
    return 'The amount must be above zero. Type how much, for example 12.50.';
  }
  if (amountMinor > maxMinor) {
    return 'That amount is too large to keep. Check the figure and type it '
        'again.';
  }
  if (normalizeCurrency(currency) == null) {
    return '“${currency.trim()}” isn’t a currency code. Use three letters, '
        'for example USD or EUR.';
  }
  if (!_isDay(day)) return 'Pick the day it happened.';
  if (category.trim().length > maxCategoryLength) {
    return 'The category is too long. Keep it under $maxCategoryLength '
        'characters.';
  }
  return null;
}

/// Whether [day] is a real calendar day written yyyy-MM-dd.
bool _isDay(String day) {
  if (!_dayKey.hasMatch(day)) return false;
  final p = day.split('-').map(int.parse).toList();
  final d = DateTime(p[0], p[1], p[2]);
  return d.year == p[0] && d.month == p[1] && d.day == p[2];
}

/// Income and expenses. Amounts are whole minor units of their own
/// currency; totals are added up per currency and never converted.
class FinanceRepository {
  FinanceRepository(this._db);
  final AppDatabase _db;

  $MoneyTransactionsTable get _t => _db.moneyTransactions;

  /// The transactions from [fromDay] up to (not including) [toDayExclusive]
  /// (yyyy-MM-dd), on [env]'s side or both when null; newest day first,
  /// and within a day the latest added first.
  Stream<List<MoneyTransaction>> watchMonth(
    String fromDay,
    String toDayExclusive,
    LifeEnvironment? env,
  ) {
    final s = _db.select(_t)
      ..where(
        (t) =>
            t.deletedAt.isNull() &
            t.day.isBiggerOrEqualValue(fromDay) &
            t.day.isSmallerThanValue(toDayExclusive),
      );
    if (env != null) s.where((t) => t.environment.equalsValue(env));
    s.orderBy([
      (t) => OrderingTerm.desc(t.day),
      (t) => OrderingTerm.desc(t.createdAt),
      // Added within the same second (times are kept to the second): the
      // later insert first.
      (t) => OrderingTerm.desc(t.rowId),
    ]);
    return s.watch();
  }

  /// The same period's totals, one line per side, direction and currency,
  /// added up in SQL: never across currencies, never income with expenses,
  /// never Work with Personal (also when both sides are shown).
  Stream<List<MoneyTotal>> watchTotals(
    String fromDay,
    String toDayExclusive,
    LifeEnvironment? env,
  ) {
    final total = _t.amountMinor.sum();
    final q = _db.selectOnly(_t)
      ..addColumns([_t.environment, _t.direction, _t.currency, total])
      ..where(
        _t.deletedAt.isNull() &
            _t.day.isBiggerOrEqualValue(fromDay) &
            _t.day.isSmallerThanValue(toDayExclusive),
      )
      ..groupBy([_t.environment, _t.direction, _t.currency])
      ..orderBy([
        OrderingTerm.asc(_t.currency),
        OrderingTerm.asc(_t.direction),
      ]);
    if (env != null) q.where(_t.environment.equalsValue(env));
    return q.watch().map(
      (rows) => [
        for (final r in rows)
          (
            environment: r.readWithConverter(_t.environment)!,
            direction: r.readWithConverter(_t.direction)!,
            currency: r.read(_t.currency)!,
            totalMinor: r.read(total) ?? 0,
          ),
      ],
    );
  }

  /// The same period's totals per category ([watchTotals]'s lines split
  /// by category), added up in SQL: never across currencies, directions
  /// or sides. Spaces around a category are ignored; capitals are kept
  /// (merging spellings is the caller's, in Dart). Ordered by side (Work
  /// first), currency, direction, then category with "no category" first.
  /// A group's total must stay below 2^63 minor units (about 9,000 entries
  /// of the largest amount kept); past that SQLite reports an overflow.
  Stream<List<CategoryTotal>> watchCategoryTotals(
    String fromDay,
    String toDayExclusive,
    LifeEnvironment? env,
  ) {
    final category = _t.category.trim();
    final total = _t.amountMinor.sum();
    final count = _t.id.count();
    final q = _period(fromDay, toDayExclusive, env)
      ..addColumns([
        _t.environment,
        _t.direction,
        _t.currency,
        category,
        total,
        count,
      ])
      ..groupBy([_t.environment, _t.direction, _t.currency, category])
      ..orderBy([
        OrderingTerm.desc(_t.environment),
        OrderingTerm.asc(_t.currency),
        OrderingTerm.asc(_t.direction),
        OrderingTerm.asc(category),
      ]);
    return q.watch().map(
      (rows) => [
        for (final r in rows)
          (
            environment: r.readWithConverter(_t.environment)!,
            direction: r.readWithConverter(_t.direction)!,
            currency: r.read(_t.currency)!,
            category: switch (r.read(category)) {
              null || '' => null,
              final String c => c,
            },
            totalMinor: r.read(total) ?? 0,
            count: r.read(count) ?? 0,
          ),
      ],
    );
  }

  /// The totals per calendar month of the days from [fromDay] up to (not
  /// including) [toDayExclusive], one line per side, direction, currency
  /// and month (the yyyy-MM part of the day key), added up in SQL: never
  /// across currencies, directions or sides. Months with nothing have no
  /// line (the caller fills them in). Ordered by side (Work first),
  /// currency, direction, then month. The overflow limit is
  /// [watchCategoryTotals]'s.
  Stream<List<MonthTotal>> watchMonthlyTotals(
    String fromDay,
    String toDayExclusive,
    LifeEnvironment? env,
  ) {
    final month = _t.day.substr(1, 7);
    final total = _t.amountMinor.sum();
    final q = _period(fromDay, toDayExclusive, env)
      ..addColumns([_t.environment, _t.direction, _t.currency, month, total])
      ..groupBy([_t.environment, _t.direction, _t.currency, month])
      ..orderBy([
        OrderingTerm.desc(_t.environment),
        OrderingTerm.asc(_t.currency),
        OrderingTerm.asc(_t.direction),
        OrderingTerm.asc(month),
      ]);
    return q.watch().map(
      (rows) => [
        for (final r in rows)
          (
            environment: r.readWithConverter(_t.environment)!,
            direction: r.readWithConverter(_t.direction)!,
            currency: r.read(_t.currency)!,
            month: r.read(month)!,
            totalMinor: r.read(total) ?? 0,
          ),
      ],
    );
  }

  /// The live entries from [fromDay] up to (not including)
  /// [toDayExclusive] on [env]'s side (both when null), for a total; the
  /// side and day filter is what idx_transactions_env_day serves.
  JoinedSelectStatement<$MoneyTransactionsTable, MoneyTransaction> _period(
    String fromDay,
    String toDayExclusive,
    LifeEnvironment? env,
  ) {
    final q = _db.selectOnly(_t)
      ..where(
        _t.deletedAt.isNull() &
            _t.day.isBiggerOrEqualValue(fromDay) &
            _t.day.isSmallerThanValue(toDayExclusive),
      );
    if (env != null) q.where(_t.environment.equalsValue(env));
    return q;
  }

  /// The categories used on [env]'s side (both when null), as written,
  /// with how often; deleted transactions don't count. Similar spellings
  /// are merged by the caller (SQLite folds ASCII case only).
  Stream<List<CategoryUse>> watchCategories(LifeEnvironment? env) {
    final uses = _t.id.count();
    final q = _db.selectOnly(_t)
      ..addColumns([_t.category, uses])
      ..where(_t.deletedAt.isNull())
      ..groupBy([_t.category]);
    if (env != null) q.where(_t.environment.equalsValue(env));
    return q.watch().map(
      (rows) => [
        for (final r in rows)
          (category: r.read(_t.category)!, uses: r.read(uses) ?? 0),
      ],
    );
  }

  Future<MoneyTransaction?> getTransaction(String id) =>
      (_db.select(_t)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// The transaction [id] when it's there to change (not deleted).
  Future<MoneyTransaction?> _live(String id) async {
    final t = await getTransaction(id);
    return t == null || t.deletedAt != null ? null : t;
  }

  /// Throws a [FinanceException] saying what to fix when these values
  /// can't be saved.
  void _check(int amountMinor, String currency, String day, String category) {
    final problem = transactionProblem(
      amountMinor: amountMinor,
      currency: currency,
      day: day,
      category: category,
    );
    if (problem != null) throw FinanceException(problem);
  }

  static String _category(String category) {
    final c = category.trim();
    return c.isEmpty ? 'General' : c;
  }

  /// Adds a transaction and returns its id. An empty [category] is
  /// "General". Throws a [FinanceException] when a value can't be saved.
  Future<String> create({
    required LifeEnvironment environment,
    required MoneyDirection direction,
    required int amountMinor,
    required String currency,
    required String day,
    String category = '',
    String note = '',
  }) async {
    _check(amountMinor, currency, day, category);
    final id = newId();
    await _db
        .into(_t)
        .insert(
          MoneyTransactionsCompanion.insert(
            id: Value(id),
            environment: environment,
            direction: direction,
            amountMinor: amountMinor,
            currency: Value(normalizeCurrency(currency)!),
            category: Value(_category(category)),
            description: Value(note.trim()),
            day: day,
          ),
        );
    return id;
  }

  /// Changes transaction [id] to these values. Only a real change is
  /// written (and moves its "updated" time). False when it's gone or
  /// deleted; throws a [FinanceException] when a value can't be saved.
  Future<bool> update(
    String id, {
    required LifeEnvironment environment,
    required MoneyDirection direction,
    required int amountMinor,
    required String currency,
    required String day,
    String category = '',
    String note = '',
  }) async {
    _check(amountMinor, currency, day, category);
    final code = normalizeCurrency(currency)!;
    final cat = _category(category);
    final text = note.trim();
    return _db.transaction(() async {
      final was = await _live(id);
      if (was == null) return false;
      final same =
          was.environment == environment &&
          was.direction == direction &&
          was.amountMinor == amountMinor &&
          was.currency == code &&
          was.day == day &&
          was.category == cat &&
          was.description == text;
      if (same) return true;
      await (_db.update(_t)..where((t) => t.id.equals(id))).write(
        MoneyTransactionsCompanion(
          environment: Value(environment),
          direction: Value(direction),
          amountMinor: Value(amountMinor),
          currency: Value(code),
          day: Value(day),
          category: Value(cat),
          description: Value(text),
          updatedAt: Value(DateTime.now()),
        ),
      );
      return true;
    });
  }

  /// Deletes transaction [id] (it can be restored). False when it's
  /// already gone or deleted.
  Future<bool> softDelete(String id) => _db.transaction(() async {
    if (await _live(id) == null) return false;
    await (_db.update(_t)..where((t) => t.id.equals(id))).write(
      MoneyTransactionsCompanion(deletedAt: Value(DateTime.now())),
    );
    return true;
  });

  /// Brings a deleted transaction back onto its month. False when it isn't
  /// deleted (already back, or deleted for good): then nothing is written.
  /// Deleting one forever is the Archive's (ArchivePurgeRepository).
  Future<bool> restore(String id) async {
    final n =
        await (_db.update(_t)
              ..where((t) => t.id.equals(id) & t.deletedAt.isNotNull()))
            .write(const MoneyTransactionsCompanion(deletedAt: Value(null)));
    return n > 0;
  }

  /// Deleted transactions (the Archive's), the most recently deleted first.
  Stream<List<MoneyTransaction>> watchDeleted() =>
      (_db.select(_t)
            ..where((t) => t.deletedAt.isNotNull())
            ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]))
          .watch();
}
