import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/event_repository.dart';
import '../../../domain/models/recurrence_rule.dart';
import '../../../services/logger.dart';

/// What the event editor holds: every field, in the units the form uses
/// (a day plus an hour and minute; all-day events by their first and last
/// day). Pure: [start]/[end]/[validate] turn it into what's stored.
@immutable
class EventDraft {
  const EventDraft({
    this.title = '',
    required this.environment,
    this.allDay = false,
    required this.startDay,
    this.startHour = 9,
    this.startMinute = 0,
    required this.endDay,
    this.endHour = 10,
    this.endMinute = 0,
    this.location = '',
    this.category,
    this.color,
    this.recurrence,
    this.reminderMinutes,
    this.projectId,
    this.taskId,
    this.description = '',
  });

  /// A new event on [day]: an hour from the next whole hour when it's today,
  /// otherwise 9 to 10.
  factory EventDraft.on(
    DateTime day,
    LifeEnvironment environment, {
    required DateTime now,
  }) {
    final d = day.startOfDay;
    // Today: the next whole hour (late at night, the day's last hour,
    // ending at midnight); other days 9 to 10.
    final hour = d.isSameDay(now) ? (now.hour + 1).clamp(9, 23) : 9;
    final end = DateTime(d.year, d.month, d.day, hour + 1);
    return EventDraft(
      environment: environment,
      startDay: d,
      startHour: hour,
      endDay: end.startOfDay,
      endHour: end.hour,
    );
  }

  /// A new one-hour event starting at [start] (a time picked on the grid).
  factory EventDraft.at(DateTime start, LifeEnvironment environment) {
    // An hour by the clock (right on a clock-change day too).
    final end = DateTime(
      start.year,
      start.month,
      start.day,
      start.hour + 1,
      start.minute,
    );
    return EventDraft(
      environment: environment,
      startDay: start.startOfDay,
      startHour: start.hour,
      startMinute: start.minute,
      endDay: end.startOfDay,
      endHour: end.hour,
      endMinute: end.minute,
    );
  }

  /// The form for one occurrence of repeating [e]: the series' values at
  /// the occurrence's date and time (starting at [occurrence]).
  factory EventDraft.ofOccurrence(Event e, DateTime occurrence) {
    final d = EventDraft.of(e);
    final start = occurrence.toLocal();
    if (e.allDay) {
      final days = DateTime.utc(d.endDay.year, d.endDay.month, d.endDay.day)
          .difference(
            DateTime.utc(d.startDay.year, d.startDay.month, d.startDay.day),
          )
          .inDays;
      return d.copyWith(
        startDay: start.startOfDay,
        endDay: start.startOfDay.addDays(days),
      );
    }
    final end = start.add(e.endAt.difference(e.startAt));
    return d.copyWith(
      startDay: start.startOfDay,
      startHour: start.hour,
      startMinute: start.minute,
      endDay: end.startOfDay,
      endHour: end.hour,
      endMinute: end.minute,
    );
  }

