import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../tasks/application/task_list.dart';
import 'suggestions.dart';

/// A day's My Day list (`yyyy-MM-dd`) in a Work/Personal view (null: both).
typedef MyDayKey = ({String day, LifeEnvironment? environment});

Stream<List<Task>> _myDayList(Ref ref, MyDayKey k) => ref
    .watch(taskRepositoryProvider)
    .watchMyDay(k.day)
    .map(
      (list) => k.environment == null
          ? list
          : list.where((t) => t.environment == k.environment).toList(),
    );

Stream<List<MyDaySuggestion>> _suggestions(Ref ref, MyDayKey k) {
  // Blocked tasks (waiting on an unfinished dependency) can't be started.
  final blocked = ref.watch(blockedIdsProvider).value ?? const <String>{};
  final env = k.environment;
  return ref
      .watch(taskRepositoryProvider)
      .watchMyDayCandidates(k.day)
      .map(
        (list) => suggestForMyDay(
          env == null ? list : list.where((t) => t.environment == env).toList(),
          parseDayKey(k.day),
          blocked: blocked,
        ),
      );
}

MyDayKey _todayKey(Ref ref) => (
  day: dayKey(ref.watch(todayProvider)),
  environment: ref.watch(environmentFilterProvider).environment,
);

/// Today's My Day list in the current environment view. Follows the clock:
/// at midnight it becomes the new (empty) day's list.
final myDayTasksProvider = StreamProvider<List<Task>>(
  (ref) => _myDayList(ref, _todayKey(ref)),
);

/// One day's My Day list in one view, whatever the clock says: what a
/// sheet opened on that day keeps working on after midnight.
final myDayTasksForProvider = StreamProvider.autoDispose
    .family<List<Task>, MyDayKey>(_myDayList);

/// What to suggest for today (overdue, due today, carried over, high
/// priority), in the current environment view.
final myDaySuggestionsProvider = StreamProvider<List<MyDaySuggestion>>(
  (ref) => _suggestions(ref, _todayKey(ref)),
);

/// The suggestions for one day in one view, whatever the clock says.
final myDaySuggestionsForProvider = StreamProvider.autoDispose
    .family<List<MyDaySuggestion>, MyDayKey>(_suggestions);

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
