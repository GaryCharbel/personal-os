import 'package:drift/drift.dart';

import '../../domain/models/recurrence_rule.dart';
import '../db/app_database.dart';
import 'activity_repository.dart';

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
  EventRepository(this._db, this._activity);
  final AppDatabase _db;
  final ActivityRepository _activity;

  $EventsTable get _e => _db.events;

  Stream<List<Event>> watchAll({LifeEnvironment? environment}) {
    final s = _db.select(_e)..where((e) => e.deletedAt.isNull());
    if (environment != null) {
      s.where((e) => e.environment.equalsValue(environment));
    }
    s.orderBy([(e) => OrderingTerm.asc(e.startAt)]);
    return s.watch();
  }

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
      for (final s in rule.between(start, lookBack, to)) {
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
    return id;
  }

  Future<void> update(String id, EventsCompanion changes) async {
    await (_db.update(_e)..where((e) => e.id.equals(id))).write(
      changes.copyWith(updatedAt: Value(DateTime.now())),
    );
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
    );
    await _activity.log(
      EntityType.event,
      id,
      'rescheduled',
      details: e.title,
      projectId: e.projectId,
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

  Future<void> softDelete(String id) async {
    final now = DateTime.now();
    await (_db.update(_e)..where((e) => e.id.equals(id))).write(
      EventsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await _db.dismissRemindersWhere((r) => r.eventId.equals(id));
    await _activity.log(EntityType.event, id, 'deleted');
  }

  Future<void> restore(String id) =>
      update(id, const EventsCompanion(deletedAt: Value(null)));

  Future<void> purge(String id) =>
      (_db.delete(_e)..where((e) => e.id.equals(id))).go();

  Stream<List<Event>> watchDeleted() =>
      (_db.select(_e)..where((e) => e.deletedAt.isNotNull())).watch();
}
