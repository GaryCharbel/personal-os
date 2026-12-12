import 'dart:async';

import 'package:drift/drift.dart';

import '../../core/utils/dates.dart';
import '../../domain/models/recurrence_rule.dart';
import '../db/app_database.dart';
import 'activity_repository.dart';

enum SnoozeOption {
  min5('5 minutes', Duration(minutes: 5)),
  min15('15 minutes', Duration(minutes: 15)),
  min30('30 minutes', Duration(minutes: 30)),
  hour1('1 hour', Duration(hours: 1)),
  tomorrow('Tomorrow', null);

  const SnoozeOption(this.label, this.duration);
  final String label;
  final Duration? duration;

  /// When a snooze chosen at [now] should fire. "Tomorrow" keeps the original
  /// time of day, or 9:00 if the reminder had none.
  DateTime resolve(DateTime now, {DateTime? original}) {
    if (duration != null) return now.add(duration!);
    final t = original?.toLocal();
    return DateTime(
      now.year,
      now.month,
      now.day + 1,
      t?.hour ?? 9,
      t?.minute ?? 0,
    );
  }
}

/// A due delivery joined with its reminder.
class DueNotification {
  const DueNotification(this.queued, this.reminder);
  final QueuedNotification queued;
  final Reminder reminder;
}

class ReminderRepository {
  ReminderRepository(this._db, this._activity);
  final AppDatabase _db;
  final ActivityRepository _activity;

  final _queueChanges = StreamController<void>.broadcast(sync: true);

  /// Fires whenever a reminder's pending delivery is rebuilt, so the
  /// scheduler can re-plan at once (changes made elsewhere, e.g. a task
  /// being rescheduled, would otherwise wait for its next check).
  Stream<void> get queueChanges => _queueChanges.stream;

  $RemindersTable get _r => _db.reminders;

  Stream<List<Reminder>> watchAll({
    LifeEnvironment? environment,
    Set<ReminderStatus>? statuses,
  }) {
    final s = _db.select(_r)..where((r) => r.deletedAt.isNull());
    if (environment != null) {
      s.where((r) => r.environment.equalsValue(environment));
    }
    if (statuses != null) {
      s.where((r) => r.status.isIn(statuses.map((e) => e.name)));
    }
    s.orderBy([(r) => OrderingTerm.asc(r.remindAt)]);
    return s.watch();
  }

  /// Active reminders that haven't fired yet, soonest first.
  Stream<List<Reminder>> watchUpcoming({
    LifeEnvironment? environment,
    int limit = 10,
  }) {
    final s = _db.select(_r)
      ..where(
        (r) =>
            r.deletedAt.isNull() & r.status.equalsValue(ReminderStatus.active),
      )
      ..orderBy([
        (r) => OrderingTerm.asc(coalesce([r.snoozedUntil, r.remindAt])),
      ])
      ..limit(limit);
    if (environment != null) {
      s.where((r) => r.environment.equalsValue(environment));
    }
    return s.watch();
  }

  Stream<List<Reminder>> watchForTask(String taskId) => (_db.select(
    _r,
  )..where((r) => r.taskId.equals(taskId) & r.deletedAt.isNull())).watch();

  Future<Reminder?> getReminder(String id) =>
      (_db.select(_r)..where((r) => r.id.equals(id))).getSingleOrNull();

  Future<String> create({
    required String title,
    required LifeEnvironment environment,
    required DateTime remindAt,
    String notes = '',
    ReminderType? type,
    RecurrenceRule? recurrence,
    String? taskId,
    String? eventId,
  }) async {
    final id = newId();
    final resolvedType =
        type ??
        (taskId != null
            ? ReminderType.task
            : eventId != null
            ? ReminderType.event
            : recurrence != null
            ? ReminderType.recurring
            : ReminderType.oneTime);
    await _db.transaction(() async {
      await _db
          .into(_r)
          .insert(
            RemindersCompanion.insert(
              id: Value(id),
              title: title.trim(),
              environment: environment,
              remindAt: remindAt,
              notes: Value(notes),
              type: Value(resolvedType),
              recurrence: Value(recurrence?.encode()),
              seriesStart: Value(recurrence == null ? null : remindAt),
              taskId: Value(taskId),
              eventId: Value(eventId),
            ),
          );
      await syncQueue(id);
      await _activity.log(EntityType.reminder, id, 'created', details: title);
    });
    return id;
  }

