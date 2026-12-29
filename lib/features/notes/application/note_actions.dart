import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/note_repository.dart';
import '../../../services/logger.dart';
import 'note_draft.dart';
import 'notes.dart';

/// Opens an address outside the app (tests replace it).
final linkOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) => launchUrl,
);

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

  /// Says that a note asked for by a link (the palette) is gone.
  void linkGone() => _gone('there’s nothing to open');

  void _gone(String what) {
    if (!_messenger.mounted) return;
    Toast.errorOn(
      _messenger,
      'That note no longer exists, so $what. Write it again if you still '
      'need it.',
    );
  }

  /// [n]'s tag names, to open it in the editor; null when they couldn't
  /// be read (it said why).
  Future<List<String>?> tagsOf(Note n) => _guard(
    'open the note',
    () async => [for (final t in await _repo.getNoteTags(n.id)) t.name],
  );

  /// Saves [draft] as a new note, or as [editing] changed. True when it was
  /// saved (the editor closes); otherwise it said why.
  Future<bool> save(NoteDraft draft, {Note? editing}) async {
    final saved = await _guard('save the note', () async {
      try {
        return await _write(draft, editing);
      } on NoteLinkException catch (e) {
        // Trying again wouldn't help: say what to change.
        if (_messenger.mounted) {
          Toast.errorOn(
            _messenger,
            'Couldn’t save the note: ${e.message}. Nothing was changed.',
          );
        }
        return null;
      }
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

  Future<bool> _write(NoteDraft draft, Note? editing) async {
    if (editing == null) {
      await _repo.create(
        environment: draft.environment,
        title: draft.title,
        body: draft.body,
        tags: draft.tags,
        projectId: draft.projectId,
        taskId: draft.taskId,
      );
      return true;
    }
    return _repo.edit(
      editing.id,
      title: draft.title,
      body: draft.body,
      tags: draft.tags,
      projectId: Value(draft.projectId),
      taskId: Value(draft.taskId),
    );
  }

  /// Saves a checklist tick on [note] at once, without a message (the box
  /// says it). True when it's saved; otherwise it said why.
  Future<bool> saveTick(NoteDraft draft, Note note) async {
    final ok = await _guard(
      'save the tick',
      () => _repo.edit(note.id, title: draft.title, body: draft.body),
    );
    if (ok == false) _gone('the tick wasn’t saved');
    return ok ?? false;
  }

  /// Opens a link from a note in the browser (or mail app). Only web and
  /// mail addresses: a note never starts a program or opens a file.
  Future<void> openLink(String href) async {
    final uri = Uri.tryParse(href.trim());
    const allowed = {'http', 'https', 'mailto'};
    if (uri == null || !allowed.contains(uri.scheme.toLowerCase())) {
      if (_messenger.mounted) {
        Toast.errorOn(
          _messenger,
          'That link wasn’t opened: notes only open web (http, https) and '
          'mail addresses. Copy it from the note’s text if you need it.',
        );
      }
      return;
    }
    var opened = false;
    try {
      opened = await _container.read(linkOpenerProvider)(uri);
    } on Object catch (e, st) {
      log.error('note link failed', e, st);
    }
    if (!opened && _messenger.mounted) {
      Toast.errorOn(
        _messenger,
        'Couldn’t open $href: no app on this computer took it. Copy the '
        'address into your browser.',
      );
    }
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
