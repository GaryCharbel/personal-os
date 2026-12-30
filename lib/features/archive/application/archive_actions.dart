import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/repositories/reminder_repository.dart';
import '../../../domain/models/enums.dart';
import '../../../domain/models/purge_impact.dart';
import '../../../services/logger.dart';
import 'archive.dart';

/// What the Archive page does: each reports what happened (with Undo where
/// it can be undone) or an actionable error. Like ProjectActions, they hold the app's container
/// and messenger so messages survive the row going.
class ArchiveActions {
  ArchiveActions._(this._container, this._messenger);

  factory ArchiveActions.of(BuildContext context) => ArchiveActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  /// [what] is for the person and may quote a title; the log gets [logAs]
  /// (when given) and [entry]'s kind and id instead.
  Future<T?> _guard<T>(
    String what,
    Future<T> Function() op, {
    String? logAs,
    ArchiveEntry? entry,
  }) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('archive action failed: ${logAs ?? what}', e, st, {
        if (entry != null) 'kind': entry.kind,
        if (entry != null) 'id': entry.id,
      });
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

  /// Brings [e] back where it was: [ReminderRestore.gone] when it's
  /// already gone (restored or deleted for good elsewhere); then nothing
  /// changes and it says so. Only a reminder can come back quiet.
  Future<ReminderRestore> _restore(ArchiveEntry e) {
    Future<ReminderRestore> back(Future<bool> done) async =>
        await done ? ReminderRestore.restored : ReminderRestore.gone;
    return switch (e.kind) {
      ArchiveKind.task => back(
        _container.read(taskRepositoryProvider).restore([e.id]),
      ),
      ArchiveKind.project => back(
        _container.read(projectRepositoryProvider).restore(e.id),
      ),
      ArchiveKind.event => back(
        _container.read(eventRepositoryProvider).restore(e.id),
      ),
      ArchiveKind.reminder =>
        _container.read(reminderRepositoryProvider).restore(e.id),
      ArchiveKind.note => back(
        _container.read(noteRepositoryProvider).restore(e.id),
      ),
      ArchiveKind.habit => back(
        _container.read(habitRepositoryProvider).restore(e.id),
      ),
      ArchiveKind.inbox => back(
        _container.read(inboxRepositoryProvider).restore(e.id),
      ),
      ArchiveKind.finance => back(
        _container.read(financeRepositoryProvider).restore(e.id),
      ),
      ArchiveKind.archivedTask => back(
        _container.read(taskRepositoryProvider).unarchive([e.id]),
      ),
    };
  }

