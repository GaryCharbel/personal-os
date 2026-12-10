import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/enums.dart';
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
  int get schemaVersion => 1;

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
    onUpgrade: (m, from, to) async {
      // Step-by-step migrations are added here as the schema evolves, e.g.
      // await m.runMigrationSteps(from: from, to: to, steps: migrationSteps(
      //   from1To2: (m, schema) async { ... },
      // ));
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA journal_mode = WAL');
      await customStatement('PRAGMA synchronous = NORMAL');
    },
  );

  /// Dismisses the active reminders matching [where] and cancels their
  /// pending deliveries, so nothing fires for a deleted task or event.
  Future<void> dismissRemindersWhere(
    Expression<bool> Function($RemindersTable r) where,
  ) async {
    final ids =
        await (selectOnly(reminders)
              ..addColumns([reminders.id])
              ..where(where(reminders)))
            .map((row) => row.read(reminders.id)!)
            .get();
    if (ids.isEmpty) return;
    final now = DateTime.now();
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

  /// Health check used at startup before showing the app.
  Future<void> verifyReadable() => customSelect('SELECT 1').get();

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
