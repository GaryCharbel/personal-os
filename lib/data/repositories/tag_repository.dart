import 'package:drift/drift.dart';

import '../db/app_database.dart';

/// Tags are scoped to one environment: Work and Personal never share tags.
class TagRepository {
  TagRepository(this._db);
  final AppDatabase _db;

  Stream<List<Tag>> watchAll({LifeEnvironment? environment}) {
    final s = _db.select(_db.tags);
    if (environment != null) {
      s.where((t) => t.environment.equalsValue(environment));
    }
    s.orderBy([(t) => OrderingTerm.asc(t.name)]);
    return s.watch();
  }

  /// Returns the existing tag with this name in the environment, or creates it.
  Future<Tag> getOrCreate(
    String name,
    LifeEnvironment environment, {
    int? color,
  }) async {
    final clean = name.trim().replaceFirst(RegExp(r'^#'), '');
    if (clean.isEmpty) throw ArgumentError('Tag name cannot be empty.');
    // Matched here, not in SQL: SQLite lower-cases ASCII only, so "École"
    // would never match "école".
    final wanted = clean.toLowerCase();
    final sameSide = await (_db.select(
      _db.tags,
    )..where((t) => t.environment.equalsValue(environment))).get();
    for (final t in sameSide) {
      if (t.name.toLowerCase() == wanted) return t;
    }
    return _db
        .into(_db.tags)
        .insertReturning(
          TagsCompanion.insert(
            name: clean,
            environment: environment,
            color: color == null ? const Value.absent() : Value(color),
          ),
        );
  }

  Future<void> rename(String id, String name) =>
      (_db.update(_db.tags)..where((t) => t.id.equals(id))).write(
        TagsCompanion(
          name: Value(name.trim()),
          updatedAt: Value(DateTime.now()),
        ),
      );

  Future<void> recolor(String id, int color) =>
      (_db.update(_db.tags)..where((t) => t.id.equals(id))).write(
        TagsCompanion(color: Value(color), updatedAt: Value(DateTime.now())),
      );

  Future<void> delete(String id) =>
      (_db.delete(_db.tags)..where((t) => t.id.equals(id))).go();
}