  /// This form, edited on one occurrence (from [occurrence]), as the whole
  /// [series]: dates move the series by as much as the occurrence moved
  /// (calendar days and wall-clock minutes), the repeat's weekdays and end
  /// with them (unless the repeat itself was changed).
  EventDraft asSeries(Event series, DateTime occurrence) {
    final from = EventDraft.ofOccurrence(series, occurrence);
    int dayDiff(DateTime a, DateTime b) => DateTime.utc(
      b.year,
      b.month,
      b.day,
    ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
    final s = series.startAt.toLocal(), e = series.endAt.toLocal();
    final startDays = dayDiff(from.start, start);
    final startMinutes = allDay
        ? 0
        : (startHour * 60 + startMinute) -
              (from.startHour * 60 + from.startMinute);
    final endDays = dayDiff(from.end, end);
    final endMinutes = allDay
        ? 0
        : (endHour * 60 + endMinute) - (from.endHour * 60 + from.endMinute);
    final ns = DateTime(
      s.year,
      s.month,
      s.day + startDays,
      s.hour,
      s.minute + startMinutes,
    );
    final ne = DateTime(
      e.year,
      e.month,
      e.day + endDays,
      e.hour,
      e.minute + endMinutes,
    );
    final sameRule = recurrence == RecurrenceRule.decode(series.recurrence);
    final lastDay = allDay
        ? ne.subtract(const Duration(microseconds: 1)).startOfDay
        : ne.startOfDay;
    return copyWith(
      startDay: ns.startOfDay,
      startHour: ns.hour,
      startMinute: ns.minute,
      endDay: lastDay,
      endHour: ne.hour,
      endMinute: ne.minute,
      recurrence: () => sameRule && recurrence != null
          ? shiftRule(recurrence!, startDays)
          : recurrence,
    );
  }

  /// The form for an existing event (all-day ones by their last day, not
  /// the exclusive end).
  factory EventDraft.of(Event e) {
    final s = e.startAt.toLocal(), en = e.endAt.toLocal();
    final last = e.allDay
        ? en.subtract(const Duration(microseconds: 1)).startOfDay
        : en.startOfDay;
    return EventDraft(
      title: e.title,
      environment: e.environment,
      allDay: e.allDay,
      startDay: s.startOfDay,
      startHour: s.hour,
      startMinute: s.minute,
      endDay: last,
      endHour: en.hour,
      endMinute: en.minute,
      location: e.location,
      category: e.category,
      color: e.color,
      recurrence: RecurrenceRule.decode(e.recurrence),
      reminderMinutes: e.reminderMinutesBefore,
      projectId: e.projectId,
      taskId: e.taskId,
      description: e.description,
    );
  }

  final String title;
  final LifeEnvironment environment;
  final bool allDay;
  final DateTime startDay;
  final int startHour, startMinute;

  /// The last day it covers (for all-day events) or the day it ends.
  final DateTime endDay;
  final int endHour, endMinute;
  final String location;
  final String? category;
  final int? color;
  final RecurrenceRule? recurrence;
  final int? reminderMinutes;
  final String? projectId;
  final String? taskId;
  final String description;

  DateTime get start => allDay
      ? startDay.startOfDay
      : DateTime(
          startDay.year,
          startDay.month,
          startDay.day,
          startHour,
          startMinute,
        );

  /// All-day events end at the midnight after their last day (exclusive).
  DateTime get end => allDay
      ? DateTime(endDay.year, endDay.month, endDay.day + 1)
      : DateTime(endDay.year, endDay.month, endDay.day, endHour, endMinute);

  /// What's wrong, said so it can be fixed; null when it can be saved.
  String? validate() {
    final t = title.trim();
    if (t.isEmpty) return 'Give the event a title.';
    if (t.length > 300) {
      return 'The title is ${t.length} characters; the limit is 300. Put '
          'the rest in the notes.';
    }
    if (!end.isAfter(start)) {
      return allDay
          ? "The last day can't be before the first one."
          : 'It has to end after it starts: pick a later end time.';
    }
    return null;
  }

  EventDraft copyWith({
    String? title,
    LifeEnvironment? environment,
    bool? allDay,
    DateTime? startDay,
    int? startHour,
    int? startMinute,
    DateTime? endDay,
    int? endHour,
    int? endMinute,
    String? location,
    ValueGetter<String?>? category,
    ValueGetter<int?>? color,
    ValueGetter<RecurrenceRule?>? recurrence,
    ValueGetter<int?>? reminderMinutes,
    ValueGetter<String?>? projectId,
    ValueGetter<String?>? taskId,
    String? description,
  }) => EventDraft(
    title: title ?? this.title,
    environment: environment ?? this.environment,
    allDay: allDay ?? this.allDay,
    startDay: startDay ?? this.startDay,
    startHour: startHour ?? this.startHour,
    startMinute: startMinute ?? this.startMinute,
    endDay: endDay ?? this.endDay,
    endHour: endHour ?? this.endHour,
    endMinute: endMinute ?? this.endMinute,
    location: location ?? this.location,
    category: category != null ? category() : this.category,
    color: color != null ? color() : this.color,
    recurrence: recurrence != null ? recurrence() : this.recurrence,
    reminderMinutes: reminderMinutes != null
        ? reminderMinutes()
        : this.reminderMinutes,
    projectId: projectId != null ? projectId() : this.projectId,
    taskId: taskId != null ? taskId() : this.taskId,
    description: description ?? this.description,
  );

  /// Switches between all-day and timed. An all-day event turned timed
  /// gets 9 to 10 on its first day (its midnights would read 00:00–00:00).
  /// A timed one turned all-day covers the days it ran on: one that ended
  /// at midnight ended with the day before (23:00–00:00 is one day, not
  /// two).
  EventDraft withAllDay(bool value) {
    if (value == allDay) return this;
    if (value) {
      final endsAtMidnight =
          endHour == 0 && endMinute == 0 && endDay.isAfter(startDay);
      return copyWith(
        allDay: true,
        endDay: endsAtMidnight ? endDay.addDays(-1) : endDay,
      );
    }
    return copyWith(
      allDay: false,
      startHour: 9,
      startMinute: 0,
      endDay: startDay,
      endHour: 10,
      endMinute: 0,
    );
  }

  /// Moving the start keeps the length (as calendars do): a 1-hour event
  /// moved to 3 PM ends at 4 PM.
  EventDraft withStart(DateTime day, int hour, int minute) {
    final length = end.difference(start);
    final next = copyWith(startDay: day, startHour: hour, startMinute: minute);
    if (allDay) {
      // Counted in calendar days (UTC dates), so a clock change between
      // them doesn't lose or add one.
      final days = DateTime.utc(endDay.year, endDay.month, endDay.day)
          .difference(DateTime.utc(startDay.year, startDay.month, startDay.day))
          .inDays;
      return next.copyWith(endDay: day.startOfDay.addDays(days));
    }
    final e = next.start.add(length);
    return next.copyWith(
      endDay: e.startOfDay,
      endHour: e.hour,
      endMinute: e.minute,
    );
  }

  EventsCompanion toCompanion() => EventsCompanion(
    title: Value(title.trim()),
    environment: Value(environment),
    allDay: Value(allDay),
    startAt: Value(start),
    endAt: Value(end),
    location: Value(location.trim()),
    category: Value(category?.trim().isEmpty ?? true ? null : category!.trim()),
    color: Value(color),
    recurrence: Value(recurrence?.encode()),
    reminderMinutesBefore: Value(reminderMinutes),
    projectId: Value(projectId),
    taskId: Value(taskId),
    description: Value(description.trim()),
  );
}

/// [rule] for a series moved by [days]: the weekdays it repeats on move
/// with it (an every-Mon/Wed series moved a day becomes every Tue/Thu) and
/// so does its end date, so the same occurrences, shifted, remain. Pure.
RecurrenceRule shiftRule(RecurrenceRule rule, int days) {
  if (days == 0) return rule;
  final until = rule.until;
  return rule.copyWith(
    weekdays: [for (final d in rule.weekdays) ((d - 1 + days) % 7 + 7) % 7 + 1]
      ..sort(),
    until: until == null
        ? null
        : DateTime(
            until.year,
            until.month,
            until.day + days,
            until.hour,
            until.minute,
          ),
  );
}

/// User-facing event operations: each reports success (with Undo where it
/// makes sense) or an actionable error. Like TaskActions, they hold the
/// app's container and messenger so messages survive the editor closing.
class EventActions {
  EventActions._(this._container, this._messenger);

