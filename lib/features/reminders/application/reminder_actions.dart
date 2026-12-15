import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/reminder_repository.dart';
import '../../../services/logger.dart';
import 'reminder_draft.dart';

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

  /// The scheduler sleeps until the next reminder it knows of: after
  /// anything that changes when one goes off, wake it so it's on time.
  void _poke() => _container.read(reminderSchedulerProvider).poke();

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
                _poke();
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
    // Mid-sentence: "tomorrow 8:00 AM", but "Friday 9:00 AM".
    final day = formats.relativeDay(at);
    final word = const {'Today', 'Tomorrow', 'Yesterday'}.contains(day)
        ? day.toLowerCase()
        : day;
    return '$word ${formats.time(at)}';
  }

  /// Done with [r]: a one-off is completed; a repeating one stops repeating
  /// (its next times won't go off). With Undo.
  Future<void> complete(Reminder r) async {
    if (!await _stillThere(r)) return;
    final ok = await _guard('mark it done', () async {
      await _repo.complete(r.id);
      _poke();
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
      _poke();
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
      _poke();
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
      _poke();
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
    _poke();
    _say('“${r.title}” snoozed until ${_when(at)}.');
  }

  /// Deletes [r], with Undo. Not for an event's reminder: the event would
  /// put it back; remove it in the event instead.
  Future<void> delete(Reminder r) async {
    if (!await _stillThere(r)) return;
    final ok = await _guard('delete it', () async {
      await _repo.softDelete(r.id);
      _poke();
      return true;
    });
    if (ok != true) return;
    _say('Deleted “${r.title}”.', undo: () => _repo.restore(r.id));
  }

  /// Saves [draft]: a new reminder, or the changes to [editing]. False
  /// when it wasn't saved (the editor stays open; the reason is shown).
  Future<bool> save(ReminderDraft draft, {Reminder? editing}) async {
    final at = draft.resolve(DateTime.now(), original: editing).at;
    if (at == null) return false;
    if (editing != null && !await _stillThere(editing)) return false;
    final ok = await _guard('save it', () async {
      if (editing == null) {
        await _repo.create(
          title: draft.title.trim(),
          environment: draft.environment,
          remindAt: at,
          recurrence: draft.recurrence,
          notes: draft.notes.trim(),
        );
      } else {
        await _repo.edit(
          editing.id,
          title: draft.title.trim(),
          environment: draft.environment,
          remindAt: at,
          recurrence: draft.recurrence,
          notes: draft.notes.trim(),
        );
      }
      _poke();
      return true;
    });
    if (ok != true) return false;
    final title = draft.title.trim();
    _say(
      editing == null
          ? 'Reminder set: “$title”, ${_when(at)}.'
          : draft.whenDiffersFrom(editing)
          ? 'Saved. “$title” goes off ${_when(at)}.'
          : 'Saved “$title”.',
    );
    return true;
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
