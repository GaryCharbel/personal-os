import 'package:drift/drift.dart';

import '../../core/utils/dates.dart';
import '../db/app_database.dart';

class HabitRepository {
  HabitRepository(this._db);
  final AppDatabase _db;

  Stream<List<Habit>> watchAll({
    LifeEnvironment? environment,
    bool includeArchived = false,
  }) {
    final s = _db.select(_db.habits)..where((h) => h.deletedAt.isNull());
    if (environment != null) {
      s.where((h) => h.environment.equalsValue(environment));
    }
    if (!includeArchived) s.where((h) => h.archivedAt.isNull());
    s.orderBy([
      (h) => OrderingTerm.asc(h.sortOrder),
      (h) => OrderingTerm.asc(h.createdAt),
    ]);
    return s.watch();
  }

  /// All logs from [since] (local day) onward.
  Stream<List<HabitLog>> watchLogs({required DateTime since}) => (_db.select(
    _db.habitLogs,
  )..where((l) => l.day.isBiggerOrEqualValue(dayKey(since)))).watch();

  Stream<List<HabitLog>> watchHabitLogs(String habitId) =>
      (_db.select(_db.habitLogs)
            ..where((l) => l.habitId.equals(habitId))
            ..orderBy([(l) => OrderingTerm.asc(l.day)]))
          .watch();

  /// Habit [id], live: null when it doesn't exist (a deleted one is still
  /// there, with its `deletedAt`).
  Stream<Habit?> watchHabit(String id) => (_db.select(
    _db.habits,
  )..where((h) => h.id.equals(id))).watchSingleOrNull();

  Future<Habit?> getHabit(String id) =>
      (_db.select(_db.habits)..where((h) => h.id.equals(id))).getSingleOrNull();

  /// The habit [id] when it's there to change (not deleted).
  Future<Habit?> _live(String id) async {
    final h = await getHabit(id);
    return h == null || h.deletedAt != null ? null : h;
  }

  /// A new habit goes last in the list.
  Future<String> create({
    required String name,
    required LifeEnvironment environment,
    HabitSchedule schedule = HabitSchedule.daily,
    int timesPerWeek = 3,
    int weekdayMask = 127,
    int? icon,
    int? color,
  }) => _db.transaction(() async {
    final id = newId();
    final last = _db.habits.sortOrder.max();
    final max =
        await (_db.selectOnly(
          _db.habits,
        )..addColumns([last])).map((r) => r.read(last)).getSingle() ??
        0;
    await _db
        .into(_db.habits)
        .insert(
          HabitsCompanion.insert(
            id: Value(id),
            name: name.trim(),
            environment: environment,
            schedule: Value(schedule),
            timesPerWeek: Value(timesPerWeek.clamp(1, 7)),
            weekdayMask: Value(
              weekdayMask & 127 == 0 ? 127 : weekdayMask & 127,
            ),
            icon: icon == null ? const Value.absent() : Value(icon),
            color: color == null ? const Value.absent() : Value(color),
            sortOrder: Value(max + 1),
          ),
        );
    return id;
  });

  Future<void> update(String id, HabitsCompanion changes) =>
      (_db.update(_db.habits)..where((h) => h.id.equals(id))).write(
        changes.copyWith(updatedAt: Value(DateTime.now())),
      );

  /// Changes habit [id]'s name, colour and schedule (what it has done so
  /// far stays). False when it's gone or deleted.
  Future<bool> edit(
    String id, {
    required String name,
    required int color,
    required HabitSchedule schedule,
    required int timesPerWeek,
    required int weekdayMask,
  }) => _db.transaction(() async {
    if (await _live(id) == null) return false;
    await update(
      id,
      HabitsCompanion(
        name: Value(name.trim()),
        color: Value(color),
        schedule: Value(schedule),
        timesPerWeek: Value(timesPerWeek.clamp(1, 7)),
        weekdayMask: Value(weekdayMask & 127 == 0 ? 127 : weekdayMask & 127),
      ),
    );
    return true;
  });

  /// Marks [day] done or not done. A day that hasn't come yet can't be
  /// done ([today] is the latest that can). False when nothing was
  /// written: the habit is gone, deleted or archived (its days are only to
  /// look at), or the day is in the future.
  Future<bool> setDone(
    String habitId,
    DateTime day,
    bool done, {
    DateTime? today,
  }) => _db.transaction(() async {
    final h = await _live(habitId);
    if (h == null || h.archivedAt != null) return false;
    final now = (today ?? DateTime.now()).startOfDay;
    if (day.startOfDay.isAfter(now)) return false;
    final key = dayKey(day);
    if (done) {
      await _db
          .into(_db.habitLogs)
          .insert(
            HabitLogsCompanion.insert(habitId: habitId, day: key),
            mode: InsertMode.insertOrIgnore,
          );
    } else {
      await (_db.delete(
        _db.habitLogs,
      )..where((l) => l.habitId.equals(habitId) & l.day.equals(key))).go();
    }
    return true;
  });

  /// Archives habit [id] (it leaves the list; the days it was done stay)
  /// or, with [archived] false, brings it back. False when nothing was
  /// changed: it's gone or deleted, or it's already so (archiving it again
  /// keeps the day it was archived).
  Future<bool> setArchived(String id, {required bool archived}) =>
      _db.transaction(() async {
        final h = await _live(id);
        if (h == null) return false;
        if ((h.archivedAt != null) == archived) return false;
        final now = DateTime.now();
        await (_db.update(_db.habits)..where((x) => x.id.equals(id))).write(
          HabitsCompanion(
            archivedAt: Value(archived ? now : null),
            updatedAt: Value(now),
          ),
        );
        return true;
      });

  /// Deletes habit [id] (it can be restored, with everything it has done).
  /// False when it's already gone.
  Future<bool> softDelete(String id) => _db.transaction(() async {
    if (await _live(id) == null) return false;
    final now = DateTime.now();
    await (_db.update(_db.habits)..where((h) => h.id.equals(id))).write(
      HabitsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    return true;
  });

  /// Brings a deleted habit back, with every day it logged and archived or
  /// not as it was. False when it isn't deleted (already back, or deleted
  /// for good).
  Future<bool> restore(String id) async {
    final n =
        await (_db.update(
          _db.habits,
        )..where((h) => h.id.equals(id) & h.deletedAt.isNotNull())).write(
          HabitsCompanion(
            deletedAt: const Value(null),
            updatedAt: Value(DateTime.now()),
          ),
        );
    return n > 0;
  }

  /// Deleted habits, live, each with how many days it logged (the Archive).
  Stream<List<DeletedHabit>> watchDeletedWithLogs() => _db
      .customSelect(
        'SELECT h.*, (SELECT COUNT(*) FROM habit_logs l '
        'WHERE l.habit_id = h.id) AS logged_days '
        'FROM habits h WHERE h.deleted_at IS NOT NULL',
        readsFrom: {_db.habits, _db.habitLogs},
      )
      .watch()
      .map(
        (rows) => [
          for (final r in rows)
            (
              habit: _db.habits.map(r.data),
              loggedDays: r.read<int>('logged_days'),
            ),
        ],
      );
}

/// A deleted habit and how many days it logged.
typedef DeletedHabit = ({Habit habit, int loggedDays});