  /// Deletes [e] again (Undo of a restore); archives an unarchived task
  /// again.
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
      case ArchiveKind.habit:
        await _container.read(habitRepositoryProvider).softDelete(e.id);
      case ArchiveKind.inbox:
        await _container.read(inboxRepositoryProvider).softDelete(e.id);
      case ArchiveKind.finance:
        await _container.read(financeRepositoryProvider).softDelete(e.id);
      case ArchiveKind.archivedTask:
        await _container.read(taskRepositoryProvider).archive([e.id]);
    }
  }

  /// Restores [e] (unarchives an archived task), with Undo (which deletes
  /// or archives it again). True when it came back; otherwise it said why.
  Future<bool> restore(ArchiveEntry e) async {
    // A one-time reminder whose time passed while it was deleted comes back
    // as delivered: the message says so (the restore itself decides).
    final verb = e.kind.isDeleted ? 'restore' : 'unarchive';
    final outcome = await _guard(
      '$verb “${e.quote}”',
      () => _restore(e),
      logAs: verb,
      entry: e,
    );
    if (outcome == null) return false;
    final ok = outcome.isBack;
    final quiet = outcome == ReminderRestore.restoredQuiet;
    if (!_messenger.mounted) return ok;
    if (!ok) {
      _gone(e);
      return false;
    }
    Toast.successOn(
      _messenger,
      restoredMessage(e, quiet: quiet),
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

  void _gone(ArchiveEntry e) => Toast.errorOn(
    _messenger,
    e.kind.isDeleted
        ? '“${e.quote}” is no longer in the Archive: it was restored or '
              'deleted for good elsewhere, so nothing was changed. Look for '
              'it on its page.'
        : '“${e.quote}” is no longer archived: it was unarchived or '
              'deleted elsewhere, so nothing was changed. Look for it on the '
              'Tasks page, or among the deleted tasks here.',
  );

  /// Deletes [e] for good, once [confirm] (shown what goes with it and
  /// what stays) says yes. There's no Undo. True when it went; otherwise
  /// it was cancelled or it said why. Attachment files that couldn't be
  /// removed don't stop it: the message says where they are.
  Future<bool> deleteForever(
    ArchiveEntry e, {
    required Future<bool> Function(PurgeImpact impact) confirm,
  }) async {
    final repo = _container.read(archivePurgeRepositoryProvider);
    final found = await _guard(
      'check what goes with “${e.quote}”',
      () async => (impact: await repo.impactOf(e.kind.type, e.id)),
      logAs: 'check what goes with it',
      entry: e,
    );
    if (found == null) return false;
    final impact = found.impact;
    if (impact == null) {
      if (_messenger.mounted) _gone(e);
      return false;
    }
    if (!await confirm(impact)) return false;
    final done = await _guard(
      'delete “${e.quote}” forever',
      () async => (outcome: await repo.purge(e.kind.type, e.id, shown: impact)),
      logAs: 'delete forever',
      entry: e,
    );
    if (done == null) return false;
    final outcome = done.outcome;
    if (outcome == null) {
      if (_messenger.mounted) _gone(e);
      return false;
    }
    if (outcome.changed) {
      Toast.errorOn(
        _messenger,
        'What goes with “${e.quote}” changed while you were deciding '
        '(something was added, restored or deleted), so nothing was '
        'deleted. Use Delete forever again to see the new list.',
      );
      return false;
    }
    final left = outcome.leftFiles;
    for (final f in left) {
      log.warn('archive purge left an attachment on disk', null, {
        'path': f.path,
        'reason': f.reason.name,
        'error': ?f.error,
      });
    }
    if (left.isEmpty) {
      Toast.successOn(_messenger, 'Deleted “${e.quote}” forever.');
    } else {
      Toast.errorOn(_messenger, leftFilesMessage(e.quote, left));
    }
    return true;
  }

  /// Empties the Archive, or only [env]'s items (the Work/Personal view),
  /// once [confirm] (shown the totals, what goes with them and what stays)
  /// says yes. There's no Undo. True when they went; otherwise it was
  /// cancelled or it said why. Attachment files that couldn't be removed
  /// don't stop it: the message says where they are.
  Future<bool> emptyArchive(
    LifeEnvironment? env, {
    required Future<bool> Function(EmptyImpact impact) confirm,
  }) async {
    final repo = _container.read(archivePurgeRepositoryProvider);
    final impact = await _guard(
      'count what’s in the Archive',
      () => repo.emptyImpactOf(env: env),
    );
    if (impact == null) return false;
    if (impact.isEmpty) {
      Toast.errorOn(
        _messenger,
        'There’s nothing ${env == null ? '' : 'from ${env.label} '}in the '
        'Archive any more (it was restored or deleted elsewhere), so '
        'nothing was changed.',
      );
      return false;
    }
    if (!await confirm(impact)) return false;
    final outcome = await _guard(
      'empty the Archive',
      () => repo.empty(env: env, shown: impact),
    );
    if (outcome == null) return false;
    if (outcome.changed) {
      Toast.errorOn(
        _messenger,
        'The Archive changed while you were deciding (something was '
        'deleted, restored or added), so nothing was deleted. Use Empty '
        'again to see the new totals.',
      );
      return false;
    }
    final left = outcome.leftFiles;
    for (final f in left) {
      log.warn('archive empty left an attachment on disk', null, {
        'path': f.path,
        'reason': f.reason.name,
        'error': ?f.error,
      });
    }
    final done = emptyDone(impact.total, env, noSide: impact.noSide);
    if (left.isEmpty) {
      Toast.successOn(_messenger, done);
    } else {
      Toast.errorOn(_messenger, leftFilesMessage('', left, done: done));
    }
    return true;
  }
}
