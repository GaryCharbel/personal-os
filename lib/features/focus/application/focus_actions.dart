import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/focus_repository.dart';
import '../../../domain/services/focus_clock.dart';
import '../../../services/logger.dart';
import 'focus.dart';

/// User-facing focus operations: each reports what happened (with Undo
/// where something is removed or ended) or an actionable error, and stays
/// quiet about a harmless repeat (a double click). Like the other actions,
/// they hold the app's container and messenger so messages survive the
/// widget that started them.
class FocusActions {
  FocusActions._(this._container, this._messenger);

  factory FocusActions.of(BuildContext context) => FocusActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  /// For callers without a widget (the tray menu): the app's [container]
  /// and the app-wide [messenger] its messages go to.
  factory FocusActions.on(
    ProviderContainer container,
    ScaffoldMessengerState messenger,
  ) => FocusActions._(container, messenger);

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  FocusRepository get _repo => _container.read(focusRepositoryProvider);

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on FocusAlreadyRunning catch (e) {
      Toast.errorOn(_messenger, e.toString());
      return null;
    } on FocusLengthInvalid catch (e) {
      Toast.errorOn(_messenger, e.toString());
      return null;
    } on FocusTaskGone catch (e) {
      // The set-up still shows it: drop it, so the next Start works.
      _container
          .read(focusSetupProvider.notifier)
          .set((s) => s.copyWith(task: () => null));
      Toast.errorOn(_messenger, e.toString());
      return null;
    } on Object catch (e, st) {
      log.error('focus action failed: $what', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't $what: $e. Nothing was changed. Try again; if it keeps "
        'failing, restart Personal OS and check Settings → Data.',
      );
      return null;
    }
  }

  void _say(String message, {Future<void> Function()? undo}) {
    Toast.successOn(
      _messenger,
      message,
      undo: undo != null,
      action: undo == null
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () => _guard('undo that', undo),
            ),
    );
  }

  /// Reports a pause, resume or interruption that found the session ended.
  void _report(FocusChange? change) {
    if (change != FocusChange.ended) return;
    Toast.errorOn(
      _messenger,
      'That focus session has already ended, so nothing was changed.',
    );
  }

  String _what(FocusEntry e) => e.taskTitle == null
      ? ''
      : e.taskDeleted
      ? ' on a deleted task'
      : ' on “${e.taskTitle}”';

  void _sayStarted(FocusSetup setup) {
    final planned = setup.plannedMinutes;
    final length = planned == null
        ? setup.mode.label
        : '${setup.mode.label}, ${formatMinutes(planned)}';
    final on = setup.task == null ? '' : ' on “${setup.task!.title}”';
    _say('Focus started: $length$on.');
  }

  /// Starts a session as [focusSetupProvider] has it set up. True when it
  /// started.
  Future<bool> start() async => await _start() == _StartOutcome.started;

  /// [start], telling a task found gone apart from other failures.
  Future<_StartOutcome> _start() async {
    final setup = _container.read(focusSetupProvider);
    final env = _container.read(focusEnvironmentProvider);
    var gone = false;
    final id = await _guard('start the session', () async {
      try {
        return await _repo.start(
          mode: setup.mode,
          plannedMinutes: setup.plannedMinutes,
          taskId: setup.task?.id,
          env: env,
        );
      } on FocusTaskGone {
        gone = true;
        rethrow;
      }
    });
    if (id == null) {
      return gone ? _StartOutcome.taskGone : _StartOutcome.failed;
    }
    _sayStarted(setup);
    return _StartOutcome.started;
  }

  /// The containers with a "Focus on this" start on its way. The actions
  /// are made afresh for each press, so the mark lives with the container.
  static final _startingOn = Expando<bool>('focus start on its way');

  /// "Focus on this": starts a Pomodoro now on [task] (at the length from
  /// Settings, on the task's side and project) and then calls [openFocus]
  /// to show it. A session already open (running or paused) is never
  /// replaced: the message says which task it's on and offers [openFocus].
  /// When the start fails, the Focus set-up is put back as it was. A
  /// second call while one is still on its way (a double press) is
  /// ignored. True when it started.
  Future<bool> startOn(Task task, {required VoidCallback openFocus}) async {
    if (!task.status.isOpen) {
      Toast.errorOn(
        _messenger,
        '“${task.title}” is ${task.status.label.toLowerCase()}. Reopen it '
        'to focus on it.',
      );
      return false;
    }
    if (_startingOn[_container] == true) return false;
    _startingOn[_container] = true;
    try {
      return await _startOn(task, openFocus: openFocus);
    } finally {
      _startingOn[_container] = null;
    }
  }

  Future<bool> _startOn(Task task, {required VoidCallback openFocus}) async {
    final open = await _guard('start the session', () async {
      return (await _repo.running(),);
    });
    if (open == null) return false;
    if (open.$1 case final e?) {
      final state = e.paused ? 'paused' : 'running';
      final on = e.taskTitle == null ? ' without a task' : _what(e);
      Toast.errorOn(
        _messenger,
        'Focus is already $state$on. Stop it on the Focus page first.',
        action: SnackBarAction(label: 'Open Focus', onPressed: openFocus),
      );
      return false;
    }
    final setup = _container.read(focusSetupProvider.notifier);
    final before = _container.read(focusSetupProvider);
    setup.set((s) => s.copyWith(mode: FocusMode.pomodoro, task: () => task));
    final outcome = await _start();
    if (outcome != _StartOutcome.started) {
      // Nothing started: the Focus page gets back exactly what it had set
      // up. A task found gone was already cleared by _guard; if the set-up
      // had that same task before, it stays out.
      setup.set(
        (_) => outcome == _StartOutcome.taskGone && before.task?.id == task.id
            ? before.copyWith(task: () => null)
            : before,
      );
      return false;
    }
    openFocus();
    return true;
  }

  /// Pauses [e] (not counted as an interruption).
  Future<void> pause(FocusEntry e) async =>
      _report(await _guard('pause it', () => _repo.pause(e.session.id)));

  /// Carries on with paused [e].
  Future<void> resume(FocusEntry e) async =>
      _report(await _guard('resume it', () => _repo.resume(e.session.id)));

  /// Pauses or resumes [e].
  Future<void> togglePause(FocusEntry e) => e.paused ? resume(e) : pause(e);

  /// Counts one interruption on [e].
  Future<void> interruption(FocusEntry e) async => _report(
    await _guard(
      'count the interruption',
      () => _repo.addInterruption(e.session.id),
    ),
  );

  /// Stops [e] now (or at [at]), with Undo; under a minute it's thrown
  /// away, and the message says so. Already stopped (a second click):
  /// nothing to say. Returns what the stop did; null when it was already
  /// stopped or the stop failed (reported).
  Future<FocusStopResult?> stop(FocusEntry e, {DateTime? at}) async {
    final result = await _guard(
      'stop the session',
      () => _repo.stop(e.session.id, at: at),
    );
    if (result != null) _sayStopped(result, at: at, what: _what(e));
    return result;
  }

  void _sayStopped(FocusStopResult r, {DateTime? at, String what = ''}) {
    final ended = at == null
        ? ''
        : ' at ${_container.read(dateFormatsProvider).time(at)}';
    _say(
      switch (r.outcome) {
        FocusStopOutcome.kept =>
          'Focus saved$ended: ${formatMinutes(r.focused.inMinutes)}$what.',
        FocusStopOutcome.thrownAway => 'Under a minute: not saved.',
      },
      undo: () async {
        if (!await _repo.restore(r.before, pausedAt: r.pausedAt)) {
          Toast.errorOn(
            _messenger,
            'It can’t be undone: another focus session has started. Stop '
            'that one first if you want this one back.',
          );
        }
      },
    );
  }

  /// Ctrl+Shift+F: stops the open session (with Undo), or starts one as
  /// set up, in one step (two quick presses start and then stop the same
  /// session). True when one was started.
  Future<bool> startOrStop() async {
    final setup = _container.read(focusSetupProvider);
    // (The length is checked in the same step as the start, against the
    // database, not against what the screen last showed.)
    final env = _container.read(focusEnvironmentProvider);
    final r = await _guard(
      'start or stop the session',
      () => _repo.startOrStop(
        mode: setup.mode,
        plannedMinutes: setup.plannedMinutes,
        taskId: setup.task?.id,
        env: env,
      ),
    );
    if (r == null) return false;
    if (r.stopped case final stopped?) {
      _sayStopped(stopped);
      return false;
    }
    _sayStarted(setup);
    return true;
  }

  /// What the user chose for [p], a session found open at launch or gone
  /// quiet while the PC slept.
  Future<void> recover(
    FocusRecoveryPrompt p,
    FocusRecoveryChoice choice,
  ) async {
    final e = p.entry;
    switch (choice) {
      case FocusRecoveryChoice.endAtLastActivity:
        await stop(e, at: e.lastActive);
      case FocusRecoveryChoice.keepRunning:
        if (!p.held) {
          _say('Kept: still paused.');
          return;
        }
        final gap = p.gapAt(_container.read(focusClockProvider)());
        final ok = await _guard(
          'keep it running',
          () => _repo.cancelPause(e.session.id),
        );
        if (ok == true) {
          _say(
            'Kept running: the ${formatMinutes(gap.inMinutes)} since count.',
          );
        }
      case FocusRecoveryChoice.discard:
        final found = await _guard(
          'discard it',
          () async => (await _repo.discard(e.session.id),),
        );
        if (found == null) return; // Failed: reported.
        final gone = found.$1;
        if (gone == null) {
          Toast.errorOn(
            _messenger,
            'That focus session had already been stopped and saved, so it '
            'was kept and nothing was discarded.',
          );
          return;
        }
        _say(
          'Discarded the unfinished focus session.',
          undo: () async {
            if (!await _repo.restore(gone.session, pausedAt: gone.pausedAt)) {
              Toast.errorOn(
                _messenger,
                'It can’t come back: another focus session has started. '
                'Stop that one first if you want this one back.',
              );
            }
          },
        );
    }
  }
}

/// How a start ended: started, refused because its task is gone, or
/// failed for another reason (already reported).
enum _StartOutcome { started, taskGone, failed }