  Future<void> update(String id, RemindersCompanion changes) =>
      _db.transaction(() async {
        // Changing the time re-arms a reminder that already fired. Writing
        // the same time (e.g. re-syncing an edited event) must not.
        var c = changes.copyWith(updatedAt: Value(DateTime.now()));
        final current = await getReminder(id);
        final timeChanged =
            changes.remindAt.present &&
            current != null &&
            !current.remindAt.isAtSameMomentAs(changes.remindAt.value);
        if (timeChanged) {
          c = c.copyWith(
            snoozedUntil: const Value(null),
            // A caller may say how the new time counts (e.g. a time already
            // past = already delivered); otherwise a new time re-arms it.
            lastFiredAt: changes.lastFiredAt.present
                ? changes.lastFiredAt
                : const Value(null),
          );
          if (changes.recurrence.present || current.recurrence != null) {
            c = c.copyWith(seriesStart: Value(changes.remindAt.value));
          }
        }
        await (_db.update(_r)..where((r) => r.id.equals(id))).write(c);
        await syncQueue(id);
      });

  /// Marks the reminder completed. Completing a linked task is the caller's
  /// job (see ReminderScheduler.handleAction), so repositories stay decoupled.
  Future<void> complete(String id) => _db.transaction(() async {
    final r = await getReminder(id);
    if (r == null) return;
    await (_db.update(_r)..where((x) => x.id.equals(id))).write(
      RemindersCompanion(
        status: const Value(ReminderStatus.completed),
        updatedAt: Value(DateTime.now()),
      ),
    );
    await syncQueue(id);
    await _activity.log(EntityType.reminder, id, 'completed', details: r.title);
  });

