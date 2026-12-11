import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../services/logger.dart';
import 'task_list.dart';

/// User-facing task operations: each one reports success or an actionable
/// error, so screens don't repeat that handling.
///
/// Actions often remove the widget that started them (deleting a task closes
/// its details), so they hold the app's provider container and report
/// through the app-level messenger, never the caller's context, after an
/// await.
class TaskActions {
  TaskActions._(this._container, this._messenger);

  factory TaskActions.of(BuildContext context) => TaskActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;

  /// Lives as long as the app: safe for messages after any await.
  final ScaffoldMessengerState _messenger;

  TaskRepository get _repo => _container.read(taskRepositoryProvider);

  /// Runs [op]; on failure logs it and shows what happened and what to do.
  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('task action failed: $what', e, st);
      if (_messenger.mounted) {
        Toast.errorOn(
          _messenger,
          "Couldn't $what: $e. Nothing else was changed. Try again; if it "
          'keeps failing, restart Personal OS and check Settings → Data.',
        );
      }
      return null;
    }
  }

  /// Creates a task from the add bar. Returns its id.
  Future<String?> create(
    BuildContext context,
    String title,
    LifeEnvironment environment, {
    TaskStatus status = TaskStatus.todo,
  }) {
    final clean = title.trim();
    if (clean.isEmpty) return Future.value();
    if (clean.length > 500) {
      Toast.error(
        context,
        'That title is ${clean.length} characters; the limit is 500. Put the '
        'details in the description instead.',
      );
      return Future.value();
    }
    return _guard(
      'add the task',
      () =>
          _repo.create(title: clean, environment: environment, status: status),
    ).then((id) async {
      if (id != null) await _noticeIfHidden(id, clean);
      return id;
    });
  }

  /// A new task that the current filters hide would seem to vanish: say so.
  Future<void> _noticeIfHidden(String id, String title) async {
    final filters = _container.read(taskFiltersProvider);
    if (!filters.isNarrowed) return;
    final env = _container.read(environmentFilterProvider).environment;
    final matching = await _repo.fetch(
      queryFor(filters.copyWith(showCompleted: true), env),
    );
    final now = DateTime.now();
    final shown = matching.any(
      (t) => t.id == id && matchesDue(t, filters.due, now),
    );
    if (shown || !_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      'Added “$title”. It’s hidden by the current filters; clear them to '
      'see it.',
    );
  }

  Future<void> toggleComplete(BuildContext context, Task task) async {
    final completing = task.status != TaskStatus.completed;
    final spawned = await _guard(
      completing ? 'complete the task' : 'reopen the task',
      () => _repo.toggleComplete(task.id),
    );
    if (spawned != null) await _reportNext(spawned);
  }

  /// Completing a recurring task created its next copy: say when it's due.
  Future<void> _reportNext(String spawnedId) async {
    if (!_messenger.mounted) return;
    final next = await _repo.getTask(spawnedId);
    if (!_messenger.mounted || next?.dueAt == null) return;
    final formats = _container.read(dateFormatsProvider);
    Toast.successOn(
      _messenger,
      'Done. Next “${next!.title}”: '
      '${formats.due(next.dueAt!, hasTime: next.hasDueTime)}.',
    );
  }

  /// A calendar drop: moves the task to [day], keeping its time of day and
  /// shifting its start date by the same number of days. Offers Undo.
  Future<void> reschedule(Task task, DateTime day) async {
    final due = task.dueAt?.toLocal();
    if (due == null) return;
    final days = DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).difference(DateTime.utc(due.year, due.month, due.day)).inDays;
    if (days == 0) return;
    // Only report a move that happened (the task may have been deleted or
    // lost its date since the drag started).
    final moved = await _guard(
      'reschedule the task',
      () => _repo.shiftDays(task.id, days),
    );
    if (moved != true || !_messenger.mounted) return;
    final formats = _container.read(dateFormatsProvider);
    Toast.successOn(
      _messenger,
      '“${task.title}” moved to ${formats.relativeDay(day)}.',
      action: SnackBarAction(
        label: 'Undo',
        // Exactly as before (same instants, same series start), in one write.
        onPressed: () => _guard(
          'undo the move',
          () => _repo.restoreDates(
            task.id,
            dueAt: task.dueAt,
            startDate: task.startDate,
            seriesStart: task.seriesStart,
          ),
        ),
      ),
    );
  }

  /// A board drop: new column (status) and position between neighbours.
  /// Dropping into Completed behaves like ticking the task.
  Future<void> moveOnBoard(
    Task task,
    TaskStatus to, {
    double? after,
    double? before,
  }) async {
    // One transaction in the repository: either the task moves (status and
    // position) or nothing changes.
    final result = await _guard(
      'move the task',
      () async => (
        spawned: await _repo.move(
          task.id,
          status: to,
          after: after,
          before: before,
        ),
      ),
    );
    final spawned = result?.spawned;
    if (spawned != null) await _reportNext(spawned);
  }

  Future<void> duplicate(BuildContext context, Task task) async {
    final id = await _guard(
      'duplicate the task',
      () => _repo.duplicate(task.id),
    );
    if (id == null || !_messenger.mounted) return;
    _container.read(selectedTaskProvider.notifier).select(id);
    Toast.successOn(_messenger, 'Duplicated. The copy is open.');
  }

  Future<void> setArchived(
    BuildContext context,
    Task task, {
    required bool archived,
  }) async {
    final ok = await _guard(
      archived ? 'archive the task' : 'unarchive the task',
      () async {
        archived
            ? await _repo.archive([task.id])
            : await _repo.unarchive([task.id]);
        return true;
      },
    );
    if (ok == null || !_messenger.mounted) return;
    if (archived) {
      _container.read(selectedTaskProvider.notifier).select(null);
      Toast.successOn(
        _messenger,
        'Archived “${task.title}”.',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _repo.unarchive([task.id]),
        ),
      );
    } else {
      Toast.successOn(_messenger, 'Back in your tasks.');
    }
  }

  Future<void> moveTo(
    BuildContext context,
    Task task,
    LifeEnvironment env,
  ) async {
    final ok = await _guard('move the task', () async {
      await _repo.moveToEnvironment([task.id], env);
      return true;
    });
    if (ok == null || !_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      'Moved to ${env.label}. Its project, category and '
      '${task.environment.label.toLowerCase()} tags were removed.',
    );
  }

  /// Asks first, then deletes (restorable: Undo here, or the Archive later).
  Future<void> delete(BuildContext context, Task task) async {
    final sure = await confirmAction(
      context,
      title: 'Delete “${task.title}”?',
      message:
          'Its subtasks and checklist go with it, and its reminders are '
          'turned off. You can undo right after deleting (reminders stay '
          'off).',
    );
    if (!sure || !_messenger.mounted) return;
    final ok = await _guard('delete the task', () async {
      await _repo.softDelete([task.id]);
      return true;
    });
    if (ok == null || !_messenger.mounted) return;
    if (_container.read(selectedTaskProvider) == task.id) {
      _container.read(selectedTaskProvider.notifier).select(null);
    }
    Toast.successOn(
      _messenger,
      'Deleted “${task.title}”.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _repo.restore([task.id]),
      ),
    );
  }
}
