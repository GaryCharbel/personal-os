import '../../../data/db/app_database.dart';

enum ScheduleKind { task, reminder }

/// One line of today's schedule. [at] is null for an all-day deadline.
typedef ScheduleEntry = ({
  ScheduleKind kind,
  String title,
  DateTime? at,
  bool done,
  String? taskId,
});

/// A reminder going off today (see ReminderRepository.watchDayReminders).
typedef DayReminder = ({
  String reminderId,
  String title,
  DateTime at,
  String? taskId,

  /// The event it reminds of (an event's reminder), if any.
  String? eventId,
  LifeEnvironment environment,
  bool delivered,
});

/// Today's schedule: tasks due today (timed ones at their time, dated ones
/// as all-day deadlines, completed ones kept and marked done) and reminders
/// going off today. A task's own reminder isn't listed again when the task
/// is; a reminder that still has a time ahead (snoozed) isn't also listed
/// at the time it already went off. All-day first, then by time. Pure.
List<ScheduleEntry> scheduleFor(
  List<Task> tasks,
  List<DayReminder> reminders,
  DateTime today,
) {
  final start = DateTime(today.year, today.month, today.day);
  final end = DateTime(today.year, today.month, today.day + 1);
  final entries = <ScheduleEntry>[];
  final shown = <String>{};
  for (final t in tasks) {
    final due = t.dueAt?.toLocal();
    if (due == null || due.isBefore(start) || !due.isBefore(end)) continue;
    shown.add(t.id);
    entries.add((
      kind: ScheduleKind.task,
      title: t.title,
      at: t.hasDueTime ? due : null,
      done: t.status == TaskStatus.completed,
      taskId: t.id,
    ));
  }
  final stillPending = {
    for (final r in reminders)
      if (!r.delivered) r.reminderId,
  };
  for (final r in reminders) {
    if (r.taskId != null && shown.contains(r.taskId)) continue;
    if (r.delivered && stillPending.contains(r.reminderId)) continue;
    entries.add((
      kind: ScheduleKind.reminder,
      title: r.title,
      at: r.at.toLocal(),
      done: r.delivered,
      taskId: r.taskId,
    ));
  }
  entries.sort((a, b) {
    final x = a.at, y = b.at;
    if (x == null && y == null) return a.title.compareTo(b.title);
    if (x == null) return -1;
    if (y == null) return 1;
    return x.compareTo(y);
  });
  return entries;
}
