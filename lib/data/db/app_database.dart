import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/enums.dart';
import 'app_database.steps.dart';
import 'tables/tables.dart';

export '../../domain/models/enums.dart';
export 'tables/common.dart' show newId;

part 'app_database.g.dart';

const databaseFileName = 'personal_os';

@DriftDatabase(
  tables: [
    Projects,
    Milestones,
    Tasks,
    Subtasks,
    TaskDependencies,
    Tags,
    TaskTags,
    ProjectTags,
    NoteTags,
    Attachments,
    Events,
    Reminders,
    NotificationQueue,
    Notes,
    Habits,
    HabitLogs,
    ActivityLogs,
    Settings,
    FocusSessions,
    InboxItems,
    DailyReviews,
    WeeklyReviews,
    MoneyTransactions,
    RecurringItems,
    Budgets,
    SavingsGoals,
    AiConversations,
    AiMessages,
    AiUsage,
    AiResponseCache,
    AiMemories,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? openConnection());

  /// Bump when the schema changes, then run
  /// `dart run drift_dev make-migrations` and add a step below.
  @override
  int get schemaVersion => 4;

  /// Opens the on-disk database. [directory] overrides the default location
  /// (Settings → Database location).
  static QueryExecutor openConnection({String? directory}) {
    return driftDatabase(
      name: databaseFileName,
      native: DriftNativeOptions(
        databaseDirectory: directory == null
            ? getApplicationSupportDirectory
            : () async => directory,
        shareAcrossIsolates: false,
      ),
    );
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    // One step per schema version (see DATABASE.md → Migrations). Steps are
    // additive and keep every existing row.
    onUpgrade: stepByStep(
      from1To2: (m, schema) async {
        // Recurring tasks remember their first occurrence so copies keep
        // count limits and month-end days.
        await m.addColumn(schema.tasks, schema.tasks.seriesStart);
        // Existing recurring tasks: their current due date is the best known
        // series start.
        await customStatement(backfillSeriesStartSql);
      },
      from2To3: (m, schema) async {
        // Archived tasks remember their status so unarchiving restores it.
        await m.addColumn(schema.tasks, schema.tasks.archivedFrom);
        await customStatement(backfillArchivedFromSql);
      },
      from3To4: (m, schema) async {
        // Repeating events can leave single occurrences out ("only this
        // one"); existing events skip none.
        await m.addColumn(schema.events, schema.events.skipped);
      },
    ),
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA journal_mode = WAL');
      await customStatement('PRAGMA synchronous = NORMAL');
    },
  );

  /// Dismisses the active reminders matching [where] and cancels their
  /// pending deliveries, so nothing fires for a deleted task or event.
  /// [at] stamps the dismissal (default now): a task passes its deletion
  /// time, so restoring it can tell which reminders the delete dismissed.
  Future<void> dismissRemindersWhere(
    Expression<bool> Function($RemindersTable r) where, {
    DateTime? at,
  }) async {
    final ids =
        await (selectOnly(reminders)
              ..addColumns([reminders.id])
              ..where(where(reminders)))
            .map((row) => row.read(reminders.id)!)
            .get();
    if (ids.isEmpty) return;
    final now = at ?? DateTime.now();
    await (update(reminders)..where((r) => r.id.isIn(ids))).write(
      RemindersCompanion(
        status: const Value(ReminderStatus.dismissed),
        updatedAt: Value(now),
      ),
    );
    await (update(notificationQueue)..where(
          (q) =>
              q.reminderId.isIn(ids) &
              q.status.equalsValue(QueueStatus.pending),
        ))
        .write(
          const NotificationQueueCompanion(
            status: Value(QueueStatus.cancelled),
          ),
        );
  }

  /// Health check used at startup before showing the app: opens the file
  /// (running any migration) and checks every page of it, so a damaged table
  /// leads to the recovery screen instead of failing later in use.
  Future<void> verifyReadable() async {
    final rows = await customSelect('PRAGMA quick_check').get();
    final problems = [
      for (final r in rows)
        if (r.data.values.first != 'ok') '${r.data.values.first}',
    ];
    if (problems.isNotEmpty) {
      throw StateError(
        'The database file is damaged: ${problems.take(3).join('; ')}',
      );
    }
  }

  /// v2 → v3 data step: already archived tasks get the best known previous
  /// status (finished if they have a completion date, else To Do). Shared by
  /// the migration and by importing older backups.
  static const backfillArchivedFromSql =
      'UPDATE tasks SET archived_from = CASE WHEN completed_at IS NOT NULL '
      "THEN 'completed' ELSE 'todo' END "
      "WHERE status = 'archived' AND archived_from IS NULL";

  /// v1 → v2 data step: recurring tasks without a series start take their
  /// current due date (or start date when they have no due date), the same
  /// anchor the next copy is computed from. Shared by the migration and by
  /// importing v1 backups.
  static const backfillSeriesStartSql =
      'UPDATE tasks SET series_start = COALESCE(due_at, start_date) '
      'WHERE recurrence IS NOT NULL AND series_start IS NULL';

  /// Wipes every table (used by "Restore from backup" before re-importing).
  ///
  /// The foreign_keys pragma is a no-op inside a transaction, so it's toggled
  /// outside of it.
  Future<void> clearAll() async {
    await customStatement('PRAGMA foreign_keys = OFF');
    try {
      await transaction(() async {
        for (final table in allTables) {
          await delete(table).go();
        }
      });
    } finally {
      await customStatement('PRAGMA foreign_keys = ON');
    }
  }
}
