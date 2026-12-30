import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/models/recurrence_rule.dart';
import '../../domain/services/day_arithmetic.dart' show WallClock;
import '../db/app_database.dart';
import 'activity_repository.dart';
import 'reminder_repository.dart';

/// One concrete appearance of an event on the calendar (recurring events
/// expand into many occurrences).
class EventOccurrence {
  const EventOccurrence({
    required this.event,
    required this.start,
    required this.end,
  });
  final Event event;

  /// Local start/end of this occurrence.
  final DateTime start;
  final DateTime end;

  bool get isRecurring => event.recurrence != null;
  Duration get duration => end.difference(start);
}

class EventRepository {
  EventRepository(this._db, this._activity, {ReminderRepository? reminders})
    : _reminders = reminders;
  final AppDatabase _db;
  final ActivityRepository _activity;

  /// Keeps each event's reminder ("N minutes before") in step with it.
  final ReminderRepository? _reminders;

  Future<void> _syncReminder(String id) async {
    final e = await getEvent(id);
    if (e != null) await _reminders?.syncEventReminder(e);
  }

  $EventsTable get _e => _db.events;

  Stream<List<Event>> watchAll({LifeEnvironment? environment}) {
    final s = _db.select(_e)..where((e) => e.deletedAt.isNull());
    if (environment != null) {
      s.where((e) => e.environment.equalsValue(environment));
    }
    s.orderBy([(e) => OrderingTerm.asc(e.startAt)]);
    return s.watch();
  }

  /// Events linked to task [taskId] (not deleted), soonest first.
  Stream<List<Event>> watchForTask(String taskId) =>
      (_db.select(_e)
            ..where((e) => e.taskId.equals(taskId) & e.deletedAt.isNull())
            ..orderBy([(e) => OrderingTerm.asc(e.startAt)]))
          .watch();

  Future<Event?> getEvent(String id) =>
      (_db.select(_e)..where((e) => e.id.equals(id))).getSingleOrNull();

  Stream<Event?> watchEvent(String id) =>
      (_db.select(_e)..where((e) => e.id.equals(id))).watchSingleOrNull();

  /// Occurrences overlapping [from, to) (local times), recurring ones expanded.
  Stream<List<EventOccurrence>> watchRange(
    DateTime from,
    DateTime to, {
    LifeEnvironment? environment,
  }) {
    final s = _db.select(_e)
      ..where(
        (e) =>
            e.deletedAt.isNull() &
            // Non-recurring events must overlap the window; recurring ones
            // just need to have started before it ends.
            ((e.recurrence.isNull() &
                    e.startAt.isSmallerThanValue(to) &
                    e.endAt.isBiggerThanValue(from)) |
                (e.recurrence.isNotNull() & e.startAt.isSmallerThanValue(to))),
      );
    if (environment != null) {
      s.where((e) => e.environment.equalsValue(environment));
    }
    return s.watch().map((events) => expand(events, from, to));
  }

