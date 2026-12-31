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

  /// Reserves [reservedMicros] (the request's worst case) for a request to
  /// [model] from [feature], made [at], before it's sent, and returns the
  /// row's id. Until [finish] it counts against the month at that amount,
  /// so a crash mid-request never makes the month's spend look lower.
  Future<String> recordPending({
    required String model,
    required String feature,
    required int reservedMicros,
    required DateTime at,
  }) async {
    final row = await _db
        .into(_db.aiUsage)
        .insertReturning(
          AiUsageCompanion.insert(
            model: model,
            feature: feature,
            costMicros: Value(reservedMicros < 0 ? 0 : reservedMicros),
            status: const Value(AiUsageStatus.pending),
            createdAt: Value(at),
            updatedAt: Value(at),
          ),
        );
    return row.id;
  }

  /// Settles the pending row [id]: [status] ([AiUsageStatus.ok] or
  /// [AiUsageStatus.error]), what it cost ([costMicros]), the token counts
  /// when the API reported them (null keeps the row's zeros), the [model]
  /// that answered when known, the error kind and how long it took. False
  /// when the row is gone (a restored backup replaced the table).
  Future<bool> finish(
    String id, {
    required String status,
    required int costMicros,
    int? inputTokens,
    int? outputTokens,
    int? cacheReadTokens,
    int? cacheWriteTokens,
    String? model,
    String? errorType,
    required int latencyMs,
  }) async {
    Value<int> count(int? n) =>
        n == null ? const Value.absent() : Value(n < 0 ? 0 : n);
    final written =
        await (_db.update(_db.aiUsage)..where((u) => u.id.equals(id))).write(
          AiUsageCompanion(
            status: Value(status),
            costMicros: Value(costMicros < 0 ? 0 : costMicros),
            inputTokens: count(inputTokens),
            outputTokens: count(outputTokens),
            cacheReadTokens: count(cacheReadTokens),
            cacheWriteTokens: count(cacheWriteTokens),
            model: model == null ? const Value.absent() : Value(model),
            errorType: Value(errorType),
            latencyMs: Value(latencyMs < 0 ? 0 : latencyMs),
          ),
        );
    return written > 0;
  }

  /// The part of the spend recorded with a date after [today] (from local
  /// midnight at the end of [today] on): written while the PC's clock was
  /// ahead. Such rows count in every month until their date; Settings shows
  /// this amount so they can be moved to now. Negative costs are left out,
  /// as in [monthSpend].
  Future<int> futureSpendMicros(DateTime today) =>
      _futureQuery(today).getSingle().then((r) => r.read(_sum) ?? 0);

  /// [futureSpendMicros], again whenever the table changes.
  Stream<int> watchFutureSpendMicros(DateTime today) => _futureQuery(
    today,
  ).watchSingle().map((r) => r.read(_sum) ?? 0).distinct();

  /// Gives every row dated after [now]'s day the date [now], so it still
  /// counts this month and stops counting once the month is over. Returns
  /// how many rows moved (0 when there were none).
  Future<int> moveFutureRowsTo(DateTime now) =>
      (_db.update(_db.aiUsage)
            ..where((u) => u.createdAt.isBiggerOrEqualValue(_dayAfter(now))))
          .write(AiUsageCompanion(createdAt: Value(now)));

  /// Local midnight at the end of [day].
  static DateTime _dayAfter(DateTime day) =>
      DateTime(day.year, day.month, day.day + 1);

  Selectable<TypedResult> _futureQuery(DateTime today) {
    final u = _db.aiUsage;
    return _db.selectOnly(u)
      ..addColumns([_sum])
      ..where(
        u.createdAt.isBiggerOrEqualValue(_dayAfter(today)) &
            u.costMicros.isBiggerThanValue(0),
      );
  }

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
