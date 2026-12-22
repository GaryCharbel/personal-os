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
/// where something is removed) or an actionable error. Like the other
/// actions, they hold the app's container and messenger so messages
/// survive the widget that started them.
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

  void _gone() => Toast.errorOn(
    _messenger,
    'That focus session has already ended, so nothing was changed.',
  );

  String _what(FocusEntry e) => e.taskTitle == null
      ? ''
      : e.taskDeleted
      ? ' on a deleted task'
      : ' on “${e.taskTitle}”';

  /// Starts a session as [focusSetupProvider] has it set up. True when it
  /// started.
  Future<bool> start() async {
    final setup = _container.read(focusSetupProvider);
    final planned = setup.plannedMinutes;
    if (setup.mode == FocusMode.custom &&
        (planned! < customMinutesRange.min ||
            planned > customMinutesRange.max)) {
      Toast.errorOn(
        _messenger,
        'A custom session runs ${customMinutesRange.min} to '
        '${customMinutesRange.max} minutes. Change the length, then start.',
      );
      return false;
    }
    final env = _container.read(focusEnvironmentProvider);
    final id = await _guard(
      'start the session',
      () => _repo.start(
        mode: setup.mode,
        plannedMinutes: planned,
        taskId: setup.task?.id,
        projectId: setup.task?.projectId,
        env: env,
      ),
    );
    if (id == null) return false;
    final length = planned == null
        ? setup.mode.label
        : '${setup.mode.label}, ${formatMinutes(planned)}';
    final on = setup.task == null ? '' : ' on “${setup.task!.title}”';
    _say('Focus started: $length$on.');
    return true;
  }

  /// Pauses [e] (not counted as an interruption).
  Future<void> pause(FocusEntry e) async {
    final ok = await _guard('pause it', () => _repo.pause(e.session.id));
    if (ok == false) _gone();
  }

  /// Carries on with paused [e].
  Future<void> resume(FocusEntry e) async {
    final ok = await _guard('resume it', () => _repo.resume(e.session.id));
    if (ok == false) _gone();
  }

  /// Pauses or resumes [e].
  Future<void> togglePause(FocusEntry e) => e.paused ? resume(e) : pause(e);

  /// Counts one interruption on [e].
  Future<void> interruption(FocusEntry e) async {
    final ok = await _guard(
      'count the interruption',
      () => _repo.addInterruption(e.session.id),
    );
    if (ok == false) _gone();
  }

  /// Stops [e] now (or at [at]); under a minute it's thrown away, and the
  /// message says so.
  Future<void> stop(FocusEntry e, {DateTime? at}) async {
    var gone = false;
    final result = await _guard('stop the session', () async {
      final r = await _repo.stop(e.session.id, at: at);
      gone = r == null;
      return r;
    });
    if (gone) _gone();
    if (result == null) return;
    final ended = at == null
        ? ''
        : ' at ${_container.read(dateFormatsProvider).time(at)}';
    _say(switch (result.outcome) {
      FocusStopOutcome.kept =>
        'Focus saved$ended: ${formatMinutes(result.focused.inMinutes)}'
            '${_what(e)}.',
      FocusStopOutcome.thrownAway =>
        'Stopped$ended after under a minute, so it wasn’t saved.',
    });
  }

  /// Ctrl+Shift+F: stops the open session, or starts one as set up. True
  /// when one was started.
  Future<bool> startOrStop() async {
    final open = await _guard('find the open session', _repo.running);
    if (open != null) {
      await stop(open);
      return false;
    }
    return start();
  }

  /// What the user chose for a session found open at launch.
  Future<void> recover(FocusEntry e, FocusRecoveryChoice choice) async {
    switch (choice) {
      case FocusRecoveryChoice.endAtLastActivity:
        await stop(e, at: e.lastActive);
      case FocusRecoveryChoice.keepRunning:
        final now = _container.read(focusClockProvider)();
        _say(
          e.paused
              ? 'Kept: still paused.'
              : 'Kept running: ${formatMinutes(e.focusedAt(now).inMinutes)} '
                    'so far.',
        );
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
