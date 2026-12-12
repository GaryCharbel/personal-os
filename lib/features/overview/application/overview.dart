import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';

/// "Good morning" … "Good night", by the hour of [now].
String greetingFor(DateTime now) {
  final h = now.hour;
  if (h >= 5 && h < 12) return 'Good morning';
  if (h >= 12 && h < 17) return 'Good afternoon';
  if (h >= 17 && h < 22) return 'Good evening';
  return 'Good night';
}

/// Today's numbers: [completed] today; [remaining] = open tasks due today
/// or on today's My Day list (not overdue); [overdue] = open, due before
/// today. [percent] = completed share of all of today's work, overdue
/// included (so it can't read 100% while something overdue is waiting).
typedef TodayStats = ({int completed, int remaining, int overdue, int percent});

/// Pure: classifies [tasks] (as from watchDayTasks) for the day starting at
/// [today] (local midnight).
TodayStats todayStatsOf(List<Task> tasks, DateTime today) {
  final start = DateTime(today.year, today.month, today.day);
  final key = dayKey(start);
  var completed = 0, remaining = 0, overdue = 0;
  for (final t in tasks) {
    if (t.status == TaskStatus.completed) {
      completed++;
      continue;
    }
    final due = t.dueAt?.toLocal();
    if (due != null && due.isBefore(start)) {
      overdue++;
    } else if (due != null || t.myDayDate == key) {
      remaining++;
    }
  }
  final all = completed + remaining + overdue;
  return (
    completed: completed,
    remaining: remaining,
    overdue: overdue,
    percent: all == 0 ? 0 : (completed * 100 / all).round(),
  );
}

/// Today's numbers in the current Work/Personal view.
final todayStatsProvider = StreamProvider<TodayStats>((ref) {
  final today = ref.watch(todayProvider);
  final end = DateTime(today.year, today.month, today.day + 1);
  final env = ref.watch(environmentFilterProvider).environment;
  return ref
      .watch(taskRepositoryProvider)
      .watchDayTasks(today, end, dayKey(today))
      .map(
        (list) => todayStatsOf(
          env == null ? list : list.where((t) => t.environment == env).toList(),
          today,
        ),
      );
});

/// The next reminder that will notify (title and time), or null.
final nextReminderProvider = StreamProvider<({String title, DateTime at})?>(
  (ref) => ref.watch(reminderRepositoryProvider).watchNextPending(),
);
