import 'package:drift/drift.dart';

import '../../domain/models/ai_limits.dart';
import '../../domain/services/budget_guard.dart' show spendMonth;
import '../../domain/services/spend_high_water.dart';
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

/// How old a pending row must be before it counts as left behind (a crash
/// mid-request, or a restored backup brought it back): the longest timeout
/// a request may wait, plus ten minutes. A request this session is still
/// running is never treated as left behind, however long it takes.
final stalePendingAfter = Duration(seconds: aiTimeoutSecondsRange.max + 600);

/// What [AiUsageRepository.recordPending] reserved for a request still
/// running in this session.
typedef _Reservation = ({String model, String feature, DateTime at});

/// This month's AI spend: [settledMicros] from finished requests (failed
/// ones included) and [pendingMicros] reserved for unfinished ones.
class MonthSpend {
  const MonthSpend({
    this.settledMicros = 0,
    this.pendingMicros = 0,
    this.carriedMicros = 0,
  });

  /// The settled spend in force: the database's sum plus [carriedMicros].
  final int settledMicros;
  final int pendingMicros;

  /// The part of [settledMicros] the database no longer holds: spend
  /// counted earlier this month whose rows a restored backup, another
  /// database file or rows deleted while the app was closed took away. It
  /// never shrinks as new spend settles; it resets with the new month (and
  /// a restore sets it so the figure stays what it was just before).
  final int carriedMicros;

  int get totalMicros => settledMicros + pendingMicros;

  @override
  bool operator ==(Object other) =>
      other is MonthSpend &&
      other.settledMicros == settledMicros &&
      other.pendingMicros == pendingMicros &&
      other.carriedMicros == carriedMicros;

  @override
  int get hashCode => Object.hash(settledMicros, pendingMicros, carriedMicros);
}

/// What AI requests have cost, from the `ai_usage` table.
///
/// With [highWater] (the app always passes it), the month's settled spend
/// is the database's sum plus a carried offset kept outside the database:
/// it never goes down within a month, so a restored backup, another
/// database file or lost rows can't lower it, and spend settled after
/// them counts in full.
class AiUsageRepository {
  AiUsageRepository(this._db, {SpendHighWater? highWater})
    : _highWater = highWater;
  final AppDatabase _db;
  final SpendHighWater? _highWater;

  /// The requests this session reserved and hasn't finished, by row id.
  final _running = <String, _Reservation>{};

  /// The spend of every row created from [from] (the start of the month
  /// the clock shows) on, split into settled and pending. There's no upper
  /// bound: a row stamped later than this month (the PC's clock was moved
  /// back) still counts, so turning the clock back never hides spend. A row
  /// with a negative cost (which the app never writes) is left out rather
  /// than lowering the total. The settled part includes the month's carry
  /// (see [MonthSpend.carriedMicros]).
  ///
  /// This, [watchMonthSpend] and `monthSpendProvider` are the month's spend
  /// every reader uses: the spend guard, Settings and the chat.
  Future<MonthSpend> monthSpend(DateTime from) =>
      _query(from).get().then((rows) => _spendOf(rows, from));

  /// [monthSpend], again whenever the table changes.
  Stream<MonthSpend> watchMonthSpend(DateTime from) =>
      _query(from).watch().map((rows) => _spendOf(rows, from)).distinct();

  /// Settles the pending rows left behind (see [settleStalePending]), then
  /// adds up the month [now] falls in, which records its settled spend
  /// outside the database too. Called at start ([atStart]: nothing can be
  /// running yet, so every pending row is left over, whatever its age) and
  /// after spend is settled, so the figure is kept even when nothing is
  /// showing the month.
  Future<MonthSpend> noteMonthSpend(
    DateTime now, {
    bool atStart = false,
  }) async {
    await settleStalePending(now, whateverAge: atStart);
    return monthSpend(spendMonth(now).$1);
  }

  /// The settled figure in force for the month [now] falls in, plus every
  /// pending row this session isn't running (whatever its age): just before
  /// a restore, this session can never finish those, and the restore may
  /// take them, so their worst case is carried. Writes nothing to the
  /// database (it runs inside the restore's transaction, and a failed
  /// restore must leave those rows pending, not counted twice); pass the
  /// result to [keepFigureAfterRestore].
  Future<int> figureBeforeRestore(DateTime now) async {
    final from = spendMonth(now).$1;
    final spend = await monthSpend(from);
    final u = _db.aiUsage;
    final unfinished =
        await (_db.selectOnly(u)
              ..addColumns([_sum])
              ..where(
                u.status.equals(AiUsageStatus.pending) &
                    u.createdAt.isBiggerOrEqualValue(from) &
                    u.costMicros.isBiggerThanValue(0) &
                    u.id.isNotIn(_running.keys.toList()),
              ))
            .getSingle();
    return spend.settledMicros + (unfinished.read(_sum) ?? 0);
  }

