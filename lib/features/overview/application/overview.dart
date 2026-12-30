import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../tasks/application/task_list.dart';
import 'priority.dart';
import 'schedule.dart';

/// "Good morning" … "Good night", by the hour of [now].
String greetingFor(DateTime now) {
  final h = now.hour;
  if (h >= 5 && h < 12) return 'Good morning';
  if (h >= 12 && h < 17) return 'Good afternoon';
  if (h >= 17 && h < 22) return 'Good evening';
  return 'Good night';
}

/// Today's numbers: [completed] = tasks finished today, by the same query
/// and rule as Analytics (TaskRepository.watchCompletedBetween: archived
/// finished tasks count, reopened and deleted ones don't); [remaining] =
/// open tasks due today
/// or on today's My Day list (not overdue); [overdue] = open and past due,
/// by the same rule as Tasks (a timed task once its time has passed; a
/// dated one from the next day). [percent] = completed share of all of
/// today's work, overdue included (so it can't read 100% while something
/// overdue is waiting). Wider than My Day's progress, which counts only
/// its list.
typedef TodayStats = ({int completed, int remaining, int overdue, int percent});

/// Pure: classifies the open ones of [tasks] (as from watchDayTasks) at
/// [now]; [completed] is today's finished count, worked out elsewhere so
/// it matches Analytics (finished tasks in [tasks] are skipped).
TodayStats todayStatsOf(
  List<Task> tasks,
  DateTime now, {
  required int completed,
}) {
  final key = dayKey(now);
  var remaining = 0, overdue = 0;
  for (final t in tasks) {
    if (!t.status.isOpen) continue;
    if (groupFor(t, now) == TaskGroup.overdue) {
      overdue++;
    } else if (t.dueAt != null || t.myDayDate == key) {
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

/// How many tasks were finished today in the current Work/Personal view:
/// the query Analytics counts its days with, over today's local bounds.
final _finishedTodayProvider = StreamProvider<int>((ref) {
  final today = ref.watch(todayProvider);
  final end = DateTime(today.year, today.month, today.day + 1);
  final env = ref.watch(environmentFilterProvider).environment;
  return ref
      .watch(taskRepositoryProvider)
      .watchCompletedBetween(today, end)
      .map(
        (rows) => env == null
            ? rows.length
            : rows.where((r) => r.environment == env).length,
      );
});

/// Today's numbers in the current Work/Personal view.
final todayStatsProvider = StreamProvider<TodayStats>((ref) async* {
  final today = ref.watch(todayProvider);
  // Re-classified every minute: a timed task becomes overdue at its time.
  final now = ref.watch(nowProvider);
  final end = DateTime(today.year, today.month, today.day + 1);
  final env = ref.watch(environmentFilterProvider).environment;
  final tasks = ref.watch(taskRepositoryProvider);
  // The last use of ref: after an await this run may already be replaced.
  final completed = await ref.watch(_finishedTodayProvider.future);
  yield* tasks
      .watchDayTasks(today, end, dayKey(today))
      .map(
        (list) => todayStatsOf(
          env == null ? list : list.where((t) => t.environment == env).toList(),
          now,
          completed: completed,
        ),
      );
});

/// Retries today's numbers and their finished count (after an error).
void retryTodayStats(WidgetRef ref) {
  ref.invalidate(_finishedTodayProvider);
  ref.invalidate(todayStatsProvider);
}

/// The next reminder that will notify (title and time), or null.
final nextReminderProvider = StreamProvider<({String title, DateTime at})?>(
  (ref) => ref
      .watch(reminderRepositoryProvider)
      .watchNextPending(
        environment: ref.watch(environmentFilterProvider).environment,
      ),
);

/// Today's tasks (due today or overdue, on My Day, completed today).
final _dayTasksProvider = StreamProvider<List<Task>>((ref) {
  final today = ref.watch(todayProvider);
  final end = DateTime(today.year, today.month, today.day + 1);
  return ref
      .watch(taskRepositoryProvider)
      .watchDayTasks(today, end, dayKey(today));
});

/// Reminders going off today.
final _dayRemindersProvider = StreamProvider<List<DayReminder>>((ref) {
  final today = ref.watch(todayProvider);
  final end = DateTime(today.year, today.month, today.day + 1);
  return ref.watch(reminderRepositoryProvider).watchDayReminders(today, end);
});

/// Today's schedule in the current Work/Personal view. Two live sources
/// combined: a change to either (a task ticked off, a reminder snoozed)
/// updates it.
final todayScheduleProvider = Provider<AsyncValue<List<ScheduleEntry>>>((ref) {
  final tasks = ref.watch(_dayTasksProvider);
  final reminders = ref.watch(_dayRemindersProvider);
  final today = ref.watch(todayProvider);
  final env = ref.watch(environmentFilterProvider).environment;
  if (tasks.hasError) return AsyncError(tasks.error!, tasks.stackTrace!);
  if (reminders.hasError) {
    return AsyncError(reminders.error!, reminders.stackTrace!);
  }
  final t = tasks.value, r = reminders.value;
  if (t == null || r == null) return const AsyncLoading();
  return AsyncData(
    scheduleFor(
      env == null ? t : t.where((x) => x.environment == env).toList(),
      env == null ? r : r.where((x) => x.environment == env).toList(),
      today,
    ),
  );
});

/// Retries the schedule's sources (after an error).
void retryTodaySchedule(WidgetRef ref) {
  ref.invalidate(_dayTasksProvider);
  ref.invalidate(_dayRemindersProvider);
}

/// Today's most important open tasks in the current Work/Personal view.
final priorityTasksProvider = Provider<AsyncValue<List<Task>>>((ref) {
  final tasks = ref.watch(_dayTasksProvider);
  final now = ref.watch(nowProvider);
  final env = ref.watch(environmentFilterProvider).environment;
  return tasks.whenData(
    (list) => priorityTasksOf(
      env == null ? list : list.where((t) => t.environment == env).toList(),
      now,
    ),
  );
});

/// Open tasks due over the next 7 days (after today), grouped by day, in
/// the current Work/Personal view.
final upcomingProvider =
    StreamProvider<List<({DateTime day, List<Task> tasks})>>((ref) {
      final today = ref.watch(todayProvider);
      final start = DateTime(today.year, today.month, today.day + 1);
      final end = DateTime(today.year, today.month, today.day + 8);
      final env = ref.watch(environmentFilterProvider).environment;
      // Not repeated: tasks already in Priority tasks (My Day picks due
      // later).
      final shown = <String>{
        for (final t
            in ref.watch(priorityTasksProvider).value ?? const <Task>[])
          t.id,
      };
      return ref
          .watch(taskRepositoryProvider)
          .watchOpenDueBetween(start, end)
          .map(
            (list) => groupByDay(
              env == null
                  ? list
                  : list.where((t) => t.environment == env).toList(),
              exclude: shown,
            ),
          );
    });
