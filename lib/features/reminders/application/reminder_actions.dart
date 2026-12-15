import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/reminder_repository.dart';
import '../../../services/logger.dart';

/// User-facing reminder operations: each reports what happened (with Undo
/// where it makes sense) or an actionable error. Like TaskActions, they hold
/// the app's container and messenger so messages survive the row going.
class ReminderActions {
  ReminderActions._(this._container, this._messenger);

  factory ReminderActions.of(BuildContext context) => ReminderActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  ReminderRepository get _repo => _container.read(reminderRepositoryProvider);

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('reminder action failed: $what', e, st);
      if (_messenger.mounted) {
        Toast.errorOn(
          _messenger,
          "Couldn't $what: $e. Nothing was changed. Try again; if it keeps "
          'failing, restart Personal OS and check Settings → Data.',
        );
      }
      return null;
    }
  }

  void _say(String message, {Future<void> Function()? undo}) {
    if (!_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      message,
      undo: undo != null,
      action: undo == null
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () => _guard('undo that', () async {
                await undo();
                return true;
              }),
            ),
    );
  }

  /// Whether [r] is still there to act on; says so when it isn't (e.g.
  /// its event was deleted meanwhile).
  Future<bool> _stillThere(Reminder r) async {
    final now = await _guard('find it', () => _repo.getReminder(r.id));
    if (now != null && now.deletedAt == null) return true;
    if (_messenger.mounted) {
      Toast.errorOn(
        _messenger,
        '“${r.title}” no longer exists, so nothing was changed.',
      );
    }
    return false;
  }

  String _when(DateTime at) {
    final formats = _container.read(dateFormatsProvider);
    return '${formats.relativeDay(at)} ${formats.time(at)}';
  }

  /// Done with [r]: a one-off is completed; a repeating one stops repeating
  /// (its next times won't go off). With Undo.
  Future<void> complete(Reminder r) async {
    if (!await _stillThere(r)) return;
    final ok = await _guard('mark it done', () async {
      await _repo.complete(r.id);
      return true;
    });
    if (ok != true) return;
    _say(
      r.recurrence == null
          ? 'Done: “${r.title}”.'
          : '“${r.title}” won’t repeat any more.',
      undo: () => _repo.reactivate(r.id, r.remindAt),
    );
  }

  /// Puts a one-off [r] away without doing it. With Undo.
  Future<void> dismiss(Reminder r) async {
    if (!await _stillThere(r)) return;
    final ok = await _guard('dismiss it', () async {
      await _repo.dismiss(r.id);
      return true;
    });
    if (ok != true) return;
    _say(
      'Dismissed “${r.title}”.',
      undo: () => _repo.reactivate(r.id, r.remindAt),
    );
  }

  /// Skips one time of a repeating [r] and says when it goes off next.
  Future<void> skip(Reminder r) async {
    if (!await _stillThere(r)) return;
    DateTime? next;
    final ok = await _guard('skip it', () async {
      next = await _repo.skipOccurrence(r.id);
      return true;
    });
    if (ok != true) return;
    _say(
      next == null
          ? 'That was the last time: “${r.title}” is done.'
          : 'Skipped. “${r.title}” goes off next ${_when(next!)}.',
    );
  }

  /// Brings a done or dismissed [r] back.
  Future<void> restore(Reminder r) async {
    if (!await _stillThere(r)) return;
    final ok = await _guard('bring it back', () async {
      await _repo.reactivate(r.id, r.remindAt);
      return true;
    });
    if (ok != true) return;
    _say('“${r.title}” is back.');
  }

  /// Snoozes [r] by [option].
  Future<void> snooze(Reminder r, SnoozeOption option) async {
    if (!await _stillThere(r)) return;
    final at = await _guard('snooze it', () => _repo.snooze(r.id, option));
    if (at == null) return;
    _say('“${r.title}” snoozed until ${_when(at)}.');
  }

  /// Deletes [r], with Undo. Not for an event's reminder: the event would
  /// put it back; remove it in the event instead.
  Future<void> delete(Reminder r) async {
    if (!await _stillThere(r)) return;
    final ok = await _guard('delete it', () async {
      await _repo.softDelete(r.id);
      return true;
    });
    if (ok != true) return;
    _say('Deleted “${r.title}”.', undo: () => _repo.restore(r.id));
  }

  /// Says that what [r] is linked to is gone.
  void linkGone(String what) {
    if (!_messenger.mounted) return;
    Toast.errorOn(
      _messenger,
      'That $what no longer exists, so there’s nothing to open.',
    );
  }
}
