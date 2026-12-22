import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/inbox_repository.dart';
import '../../../services/logger.dart';

/// An item's text as a toast quotes it: its first line, shortened.
String inboxQuote(String content) {
  final line = content.trim().split('\n').first.trim();
  return line.length <= 40 ? line : '${line.substring(0, 39).trimRight()}…';
}

/// User-facing Inbox operations: each reports what happened (with Undo) or
/// an actionable error. Like NoteActions, they hold the app's container and
/// messenger so messages survive the dialog or row going.
class InboxActions {
  InboxActions(this._container, this._messenger, this._router);

  factory InboxActions.of(BuildContext context) => InboxActions(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
    GoRouter.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;
  final GoRouter _router;

  InboxRepository get _repo => _container.read(inboxRepositoryProvider);

  /// Keeps [content] in the Inbox and returns its id; null when it couldn't
  /// be kept (it said why, starting with [failed]). With [announce], says
  /// so: with Undo, or, when the current view hides it (kept on the other
  /// side), saying where it is with Open, which switches to that side.
  Future<String?> keep(
    String content, {
    InboxKind kind = InboxKind.task,
    LifeEnvironment? env,
    bool announce = true,
    String failed = 'Couldn’t keep it in your Inbox',
    void Function(String message)? onFailed,
  }) async {
    final String id;
    // A box that stays open shows why inside it ([onFailed]): a toast sits
    // behind its dimmed backdrop.
    void fail(String message) => onFailed != null
        ? onFailed(message)
        : Toast.errorOn(_messenger, message);
    try {
      id = await _repo.add(content, kind: kind, env: env);
    } on InboxException catch (e) {
      fail('$failed: ${e.message}');
      return null;
    } on Object catch (e, st) {
      log.error('keeping in the Inbox failed', e, st);
      fail(
        '$failed: $e. Your text is still in the box: try again, or copy it '
        'somewhere safe before closing. If it keeps failing, restart '
        'Personal OS and check Settings → Data.',
      );
      return null;
    }
    if (announce) {
      final view = _container.read(environmentFilterProvider);
      if (env != null && !view.matches(env)) {
        Toast.successOn(
          _messenger,
          'Kept in your Inbox, on the ${env.label} side. You’re viewing '
          '${view.label}; Open switches to it.',
          action: _openAction(env),
        );
      } else {
        Toast.successOn(
          _messenger,
          'Kept in your Inbox.',
          undo: true,
          action: SnackBarAction(label: 'Undo', onPressed: () => _remove(id)),
        );
      }
    }
    return id;
  }

  /// Opens the Inbox where an item kept on [env]'s side shows: switches the
  /// view to that side when the current one hides it.
  SnackBarAction _openAction(LifeEnvironment? env) => SnackBarAction(
    label: 'Open',
    onPressed: () {
      final view = _container.read(environmentFilterProvider);
      if (env != null && !view.matches(env)) {
        _container
            .read(environmentFilterProvider.notifier)
            .set(EnvironmentFilter.values.byName(env.name));
      }
      _router.go('/inbox');
    },
  );

  /// Says that a capture couldn't be added as a task and went to the Inbox
  /// instead (on [env]'s side), with a way to see it there.
  void keptInstead({LifeEnvironment? env}) => Toast.errorOn(
    _messenger,
    'Couldn’t add it as a task; it is kept in your Inbox.',
    action: _openAction(env),
  );

  /// Undoes keeping item [id].
  Future<void> _remove(String id) async {
    try {
      await _repo.softDelete(id);
    } on Object catch (e, st) {
      log.error('undoing an Inbox keep failed', e, st);
      Toast.errorOn(
        _messenger,
        'Couldn’t undo that: $e. The item is still in your Inbox; delete it '
        'from there.',
      );
    }
  }

  /// Deletes [item]. With Undo. True when it was deleted.
  Future<bool> delete(InboxItem item) async {
    final bool ok;
    try {
      ok = await _repo.softDelete(item.id);
    } on Object catch (e, st) {
      log.error('deleting an Inbox item failed', e, st);
      Toast.errorOn(
        _messenger,
        'Couldn’t delete “${inboxQuote(item.content)}”: $e. Nothing was '
        'changed. Try again; if it keeps failing, restart Personal OS and '
        'check Settings → Data.',
      );
      return false;
    }
    // Already deleted (a second press before the row went): the first
    // one's Undo stays up.
    if (!ok) return false;
    Toast.successOn(
      _messenger,
      'Deleted “${inboxQuote(item.content)}”.',
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          try {
            final back = await _repo.restore(item.id);
            if (!back) {
              Toast.errorOn(
                _messenger,
                'That item no longer exists, so it couldn’t be brought '
                'back. Capture it again if you still need it.',
              );
            }
          } on Object catch (e, st) {
            log.error('restoring an Inbox item failed', e, st);
            Toast.errorOn(
              _messenger,
              'Couldn’t undo that: $e. Try again; if it keeps failing, '
              'restart Personal OS and check Settings → Data.',
            );
          }
        },
      ),
    );
    return true;
  }
}
