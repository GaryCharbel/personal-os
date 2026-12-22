import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../services/logger.dart';
import 'archive.dart';

/// What the Archive page does: each reports what happened (with Undo) or
/// an actionable error. Like ProjectActions, they hold the app's container
/// and messenger so messages survive the row going.
class ArchiveActions {
  ArchiveActions._(this._container, this._messenger);

  factory ArchiveActions.of(BuildContext context) => ArchiveActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  Future<T?> _guard<T>(String what, Future<T> Function() op) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('archive action failed: $what', e, st);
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

  /// Brings [e] back where it was. False when it's already gone (restored
  /// or deleted for good elsewhere); then nothing changes and it says so.
  Future<bool> _restore(ArchiveEntry e) => switch (e.kind) {
    ArchiveKind.task => _container.read(taskRepositoryProvider).restore([e.id]),
    ArchiveKind.project =>
      _container.read(projectRepositoryProvider).restore(e.id),
    ArchiveKind.event => _container.read(eventRepositoryProvider).restore(e.id),
    ArchiveKind.reminder =>
      _container.read(reminderRepositoryProvider).restore(e.id),
    ArchiveKind.note => _container.read(noteRepositoryProvider).restore(e.id),
  };

  /// Deletes [e] again (Undo of a restore).
  Future<void> _delete(ArchiveEntry e) async {
    switch (e.kind) {
      case ArchiveKind.task:
        await _container.read(taskRepositoryProvider).softDelete([e.id]);
      case ArchiveKind.project:
        await _container.read(projectRepositoryProvider).softDelete(e.id);
      case ArchiveKind.event:
        await _container.read(eventRepositoryProvider).softDelete(e.id);
      case ArchiveKind.reminder:
        await _container.read(reminderRepositoryProvider).softDelete(e.id);
      case ArchiveKind.note:
        await _container.read(noteRepositoryProvider).softDelete(e.id);
    }
  }

  /// Restores [e], with Undo (which deletes it again). True when it came
  /// back; otherwise it said why.
  Future<bool> restore(ArchiveEntry e) async {
    // A one-time reminder whose time passed while it was deleted comes back
    // as delivered: the message says so.
    var quiet = false;
    final ok = await _guard('restore “${e.title}”', () async {
      if (e.kind == ArchiveKind.reminder) {
        quiet = await _container
            .read(reminderRepositoryProvider)
            .restoreKeepsQuiet(e.id);
      }
      return _restore(e);
    });
    if (ok == null) return false;
    if (!_messenger.mounted) return ok;
    if (!ok) {
      Toast.errorOn(
        _messenger,
        '“${e.title}” is no longer in the Archive: it was restored or '
        'deleted for good elsewhere, so nothing was changed. Look for it '
        'on its page.',
      );
      return false;
    }
    Toast.successOn(
      _messenger,
      quiet
          ? 'Restored “${e.title}”. Its time passed while it was deleted, '
                "so it won't go off."
          : 'Restored “${e.title}”.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _guard('undo that', () async {
          await _delete(e);
          return true;
        }),
      ),
    );
    return true;
  }
}
