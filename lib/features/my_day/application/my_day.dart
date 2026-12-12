import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../tasks/application/task_list.dart';
import 'suggestions.dart';

/// Today's My Day list in the current environment view. Follows the clock:
/// at midnight it becomes the new (empty) day's list.
final myDayTasksProvider = StreamProvider<List<Task>>((ref) {
  final day = dayKey(ref.watch(todayProvider));
  final env = ref.watch(environmentFilterProvider).environment;
  return ref
      .watch(taskRepositoryProvider)
      .watchMyDay(day)
      .map(
        (list) => env == null
            ? list
            : list.where((t) => t.environment == env).toList(),
      );
});

/// What to suggest for today (overdue, due today, carried over, high
/// priority), in the current environment view.
final myDaySuggestionsProvider = StreamProvider<List<MyDaySuggestion>>((ref) {
  final today = ref.watch(todayProvider);
  final env = ref.watch(environmentFilterProvider).environment;
  // Blocked tasks (waiting on an unfinished dependency) can't be started.
  final blocked = ref.watch(blockedIdsProvider).value ?? const <String>{};
  return ref
      .watch(taskRepositoryProvider)
      .watchMyDayCandidates(dayKey(today))
      .map(
        (list) => suggestForMyDay(
          env == null ? list : list.where((t) => t.environment == env).toList(),
          today,
          blocked: blocked,
        ),
      );
});

/// How today is going: [done] of [total] tasks on the list, and the
/// estimated minutes left on the unfinished ones you can work on (Waiting
/// tasks are on someone else; null when none has an estimate).
typedef MyDayProgress = ({int done, int total, int? minutesLeft});

MyDayProgress myDayProgressOf(List<Task> list) {
  var done = 0;
  int? left;
  for (final t in list) {
    if (t.status == TaskStatus.completed) {
      done++;
    } else if (t.status != TaskStatus.waiting && t.estimatedMinutes != null) {
      final m = t.estimatedMinutes!;
      left = (left ?? 0) + m;
    }
  }
  return (done: done, total: list.length, minutesLeft: left);
}

/// Today's progress on the My Day list in the current Work/Personal view.
/// (The Overview's "Today's work" is wider: everything due today, overdue
/// or on My Day.)
final myDayProgressProvider = Provider<MyDayProgress?>((ref) {
  final list = ref.watch(myDayTasksProvider).value;
  return list == null ? null : myDayProgressOf(list);
});
