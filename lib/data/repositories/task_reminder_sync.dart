import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'reminder_repository.dart';

/// Keeps a task's reminders in step with the task. A task reminder means
/// "this long before the task is due", so:
/// - rescheduling the task moves its reminders by the same amount;
/// - a recurring task's next copy gets the same reminders, at the same
///   distance from its own due date.
///
/// TaskRepository calls this (when provided) after changing due dates; it
/// lives apart so the two repositories stay independent.
class TaskReminderSync {
  TaskReminderSync(this._db, this._reminders);
  final AppDatabase _db;
  final ReminderRepository _reminders;

  Future<List<Reminder>> _activeFor(String taskId) =>
      (_db.select(_db.reminders)..where(
            (r) =>
                r.taskId.equals(taskId) &
                r.deletedAt.isNull() &
                r.status.equalsValue(ReminderStatus.active),
          ))
          .get();

  /// The task's due date went from [from] to [to]: move its reminders by
  /// the same amount. Nothing moves when either is missing (a reminder on an
  /// undated task is a plain point in time).
  Future<void> dueMoved(String taskId, DateTime? from, DateTime? to) async {
    if (from == null || to == null || from.isAtSameMomentAs(to)) return;
    final delta = to.difference(from);
    for (final r in await _activeFor(taskId)) {
      await _reminders.update(
        r.id,
        RemindersCompanion(remindAt: Value(r.remindAt.add(delta))),
      );
    }
  }

  /// [done] (a recurring task just completed) spawned [nextId], due
  /// [nextDue]: give it the same reminders, as far ahead of its due date as
  /// they were for [done]. Ones that would already be in the past are left
  /// out.
  Future<void> copyToNext(Task done, String nextId, DateTime nextDue) async {
    final due = done.dueAt;
    if (due == null) return;
    final now = DateTime.now();
    for (final r in await _activeFor(done.id)) {
      final at = nextDue.subtract(due.difference(r.remindAt));
      if (!at.isAfter(now)) continue;
      await _reminders.create(
        title: r.title,
        environment: r.environment,
        remindAt: at,
        notes: r.notes,
        taskId: nextId,
      );
    }
  }
}
