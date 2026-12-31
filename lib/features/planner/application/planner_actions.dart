import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/event_repository.dart';
import '../../../data/repositories/planning_repository.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/services/day_arithmetic.dart';
import '../../../domain/services/time_blocks.dart';
import '../../../services/logger.dart';
import '../../my_day/application/my_day.dart';
import 'planner.dart';
import 'time_block_plan.dart';

/// The day's plan and review as they're saved: null while nothing is saved
/// for today. Follows the clock: at midnight it becomes the new day's.
final dailyReviewProvider = StreamProvider<DailyReview?>((ref) {
  final day = dayKey(ref.watch(todayProvider));
  return ref.watch(planningRepositoryProvider).watchDay(day);
});

/// One day's whole My Day list (`yyyy-MM-dd`), Work and Personal together:
/// the review is of the day (one review per day), whichever side is
/// showing. Keyed by the day, so a review left open past midnight keeps
/// its own day's tasks.
final dayReviewTasksProvider = StreamProvider.autoDispose
    .family<List<Task>, String>(
      (ref, day) => ref.watch(taskRepositoryProvider).watchMyDay(day),
    );

/// What "Plan today" offers for one day in one Work/Personal view: that
/// day's open picks and My Day's suggestions for it.
final planOfferProvider = Provider.autoDispose
    .family<AsyncValue<PlanOffer>, MyDayKey>((ref, key) {
      final list = ref.watch(myDayTasksForProvider(key));
      final suggestions = ref.watch(myDaySuggestionsForProvider(key));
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

/// The tasks not touched in two weeks, for one day in one Work/Personal
/// view: open tasks already due (or with no dates) last changed before
/// that day's [neglectedCutoff], oldest first. Keyed by the day, so a
/// sheet left open past midnight keeps its own day's list.
final neglectedTasksProvider = StreamProvider.autoDispose
    .family<NeglectedTasks, MyDayKey>((ref, key) {
      final day = parseDayKey(key.day);
      return ref
          .watch(taskRepositoryProvider)
          .watchNeglected(
            neglectedCutoff(day),
            tomorrow: notYetDueFrom(day),
            environment: key.environment,
          );
    });

/// One task as it is now (null once purged): lets the plan sheet drop a
/// taken-off row whose task was completed or deleted meanwhile.
final plannerTaskProvider = StreamProvider.autoDispose.family<Task?, String>(
  (ref, id) => ref.watch(taskRepositoryProvider).watchTask(id),
);

/// One day's calendar events (`yyyy-MM-dd`), Work and Personal together,
/// repeating ones expanded: the time the time blocks go around. Keyed by
/// the day, so a sheet left open past midnight keeps its own day.
final dayEventsProvider = StreamProvider.autoDispose
    .family<List<EventOccurrence>, String>((ref, day) {
      final d = parseDayKey(day);
      return ref
          .watch(eventRepositoryProvider)
          .watchRange(d, addCalendarDays(d, 1));
    });

/// The time blocks suggested for one day in one Work/Personal view: that
/// view's planned tasks laid around the day's events (both sides) in the
/// working hours from Settings, from the app clock's "now" on.
final timeBlockPlanProvider = Provider.autoDispose
    .family<AsyncValue<TimeBlockPlan>, MyDayKey>((ref, key) {
      final list = ref.watch(myDayTasksForProvider(key));
      final events = ref.watch(dayEventsProvider(key.day));
      if (list case AsyncError(:final error, :final stackTrace)) {
        return AsyncError(error, stackTrace);
      }
      if (events case AsyncError(:final error, :final stackTrace)) {
        return AsyncError(error, stackTrace);
      }
      final l = list.value, e = events.value;
      if (l == null || e == null) return const AsyncLoading();
      final hours = ref.watch(
        settingsProvider.select(
          (s) => (start: s.workdayStartMinutes, end: s.workdayEndMinutes),
        ),
      );
      return AsyncData(
        planTimeBlocks(
          planned: l,
          events: e,
          day: parseDayKey(key.day),
          now: ref.watch(nowProvider),
          // Read through workdayHours inside: stored values may be invalid.
          workStart: hours.start,
          workEnd: hours.end,
          side: key.environment,
        ),
      );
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
  EventRepository get _events => _container.read(eventRepositoryProvider);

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
  /// [dayLabel] names the day when it is no longer today.
  Future<bool> savePlan(
    String day,
    String intention, {
    String? dayLabel,
  }) async {
    final ok = await _guard('save the plan', () async {
      await _plans.savePlan(day, intention: intention);
      return true;
    });
    if (ok != true) return false;
    Toast.successOn(_messenger, 'Plan saved for ${dayLabel ?? 'today'}.');
    return true;
  }

  /// Saves [day]'s review, then moves [carry]'s tasks to its day when
  /// given (with Undo). True when the review was saved (the sheet closes).
  Future<bool> saveReview(
    String day, {
    String? dayLabel,
    required String wins,
    required String blockers,
    int? rating,
    CarryOver? carry,

    /// How the message names [carry]'s day ("tomorrow").
    String? carryTo,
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
      Toast.successOn(
        _messenger,
        dayLabel == null ? 'Review saved.' : 'Review saved for $dayLabel.',
      );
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
      '${carryTo ?? 'the next day'}’s My Day.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () =>
            _guard('undo the move', () => _tasks.restoreMyDay(before, to)),
      ),
    );
    return true;
  }

  /// Takes [task] off [day]'s My Day list from the plan sheet. The sheet
  /// shows the change at once, so only a failure is said.
  Future<void> takeOff(Task task) => _guard(
    'remove the task from My Day',
    () => _tasks.setMyDay([task.id], null),
  );

  /// Puts [task] on [day]'s My Day list from the plan sheet: a suggestion
  /// added, or ([putBack]) a taken-off task put back. A task that was
  /// completed or deleted meanwhile is left alone, and that is said. True
  /// when it is on the list.
  Future<bool> putOn(Task task, String day, {required bool putBack}) async {
    final ok = await _guard('add the task to My Day', () async {
      final now = await _tasks.getTask(task.id);
      if (!canPutBack(now)) return false;
      await _tasks.setMyDay([task.id], day);
      return true;
    });
    if (ok == false) {
      Toast.errorOn(
        _messenger,
        putBack
            ? '“${task.title}” was completed or deleted after you took it '
                  'off, so it wasn’t put back. Reopen or restore it in Tasks '
                  'if you still need it that day.'
            : '“${task.title}” was completed or deleted a moment ago, so it '
                  'wasn’t added. Reopen or restore it in Tasks if you still '
                  'need it that day.',
      );
    }
    return ok == true;
  }

  /// Adds the ticked [blocks] for [day] to the calendar, one event each,
  /// linked to its task, with no reminder. A task that already has an
  /// event that day gets no second one. Says how many were added, with
  /// Undo. True when the sheet can close (also when nothing was new).
  Future<bool> addTimeBlocks(List<SuggestedBlock> blocks, DateTime day) async {
    var already = 0, gone = 0;
    final made = await _guard(
      'add the time blocks to the calendar',
      () => _events.createBlocks(
        [
          for (final b in blocks)
            EventsCompanion(
              title: Value(b.task.title),
              taskId: Value(b.task.id),
              startAt: Value(b.start),
              endAt: Value(b.end),
            ),
        ],
        skipLinkedIn: (from: day, to: addCalendarDays(day, 1)),
        onSkipped: (_, why) => switch (why) {
          BlockSkip.alreadyOnCalendar => already++,
          BlockSkip.taskGone => gone++,
        },
      ),
    );
    if (made == null) return false;
    final message = blocksAddedMessage(
      added: made.length,
      alreadyOnCalendar: already,
      gone: gone,
    );
    if (made.isEmpty) {
      Toast.successOn(_messenger, message);
      return true;
    }
    Toast.successOn(
      _messenger,
      message,
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _undoTimeBlocks(made),
      ),
    );
    return true;
  }

  /// Undo for [addTimeBlocks]: removes for good the blocks not changed
  /// since, and says so when some were kept.
  Future<void> _undoTimeBlocks(List<Event> made) async {
    final kept = await _guard(
      'undo adding the time blocks',
      () => _events.purgeBlocks(made),
    );
    if (kept == null || kept == 0 || !_messenger.mounted) return;
    final removed = made.length - kept;
    Toast.successOn(
      _messenger,
      kept == 1
          ? 'Removed $removed of ${made.length} blocks. One was kept: it was changed after it '
                'was added. Delete it on the calendar if you don’t need it.'
          : 'Removed $removed of ${made.length} blocks. $kept were kept: they were changed '
                'after they were added. Delete them on the calendar if you '
                'don’t need them.',
    );
  }
}
