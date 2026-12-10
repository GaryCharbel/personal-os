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

  Future<String> create({
    required String name,
    required LifeEnvironment environment,
    HabitSchedule schedule = HabitSchedule.daily,
    int timesPerWeek = 3,
    int weekdayMask = 127,
    int? icon,
    int? color,
  }) async {
    final id = newId();
    await _db
        .into(_db.habits)
        .insert(
          HabitsCompanion.insert(
            id: Value(id),
            name: name.trim(),
            environment: environment,
            schedule: Value(schedule),
            timesPerWeek: Value(timesPerWeek.clamp(1, 7)),
            weekdayMask: Value(weekdayMask == 0 ? 127 : weekdayMask),
            icon: icon == null ? const Value.absent() : Value(icon),
            color: color == null ? const Value.absent() : Value(color),
          ),
        );
    return id;
  }

  Future<void> update(String id, HabitsCompanion changes) =>
      (_db.update(_db.habits)..where((h) => h.id.equals(id))).write(
        changes.copyWith(updatedAt: Value(DateTime.now())),
      );

  /// Marks [day] done / not done.
  Future<void> setDone(String habitId, DateTime day, bool done) async {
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
  }

  Future<void> archive(String id, bool archived) => update(
    id,
    HabitsCompanion(archivedAt: Value(archived ? DateTime.now() : null)),
  );

  Future<void> softDelete(String id) {
    final now = DateTime.now();
    return (_db.update(_db.habits)..where((h) => h.id.equals(id))).write(
      HabitsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
  }

  Future<void> restore(String id) =>
      update(id, const HabitsCompanion(deletedAt: Value(null)));
  Future<void> purge(String id) =>
      (_db.delete(_db.habits)..where((h) => h.id.equals(id))).go();
  Stream<List<Habit>> watchDeleted() =>
      (_db.select(_db.habits)..where((h) => h.deletedAt.isNotNull())).watch();
}
