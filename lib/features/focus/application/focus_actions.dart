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

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  FocusRepository get _repo => _container.read(focusRepositoryProvider);

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on FocusAlreadyRunning catch (e) {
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

  /// The custom length is out of range: says so. True when it's fine.
  bool _lengthOk(FocusSetup setup) {
    final planned = setup.plannedMinutes;
    if (setup.mode != FocusMode.custom ||
        (planned! >= customMinutesRange.min &&
            planned <= customMinutesRange.max)) {
      return true;
    }
    Toast.errorOn(
      _messenger,
      'A custom session runs ${customMinutesRange.min} to '
      '${customMinutesRange.max} minutes. Change the length, then start.',
    );
    return false;
  }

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
  Future<bool> start() async {
    final setup = _container.read(focusSetupProvider);
    if (!_lengthOk(setup)) return false;
    final env = _container.read(focusEnvironmentProvider);
    final id = await _guard(
      'start the session',
      () => _repo.start(
        mode: setup.mode,
        plannedMinutes: setup.plannedMinutes,
        taskId: setup.task?.id,
        env: env,
      ),
    );
    if (id == null) return false;
    _sayStarted(setup);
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
  /// nothing to say.
  Future<void> stop(FocusEntry e, {DateTime? at}) async {
    final result = await _guard(
      'stop the session',
      () => _repo.stop(e.session.id, at: at),
    );
    if (result != null) _sayStopped(result, at: at, what: _what(e));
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
    final open = _container.read(focusRunningProvider).value;
    if (open == null && !_lengthOk(setup)) return false;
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
        final gone = await _guard(
          'discard it',
          () => _repo.discard(e.session.id),
        );
        if (gone == null) return;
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