  factory EventActions.of(BuildContext context) => EventActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  EventRepository get _repo => _container.read(eventRepositoryProvider);

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('event action failed: $what', e, st);
      // The repository's own reasons read as sentences, not exceptions.
      final why = switch (e) {
        ArgumentError(:final message) => '$message',
        StateError(:final message) => message,
        _ => '$e',
      };
      if (_messenger.mounted) {
        Toast.errorOn(
          _messenger,
          "Couldn't $what: $why. Nothing was changed. Try again; if it keeps "
          'failing, restart Personal OS and check Settings → Data.',
        );
      }
      return null;
    }
  }

  /// Saves [draft] as a new event, or over [existing]. Returns whether it
  /// was saved (the editor stays open otherwise).
  Future<bool> save(EventDraft draft, {Event? existing}) async {
    final problem = draft.validate();
    if (problem != null) {
      if (_messenger.mounted) Toast.errorOn(_messenger, problem);
      return false;
    }
    final ok = await _guard(
      existing == null ? 'add the event' : 'save the event',
      () async {
        if (existing == null) {
          final c = draft.toCompanion();
          await _repo.create(
            title: c.title.value,
            environment: c.environment.value,
            startAt: c.startAt.value,
            endAt: c.endAt.value,
            allDay: c.allDay.value,
            description: c.description.value,
            location: c.location.value,
            category: c.category.value,
            color: c.color.value,
            recurrence: draft.recurrence,
            projectId: c.projectId.value,
            taskId: c.taskId.value,
            reminderMinutesBefore: c.reminderMinutesBefore.value,
          );
        } else {
          await _repo.update(existing.id, draft.toCompanion());
        }
        return true;
      },
    );
    if (ok != true) return false;
    // A reminder whose time has already gone can't go off: say so rather
    // than leave it silently unset.
    final m = draft.reminderMinutes;
    final tooLate =
        m != null &&
        draft.recurrence == null &&
        !draft.start.subtract(Duration(minutes: m)).isAfter(DateTime.now());
    if (_messenger.mounted) {
      Toast.successOn(
        _messenger,
        [
          existing == null
              ? 'Added “${draft.title.trim()}”.'
              : 'Saved “${draft.title.trim()}”.',
          if (tooLate)
            "Its reminder time has already passed, so it won't remind you; "
                'pick a shorter reminder to get one.',
        ].join(' '),
      );
    }
    return true;
  }

  /// Moves [event] so the occurrence that started at [from] starts at
  /// [to] (a drag on the calendar): by calendar days and wall-clock
  /// minutes, so it lands where it was dropped across clock changes too.
  /// It keeps its length (an all-day one its days); a repeating event moves
  /// as a whole series. With Undo. Returns whether it moved.
  Future<bool> move(
    Event dragged, {
    required DateTime from,
    required DateTime to,
  }) async {
    final days = DateTime.utc(
      to.year,
      to.month,
      to.day,
    ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
    final minutes = (to.hour * 60 + to.minute) - (from.hour * 60 + from.minute);
    if (days == 0 && minutes == 0) return false;
    // As it is now (it may have changed since the drag began).
    final event = await _repo.getEvent(dragged.id) ?? dragged;
    final s = event.startAt.toLocal(), e = event.endAt.toLocal();
    final dm = event.allDay ? 0 : minutes;
    // Start and end move by the same calendar days and wall-clock minutes.
    final start = DateTime(
      s.year,
      s.month,
      s.day + days,
      s.hour,
      s.minute + dm,
    );
    final end = DateTime(e.year, e.month, e.day + days, e.hour, e.minute + dm);
    final rule = RecurrenceRule.decode(event.recurrence);
    final moved = rule == null ? null : shiftRule(rule, days);
    final ok = await _guard('move the event', () async {
      await _repo.update(
        event.id,
        EventsCompanion(
          startAt: Value(start),
          endAt: Value(end),
          recurrence: Value(moved?.encode()),
        ),
        log: 'rescheduled',
      );
      return true;
    });
    if (ok != true) return false;
    if (_messenger.mounted) {
      final formats = _container.read(dateFormatsProvider);
      final occurrence = event.allDay
          ? DateTime(to.year, to.month, to.day)
          : DateTime(to.year, to.month, to.day, to.hour, to.minute);
      Toast.successOn(
        _messenger,
        [
          '“${event.title}” moved to ${formats.relativeDay(occurrence)}'
              '${event.allDay ? '' : ' ${formats.time(occurrence)}'}.',
          if (rule != null)
            days != 0 && rule.weekdays.isNotEmpty
                ? 'Every time it repeats moved too (now ${moved!.describe()}).'
                : 'Every time it repeats moved too.',
        ].join(' '),
        undo: true,
        action: SnackBarAction(
          label: 'Undo',
          // Exactly as it was (same instants, same repeat).
          onPressed: () => _guard('undo the move', () async {
            await _repo.update(
              event.id,
              EventsCompanion(
                startAt: Value(event.startAt),
                endAt: Value(event.endAt),
                recurrence: Value(event.recurrence),
              ),
              log: 'rescheduled',
            );
            return true;
          }),
        ),
      );
    }
    return true;
  }

  /// "Only this one" of a repeating [series]: the occurrence that started
  /// at [occurrence] gets [draft]'s values (not repeating) as an event of
  /// its own, and leaves the series. With Undo. Returns whether it saved.
  Future<bool> saveOccurrence(
    Event series,
    DateTime occurrence,
    EventDraft draft,
  ) async {
    final problem = draft.validate();
    if (problem != null) {
      if (_messenger.mounted) Toast.errorOn(_messenger, problem);
      return false;
    }
    final values = draft.copyWith(recurrence: () => null).toCompanion();
    final id = await _guard(
      'save this one',
      () => _repo.detachOccurrence(series.id, occurrence, values),
    );
    if (id == null) return false;
    _reportDetached(
      series,
      occurrence,
      id,
      'Changed only this one; the rest of “${series.title}” is as it was.',
    );
    return true;
  }

  /// "Only this one" of a repeating [series] moved by a drag: the
  /// occurrence from [from] becomes an event of its own at [to] (same
  /// length), and leaves the series. With Undo.
  Future<bool> moveOccurrence(
    Event series, {
    required DateTime from,
    required DateTime to,
  }) async {
    final length = series.endAt.difference(series.startAt);
    final start = series.allDay ? DateTime(to.year, to.month, to.day) : to;
    final end = series.allDay
        ? DateTime(
            start.year,
            start.month,
            start.day + (length.inHours / 24).round(),
          )
        : start.add(length);
    final values = EventDraft.of(series)
        .copyWith(recurrence: () => null)
        .toCompanion()
        .copyWith(startAt: Value(start), endAt: Value(end));
    final id = await _guard(
      'move this one',
      () => _repo.detachOccurrence(series.id, from, values),
    );
    if (id == null) return false;
    final formats = _container.read(dateFormatsProvider);
    _reportDetached(
      series,
      from,
      id,
      'Moved only this one to ${formats.relativeDay(start)}'
      '${series.allDay ? '' : ' ${formats.time(start)}'}.',
    );
    return true;
  }

  void _reportDetached(
    Event series,
    DateTime occurrence,
    String detachedId,
    String message,
  ) {
    if (!_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      message,
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _guard('undo that', () async {
          await _repo.reattachOccurrence(series.id, occurrence, detachedId);
          return true;
        }),
      ),
    );
  }

  /// Deletes only the occurrence of repeating [series] that started at
  /// [occurrence] (the rest stays), with Undo.
  Future<bool> deleteOccurrence(Event series, DateTime occurrence) async {
    final ok = await _guard('delete this one', () async {
      await _repo.skipOccurrence(series.id, occurrence);
      return true;
    });
    if (ok != true) return false;
    if (_messenger.mounted) {
      final formats = _container.read(dateFormatsProvider);
      Toast.successOn(
        _messenger,
        'Deleted “${series.title}” on ${formats.relativeDay(occurrence)}; '
        'the other times stay.',
        undo: true,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _guard('bring it back', () async {
            await _repo.unskipOccurrence(series.id, occurrence);
            return true;
          }),
        ),
      );
    }
    return true;
  }

  /// Deletes [event] (every occurrence of a repeating one), with Undo.
  Future<bool> delete(Event event) async {
    final ok = await _guard('delete the event', () async {
      await _repo.softDelete(event.id);
      return true;
    });
    if (ok != true) return false;
    if (_messenger.mounted) {
      Toast.successOn(
        _messenger,
        'Deleted “${event.title}”.',
        undo: true,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _guard('bring the event back', () async {
            await _repo.restore(event.id);
            return true;
          }),
        ),
      );
    }
    return true;
  }
}
