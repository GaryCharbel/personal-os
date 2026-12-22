import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/planning_repository.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../services/logger.dart';
import '../../my_day/application/my_day.dart';
import 'planner.dart';

/// The day's plan and review as they're saved: null while nothing is saved
/// for today. Follows the clock: at midnight it becomes the new day's.
final dailyReviewProvider = StreamProvider<DailyReview?>((ref) {
  final day = dayKey(ref.watch(todayProvider));
  return ref.watch(planningRepositoryProvider).watchDay(day);
});

/// Today's whole My Day list, Work and Personal together: the review is of
/// the day (one review per day), whichever side is showing.
final dayReviewTasksProvider = StreamProvider<List<Task>>((ref) {
  final day = dayKey(ref.watch(todayProvider));
  return ref.watch(taskRepositoryProvider).watchMyDay(day);
});

/// What "Plan today" offers, in the current Work/Personal view (like the
/// page it's opened from): today's open picks and My Day's suggestions.
final planOfferProvider = Provider<AsyncValue<PlanOffer>>((ref) {
  final list = ref.watch(myDayTasksProvider);
  final suggestions = ref.watch(myDaySuggestionsProvider);
  if (list case AsyncError(:final error, :final stackTrace)) {
    return AsyncError(error, stackTrace);
  }
  if (suggestions case AsyncError(:final error, :final stackTrace)) {
    return AsyncError(error, stackTrace);
  }
  final l = list.value, s = suggestions.value;
  if (l == null || s == null) return const AsyncLoading();
  return AsyncData(planOffer(myDay: l, suggestions: s));
});

/// User-facing planning operations: each reports success (with Undo where
/// tasks move) or an actionable error. Like TaskActions, they hold the
/// app's container and messenger, so messages outlive the closed sheet.
class PlannerActions {
  PlannerActions._(this._container, this._messenger);

  factory PlannerActions.of(BuildContext context) => PlannerActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  PlanningRepository get _plans => _container.read(planningRepositoryProvider);
  TaskRepository get _tasks => _container.read(taskRepositoryProvider);

  /// Runs [op]; on failure logs it and shows what happened and what to do.
  /// Text that can't be saved says what to change instead.
  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on PlanningInputException catch (e) {
      Toast.errorOn(_messenger, "Couldn't $what: ${e.message}");
      return null;
    } on Object catch (e, st) {
      log.error('planner action failed: $what', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't $what: $e. Nothing was changed. Try again; if it keeps "
        'failing, restart Personal OS and check Settings → Data.',
      );
      return null;
    }
  }

  /// Saves [day]'s intention. True when saved (the sheet closes).
  Future<bool> savePlan(String day, String intention) async {
    final ok = await _guard('save the plan', () async {
      await _plans.savePlan(day, intention: intention);
      return true;
    });
    if (ok != true) return false;
    Toast.successOn(_messenger, 'Plan saved for today.');
    return true;
  }

  /// Saves [day]'s review, then moves [carry]'s tasks to its day when
  /// given (with Undo). True when the review was saved (the sheet closes).
  Future<bool> saveReview(
    String day, {
    required String wins,
    required String blockers,
    int? rating,
    CarryOver? carry,
  }) async {
    final ok = await _guard('save the review', () async {
      await _plans.saveReview(
        day,
        wins: wins,
        blockers: blockers,
        rating: rating,
      );
      return true;
    });
    if (ok != true) return false;
    if (carry == null || carry.tasks.isEmpty) {
      Toast.successOn(_messenger, 'Review saved.');
      return true;
    }
    final to = carry.day;
    // The list may be a moment old: remember what's saved now.
    final before = <String, String?>{
      for (final t in carry.tasks)
        t.id: (await _tasks.getTask(t.id))?.myDayDate,
    };
    final moved = await _guard(
      'move the unfinished tasks to tomorrow (the review is saved)',
      () async {
        await _tasks.setMyDay(before.keys, to);
        return true;
      },
    );
    if (moved != true) return true;
    final n = before.length;
    Toast.successOn(
      _messenger,
      'Review saved. Moved $n unfinished ${n == 1 ? 'task' : 'tasks'} to '
      'tomorrow’s My Day.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () =>
            _guard('undo the move', () => _tasks.restoreMyDay(before, to)),
      ),
    );
    return true;
  }

  /// Puts [task] on [day]'s My Day list, or takes it off, from the plan
  /// sheet. The sheet shows the change at once, so only a failure is said.
  Future<void> setOnMyDay(Task task, String day, {required bool on}) => _guard(
    on ? 'add the task to My Day' : 'remove the task from My Day',
    () => _tasks.setMyDay([task.id], on ? day : null),
  );
}
