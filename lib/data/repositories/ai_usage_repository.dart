import 'package:drift/drift.dart';

import '../db/app_database.dart';

/// The values of `ai_usage.status`.
abstract final class AiUsageStatus {
  /// Finished; `cost_micros` is what its usage cost.
  static const ok = 'ok';

  /// Failed; `cost_micros` is what was billed before it failed (often 0).
  static const error = 'error';

  /// Sent or about to be, not finished: `cost_micros` holds its reserved
  /// worst case until it finishes, so a crash mid-request never lets the
  /// month's spend look lower than it may be.
  static const pending = 'pending';
}

/// This month's AI spend: [settledMicros] from finished requests (failed
/// ones included) and [pendingMicros] reserved for unfinished ones.
class MonthSpend {
  const MonthSpend({this.settledMicros = 0, this.pendingMicros = 0});

  final int settledMicros;
  final int pendingMicros;

  int get totalMicros => settledMicros + pendingMicros;

  @override
  bool operator ==(Object other) =>
      other is MonthSpend &&
      other.settledMicros == settledMicros &&
      other.pendingMicros == pendingMicros;

  @override
  int get hashCode => Object.hash(settledMicros, pendingMicros);
}

/// What AI requests have cost, from the `ai_usage` table.
class AiUsageRepository {
  AiUsageRepository(this._db);
  final AppDatabase _db;

  /// The spend of every row created from [from] (the start of the month
  /// the clock shows) on, split into settled and pending. There's no upper
  /// bound: a row stamped later than this month (the PC's clock was moved
  /// back) still counts, so turning the clock back never hides spend. A row
  /// with a negative cost (which the app never writes) is left out rather
  /// than lowering the total.
  Future<MonthSpend> monthSpend(DateTime from) =>
      _query(from).get().then(_spendOf);

  /// [monthSpend], again whenever the table changes.
  Stream<MonthSpend> watchMonthSpend(DateTime from) =>
      _query(from).watch().map(_spendOf).distinct();

  /// Everything counted against the month: settled plus pending.
  Future<int> monthSpendMicros(DateTime from) async =>
      (await monthSpend(from)).totalMicros;

  /// One instance, so a row's sum is read back with the same expression
  /// that selected it.
  late final Expression<int> _sum = _db.aiUsage.costMicros.sum();

  Selectable<TypedResult> _query(DateTime from) {
    final u = _db.aiUsage;
    return _db.selectOnly(u)
      ..addColumns([u.status, _sum])
      ..where(
        u.createdAt.isBiggerOrEqualValue(from) &
            u.costMicros.isBiggerThanValue(0),
      )
      ..groupBy([u.status]);
  }

  MonthSpend _spendOf(List<TypedResult> rows) {
    var settled = 0;
    var pending = 0;
    for (final r in rows) {
      final micros = r.read(_sum) ?? 0;
      if (r.read(_db.aiUsage.status) == AiUsageStatus.pending) {
        pending += micros;
      } else {
        settled += micros;
      }
    }
    return MonthSpend(settledMicros: settled, pendingMicros: pending);
  }
}
