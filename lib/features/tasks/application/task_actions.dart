import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../services/logger.dart';
import '../../focus/application/focus_actions.dart';
import 'task_list.dart';

/// Whether the task list's narrowing filters (search, priority, due...)
/// hide task [id] in the current environment view. Not narrowed → false.
Future<bool> hiddenByTaskFilters(ProviderContainer container, String id) async {
  final filters = container.read(taskFiltersProvider);
  if (!filters.isNarrowed) return false;
  final env = container.read(environmentFilterProvider).environment;
  final matching = await container
      .read(taskRepositoryProvider)
      .fetch(queryFor(filters.copyWith(showCompleted: true), env));
  final now = DateTime.now();
  return !matching.any((t) => t.id == id && matchesDue(t, filters.due, now));
}

/// The sentences a move's message adds about the linked events and notes
/// that came along and the blocked-by links that were removed, each with a
/// leading space, or '' when there is nothing to say: " 2 linked events
/// came along; 1 left its project. 1 blocked-by link to the other side was
/// removed." Pure.
String movedAlongLine(MovedAlong m) {
  String n(int count, String one) => '$count $one${count == 1 ? '' : 's'}';
  final links = m.links == 0
      ? ''
      : ' ${n(m.links, 'blocked-by link')} to the other side '
            '${m.links == 1 ? 'was' : 'were'} removed.';
  final what = [
    if (m.events > 0) n(m.events, 'linked event'),
    if (m.notes > 0) n(m.notes, m.events > 0 ? 'note' : 'linked note'),
  ];
  if (what.isEmpty) return links;
  final total = m.events + m.notes;
  final along = ' ${what.join(' and ')} came along';
  if (m.leftProject == 0) return '$along.$links';
  if (m.leftProject == total) {
    return '$along and left '
        '${total == 1 ? 'its project' : 'their projects'}.$links';
  }
  return '$along; ${m.leftProject} left '
      '${m.leftProject == 1 ? 'its project' : 'their projects'}.$links';
}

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

    /// Also put it on today's My Day list (adding from My Day).
    bool myDay = false,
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
      () => _repo.create(
        title: clean,
        environment: environment,
        status: status,
        myDayDate: myDay ? dayKey(_container.read(todayProvider)) : null,
      ),
    ).then((id) async {
      // On My Day the list filters don't apply.
      if (id != null && !myDay) await _noticeIfHidden(id, clean);
      return id;
    });
  }

  /// A new task that the current filters hide would seem to vanish: say so.
  Future<void> _noticeIfHidden(String id, String title) async {
    if (!await hiddenByTaskFilters(_container, id) || !_messenger.mounted) {
      return;
    }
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
    // Reopening is its own undo; completing says so and offers Undo.
    if (completing) await _reportCompleted(task, spawned);
  }

  /// [task] was just completed (making [spawned], its next copy, if it
  /// repeats): say so, with when the next one is due, and offer Undo.
  Future<void> _reportCompleted(Task task, String? spawned) async {
    if (!_messenger.mounted) return;
    // A failed completion was already reported, and returns null like a
    // task without a next copy: check it really is completed.
    final saved = await _repo.getTask(task.id);
    if (saved?.status != TaskStatus.completed || !_messenger.mounted) return;
    final next = spawned == null ? null : await _repo.getTask(spawned);
    // Taken now, so Undo can tell if the next copy is touched meanwhile.
    final copy = spawned == null
        ? null
        : (id: spawned, fingerprint: await _repo.fingerprint(spawned));
    if (!_messenger.mounted) return;
    final formats = _container.read(dateFormatsProvider);
    Toast.successOn(
      _messenger,
      next?.dueAt == null
          ? 'Completed “${task.title}”.'
          : 'Done. Next “${next!.title}”: '
                '${formats.due(next.dueAt!, hasTime: next.hasDueTime)}.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _undoComplete([task], {task.id: ?copy}),
      ),
    );
  }

  /// Undo for completing: says when a next copy was kept because it was
  /// changed meanwhile (see [TaskRepository.undoComplete]).
  Future<void> _undoComplete(
    List<Task> before,
    Map<String, ({String id, String fingerprint})> spawned,
  ) async {
    final kept = await _guard(
      before.length == 1
          ? 'undo completing the task'
          : 'undo completing the tasks',
      () => _repo.undoComplete(before, spawned),
    );
    if (kept != null && kept > 0 && _messenger.mounted) {
      Toast.successOn(
        _messenger,
        kept == 1
            ? 'Reopened. Its next occurrence was kept: it had been changed.'
            : 'Reopened. $kept next occurrences were kept: they had been '
                  'changed.',
      );
    }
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

  // -------------------------------------------------------------- bulk

  String _count(int n) => n == 1 ? '1 task' : '$n tasks';

  /// Completes (or reopens) every selected task.
  Future<void> completeMany(List<Task> tasks, {required bool done}) async {
    // Decided from what's saved now (the list may be a moment old), and
    // kept as it was for Undo.
    final current = [
      for (final t in tasks)
        if (await _repo.getTask(t.id) case final saved?)
          if (saved.status.isOpen == done) saved,
    ];
    final ids = [for (final t in current) t.id];
    if (ids.isEmpty) return;
    final spawned = await _guard(
      done ? 'complete the tasks' : 'reopen the tasks',
      () => _repo.setStatusMany(
        ids,
        done ? TaskStatus.completed : TaskStatus.todo,
      ),
    );
    if (spawned == null) return;
    _container.read(multiSelectionProvider.notifier).clear();
    final before = current;
    final copies = {
      for (final MapEntry(key: of, value: id) in spawned.entries)
        of: (id: id, fingerprint: await _repo.fingerprint(id)),
    };
    Toast.successOn(
      _messenger,
      [
        done
            ? 'Completed ${_count(ids.length)}.'
            : 'Reopened ${_count(ids.length)}.',
        // Recurring ones made their next copy, as when ticking one by one.
        if (spawned.isNotEmpty)
          spawned.length == 1
              ? 'Its next occurrence was added.'
              : '${spawned.length} next occurrences were added.',
      ].join(' '),
      // Completing can be undone (back to how they were, without the next
      // copies); reopening is undone by completing again.
      undo: done,
      action: done
          ? SnackBarAction(
              label: 'Undo',
              onPressed: () => _undoComplete(before, copies),
            )
          : null,
    );
  }

  Future<void> setPriorityMany(List<Task> tasks, Priority priority) async {
    final before = {for (final t in tasks) t.id: t.priority};
    final ok = await _guard('change the priority', () async {
      await _repo.setPriority(before.keys, priority);
      return true;
    });
    if (ok == null) return;
    Toast.successOn(
      _messenger,
      '${_count(tasks.length)} set to ${priority.label}.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _guard('undo the priority change', () async {
          await _repo.setPriorities(before);
          return true;
        }),
      ),
    );
  }

  /// Gives every selected task the same due date (or none).
  Future<void> setDueMany(
    List<Task> tasks,
    DateTime? due, {
    bool hasTime = false,
  }) async {
    final before = await _guard(
      'reschedule the tasks',
      () => _repo.setDueMany(tasks.map((t) => t.id), due, hasTime: hasTime),
    );
    if (before == null) return;
    final formats = _container.read(dateFormatsProvider);
    Toast.successOn(
      _messenger,
      due == null
          ? 'Cleared the due date of ${_count(before.length)}.'
          : '${_count(before.length)} due ${formats.relativeDay(due)}.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () =>
            _guard('undo the reschedule', () => _repo.restoreDatesMany(before)),
      ),
    );
  }

  Future<void> moveMany(List<Task> tasks, LifeEnvironment env) async {
    final ids = [
      for (final t in tasks)
        if (t.environment != env) t.id,
    ];
    if (ids.isEmpty) return;
    final along = await _guard(
      'move the tasks',
      () => _repo.moveToEnvironment(ids, env),
    );
    if (along == null) return;
    _container.read(multiSelectionProvider.notifier).clear();
    Toast.successOn(
      _messenger,
      'Moved ${_count(ids.length)} to ${env.label}. Their projects, '
      'categories and tags from the other side were '
      'removed.${movedAlongLine(along)}',
      // Several sentences: it stays as long as an error does.
      long: true,
    );
  }

  Future<void> archiveMany(List<Task> tasks) async {
    final ids = [for (final t in tasks) t.id];
    final ok = await _guard('archive the tasks', () async {
      await _repo.archive(ids);
      return true;
    });
    if (ok == null) return;
    _container.read(multiSelectionProvider.notifier).clear();
    if (ids.contains(_container.read(selectedTaskProvider))) {
      _container.read(selectedTaskProvider.notifier).select(null);
    }
    Toast.successOn(
      _messenger,
      'Archived ${_count(ids.length)}.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _repo.unarchive(ids),
      ),
    );
  }

  /// Asks first, then deletes them all (Undo brings them back).
  Future<void> deleteMany(BuildContext context, List<Task> tasks) async {
    final sure = await confirmAction(
      context,
      title: 'Delete ${_count(tasks.length)}?',
      message:
          'Their subtasks and checklists go with them, and their reminders '
          'are turned off. Undo right after deleting brings them back with '
          'their reminders.',
    );
    if (!sure || !_messenger.mounted) return;
    final ids = [for (final t in tasks) t.id];
    final ok = await _guard('delete the tasks', () async {
      await _repo.softDelete(ids);
      return true;
    });
    if (ok == null) return;
    _container.read(multiSelectionProvider.notifier).clear();
    if (ids.contains(_container.read(selectedTaskProvider))) {
      _container.read(selectedTaskProvider.notifier).select(null);
    }
    Toast.successOn(
      _messenger,
      'Deleted ${_count(ids.length)}.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _repo.restore(ids),
      ),
    );
  }

  // ------------------------------------------------------- dependencies

  /// Makes [task] wait for [blocker]. Refuses (with a reason) a task waiting
  /// on itself or a loop of tasks waiting on each other.
  Future<void> addDependency(Task task, Task blocker) async {
    try {
      await _repo.addDependency(task.id, blocker.id);
    } on ArgumentError {
      Toast.errorOn(
        _messenger,
        'Can’t do that: “${blocker.title}” already waits, directly or '
        'through other tasks, on “${task.title}”. Remove one of those links '
        'first.',
      );
    } on Object catch (e, st) {
      log.error('adding dependency failed', e, st);
      Toast.errorOn(_messenger, "Couldn't link the tasks: $e. Try again.");
    }
  }

  Future<void> removeDependency(Task task, Task blocker) async {
    await _guard('remove the link', () async {
      await _repo.removeDependency(task.id, blocker.id);
      return true;
    });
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
    if (result == null) return;
    if (to == TaskStatus.completed && task.status != TaskStatus.completed) {
      await _reportCompleted(task, result.spawned);
    }
  }

  /// Puts [task] on today's My Day list, or takes it off.
  Future<void> toggleMyDay(Task task) async {
    final today = dayKey(_container.read(todayProvider));
    // The row may be a moment old: decide from what's saved now.
    final current = await _repo.getTask(task.id) ?? task;
    final before = current.myDayDate;
    final adding = before != today;
    final ok = await _guard(
      adding ? 'add the task to My Day' : 'remove the task from My Day',
      () async {
        await _repo.setMyDay([task.id], adding ? today : null);
        return true;
      },
    );
    if (ok != true || !_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      adding
          ? 'Added “${task.title}” to My Day.'
          : 'Removed “${task.title}” from My Day.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () =>
            _guard('undo', () => _repo.setMyDay([task.id], before)),
      ),
    );
  }

  /// Puts several tasks on today's My Day list at once (suggestions' Add
  /// all), with one Undo that restores what each had before.
  Future<void> addAllToMyDay(List<Task> tasks) async {
    if (tasks.isEmpty) return;
    final today = dayKey(_container.read(todayProvider));
    // The suggestions may be a moment old: remember what's saved now.
    final before = <String, String?>{
      for (final t in tasks) t.id: (await _repo.getTask(t.id))?.myDayDate,
    };
    final ok = await _guard('add the tasks to My Day', () async {
      await _repo.setMyDay(before.keys, today);
      return true;
    });
    if (ok != true || !_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      'Added ${tasks.length} tasks to My Day.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () =>
            _guard('undo', () => _repo.restoreMyDay(before, today)),
      ),
    );
  }

  /// "Focus on this": starts a Pomodoro on [task] now and opens the Focus
  /// page, closing the floating side panel of a narrow window so it
  /// doesn't cover the timer. A session already open is never replaced
  /// (see [FocusActions.startOn]). True when it started.
  Future<bool> focusOn(BuildContext context, Task task) {
    final router = GoRouter.of(context);
    return FocusActions.of(context).startOn(
      task,
      openFocus: () {
        _container.read(panelOverlayProvider.notifier).close();
        router.go('/focus');
      },
    );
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
    final along = await _guard(
      'move the task',
      () => _repo.moveToEnvironment([task.id], env),
    );
    if (along == null || !_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      'Moved to ${env.label}. Its project, category and '
      '${task.environment.label.toLowerCase()} tags were '
      'removed.${movedAlongLine(along)}',
      // Several sentences: it stays as long as an error does.
      long: true,
    );
  }

  /// Asks first, then deletes (restorable: Undo here, or the Archive later).
  Future<void> delete(BuildContext context, Task task) async {
    final sure = await confirmAction(
      context,
      title: 'Delete “${task.title}”?',
      message:
          'Its subtasks and checklist go with it, and its reminders are '
          'turned off. Undo right after deleting brings it back with its '
          'reminders.',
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
