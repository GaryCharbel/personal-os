import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/project_repository.dart';
import '../../../services/logger.dart';
import 'project_draft.dart';

/// User-facing project operations: each reports what happened (with Undo)
/// or an actionable error. Like ReminderActions, they hold the app's
/// container and messenger so messages survive the row going.
class ProjectActions {
  ProjectActions._(this._container, this._messenger);

  factory ProjectActions.of(BuildContext context) => ProjectActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  ProjectRepository get _repo => _container.read(projectRepositoryProvider);

  /// [what] is for the person and may quote a name; the log gets [logAs]
  /// instead when given.
  Future<T?> _guard<T>(
    String what,
    Future<T> Function() op, {
    String? logAs,
  }) async {
    try {
      return await op();
    } on Object catch (e, st) {
      log.error('project action failed: ${logAs ?? what}', e, st);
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

  void _say(String message, {required Future<void> Function() undo}) {
    if (!_messenger.mounted) return;
    Toast.successOn(
      _messenger,
      message,
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _guard('undo that', () async {
          await undo();
          return true;
        }),
      ),
    );
  }

  /// Saves [draft] as a new project, or as [editing] changed. True when it
  /// was saved (the editor closes); otherwise it said why.
  Future<bool> save(ProjectDraft draft, {Project? editing}) async {
    final name = draft.name.trim();
    final saved = await _guard('save it', () async {
      if (editing == null) {
        await _repo.create(
          name: name,
          environment: draft.environment,
          description: draft.description.trim(),
          status: draft.status,
          priority: draft.priority,
          color: draft.color,
          startDate: draft.startDate,
          deadline: draft.deadline,
        );
        return true;
      }
      return _repo.edit(
        editing.id,
        name: name,
        description: draft.description.trim(),
        status: draft.status,
        priority: draft.priority,
        color: draft.color,
        startDate: draft.startDate,
        deadline: draft.deadline,
      );
    });
    if (saved == null) return false;
    if (!saved) {
      if (_messenger.mounted) {
        Toast.errorOn(
          _messenger,
          '“$name” no longer exists, so it wasn’t saved. Close this and '
          'add it again if you still need it.',
        );
      }
      return false;
    }
    if (_messenger.mounted) {
      Toast.successOn(
        _messenger,
        editing == null ? 'Project added: “$name”.' : 'Saved “$name”.',
      );
    }
    return true;
  }

  void _projectGone(String what) {
    if (!_messenger.mounted) return;
    Toast.errorOn(
      _messenger,
      'This project no longer exists, so $what. Go back to All projects.',
    );
  }

  /// Tags project [id] with [name]. True when it has the tag now (the
  /// field clears); otherwise it said why.
  Future<bool> addTag(String id, String name) async {
    final ok = await _guard('add the tag', () => _repo.addTag(id, name));
    if (ok == false) _projectGone('the tag wasn’t added');
    return ok ?? false;
  }

  /// Takes [tag] off project [id].
  Future<void> removeTag(String id, Tag tag) => _guard(
    'remove #${tag.name}',
    () => _repo.removeTag(id, tag.id),
    logAs: 'remove the tag',
  );

  /// Saves project [id]'s notes. True when they're saved; otherwise it
  /// said why (and what was typed stays). [quiet]: a project that's gone
  /// isn't reported (saving on the way out of a project just deleted).
  Future<bool> saveNotes(String id, String notes, {bool quiet = false}) async {
    final ok = await _guard('save the notes', () => _repo.setNotes(id, notes));
    if (ok == false && !quiet) _projectGone('its notes weren’t saved');
    return ok ?? false;
  }

  /// Whether [p] is still there to act on; says so when it isn't.
  Future<Project?> _current(Project p) async {
    final now = await _guard('find it', () => _repo.getProject(p.id));
    if (now != null && now.deletedAt == null) return now;
    if (_messenger.mounted) {
      Toast.errorOn(
        _messenger,
        '“${p.name}” no longer exists, so nothing was changed.',
      );
    }
    return null;
  }

  /// Moves [p] to [status]. With Undo (back to where it was).
  Future<void> setStatus(Project p, ProjectStatus status) async {
    final now = await _current(p);
    if (now == null || now.status == status) return;
    final before = now.status;
    final ok = await _guard('change its status', () async {
      await _repo.setStatus(p.id, status);
      return true;
    });
    if (ok != true) return;
    _say(
      '“${p.name}” is now ${status.label}.',
      undo: () => _repo.setStatus(p.id, before),
    );
  }

  /// Deletes [p]. Its tasks stay and show no project; they keep the link,
  /// so Undo brings it back on all of them.
  Future<void> delete(Project p) async {
    if (await _current(p) == null) return;
    final ok = await _guard('delete it', () async {
      await _repo.softDelete(p.id);
      return true;
    });
    if (ok != true) return;
    _say(
      'Deleted “${p.name}”. Its tasks are kept.',
      undo: () => _repo.restore(p.id),
    );
  }
}
