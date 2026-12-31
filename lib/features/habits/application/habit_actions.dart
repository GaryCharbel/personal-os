import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/habit_repository.dart';
import '../../../services/logger.dart';
import 'habit_draft.dart';
import 'habits.dart';

/// User-facing habit operations: each reports what happened (with Undo) or
/// an actionable error. Like NoteActions, they hold the app's container
/// and messenger so messages survive the row going.
class HabitActions {
  HabitActions._(this._container, this._messenger);

  factory HabitActions.of(BuildContext context) => HabitActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  HabitRepository get _repo => _container.read(habitRepositoryProvider);

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('habit action failed: $what', e, st);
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

  void _gone(String name, String what) {
    if (!_messenger.mounted) return;
    Toast.errorOn(
      _messenger,
      '“$name” no longer exists, so $what. Add it again if you still '
      'need it.',
    );
  }

  /// After an archive or unarchive that changed nothing: says so when [h]
  /// is gone ([what] is what didn't happen). When it was already so (a
  /// second click), there's nothing to say.
  Future<void> _unchanged(Habit h, String what) async {
    final found = await _guard(
      'find the habit',
      () async => (habit: await _repo.getHabit(h.id)),
    );
    final still = found?.habit;
    if (found != null && (still == null || still.deletedAt != null)) {
      _gone(h.name, what);
    }
  }

  /// Saves [draft] as a new habit, or as [editing] changed. True when it
  /// was saved (the editor closes); otherwise it said why.
  Future<bool> save(HabitDraft draft, {Habit? editing}) async {
    final name = draft.name.trim();
    final mask = maskOf(draft.weekdays);
    final saved = await _guard('save the habit', () async {
      if (editing == null) {
        await _repo.create(
          name: name,
          environment: draft.environment,
          color: draft.color,
          schedule: draft.schedule,
          timesPerWeek: draft.timesPerWeek,
          weekdayMask: mask,
        );
        return true;
      }
      return _repo.edit(
        editing.id,
        name: name,
        color: draft.color,
        schedule: draft.schedule,
        timesPerWeek: draft.timesPerWeek,
        weekdayMask: mask,
      );
    });
    if (saved == null) return false;
    if (!saved) {
      _gone(name, 'it wasn’t saved');
      return false;
    }
    if (!_messenger.mounted) return true;
    if (editing != null) {
      Toast.successOn(_messenger, 'Saved “$name”.');
      return true;
    }
    // Say where it went when the current view wouldn't show it, so it
    // never seems lost (as tasks and notes do).
    final side = draft.environment;
    final view = _container.read(environmentFilterProvider);
    if (view.matches(side)) {
      Toast.successOn(_messenger, 'Habit added: “$name”.');
      return true;
    }
    Toast.successOn(
      _messenger,
      'Habit added to ${side.label}: “$name”. You’re viewing '
      '${view.label}; Open switches to it.',
      action: SnackBarAction(
        label: 'Open',
        onPressed: () => _container
            .read(environmentFilterProvider.notifier)
            .set(EnvironmentFilter.values.byName(side.name)),
      ),
    );
    return true;
  }

  /// Marks [h] done on [day], or not done. The tick says it worked.
  Future<void> setDone(Habit h, DateTime day, {required bool done}) async {
    final ok = await _guard(
      done ? 'tick it' : 'untick it',
      // (the same "today" as the page shows)
      () =>
          _repo.setDone(h.id, day, done, today: _container.read(todayProvider)),
    );
    if (ok != false) return;
    // Nothing was written: a day still to come, or the habit is gone or
    // archived.
    final found = await _guard(
      'find the habit',
      () async => (habit: await _repo.getHabit(h.id)),
    );
    // (it couldn't be looked up: that was said already)
    if (found == null || !_messenger.mounted) return;
    final still = found.habit;
    if (still == null || still.deletedAt != null) {
      _gone(h.name, 'nothing was ticked');
    } else if (still.archivedAt != null) {
      Toast.errorOn(
        _messenger,
        '“${h.name}” is archived, so its days can’t be ticked. Unarchive it '
        'first.',
      );
    } else {
      Toast.errorOn(
        _messenger,
        'That day hasn’t come yet, so it can’t be ticked. Tick it on the '
        'day, or later.',
      );
    }
  }

  /// Archives [h] (it leaves the list; its history is kept), with Undo; or,
  /// with [archived] false, brings it back. True when it changed; false
  /// when it didn't (said why, or it was already so: a second click, and
  /// the first click's message stays).
  Future<bool> setArchived(Habit h, {required bool archived}) async {
    final ok = await _guard(
      archived ? 'archive the habit' : 'unarchive the habit',
      () => _repo.setArchived(h.id, archived: archived),
    );
    if (ok == null) return false;
    if (!ok) {
      await _unchanged(
        h,
        archived ? 'it wasn’t archived' : 'it wasn’t unarchived',
      );
      return false;
    }
    if (!_messenger.mounted) return true;
    if (!archived) {
      Toast.successOn(_messenger, 'Unarchived “${h.name}”.');
      return true;
    }
    Toast.successOn(
      _messenger,
      'Archived “${h.name}”. Its history is kept.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          final back = await _guard(
            'undo that',
            () => _repo.setArchived(h.id, archived: false),
          );
          if (back == false) {
            await _unchanged(h, 'it couldn’t be brought back');
          }
        },
      ),
    );
    return true;
  }

  /// Deletes [h]. With Undo (it comes back with everything it has done).
  Future<void> delete(Habit h) async {
    final ok = await _guard('delete the habit', () => _repo.softDelete(h.id));
    // Already deleted (a second click before the row went): the first
    // click's Undo stays up.
    if (ok != true || !_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      'Deleted “${h.name}”.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          final back = await _guard('undo that', () => _repo.restore(h.id));
          if (back == false) _gone(h.name, 'it couldn’t be brought back');
        },
      ),
    );
  }
}
