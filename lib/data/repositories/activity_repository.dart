import 'package:drift/drift.dart';

import '../db/app_database.dart';

/// Append-only history of what happened to entities.
class ActivityRepository {
  ActivityRepository(this._db);
  final AppDatabase _db;

  Future<void> log(
    EntityType type,
    String entityId,
    String action, {
    String details = '',
    String? projectId,
  }) => _db
      .into(_db.activityLogs)
      .insert(
        ActivityLogsCompanion.insert(
          entityType: type,
          entityId: entityId,
          action: action,
          details: Value(details),
          projectId: Value(projectId),
        ),
      );

  Stream<List<ActivityLog>> watchForProject(
    String projectId, {
    int limit = 50,
  }) =>
      (_db.select(_db.activityLogs)
            ..where(
              (a) =>
                  a.projectId.equals(projectId) |
                  (a.entityType.equalsValue(EntityType.project) &
                      a.entityId.equals(projectId)),
            )
            // Times are whole seconds: within one, the later entry first.
            ..orderBy([
              (a) => OrderingTerm.desc(a.createdAt),
              (a) => OrderingTerm.desc(a.rowId),
            ])
            ..limit(limit))
          .watch();

  Stream<List<ActivityLog>> watchForEntity(EntityType type, String id) =>
      (_db.select(_db.activityLogs)
            ..where(
              (a) => a.entityType.equalsValue(type) & a.entityId.equals(id),
            )
            ..orderBy([(a) => OrderingTerm.desc(a.createdAt)]))
          .watch();

  Stream<List<ActivityLog>> watchRecent({int limit = 30}) =>
      (_db.select(_db.activityLogs)
            ..orderBy([(a) => OrderingTerm.desc(a.createdAt)])
            ..limit(limit))
          .watch();
}
