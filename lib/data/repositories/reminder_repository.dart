import 'dart:async';

import 'package:drift/drift.dart';

import '../../core/utils/dates.dart';
import '../../domain/models/recurrence_rule.dart';
import '../db/app_database.dart';
import 'activity_repository.dart';
import 'event_repository.dart';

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

/// What restoring a reminder did.
enum ReminderRestore {
  /// It's back and goes off as it would have.
  restored,

  /// It's back, but its time passed while it was deleted, so it counts as
  /// delivered and won't go off.
  restoredQuiet,

  /// It wasn't deleted (already back, or deleted for good): nothing changed.
  gone;

  bool get isBack => this != gone;
}

/// A due delivery joined with its reminder.
class DueNotification {
  const DueNotification(this.queued, this.reminder);
  final QueuedNotification queued;
  final Reminder reminder;
}

class ReminderRepository {
  ReminderRepository(this._db, this._activity, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final AppDatabase _db;
  final ActivityRepository _activity;

  /// "Now" for deleting and restoring (tests set it).
  final DateTime Function() _clock;

  final _queueChanges = StreamController<void>.broadcast(sync: true);

  /// Fires whenever a reminder's pending delivery is rebuilt, so the
  /// scheduler can re-plan at once (changes made elsewhere, e.g. a task
  /// being rescheduled, would otherwise wait for its next check).
  Stream<void> get queueChanges => _queueChanges.stream;

  /// Tells the scheduler that queued notifications went some other way
  /// (deleted for good from the Archive).
  void queueChanged() => _queueChanges.add(null);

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

  /// Every reminder to manage (the Reminders page), soonest first. Like the
  /// queue and the calendar, it leaves out live reminders whose task is
  /// finished, archived or deleted: they'll never go off. (They stay
  /// active in the database, so reopening the task brings them back.)
  Stream<List<Reminder>> watchManageable({LifeEnvironment? environment}) {
    final q =
        _db.select(_r).join([
            leftOuterJoin(_db.tasks, _db.tasks.id.equalsExp(_r.taskId)),
          ])
          ..where(
            _r.deletedAt.isNull() &
                (_r.status.equalsValue(ReminderStatus.active).not() |
                    _taskStillOpen),
          )
          ..orderBy([OrderingTerm.asc(_r.remindAt)]);
    if (environment != null) {
      q.where(_r.environment.equalsValue(environment));
    }
    return q.watch().map((rows) => [for (final row in rows) row.readTable(_r)]);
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

  /// Saves an edit made by the user (the reminder editor); false when
  /// there was nothing to save it to (it's gone, or it's an event's
  /// reminder, which follows its event).
  ///
  /// Changing when it goes off (its time or its repeat) starts it afresh:
  /// armed at the new time, no longer snoozed, and active again. Changing
  /// only what it says keeps its state.
  ///
  /// A repeat is counted from the new time, except when only the time of
  /// day changed: then the series keeps its own start day (so "monthly on
  /// the 31st" stays on the 31st after a short month). A task's reminder
  /// never repeats: it's a point before its task's due date.
  Future<bool> edit(
    String id, {
    required String title,
    required LifeEnvironment environment,
    required DateTime remindAt,
    required RecurrenceRule? recurrence,
    required String notes,
  }) => _db.transaction(() async {
    final r = await getReminder(id);
    if (r == null || r.deletedAt != null || r.eventId != null) return false;
    final was = RecurrenceRule.decode(r.recurrence);
    final rule = r.taskId != null ? was : recurrence;
    final armed = r.remindAt.toLocal();
    final at = remindAt.toLocal();
    final timeChanged = !sameMinute(armed, at);
    final whenChanged = timeChanged || was != rule;
    var c = RemindersCompanion(
      title: Value(title.trim()),
      // A task's reminder is on its task's side (the task may have moved
      // while the editor was open).
      environment: r.taskId != null ? const Value.absent() : Value(environment),
      notes: Value(notes),
      updatedAt: Value(DateTime.now()),
    );
    if (whenChanged) {
      DateTime? anchor;
      if (rule != null) {
        final old = r.seriesStart?.toLocal();
        final onlyTimeOfDay =
            was == rule &&
            old != null &&
            armed.year == at.year &&
            armed.month == at.month &&
            armed.day == at.day;
        anchor = onlyTimeOfDay
            ? DateTime(old.year, old.month, old.day, at.hour, at.minute)
            : at;
      }
      c = c.copyWith(
        remindAt: Value(remindAt),
        recurrence: Value(rule?.encode()),
        seriesStart: Value(anchor),
        snoozedUntil: const Value(null),
        lastFiredAt: const Value(null),
        status: const Value(ReminderStatus.active),
      );
      // A plain reminder is one-time or recurring by whether it repeats.
      if (r.type == ReminderType.oneTime || r.type == ReminderType.recurring) {
        c = c.copyWith(
          type: Value(
            rule == null ? ReminderType.oneTime : ReminderType.recurring,
          ),
        );
      }
    }
    await (_db.update(_r)..where((x) => x.id.equals(id))).write(c);
    await syncQueue(id);
    await _activity.log(EntityType.reminder, id, 'updated', details: title);
    return true;
  });

  /// Whether [a] and [b] are the same minute (reminders are set to the
  /// minute; older or imported rows may carry seconds).
  static bool sameMinute(DateTime a, DateTime b) =>
      a.difference(b).abs() < const Duration(minutes: 1) &&
      a.toLocal().minute == b.toLocal().minute;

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

  /// Skips one time of a repeating reminder, and returns when it goes off
  /// next (null: it was its last time, so it's completed; or it isn't an
  /// active repeating reminder).
  ///
  /// Snoozed after it went off (its time has already moved on): the snooze
  /// is dropped. Otherwise the coming time (or the one it missed) is
  /// skipped: it moves to the one after.
  Future<DateTime?> skipOccurrence(String id, {DateTime? now}) =>
      _db.transaction(() async {
        final r = await getReminder(id);
        final rule = RecurrenceRule.decode(r?.recurrence);
        if (r == null || rule == null || r.status != ReminderStatus.active) {
          return null;
        }
        final at = now ?? DateTime.now();
        final stamp = DateTime.now();
        final armed = r.remindAt.toLocal();
        if (r.snoozedUntil != null && armed.isAfter(at)) {
          await (_db.update(_r)..where((x) => x.id.equals(id))).write(
            RemindersCompanion(
              snoozedUntil: const Value(null),
              updatedAt: Value(stamp),
            ),
          );
          await syncQueue(id);
          return armed;
        }
        // After the time being skipped: the coming one, or now if it's past.
        final after = armed.isAfter(at) ? armed : at;
        final event = r.eventId == null
            ? null
            : await (_db.select(
                _db.events,
              )..where((x) => x.id.equals(r.eventId!))).getSingleOrNull();
        final next = event != null
            ? nextEventReminderAt(event, after)
            : rule.nextAfter((r.seriesStart ?? r.remindAt).toLocal(), after);
        // Written directly: update() would re-anchor the series on the
        // new time.
        await (_db.update(_r)..where((x) => x.id.equals(id))).write(
          RemindersCompanion(
            snoozedUntil: const Value(null),
            updatedAt: Value(stamp),
            remindAt: next == null ? const Value.absent() : Value(next),
            status: next == null
                ? const Value(ReminderStatus.completed)
                : const Value.absent(),
          ),
        );
        await syncQueue(id);
        await _activity.log(
          EntityType.reminder,
          id,
          'skipped',
          details: r.title,
        );
        return next;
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
    final now = _clock();
    await (_db.update(_r)..where((r) => r.id.equals(id))).write(
      RemindersCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await syncQueue(id);
  });

  /// How late a restore may come and a one-time reminder still go off (an
  /// Undo a moment after its time).
  static const restoreGrace = Duration(minutes: 2);

  /// Whether deleted reminder [r], restored at [now], stays quiet: it is
  /// one-time, not yet delivered, was deleted before its time (or its
  /// snooze's) and that time passed more than [restoreGrace] ago. Then it
  /// counts as delivered instead of going off late. Pure.
  static bool passedWhileDeleted(Reminder r, DateTime now) {
    final deletedAt = r.deletedAt;
    if (deletedAt == null || r.recurrence != null) return false;
    final due = r.snoozedUntil ?? r.remindAt;
    final delivered =
        r.snoozedUntil == null &&
        r.lastFiredAt != null &&
        !r.lastFiredAt!.isBefore(r.remindAt);
    return !delivered &&
        deletedAt.isBefore(due) &&
        now.isAfter(due.add(restoreGrace));
  }

  /// Undeletes reminder [id] (Undo, or from the Archive). One whose time
  /// passed while it was deleted counts as delivered (see
  /// [passedWhileDeleted]); otherwise it goes off as it would have. Says
  /// which, decided in the same transaction as the write, or
  /// [ReminderRestore.gone] when it isn't deleted (already back, or deleted
  /// for good).
  Future<ReminderRestore> restore(String id) => _db.transaction(() async {
    final r = await getReminder(id);
    if (r == null || r.deletedAt == null) return ReminderRestore.gone;
    final now = _clock();
    final quiet = passedWhileDeleted(r, now);
    await (_db.update(_r)..where((r) => r.id.equals(id))).write(
      RemindersCompanion(
        deletedAt: const Value(null),
        updatedAt: Value(now),
        snoozedUntil: quiet ? const Value(null) : const Value.absent(),
        lastFiredAt: quiet ? Value(r.remindAt) : const Value.absent(),
      ),
    );
    await syncQueue(id);
    return quiet ? ReminderRestore.restoredQuiet : ReminderRestore.restored;
  });

  /// Deleted reminders, the most recently deleted first.
  Stream<List<Reminder>> watchDeleted() =>
      (_db.select(_r)
            ..where((r) => r.deletedAt.isNotNull())
            ..orderBy([(r) => OrderingTerm.desc(r.deletedAt)]))
          .watch();

  /// [start] less a reminder's lead of [minutes]. Whole days count by the
  /// calendar ("1 day before" a 9:00 event is 9:00 the day before, also
  /// across a clock change); shorter leads by the clock.
  static DateTime reminderBefore(DateTime start, int minutes) {
    if (minutes > 0 && minutes % 1440 == 0) {
      return DateTime(
        start.year,
        start.month,
        start.day - minutes ~/ 1440,
        start.hour,
        start.minute,
      );
    }
    return start.subtract(Duration(minutes: minutes));
  }

  /// When [e]'s reminder should next go off after [now]: its lead before
  /// the next start whose reminder is still ahead. Occurrences come from
  /// the event's own repeat, so weekdays and month ends follow the event,
  /// not the reminder time (a weekday event's "1 day before" stays the day
  /// before each weekday). An old repeating event arms its next occurrence,
  /// never one in the past, which would fire at once as "missed". Null
  /// without a reminder, once a one-off event's reminder time has passed,
  /// or when the series has ended. Pure.
  static DateTime? nextEventReminderAt(Event e, DateTime now) {
    final minutes = e.reminderMinutesBefore;
    if (minutes == null || e.deletedAt != null) return null;
    final start = e.startAt.toLocal();
    final rule = RecurrenceRule.decode(e.recurrence);
    if (rule == null) {
      final at = reminderBefore(start, minutes);
      return at.isAfter(now) ? at : null;
    }
    // A start's reminder is ahead only if the start is ahead too: begin at
    // the first start after now (or the very first one) and step on until
    // its reminder is (a lead never spans more than a couple of repeats).
    // Occurrences left out of the series ("only this one") don't remind.
    final skipped = EventRepository.skippedOf(e);
    var s = reminderBefore(start, minutes).isAfter(now)
        ? start
        : rule.nextAfter(start, now);
    while (s != null &&
        (!reminderBefore(s, minutes).isAfter(now) ||
            skipped.contains(EventRepository.occurrenceKey(s)))) {
      s = rule.nextAfter(start, s);
    }
    return s == null ? null : reminderBefore(s, minutes);
  }

  /// Keeps an event's reminder in step with the event: its title and Work
  /// or Personal always; its time ([nextEventReminderAt]) only when how it
  /// was set up changed (the event's time, the lead or the repeat), so an
  /// edit elsewhere doesn't bring back a reminder the user dismissed, nor
  /// remove one that already went off or is snoozed. Removed when the event
  /// has no reminder or is deleted; a restored event gets its old reminder
  /// back rather than a new one.
  Future<void> syncEventReminder(
    Event e, {
    DateTime? now,
  }) => _db.transaction(() async {
    Future<List<Reminder>> live() =>
        (_db.select(_r)
              ..where((r) => r.eventId.equals(e.id) & r.deletedAt.isNull())
              ..orderBy([(r) => OrderingTerm.asc(r.createdAt)]))
            .get();
    var existing = await live();
    final minutes = e.reminderMinutesBefore;
    if (minutes == null || e.deletedAt != null) {
      for (final r in existing) {
        await softDelete(r.id);
      }
      return;
    }
    final at = nextEventReminderAt(e, now ?? DateTime.now());
    final rule = RecurrenceRule.decode(e.recurrence);
    final start = e.startAt.toLocal();
    // Repeats count from the event's own first start (so "10 times"
    // means the event's ten), whichever occurrence is armed now.
    final seriesStart = rule == null ? null : reminderBefore(start, minutes);
    final notes = minutes == 0
        ? 'Starting now'
        : 'Starts in ${formatMinutes(minutes)}';

    // A reminder brought back with its event re-arms from the event (its
    // old time may have passed meanwhile).
    var restored = false;
    if (existing.isEmpty && at != null) {
      // Restored with its event: bring the same reminder back.
      final gone =
          await (_db.select(_r)
                ..where((r) => r.eventId.equals(e.id) & r.deletedAt.isNotNull())
                ..orderBy([(r) => OrderingTerm.desc(r.deletedAt)])
                ..limit(1))
              .getSingleOrNull();
      if (gone != null) {
        await (_db.update(_r)..where((r) => r.id.equals(gone.id))).write(
          const RemindersCompanion(
            deletedAt: Value(null),
            status: Value(ReminderStatus.active),
          ),
        );
        existing = await live();
        restored = true;
      }
    }
    if (existing.isEmpty) {
      if (at == null) return;
      final id = await create(
        title: e.title,
        environment: e.environment,
        remindAt: at,
        recurrence: rule,
        eventId: e.id,
        type: ReminderType.event,
        notes: notes,
      );
      await (_db.update(_r)..where((r) => r.id.equals(id))).write(
        RemindersCompanion(seriesStart: Value(seriesStart)),
      );
      return;
    }
    // One reminder per event: extras (from older versions) go.
    for (final extra in existing.skip(1)) {
      await softDelete(extra.id);
    }
    final r = existing.first;
    final sameSetup =
        !restored &&
        r.notes == notes &&
        r.recurrence == e.recurrence &&
        (rule == null
            ? r.remindAt.isAtSameMomentAs(reminderBefore(start, minutes))
            : (r.seriesStart?.isAtSameMomentAs(seriesStart!) ?? false));
    if (sameSetup) {
      // Only what it says changed: keep its state (dismissed, snoozed,
      // already gone off) and its time. Nothing changed (the re-sync at
      // every launch): leave it alone, so "when it was done" stays true.
      if (r.title == e.title && r.environment == e.environment) return;
      await update(
        r.id,
        RemindersCompanion(
          title: Value(e.title),
          environment: Value(e.environment),
        ),
      );
      return;
    }
    if (at == null) {
      // Moved to a time whose reminder has already passed.
      await softDelete(r.id);
      return;
    }
    await update(
      r.id,
      RemindersCompanion(
        title: Value(e.title),
        environment: Value(e.environment),
        remindAt: Value(at),
        recurrence: Value(e.recurrence),
        notes: Value(notes),
        status: const Value(ReminderStatus.active),
      ),
    );
    // update() re-anchors a repeat on a new time; keep the event's own
    // anchor (the queue depends only on the time, already synced).
    await (_db.update(_r)..where((x) => x.id.equals(r.id))).write(
      RemindersCompanion(seriesStart: Value(seriesStart)),
    );
  });

  /// Re-times [e]'s reminder to its next occurrence ahead (after one was
  /// left out of the series or put back, which the reminder may have been
  /// armed for); removed when nothing is ahead.
  Future<void> rearmEventReminder(Event e, {DateTime? now}) =>
      _db.transaction(() async {
        final r =
            await (_db.select(_r)
                  ..where((x) => x.eventId.equals(e.id) & x.deletedAt.isNull())
                  ..limit(1))
                .getSingleOrNull();
        if (r == null) return;
        final at = nextEventReminderAt(e, now ?? DateTime.now());
        if (at == null) {
          await softDelete(r.id);
        } else if (!at.isAtSameMomentAs(r.remindAt)) {
          await update(r.id, RemindersCompanion(remindAt: Value(at)));
          // update() re-anchors a repeat; keep the event's own anchor.
          await (_db.update(_r)..where((x) => x.id.equals(r.id))).write(
            RemindersCompanion(seriesStart: Value(r.seriesStart)),
          );
        }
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

  /// Active repeating reminders of their own (not an event's or a task's:
  /// those show with their event or task), for the calendar to show at
  /// every occurrence.
  Stream<List<Reminder>> watchStandaloneRepeating() =>
      (_db.select(_r)..where(
            (r) =>
                r.deletedAt.isNull() &
                r.status.equalsValue(ReminderStatus.active) &
                r.recurrence.isNotNull() &
                r.eventId.isNull() &
                r.taskId.isNull(),
          ))
          .watch();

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
    final event = r.eventId == null
        ? null
        : await (_db.select(
            _db.events,
          )..where((x) => x.id.equals(r.eventId!))).getSingleOrNull();
    if (rule != null && event != null) {
      // An event's reminder follows the event's own repeat (weekdays,
      // month ends), not its own time's.
      final next = nextEventReminderAt(event, now);
      await (_db.update(_r)..where((x) => x.id.equals(r.id))).write(
        next == null
            ? changes.copyWith(status: const Value(ReminderStatus.completed))
            : changes.copyWith(remindAt: Value(next)),
      );
    } else if (rule != null) {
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
  /// First makes sure every event with a reminder has it (events saved
  /// before event reminders were armed, or restored from a backup);
  /// reminders already in step are left as they are.
  ///
  /// A task's reminder is on its task's side: one left on the other side
  /// (tasks moved before moves took their reminders along) follows its task.
  /// Calendar events left behind the same way follow theirs
  /// ([_repairEventSides]).
  Future<void> resyncAll() => _db.transaction(() async {
    for (final env in LifeEnvironment.values) {
      final tasksThere = _db.selectOnly(_db.tasks)
        ..addColumns([_db.tasks.id])
        ..where(_db.tasks.environment.equalsValue(env));
      await (_db.update(_r)..where(
            (r) =>
                r.taskId.isInQuery(tasksThere) &
                r.environment.equalsValue(env).not(),
          ))
          .write(RemindersCompanion(environment: Value(env)));
    }
    await _repairEventSides();
    final withReminder =
        await (_db.select(_db.events)..where(
              (e) => e.deletedAt.isNull() & e.reminderMinutesBefore.isNotNull(),
            ))
            .get();
    for (final e in withReminder) {
      await syncEventReminder(e);
    }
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

  /// Part of [resyncAll]: a linked calendar event is on its task's side,
  /// or else its project's (tasks and projects moved before moves took
  /// their events along left them on the old side). One whose project is
  /// on the other side than its task leaves the project, which says so in
  /// its history. Each event's reminders, deleted ones too, follow it.
  /// Touches only rows that differ, so running it again changes nothing.
  Future<void> _repairEventSides() async {
    final taskSide = {
      for (final t in await _db.select(_db.tasks).get()) t.id: t.environment,
    };
    final projectSide = {
      for (final p in await _db.select(_db.projects).get()) p.id: p.environment,
    };
    final linked = await (_db.select(
      _db.events,
    )..where((e) => e.taskId.isNotNull() | e.projectId.isNotNull())).get();
    for (final e in linked) {
      final side = taskSide[e.taskId] ?? projectSide[e.projectId];
      if (side == null) continue;
      final project = projectSide[e.projectId];
      final leaves = project != null && project != side;
      if (side == e.environment && !leaves) continue;
      await (_db.update(_db.events)..where((x) => x.id.equals(e.id))).write(
        EventsCompanion(
          environment: Value(side),
          projectId: leaves ? const Value(null) : const Value.absent(),
        ),
      );
      if (leaves) {
        await _activity.log(
          EntityType.event,
          e.id,
          'unlinked',
          details: e.title,
          projectId: e.projectId,
        );
      }
    }
    for (final env in LifeEnvironment.values) {
      final eventsThere = _db.selectOnly(_db.events)
        ..addColumns([_db.events.id])
        ..where(_db.events.environment.equalsValue(env));
      await (_db.update(_r)..where(
            (r) =>
                r.eventId.isInQuery(eventsThere) &
                r.environment.equalsValue(env).not(),
          ))
          .write(RemindersCompanion(environment: Value(env)));
    }
  }
}
