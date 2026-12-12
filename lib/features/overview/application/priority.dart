import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../tasks/application/task_list.dart';

/// Today's most important open work: overdue, due today or on today's My
/// Day list, highest priority first, then most overdue / soonest due; at
/// most [limit]. Pure.
List<Task> priorityTasksOf(List<Task> tasks, DateTime now, {int limit = 5}) {
  final key = dayKey(now);
  final today = <Task>[
    for (final t in tasks)
      if (t.status.isOpen &&
          (t.myDayDate == key ||
              switch (groupFor(t, now)) {
                TaskGroup.overdue || TaskGroup.today => true,
                _ => false,
              }))
        t,
  ];
  today.sort((a, b) {
    final p = b.priority.weight.compareTo(a.priority.weight);
    if (p != 0) return p;
    final da = a.dueAt, db = b.dueAt;
    if (da != null && db != null) return da.compareTo(db);
    if (da != null || db != null) return da == null ? 1 : -1;
    return a.createdAt.compareTo(b.createdAt);
  });
  return today.take(limit).toList();
}

/// [tasks] (due after today) grouped by local day, in order; days without
/// tasks are left out. Pure.
List<({DateTime day, List<Task> tasks})> groupByDay(List<Task> tasks) {
  final byDay = <String, ({DateTime day, List<Task> tasks})>{};
  for (final t in tasks) {
    final due = t.dueAt?.toLocal();
    if (due == null) continue;
    final day = DateTime(due.year, due.month, due.day);
    byDay.putIfAbsent(dayKey(day), () => (day: day, tasks: <Task>[]));
    byDay[dayKey(day)]!.tasks.add(t);
  }
  final days = byDay.values.toList()..sort((a, b) => a.day.compareTo(b.day));
  for (final d in days) {
    d.tasks.sort((a, b) {
      final p = b.priority.weight.compareTo(a.priority.weight);
      return p != 0 ? p : a.dueAt!.compareTo(b.dueAt!);
    });
  }
  return days;
}
