import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';

/// Why a task is suggested for today, most pressing first.
enum SuggestionReason {
  overdue('Overdue'),
  dueToday('Due today'),
  carriedOver('From an earlier day'),
  highPriority('High priority');

  const SuggestionReason(this.label);
  final String label;
}

typedef MyDaySuggestion = ({Task task, SuggestionReason reason});

/// Picks what to suggest for [today]'s My Day from [open] tasks (already
/// not on today's list): overdue, due today, picked on an earlier day and
/// unfinished, then high or critical priority. Most pressing first, then
/// by priority and due time; at most [limit]. Pure: no clock, no database.
List<MyDaySuggestion> suggestForMyDay(
  List<Task> open,
  DateTime today, {
  int limit = 8,
}) {
  final start = DateTime(today.year, today.month, today.day);
  final tomorrow = DateTime(today.year, today.month, today.day + 1);
  final todayKey = dayKey(start);

  SuggestionReason? reasonFor(Task t) {
    final due = t.dueAt?.toLocal();
    if (due != null) {
      // Due before today: overdue. Due any time today (even a time that has
      // passed): due today, which is what today's list is for.
      if (due.isBefore(start)) return SuggestionReason.overdue;
      if (due.isBefore(tomorrow)) return SuggestionReason.dueToday;
    }
    final picked = t.myDayDate;
    if (picked != null && picked.compareTo(todayKey) < 0) {
      return SuggestionReason.carriedOver;
    }
    if (t.priority == Priority.high || t.priority == Priority.critical) {
      return SuggestionReason.highPriority;
    }
    return null;
  }

  final picked = <MyDaySuggestion>[
    for (final t in open)
      if (reasonFor(t) case final r?) (task: t, reason: r),
  ];
  picked.sort((a, b) {
    final r = a.reason.index.compareTo(b.reason.index);
    if (r != 0) return r;
    final p = b.task.priority.weight.compareTo(a.task.priority.weight);
    if (p != 0) return p;
    final da = a.task.dueAt, db = b.task.dueAt;
    if (da != null && db != null) {
      final d = da.compareTo(db);
      if (d != 0) return d;
    } else if (da != null || db != null) {
      return da == null ? 1 : -1;
    }
    return a.task.createdAt.compareTo(b.task.createdAt);
  });
  return picked.take(limit).toList();
}
