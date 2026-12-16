import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/note_repository.dart';
import '../../../services/logger.dart';
import 'note_draft.dart';
import 'notes.dart';

/// User-facing note operations: each reports what happened (with Undo) or
/// an actionable error. Like ProjectActions, they hold the app's container
/// and messenger so messages survive the card going.
class NoteActions {
  NoteActions._(this._container, this._messenger);

  factory NoteActions.of(BuildContext context) => NoteActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  NoteRepository get _repo => _container.read(noteRepositoryProvider);

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('note action failed: $what', e, st);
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

  void _gone(String what) {
    if (!_messenger.mounted) return;
    Toast.errorOn(
      _messenger,
      'That note no longer exists, so $what. Write it again if you still '
      'need it.',
    );
  }

  /// Saves [draft] as a new note, or as [editing] changed. True when it was
  /// saved (the editor closes); otherwise it said why.
  Future<bool> save(NoteDraft draft, {Note? editing}) async {
    final saved = await _guard('save the note', () async {
      if (editing == null) {
        await _repo.create(
          environment: draft.environment,
          title: draft.title,
          body: draft.body,
        );
        return true;
      }
      return _repo.edit(editing.id, title: draft.title, body: draft.body);
    });
    if (saved == null) return false;
    if (!saved) {
      _gone('it wasn’t saved. Copy your text before closing this');
      return false;
    }
    if (_messenger.mounted) {
      Toast.successOn(
        _messenger,
        editing == null ? 'Note added.' : 'Note saved.',
      );
    }
    return true;
  }

  /// Pins [n], or unpins it. The card moving says it worked.
  Future<void> setPinned(Note n, {required bool pinned}) async {
    final ok = await _guard(
      pinned ? 'pin the note' : 'unpin the note',
      () => _repo.setPinned(n.id, pinned: pinned),
    );
    if (ok == false) _gone('nothing was changed');
  }

  /// Deletes [n]. With Undo.
  Future<void> delete(Note n) async {
    final ok = await _guard('delete the note', () => _repo.softDelete(n.id));
    // Already deleted (a second click before the card went): the first
    // click's Undo stays up.
    if (ok != true) return;
    if (!_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      'Deleted “${noteHeading(n)}”.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          final back = await _guard('undo that', () => _repo.restore(n.id));
          if (back == false) _gone('it couldn’t be brought back');
        },
      ),
    );
  }
}