  /// How an occurrence is named in [Event.skipped]: its local start to the
  /// minute ("2026-12-14T09:30").
  static String occurrenceKey(DateTime localStart) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${localStart.year}-${two(localStart.month)}-${two(localStart.day)}'
        'T${two(localStart.hour)}:${two(localStart.minute)}';
  }

  /// The occurrences left out of [e]'s series.
  static Set<String> skippedOf(Event e) => _decodeSkipped(e.skipped);

  static Set<String> _decodeSkipped(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      return {...(jsonDecode(raw) as List).cast<String>()};
    } on Object {
      return const {}; // unreadable: skip none rather than fail
    }
  }

  /// [raw] skipped occurrences of a series that moved from [from] to [to]
  /// (local starts). Pure.
  ///
  /// A key moves by the calendar days the series moved and is rebuilt where
  /// the moved series has its occurrence on that day: at [to]'s clock time
  /// (see [RecurrenceRule.occurrences]), or an hour later where that time
  /// doesn't exist (a day whose midnight is skipped starts at 01:00). The
  /// key's own time isn't kept: in a skipped hour it isn't the series' time,
  /// and elsewhere it is [from]'s, so moving it gives [to]'s anyway.
  static String? shiftSkipped(
    String? raw,
    DateTime from,
    DateTime to, {
    WallClock local = DateTime.new,
  }) {
    final days = DateTime.utc(
      to.year,
      to.month,
      to.day,
    ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
    final keys = <String>{};
    for (final k in _decodeSkipped(raw)) {
      // Read as written ('Z'): parsed as local time, a key in this
      // machine's skipped hour would come back an hour later.
      final t = DateTime.tryParse('${k}Z');
      if (t == null) continue;
      keys.add(
        occurrenceKey(
          local(t.year, t.month, t.day + days, to.hour, to.minute, to.second),
        ),
      );
    }
    return _encodeSkipped(keys);
  }

  static String? _encodeSkipped(Set<String> keys) =>
      keys.isEmpty ? null : jsonEncode((keys.toList()..sort()));

  /// Leaves the occurrence of [id] starting at [occurrenceStart] (local) out
  /// of its series ("only this one" deleted, moved or changed). Its
  /// reminder skips it too.
  Future<void> skipOccurrence(String id, DateTime occurrenceStart) =>
      _setSkipped(id, occurrenceStart, skip: true);

  /// "Only this one": leaves the occurrence of [seriesId] starting at
  /// [occurrenceStart] out of its series and saves [values] (its new title,
  /// time, ...; not repeating) as an event of its own, in one go. Returns
  /// the new event's id.
  Future<String> detachOccurrence(
    String seriesId,
    DateTime occurrenceStart,
    EventsCompanion values,
  ) => _db.transaction(() async {
    final id = await create(
      title: values.title.value,
      environment: values.environment.value,
      startAt: values.startAt.value,
      endAt: values.endAt.value,
      allDay: values.allDay.present ? values.allDay.value : false,
      description: values.description.present ? values.description.value : '',
      location: values.location.present ? values.location.value : '',
      category: values.category.present ? values.category.value : null,
      color: values.color.present ? values.color.value : null,
      projectId: values.projectId.present ? values.projectId.value : null,
      taskId: values.taskId.present ? values.taskId.value : null,
      reminderMinutesBefore: values.reminderMinutesBefore.present
          ? values.reminderMinutesBefore.value
          : null,
    );
    await skipOccurrence(seriesId, occurrenceStart);
    return id;
  });

  /// Undoes [detachOccurrence]: the stand-alone event goes (with its
  /// reminder) and the occurrence is back in its series.
  Future<void> reattachOccurrence(
    String seriesId,
    DateTime occurrenceStart,
    String detachedId,
  ) => _db.transaction(() async {
    await _db.dismissRemindersWhere((r) => r.eventId.equals(detachedId));
    await purge(detachedId); // its reminder rows go with it (cascade)
    // So does its history (activity has no foreign key).
    await (_db.delete(_db.activityLogs)..where(
          (a) =>
              a.entityType.equalsValue(EntityType.event) &
              a.entityId.equals(detachedId),
        ))
        .go();
    await unskipOccurrence(seriesId, occurrenceStart);
  });

  /// Puts a skipped occurrence back (Undo).
  Future<void> unskipOccurrence(String id, DateTime occurrenceStart) =>
      _setSkipped(id, occurrenceStart, skip: false);

  Future<void> _setSkipped(
    String id,
    DateTime occurrenceStart, {
    required bool skip,
  }) => _db.transaction(() async {
    final e = await getEvent(id);
    if (e == null) return;
    final keys = {...skippedOf(e)};
    final key = occurrenceKey(occurrenceStart.toLocal());
    final changed = skip ? keys.add(key) : keys.remove(key);
    if (!changed) return;
    await update(
      id,
      EventsCompanion(skipped: Value(_encodeSkipped(keys))),
      log: skip ? 'skipped one occurrence' : 'restored one occurrence',
    );
    // The reminder may have been armed for that very occurrence.
    final now = await getEvent(id);
    if (now != null) await _reminders?.rearmEventReminder(now);
  });

  /// Pure expansion helper (also used in tests).
  static List<EventOccurrence> expand(
    List<Event> events,
    DateTime from,
    DateTime to,
  ) {
    final result = <EventOccurrence>[];
    for (final e in events) {
      final start = e.startAt.toLocal();
      final duration = e.endAt.difference(e.startAt);
      final rule = RecurrenceRule.decode(e.recurrence);
      if (rule == null) {
        result.add(
          EventOccurrence(event: e, start: start, end: e.endAt.toLocal()),
        );
        continue;
      }
      // Include occurrences that started before the window but still overlap.
      final lookBack = from.subtract(duration);
      // An all-day event lasts whole days: counted in days, not hours, so a
      // day that's 23 or 25 hours long (a clock change) doesn't make it end
      // an hour into the next day or the evening before.
      final days = (duration.inHours / 24).round();
      final skipped = skippedOf(e);
      for (final s in rule.between(start, lookBack, to)) {
        if (skipped.contains(occurrenceKey(s))) continue;
        final end = e.allDay
            ? DateTime(s.year, s.month, s.day + days)
            : s.add(duration);
        if (end.isAfter(from)) {
          result.add(EventOccurrence(event: e, start: s, end: end));
        }
      }
    }
    result.sort((a, b) {
      if (a.event.allDay != b.event.allDay) return a.event.allDay ? -1 : 1;
      return a.start.compareTo(b.start);
    });
    return result;
  }

  Future<String> create({
    required String title,
    required LifeEnvironment environment,
    required DateTime startAt,
    required DateTime endAt,
    bool allDay = false,
    String description = '',
    String location = '',
    String? category,
    int? color,
    RecurrenceRule? recurrence,
    String? projectId,
    String? taskId,
    int? reminderMinutesBefore,
  }) async {
    if (!endAt.isAfter(startAt)) {
      throw ArgumentError('The event must end after it starts.');
    }
    final id = newId();
    await _db.transaction(() async {
      await _db
          .into(_e)
          .insert(
            EventsCompanion.insert(
              id: Value(id),
              title: title.trim(),
              environment: environment,
              startAt: startAt,
              endAt: endAt,
              allDay: Value(allDay),
              description: Value(description),
              location: Value(location),
              category: Value(category),
              color: Value(color),
              recurrence: Value(recurrence?.encode()),
              projectId: Value(projectId),
              taskId: Value(taskId),
              reminderMinutesBefore: Value(reminderMinutesBefore),
            ),
          );
      await _activity.log(
        EntityType.event,
        id,
        'created',
        details: title,
        projectId: projectId,
      );
      await _syncReminder(id);
    });
    return id;
  }

  /// Saves [changes]; the event must still end after it starts. Its
  /// reminder follows. [log] names the change in the activity history
  /// (null: not logged, e.g. internal moves that log their own).
  Future<void> update(
    String id,
    EventsCompanion changes, {
    String? log = 'updated',
  }) => _db.transaction(() async {
    final e = await getEvent(id);
    if (e == null) {
      throw StateError('it was deleted for good in the meantime');
    }
    final start = changes.startAt.present ? changes.startAt.value : e.startAt;
    final end = changes.endAt.present ? changes.endAt.value : e.endAt;
    if (!end.isAfter(start)) {
      throw ArgumentError('The event must end after it starts.');
    }
    // The series moved: occurrences left out of it move with it (they're
    // named by their start), or they'd come back beside their copies.
    var write = changes;
    if (changes.startAt.present &&
        !changes.skipped.present &&
        e.skipped != null) {
      final from = e.startAt.toLocal(), to = start.toLocal();
      if (from != to) {
        write = write.copyWith(
          skipped: Value(shiftSkipped(e.skipped, from, to)),
        );
      }
    }
    // No longer repeating: nothing to skip.
    if (changes.recurrence.present && changes.recurrence.value == null) {
      write = write.copyWith(skipped: const Value(null));
    }
    // A linked event is on its task's side, or else its project's: the
    // task or project may have moved while the editor was open.
    if (changes.environment.present) {
      write = await _onLinkedSide(
        write,
        taskId: changes.taskId.present ? changes.taskId.value : e.taskId,
        projectId: changes.projectId.present
            ? changes.projectId.value
            : e.projectId,
      );
    }
    await (_db.update(_e)..where((e) => e.id.equals(id))).write(
      write.copyWith(updatedAt: Value(DateTime.now())),
    );
    if (log != null) {
      await _activity.log(
        EntityType.event,
        id,
        log,
        details: changes.title.present ? changes.title.value : e.title,
        projectId: write.projectId.present
            ? write.projectId.value
            : e.projectId,
      );
    }
    await _syncReminder(id);
  });

  /// [write] with the side of the event's task (or, without one, its
  /// project) when that differs, and without a project from the other side
  /// than its task. Unchanged when it links neither, or they're gone.
  Future<EventsCompanion> _onLinkedSide(
    EventsCompanion write, {
    required String? taskId,
    required String? projectId,
  }) async {
    final task = taskId == null
        ? null
        : await (_db.select(
            _db.tasks,
          )..where((t) => t.id.equals(taskId))).getSingleOrNull();
    final project = projectId == null
        ? null
        : await (_db.select(
            _db.projects,
          )..where((p) => p.id.equals(projectId))).getSingleOrNull();
    final side = task?.environment ?? project?.environment;
    if (side == null) return write;
    var out = write.copyWith(environment: Value(side));
    if (project != null && project.environment != side) {
      out = out.copyWith(projectId: const Value(null));
    }
    return out;
  }

  /// Drag-and-drop reschedule: shifts the series/event keeping its duration.
  Future<void> reschedule(
    String id,
    DateTime newStart, {
    DateTime? newEnd,
  }) async {
    final e = await getEvent(id);
    if (e == null) return;
    final end = newEnd ?? newStart.add(e.endAt.difference(e.startAt));
    if (!end.isAfter(newStart)) {
      throw ArgumentError('The event must end after it starts.');
    }
    await update(
      id,
      EventsCompanion(startAt: Value(newStart), endAt: Value(end)),
      log: 'rescheduled',
    );
  }

  Future<String> duplicate(String id) async {
    final e = await getEvent(id);
    if (e == null) throw StateError('Event not found');
    return create(
      title: '${e.title} (copy)',
      environment: e.environment,
      startAt: e.startAt,
      endAt: e.endAt,
      allDay: e.allDay,
      description: e.description,
      location: e.location,
      category: e.category,
      color: e.color,
      recurrence: RecurrenceRule.decode(e.recurrence),
      projectId: e.projectId,
      taskId: e.taskId,
      reminderMinutesBefore: e.reminderMinutesBefore,
    );
  }

  Future<void> softDelete(String id) => _db.transaction(() async {
    final now = DateTime.now();
    await (_db.update(_e)..where((e) => e.id.equals(id))).write(
      EventsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await _db.dismissRemindersWhere((r) => r.eventId.equals(id));
    await _syncReminder(id);
    await _activity.log(EntityType.event, id, 'deleted');
  });

  /// Undeletes (Undo, or from the Archive); its reminder comes back too.
  /// False when it isn't deleted (already back, or deleted for good).
  Future<bool> restore(String id) => _db.transaction(() async {
    final e = await getEvent(id);
    if (e == null || e.deletedAt == null) return false;
    await update(
      id,
      const EventsCompanion(deletedAt: Value(null)),
      log: 'restored',
    );
    return true;
  });

  Future<void> purge(String id) =>
      (_db.delete(_e)..where((e) => e.id.equals(id))).go();

  /// Deleted events, the most recently deleted first.
  Stream<List<Event>> watchDeleted() =>
      (_db.select(_e)
            ..where((e) => e.deletedAt.isNotNull())
            ..orderBy([(e) => OrderingTerm.desc(e.deletedAt)]))
          .watch();
}
