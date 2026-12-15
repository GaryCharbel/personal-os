import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/reminder_repository.dart';
import '../../../domain/models/recurrence_rule.dart';

/// What the reminder editor is editing: a reminder being written or
/// changed. Pure, so its rules are tested without a screen.
class ReminderDraft {
  const ReminderDraft({
    required this.title,
    required this.environment,
    required this.day,
    required this.hour,
    required this.minute,
    this.recurrence,
    this.notes = '',
  });

  /// A new reminder: the next full hour from [now].
  factory ReminderDraft.fresh(LifeEnvironment environment, DateTime now) {
    final at = DateTime(now.year, now.month, now.day, now.hour + 1);
    return ReminderDraft(
      title: '',
      environment: environment,
      day: at.startOfDay,
      hour: at.hour,
      minute: 0,
    );
  }

  /// [r] as it is now (a snoozed one shows its own time, not the snooze).
  factory ReminderDraft.of(Reminder r) {
    final at = r.remindAt.toLocal();
    return ReminderDraft(
      title: r.title,
      environment: r.environment,
      day: at.startOfDay,
      hour: at.hour,
      minute: at.minute,
      recurrence: RecurrenceRule.decode(r.recurrence),
      notes: r.notes,
    );
  }

  final String title;
  final LifeEnvironment environment;

  /// The day it goes off (midnight, local).
  final DateTime day;
  final int hour;
  final int minute;
  final RecurrenceRule? recurrence;
  final String notes;

  /// When it's set for, as written (wall-clock).
  DateTime get at => DateTime(day.year, day.month, day.day, hour, minute);

  ReminderDraft copyWith({
    String? title,
    LifeEnvironment? environment,
    DateTime? day,
    int? hour,
    int? minute,
    RecurrenceRule? Function()? recurrence,
    String? notes,
  }) => ReminderDraft(
    title: title ?? this.title,
    environment: environment ?? this.environment,
    day: day ?? this.day,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    recurrence: recurrence != null ? recurrence() : this.recurrence,
    notes: notes ?? this.notes,
  );

  /// Whether this goes off at another time, or repeats differently, than
  /// [r] does now.
  /// (To the minute, and by the rule itself, not how it's stored.)
  bool whenDiffersFrom(Reminder r) =>
      !ReminderRepository.sameMinute(r.remindAt.toLocal(), at) ||
      RecurrenceRule.decode(r.recurrence) != recurrence;

  /// When it will first go off if saved at [now], or why it can't be
  /// saved. A repeating one starts at the first time its repeat allows
  /// from the picked time on: its next time when the first has passed
  /// (like capture does), or the next day it includes. Editing [original] without touching when it
  /// goes off keeps its time, even one that has passed (it's waiting to be
  /// dealt with).
  ({DateTime? at, String? problem}) resolve(
    DateTime now, {
    Reminder? original,
  }) {
    if (title.trim().isEmpty) {
      return (
        at: null,
        problem: 'Give it a name: what should it remind you of?',
      );
    }
    if (original != null && !whenDiffersFrom(original)) {
      return (at: original.remindAt.toLocal(), problem: null);
    }
    final rule = recurrence;
    if (rule == null) {
      return at.isAfter(now)
          ? (at: at, problem: null)
          : (
              at: null,
              problem:
                  'That time has already passed. Pick a later date or time.',
            );
    }
    // The first time its repeat allows, from the picked time on and still
    // ahead: a day the repeat doesn't include (a Tuesday, for "Mon, Wed")
    // moves on to the first one it does.
    final from = at.subtract(const Duration(minutes: 1));
    final next = rule.nextAfter(at, from.isAfter(now) ? from : now);
    if (next == null) {
      return (
        at: null,
        problem:
            'It would never go off: its repeat ends before now. Pick a '
            'later date, or change when the repeat ends.',
      );
    }
    return (at: next, problem: null);
  }
}
