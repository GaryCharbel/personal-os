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

  /// Done with [r]: a one-off is completed; a repeating one stops repeating
  /// (its next times won't go off). With Undo.
  Future<void> complete(Reminder r) async {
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

  /// Dismisses [r]: a one-off is put away; a repeating one skips this time
  /// and goes on. With Undo for a one-off.
  Future<void> dismiss(Reminder r) async {
    final ok = await _guard('dismiss it', () async {
      await _repo.dismiss(r.id);
      return true;
    });
    if (ok != true) return;
    _say(
      r.recurrence == null
          ? 'Dismissed “${r.title}”.'
          : 'Dismissed this time; “${r.title}” will go off again next time.',
      undo: r.recurrence == null
          ? () => _repo.reactivate(r.id, r.remindAt)
          : null,
    );
  }

  /// Snoozes [r] by [option].
  Future<void> snooze(Reminder r, SnoozeOption option) async {
    final at = await _guard('snooze it', () => _repo.snooze(r.id, option));
    if (at == null) return;
    final formats = _container.read(dateFormatsProvider);
    _say(
      '“${r.title}” snoozed until ${formats.relativeDay(at)} '
      '${formats.time(at)}.',
    );
  }

  /// Deletes [r], with Undo.
  Future<void> delete(Reminder r) async {
    final ok = await _guard('delete it', () async {
      await _repo.softDelete(r.id);
      return true;
    });
    if (ok != true) return;
    _say('Deleted “${r.title}”.', undo: () => _repo.restore(r.id));
  }
}