  Future<void> dismiss(String id) => _db.transaction(() async {
    final r = await getReminder(id);
    if (r == null) return;
    // Dismissing one occurrence of a recurring reminder keeps the series.
    if (r.recurrence != null) {
      await (_db.update(_r)..where((x) => x.id.equals(id))).write(
        RemindersCompanion(
          snoozedUntil: const Value(null),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } else {
      await (_db.update(_r)..where((x) => x.id.equals(id))).write(
        RemindersCompanion(
          status: const Value(ReminderStatus.dismissed),
          updatedAt: Value(DateTime.now()),
        ),
      );
    }
    await syncQueue(id);
  });

  Future<void> reactivate(String id, DateTime remindAt) => update(
    id,
    RemindersCompanion(
      status: const Value(ReminderStatus.active),
      remindAt: Value(remindAt),
    ),
  );

  Future<DateTime?> snooze(
    String id,
    SnoozeOption option, {
    DateTime? now,
  }) async {
    final r = await getReminder(id);
    if (r == null) return null;
    final at = option.resolve(now ?? DateTime.now(), original: r.remindAt);
    await _db.transaction(() async {
      await (_db.update(_r)..where((x) => x.id.equals(id))).write(
        RemindersCompanion(
          snoozedUntil: Value(at),
          status: const Value(ReminderStatus.active),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await syncQueue(id);
      await _activity.log(
        EntityType.reminder,
        id,
        'snoozed',
        details: option.label,
      );
    });
    return at;
  }

  Future<void> softDelete(String id) => _db.transaction(() async {
    final now = DateTime.now();
    await (_db.update(_r)..where((r) => r.id.equals(id))).write(
      RemindersCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await syncQueue(id);
  });

  Future<void> restore(String id) => _db.transaction(() async {
    await (_db.update(_r)..where((r) => r.id.equals(id))).write(
      RemindersCompanion(
        deletedAt: const Value(null),
        updatedAt: Value(DateTime.now()),
      ),
    );
    await syncQueue(id);
  });

  Future<void> purge(String id) =>
      (_db.delete(_r)..where((r) => r.id.equals(id))).go();
  Stream<List<Reminder>> watchDeleted() =>
      (_db.select(_r)..where((r) => r.deletedAt.isNotNull())).watch();

  /// When [e]'s reminder should next go off after [now]: its lead time
  /// before the next start that's still ahead (an old repeating event arms
  /// its next occurrence, never one in the past, which would fire at once as
  /// "missed"). Null without a reminder, once a one-off event's time has
  /// passed, or when the series has ended. Pure.
  static DateTime? nextEventReminderAt(Event e, DateTime now) {
    final minutes = e.reminderMinutesBefore;
    if (minutes == null || e.deletedAt != null) return null;
    final lead = Duration(minutes: minutes);
    final start = e.startAt.toLocal();
    final rule = RecurrenceRule.decode(e.recurrence);
    if (rule == null) {
      final at = start.subtract(lead);
      return at.isAfter(now) ? at : null;
    }
    // The first start whose reminder is still ahead (starts the same as the
    // series' first one count too).
    final first = start.subtract(lead).isAfter(now)
        ? start
        : rule.nextAfter(start, now.add(lead));
    return first?.subtract(lead);
  }

  /// Keeps an event's reminder in step with the event: its title, Work or
  /// Personal, repeat, and the next time it should go off
  /// ([nextEventReminderAt]); removed when the event has no reminder, is
  /// deleted, or nothing is ahead.
  Future<void> syncEventReminder(Event e, {DateTime? now}) =>
      _db.transaction(() async {
        final existing = await (_db.select(
          _r,
        )..where((r) => r.eventId.equals(e.id) & r.deletedAt.isNull())).get();
        final at = nextEventReminderAt(e, now ?? DateTime.now());
        if (at == null) {
          for (final r in existing) {
            await softDelete(r.id);
          }
          return;
        }
        final minutes = e.reminderMinutesBefore!;
        final rule = RecurrenceRule.decode(e.recurrence);
        // Repeats count from the event's own first start (so "10 times"
        // means the event's ten), whichever occurrence is armed now.
        final seriesStart = rule == null
            ? null
            : e.startAt.subtract(Duration(minutes: minutes));
        final notes = minutes == 0
            ? 'Starting now'
            : 'Starts in ${formatMinutes(minutes)}';
        if (existing.isEmpty) {
          final id = await create(
            title: e.title,
            environment: e.environment,
            remindAt: at,
            recurrence: rule,
            eventId: e.id,
            type: ReminderType.event,
            notes: notes,
          );
          if (seriesStart != null) {
            await (_db.update(_r)..where((r) => r.id.equals(id))).write(
              RemindersCompanion(seriesStart: Value(seriesStart)),
            );
          }
          return;
        }
        // One reminder per event: extras (from older versions) go.
        for (final extra in existing.skip(1)) {
          await softDelete(extra.id);
        }
        await update(
          existing.first.id,
          RemindersCompanion(
            title: Value(e.title),
            environment: Value(e.environment),
            remindAt: Value(at),
            recurrence: Value(e.recurrence),
            seriesStart: Value(seriesStart),
            notes: Value(notes),
            status: const Value(ReminderStatus.active),
          ),
        );
        // update() re-anchors a repeat on a new time; keep the event's own
        // anchor (the queue depends only on the time, already synced).
        await (_db.update(_r)..where((r) => r.id.equals(existing.first.id)))
            .write(RemindersCompanion(seriesStart: Value(seriesStart)));
      });

  // ------------------------------------------------------------ scheduling

  /// When this reminder should next fire, or null when nothing is pending.
  static DateTime? nextFireTime(Reminder r) {
    if (r.deletedAt != null || r.status != ReminderStatus.active) return null;
    if (r.snoozedUntil != null) return r.snoozedUntil;
    // Already delivered this occurrence and not re-armed.
    if (r.lastFiredAt != null && !r.lastFiredAt!.isBefore(r.remindAt)) {
      return null;
    }
    return r.remindAt;
  }

  /// Rebuilds the single pending queue row for a reminder.
  Future<void> syncQueue(String reminderId) async {
    _queueChanges.add(null);
    await (_db.update(_db.notificationQueue)..where(
          (q) =>
              q.reminderId.equals(reminderId) &
              q.status.equalsValue(QueueStatus.pending),
        ))
        .write(
          const NotificationQueueCompanion(
            status: Value(QueueStatus.cancelled),
          ),
        );
    final r = await getReminder(reminderId);
    if (r == null) return;
    final fireAt = nextFireTime(r);
    if (fireAt == null) return;
    final id = newId();
    await _db
        .into(_db.notificationQueue)
        .insert(
          NotificationQueueCompanion.insert(
            id: Value(id),
            reminderId: reminderId,
            fireAt: fireAt,
            osId: id.hashCode & 0x7fffffff,
          ),
        );
  }

  /// A reminder linked to a task only counts while that task is still to do
  /// (not finished, archived or deleted). Needs [_db.tasks] joined.
  Expression<bool> get _taskStillOpen =>
      _r.taskId.isNull() |
      (_db.tasks.deletedAt.isNull() &
          _db.tasks.status.isIn(
            TaskStatus.values.where((s) => s.isOpen).map((s) => s.name),
          ));

  /// Pending deliveries due at or before [now].
  Future<List<DueNotification>> dueAt(DateTime now) async {
    final q =
        _db.select(_db.notificationQueue).join([
            innerJoin(_r, _r.id.equalsExp(_db.notificationQueue.reminderId)),
            leftOuterJoin(
              _db.tasks,
              _db.tasks.id.equalsExp(_r.taskId),
              useColumns: false,
            ),
          ])
          ..where(
            _db.notificationQueue.status.equalsValue(QueueStatus.pending) &
                _db.notificationQueue.fireAt.isSmallerOrEqualValue(now) &
                // Defence in depth: never deliver for a reminder that is no
                // longer active, even if a stale queue row survived.
                _r.status.equalsValue(ReminderStatus.active) &
                _r.deletedAt.isNull() &
                // A finished task needs no nudge (reopening it brings the
                // reminder back).
                _taskStillOpen,
          )
          ..orderBy([OrderingTerm.asc(_db.notificationQueue.fireAt)]);
    final rows = await q.get();
    return [
      for (final row in rows)
        DueNotification(
          row.readTable(_db.notificationQueue),
          row.readTable(_r),
        ),
    ];
  }

  /// The next reminder that will notify (title and time), live: changes
  /// to the queue, reminders or their tasks update it. Only [environment]'s
  /// when given. Null when none.
  Stream<({String title, DateTime at})?> watchNextPending({
    LifeEnvironment? environment,
  }) {
    final q =
        _db.select(_db.notificationQueue).join([
            innerJoin(_r, _r.id.equalsExp(_db.notificationQueue.reminderId)),
            leftOuterJoin(
              _db.tasks,
              _db.tasks.id.equalsExp(_r.taskId),
              useColumns: false,
            ),
          ])
          ..where(
            _db.notificationQueue.status.equalsValue(QueueStatus.pending) &
                _r.status.equalsValue(ReminderStatus.active) &
                _r.deletedAt.isNull() &
                _taskStillOpen &
                (environment == null
                    ? const Constant(true)
                    : _r.environment.equalsValue(environment)),
          )
          ..orderBy([OrderingTerm.asc(_db.notificationQueue.fireAt)])
          ..limit(1);
    return q.watchSingleOrNull().map(
      (row) => row == null
          ? null
          : (
              title: row.readTable(_r).title,
              at: row.readTable(_db.notificationQueue).fireAt,
            ),
    );
  }

  /// Reminders that notify (or notified) during [start]..[end): title,
  /// time, the task they belong to, environment and whether it was already
  /// delivered. Live. Pending ones only while the reminder is active and
  /// its task still open (as deliveries); delivered ones stay (shown as
  /// done) even once the reminder was completed or dismissed. Deleted
  /// reminders are left out.
  Stream<
    List<
      ({
        String reminderId,
        String title,
        DateTime at,
        String? taskId,
        String? eventId,
        LifeEnvironment environment,
        bool delivered,
      })
    >
  >
  watchDayReminders(DateTime start, DateTime end) {
    final q =
        _db.select(_db.notificationQueue).join([
            innerJoin(_r, _r.id.equalsExp(_db.notificationQueue.reminderId)),
            leftOuterJoin(
              _db.tasks,
              _db.tasks.id.equalsExp(_r.taskId),
              useColumns: false,
            ),
          ])
          ..where(
            _db.notificationQueue.fireAt.isBiggerOrEqualValue(start) &
                _db.notificationQueue.fireAt.isSmallerThanValue(end) &
                _r.deletedAt.isNull() &
                ((_db.notificationQueue.status.equalsValue(
                          QueueStatus.pending,
                        ) &
                        _r.status.equalsValue(ReminderStatus.active) &
                        _taskStillOpen) |
                    _db.notificationQueue.status.equalsValue(
                      QueueStatus.delivered,
                    )),
          )
          ..orderBy([OrderingTerm.asc(_db.notificationQueue.fireAt)]);
    return q.watch().map(
      (rows) => [
        for (final row in rows)
          (
            reminderId: row.readTable(_r).id,
            title: row.readTable(_r).title,
            at: row.readTable(_db.notificationQueue).fireAt,
            taskId: row.readTable(_r).taskId,
            eventId: row.readTable(_r).eventId,
            environment: row.readTable(_r).environment,
            delivered:
                row.readTable(_db.notificationQueue).status ==
                QueueStatus.delivered,
          ),
      ],
    );
  }

  /// Earliest pending delivery (lets the scheduler sleep precisely).
  Future<DateTime?> nextPendingAt() async {
    final min = _db.notificationQueue.fireAt.min();
    // Same eligibility as [dueAt]: a stale row for an inactive reminder must
    // not keep the scheduler waking up for something it will never deliver.
    final row =
        await (_db.selectOnly(_db.notificationQueue).join([
                innerJoin(
                  _r,
                  _r.id.equalsExp(_db.notificationQueue.reminderId),
                  useColumns: false,
                ),
                leftOuterJoin(
                  _db.tasks,
                  _db.tasks.id.equalsExp(_r.taskId),
                  useColumns: false,
                ),
              ])
              ..addColumns([min])
              ..where(
                _db.notificationQueue.status.equalsValue(QueueStatus.pending) &
                    _r.status.equalsValue(ReminderStatus.active) &
                    _r.deletedAt.isNull() &
                    _taskStillOpen,
              ))
            .getSingle();
    return row.read(min);
  }

  /// Records a delivery and arms the next occurrence for recurring reminders.
  Future<void> markDelivered(
    DueNotification due,
    DateTime now,
  ) => _db.transaction(() async {
    await (_db.update(
      _db.notificationQueue,
    )..where((q) => q.id.equals(due.queued.id))).write(
      NotificationQueueCompanion(
        status: const Value(QueueStatus.delivered),
        deliveredAt: Value(now),
      ),
    );
    final r = due.reminder;
    final rule = RecurrenceRule.decode(r.recurrence);
    final changes = RemindersCompanion(
      lastFiredAt: Value(now),
      snoozedUntil: const Value(null),
      updatedAt: Value(now),
    );
    if (rule != null) {
      final anchor = (r.seriesStart ?? r.remindAt).toLocal();
      final next = rule.nextAfter(anchor, now);
      await (_db.update(_r)..where((x) => x.id.equals(r.id))).write(
        next == null
            ? changes.copyWith(status: const Value(ReminderStatus.completed))
            : changes.copyWith(remindAt: Value(next)),
      );
    } else {
      await (_db.update(_r)..where((x) => x.id.equals(r.id))).write(changes);
    }
    await syncQueue(r.id);
  });

  /// Rebuilds every pending row (startup safety net after crashes/imports).
  Future<void> resyncAll() => _db.transaction(() async {
    final active =
        await (_db.select(_r)..where(
              (r) =>
                  r.deletedAt.isNull() &
                  r.status.equalsValue(ReminderStatus.active),
            ))
            .get();
    await (_db.update(
      _db.notificationQueue,
    )..where((q) => q.status.equalsValue(QueueStatus.pending))).write(
      const NotificationQueueCompanion(status: Value(QueueStatus.cancelled)),
    );
    for (final r in active) {
      await syncQueue(r.id);
    }
  });
}
