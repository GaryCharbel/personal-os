import 'dart:convert';

import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'reminder_repository.dart';

/// Keeps a task's reminders in step with the task. A task reminder means
/// "this long before the task is due", so:
/// - rescheduling the task moves its reminders by the same amount (also
///   ones removed into the Archive, so they come back in step);
/// - a recurring task's next copy gets the same reminders, at the same
///   distance from its own due date;
/// - renaming the task renames its reminders (their notification text),
///   removed ones included;
/// - reopening a finished task doesn't fire reminders whose time passed
///   while it was done;
/// - restoring a deleted task brings back the reminders deleting dismissed.
///
/// Distances are measured in wall-clock time (calendar days, hours,
/// minutes), so "1 day before at 9:00" stays at 9:00 across daylight-saving
/// changes.
///
/// TaskRepository calls this (when provided); it lives apart so the two
/// repositories stay independent.
class TaskReminderSync {
  TaskReminderSync(this._db, this._reminders, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final AppDatabase _db;
  final ReminderRepository _reminders;
  final DateTime Function() _clock;

  Future<List<Reminder>> _activeFor(String taskId) =>
      (_db.select(_db.reminders)..where(
            (r) =>
                r.taskId.equals(taskId) &
                r.deletedAt.isNull() &
                r.status.equalsValue(ReminderStatus.active),
          ))
          .get();

  /// [_activeFor] plus the ones removed by hand (in the Archive): those
  /// follow the task too, so restoring one brings it back at the right
  /// time and with the task's current title.
  Future<List<Reminder>> _activeOrRemovedFor(String taskId) =>
      (_db.select(_db.reminders)..where(
            (r) =>
                r.taskId.equals(taskId) &
                r.status.equalsValue(ReminderStatus.active),
          ))
          .get();

  /// Wall-clock minutes (local fields read as if UTC): differences between
  /// these ignore daylight-saving jumps.
  static int _wall(DateTime d) {
    final l = d.toLocal();
    return DateTime.utc(
          l.year,
          l.month,
          l.day,
          l.hour,
          l.minute,
        ).millisecondsSinceEpoch ~/
        60000;
  }

  static DateTime _fromWall(int minutes) {
    final u = DateTime.fromMillisecondsSinceEpoch(minutes * 60000, isUtc: true);
    return DateTime(u.year, u.month, u.day, u.hour, u.minute);
  }

  /// [at] moved the way a due date moved from [from] to [to].
  static DateTime _shift(DateTime at, DateTime from, DateTime to) =>
      _fromWall(_wall(at) + _wall(to) - _wall(from));

  /// Writes a reminder's new time. A time still ahead is armed; a time
  /// already past counts as delivered (moving a task back must not fire a
  /// stale "missed" notification).
  Future<void> _moveTo(Reminder r, DateTime at) => _reminders.update(
    r.id,
    RemindersCompanion(
      remindAt: Value(at),
      lastFiredAt: Value(at.isAfter(_clock()) ? null : at),
    ),
  );

  /// The task's due date went from [from] to [to]: move its reminders the
  /// same way. With [daysOnly] (the task switched between date-only and a
  /// time) only the calendar day moves and each reminder keeps its time of
  /// day. Nothing moves when either date is missing (a reminder on an
  /// undated task is a plain point in time).
  Future<void> dueMoved(
    String taskId,
    DateTime? from,
    DateTime? to, {
    bool daysOnly = false,
  }) async {
    if (from == null || to == null) return;
    final a = from.toLocal();
    final b = to.toLocal();
    final f = daysOnly ? DateTime(a.year, a.month, a.day) : a;
    final t = daysOnly ? DateTime(b.year, b.month, b.day) : b;
    if (_wall(f) == _wall(t)) return;
    for (final r in await _activeOrRemovedFor(taskId)) {
      await _moveTo(r, _shift(r.remindAt, f, t));
    }
  }

  /// [done] (a recurring task just completed) spawned [nextId], due
  /// [nextDue]: give it the same reminders, as far ahead of its due date as
  /// they were for [done]. Ones that would already be in the past are left
  /// out.
  Future<void> copyToNext(Task done, String nextId, DateTime nextDue) async {
    final due = done.dueAt;
    if (due == null) return;
    final now = _clock();
    for (final r in await _activeFor(done.id)) {
      final at = _shift(r.remindAt, due, nextDue);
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

  /// A finished task was reopened: reminders whose time passed while it was
  /// done are treated as delivered instead of firing now as "missed".
  Future<void> reopened(String taskId) async {
    final now = _clock();
    for (final r in await _activeFor(taskId)) {
      final fired =
          r.lastFiredAt != null && !r.lastFiredAt!.isBefore(r.remindAt);
      if (fired || r.remindAt.isAfter(now)) continue;
      await (_db.update(_db.reminders)..where((x) => x.id.equals(r.id))).write(
        RemindersCompanion(lastFiredAt: Value(r.remindAt)),
      );
      await _reminders.syncQueue(r.id);
    }
  }

  /// Settings key holding when deletes started stamping the reminders they
  /// dismiss (whole seconds since the epoch, JSON-encoded).
  static const restoreSinceKey = 'tasks.reminderRestoreSince';

  /// Records, once, that deletes from [at] on stamp the reminders they
  /// dismiss. Called by every task delete; only the first write counts.
  static Future<void> markDeletesRestorable(AppDatabase db, DateTime at) => db
      .into(db.settings)
      .insert(
        SettingsCompanion.insert(
          key: restoreSinceKey,
          value: jsonEncode(_seconds(at)),
        ),
        mode: InsertMode.insertOrIgnore,
      );

  /// Dates are stored as whole seconds: compare them that way.
  static int _seconds(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

  /// When deletes started stamping their reminders, or null when unknown
  /// (never recorded, or lost by restoring an older backup).
  Future<int?> _restoreSince() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(restoreSinceKey))).getSingleOrNull();
    if (row == null) return null;
    try {
      return jsonDecode(row.value) as int;
    } on Object {
      return null;
    }
  }

  /// A deleted task was restored: the reminders its delete dismissed (the
  /// ones stamped with its [deletedAt]) are active again; reminders
  /// dismissed or completed before stay as they were. A time that passed
  /// while the task was deleted counts as delivered instead of firing now as
  /// "missed".
  ///
  /// Deletes made before this was recorded dismissed every reminder with no
  /// usable stamp, so a task deleted before [restoreSinceKey] (or when it is
  /// missing) keeps its reminders dismissed. Known limit: a reminder
  /// dismissed by hand in the same second its task was deleted comes back
  /// too (telling them apart would need a column of its own).
  ///
  /// Its reminders that stayed active meanwhile (ones restored from the
  /// Archive while the task was deleted) whose time passed while it was
  /// deleted, more than [ReminderRepository.restoreGrace] ago, count as
  /// delivered too.
  Future<void> restored(String taskId, DateTime deletedAt) async {
    final now = _clock();
    for (final r in await _activeFor(taskId)) {
      final due = r.snoozedUntil ?? r.remindAt;
      final fired =
          r.snoozedUntil == null &&
          r.lastFiredAt != null &&
          !r.lastFiredAt!.isBefore(r.remindAt);
      if (fired ||
          !deletedAt.isBefore(due) ||
          !now.isAfter(due.add(ReminderRepository.restoreGrace))) {
        continue;
      }
      await (_db.update(_db.reminders)..where((x) => x.id.equals(r.id))).write(
        RemindersCompanion(
          lastFiredAt: Value(r.remindAt),
          snoozedUntil: const Value(null),
          updatedAt: Value(now),
        ),
      );
      await _reminders.syncQueue(r.id);
    }
    final since = await _restoreSince();
    if (since == null || _seconds(deletedAt) < since) return;
    final dismissed =
        await (_db.select(_db.reminders)..where(
              (r) =>
                  r.taskId.equals(taskId) &
                  r.deletedAt.isNull() &
                  r.status.equalsValue(ReminderStatus.dismissed),
            ))
            .get();
    for (final r in dismissed) {
      if (!r.updatedAt.isAtSameMomentAs(deletedAt)) continue;
      final fired =
          r.lastFiredAt != null && !r.lastFiredAt!.isBefore(r.remindAt);
      final snoozePassed =
          r.snoozedUntil != null && !r.snoozedUntil!.isAfter(now);
      await (_db.update(_db.reminders)..where((x) => x.id.equals(r.id))).write(
        RemindersCompanion(
          status: const Value(ReminderStatus.active),
          updatedAt: Value(now),
          snoozedUntil: snoozePassed ? const Value(null) : const Value.absent(),
          lastFiredAt: !fired && !r.remindAt.isAfter(now)
              ? Value(r.remindAt)
              : const Value.absent(),
        ),
      );
      await _reminders.syncQueue(r.id);
    }
  }

  /// The task was renamed: its reminders' notifications use the new title.
  Future<void> renamed(String taskId, String title) async {
    for (final r in await _activeOrRemovedFor(taskId)) {
      await (_db.update(_db.reminders)..where((x) => x.id.equals(r.id))).write(
        RemindersCompanion(
          // Reminder titles are shorter than task titles.
          title: Value(title.length > 300 ? title.substring(0, 300) : title),
          updatedAt: Value(_clock()),
        ),
      );
    }
  }
}