  /// Settles every pending row created more than [stalePendingAfter]
  /// before [now] (any pending row with [whateverAge]) that isn't a request
  /// this session is still running: a crash left it, or a restored backup
  /// brought it back, so it will never be finished. It keeps its reserved
  /// worst case as its cost (status error, error type "unfinished"), so it
  /// still counts and is now part of the settled spend the month's figure
  /// keeps. Returns how many rows were settled.
  Future<int> settleStalePending(DateTime now, {bool whateverAge = false}) {
    final cutoff = now.subtract(stalePendingAfter);
    final running = _running.keys.toList();
    return (_db.update(_db.aiUsage)..where((u) {
          final left =
              u.status.equals(AiUsageStatus.pending) & u.id.isNotIn(running);
          return whateverAge
              ? left
              : left & u.createdAt.isSmallerThanValue(cutoff);
        }))
        .write(
          const AiUsageCompanion(
            status: Value(AiUsageStatus.error),
            errorType: Value('unfinished'),
          ),
        );
  }

  /// After a restore replaced the table: keeps the month [now] falls in at
  /// [figureBeforeMicros], the figure noted just before it (from
  /// [figureBeforeRestore]), never lower and no higher unless the restored
  /// rows add up to more. Rows a restore brings back are then not counted
  /// on top of the carry they used to need. One exception, on the high
  /// side (allowed): a row the backup brings back as pending that this
  /// database had already settled, or that was pending in both, is counted
  /// twice for the rest of the month, since the carry never shrinks.
  /// Returns the month as it now stands.
  Future<MonthSpend> keepFigureAfterRestore(
    DateTime now,
    int figureBeforeMicros,
  ) async {
    final from = spendMonth(now).$1;
    final rows = await _query(from).get();
    _highWater?.restored(
      spendMonthKey(from),
      figureBefore: figureBeforeMicros,
      settledAfter: _sums(rows).settled,
    );
    return _spendOf(rows, from);
  }

  /// Everything counted against the month: settled plus pending.
  Future<int> monthSpendMicros(DateTime from) async =>
      (await monthSpend(from)).totalMicros;

  /// Reserves [reservedMicros] (the request's worst case) for a request to
  /// [model] from [feature], made [at], before it's sent, and returns the
  /// row's id. Until [finish] it counts against the month at that amount,
  /// so a crash mid-request never makes the month's spend look lower. The
  /// request is remembered as running until [finish].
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
    _running[row.id] = (model: model, feature: feature, at: at);
    return row.id;
  }

  /// Settles the pending row [id]: [status] ([AiUsageStatus.ok] or
  /// [AiUsageStatus.error]), what it cost ([costMicros]), the token counts
  /// when the API reported them (null keeps the row's zeros), the [model]
  /// that answered when known, the error kind and how long it took.
  ///
  /// When the row is gone (a backup was restored while the request ran)
  /// and this session reserved it, it is recorded again, settled, with the
  /// same id, the reserved model unless [model] is given, and the time it
  /// was reserved, so what the request cost is never lost. False only when
  /// the row is gone and this session never reserved it.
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
    final settled = AiUsageCompanion(
      status: Value(status),
      costMicros: Value(costMicros < 0 ? 0 : costMicros),
      inputTokens: count(inputTokens),
      outputTokens: count(outputTokens),
      cacheReadTokens: count(cacheReadTokens),
      cacheWriteTokens: count(cacheWriteTokens),
      model: model == null ? const Value.absent() : Value(model),
      errorType: Value(errorType),
      latencyMs: Value(latencyMs < 0 ? 0 : latencyMs),
    );
    final reserved = _running.remove(id);
    return _db.transaction(() async {
      final written = await (_db.update(
        _db.aiUsage,
      )..where((u) => u.id.equals(id))).write(settled);
      if (written > 0) return true;
      if (reserved == null) return false;
      await _db
          .into(_db.aiUsage)
          .insert(
            settled.copyWith(
              id: Value(id),
              model: Value(model ?? reserved.model),
              feature: Value(reserved.feature),
              createdAt: Value(reserved.at),
              updatedAt: Value(reserved.at),
            ),
          );
      return true;
    });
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

  ({int settled, int pending}) _sums(List<TypedResult> rows) {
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
    return (settled: settled, pending: pending);
  }

  MonthSpend _spendOf(List<TypedResult> rows, DateTime from) {
    final (:settled, :pending) = _sums(rows);
    final kept = _highWater?.raise(spendMonthKey(from), settled) ?? settled;
    final inForce = kept > settled ? kept : settled;
    return MonthSpend(
      settledMicros: inForce,
      pendingMicros: pending,
      carriedMicros: inForce - settled,
    );
  }
}
