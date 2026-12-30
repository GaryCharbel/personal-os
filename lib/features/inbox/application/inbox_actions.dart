import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/inbox_repository.dart';
import '../../../data/repositories/inbox_results.dart';
import '../../../domain/models/parsed_capture.dart';
import '../../../services/logger.dart';
import '../../calendar/application/event_actions.dart';
import '../../capture/application/capture.dart';
import '../../notes/application/note_draft.dart';
import '../../reminders/application/reminder_draft.dart';
import '../../tasks/application/task_list.dart';
import 'inbox_organise.dart';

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
  InboxResults get _results => _container.read(inboxResultsProvider);

  /// Keeps [content] in the Inbox and returns its id; null when it couldn't
  /// be kept (it said why, starting with [failed]). With [announce], says
  /// so, with Undo (and the side, when the current view hides it).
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
      // When the view hides it (kept on the other side), the text says
      // where it went; the one action stays Undo.
      final view = _container.read(environmentFilterProvider);
      Toast.successOn(
        _messenger,
        env != null && !view.matches(env)
            ? 'Kept in your Inbox, on the ${env.label} side.'
            : 'Kept in your Inbox.',
        undo: true,
        action: SnackBarAction(label: 'Undo', onPressed: () => _remove(id)),
      );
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

  /// Says that a capture couldn't be added as [what] it read as ('a task',
  /// 'a note') and went to the Inbox instead (on [env]'s side), with a way
  /// to see it there.
  void keptInstead({LifeEnvironment? env, String what = 'a task'}) =>
      Toast.errorOn(
        _messenger,
        'Couldn’t add it as $what; it is kept in your Inbox.',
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

  // ------------------------------------------------------------ organise

  /// Makes [item] the task [c] describes (read as a task, see
  /// [organiseParse]), in [category]. See [_organise] for what it returns.
  Future<bool> organiseAsTask(
    InboxItem item,
    ParsedCapture c, {
    String? category,
    void Function(String message)? onFailed,
  }) {
    final title = captureTitle(c);
    final env = c.environment ?? LifeEnvironment.work;
    final now = DateTime.now();
    return _organise(
      item,
      OrganiseKind.task,
      env: env,
      name: title,
      onFailed: onFailed,
      create: () async {
        final tags = _container.read(tagRepositoryProvider);
        final tagIds = [
          for (final name in c.tags) (await tags.getOrCreate(name, env)).id,
        ];
        // A project from the other side can't hold this task.
        final projects =
            _container.read(projectsByIdProvider).value ?? const {};
        final project = projects[c.projectId];
        return _container
            .read(taskRepositoryProvider)
            .create(
              title: title,
              environment: env,
              priority: c.priority ?? Priority.none,
              dueAt: c.dateTime(now),
              hasDueTime: c.hasTime,
              estimatedMinutes: c.durationMinutes,
              recurrence: c.recurrence,
              category: category,
              projectId: project?.environment == env ? project!.id : null,
              tagIds: tagIds,
            );
      },
    );
  }

  /// Makes [item] the note [draft] (from the note editor).
  Future<bool> organiseAsNote(InboxItem item, NoteDraft draft) {
    var name = draft.title.trim().isNotEmpty
        ? draft.title.trim()
        : draft.body.trim().split('\n').first;
    if (name.isEmpty) name = 'Untitled note';
    return _organise(
      item,
      OrganiseKind.note,
      env: draft.environment,
      name: name,
      create: () => _container
          .read(noteRepositoryProvider)
          .create(
            environment: draft.environment,
            title: draft.title,
            body: draft.body,
            tags: draft.tags,
            projectId: draft.projectId,
            taskId: draft.taskId,
          ),
    );
  }

  /// Makes [item] the reminder [draft], going off [at] (from the reminder
  /// editor, which worked out [at]).
  Future<bool> organiseAsReminder(
    InboxItem item,
    ReminderDraft draft,
    DateTime at,
  ) {
    final title = draft.title.trim();
    final when = _container.read(dateFormatsProvider).due(at, hasTime: true);
    return _organise(
      item,
      OrganiseKind.reminder,
      env: draft.environment,
      name: title,
      detail: 'It goes off $when.',
      create: () => _container
          .read(reminderRepositoryProvider)
          .create(
            title: title,
            environment: draft.environment,
            remindAt: at,
            recurrence: draft.recurrence,
            notes: draft.notes.trim(),
          ),
    );
  }

  /// Makes [item] the event [draft] (from the event editor).
  Future<bool> organiseAsEvent(InboxItem item, EventDraft draft) {
    final c = draft.toCompanion();
    // A reminder whose time has already gone can't go off: say so rather
    // than leave it silently unset (as adding an event does).
    final m = draft.reminderMinutes;
    final tooLate =
        m != null &&
        draft.recurrence == null &&
        !draft.start
            .subtract(Duration(minutes: m))
            .isAfter(_container.read(nowProvider));
    return _organise(
      item,
      OrganiseKind.event,
      env: draft.environment,
      name: c.title.value,
      detail: tooLate
          ? "Its reminder time has already passed, so it won't remind you; "
                'pick a shorter reminder to get one.'
          : null,
      create: () => _container
          .read(eventRepositoryProvider)
          .create(
            title: c.title.value,
            environment: c.environment.value,
            startAt: c.startAt.value,
            endAt: c.endAt.value,
            allDay: c.allDay.value,
            description: c.description.value,
            location: c.location.value,
            category: c.category.value,
            color: c.color.value,
            recurrence: draft.recurrence,
            projectId: c.projectId.value,
            taskId: c.taskId.value,
            reminderMinutesBefore: c.reminderMinutesBefore.value,
          ),
    );
  }

  /// Makes [item] a [kind] with [create], marking it processed in the same
  /// transaction, and says so with Undo (and the side, when the current
  /// view hides it). True when the editor can close: it was made, or the
  /// item had already left the Inbox (it said so; nothing was added).
  /// False when it failed (it said why, through [onFailed] when given;
  /// nothing was changed and the item still waits).
  Future<bool> _organise(
    InboxItem item,
    OrganiseKind kind, {
    required LifeEnvironment env,
    required String name,
    required Future<String> Function() create,
    String? detail,
    void Function(String message)? onFailed,
  }) async {
    final quote = inboxQuote(item.content);
    final String? id;
    try {
      id = await _repo.organise(item.id, kind.entity, create);
    } on Object catch (e, st) {
      log.error('organising an Inbox item failed', e, st);
      final message =
          'Couldn’t make “$quote” ${kind.what}: $e. Nothing was changed; '
          'it’s still in your Inbox. Try again; if it keeps failing, '
          'restart Personal OS and check Settings → Data.';
      onFailed != null ? onFailed(message) : Toast.errorOn(_messenger, message);
      return false;
    }
    if (id == null) {
      Toast.errorOn(
        _messenger,
        '“$quote” is no longer waiting in your Inbox (it was organised or '
        'deleted meanwhile), so nothing was added.',
      );
      return true;
    }
    if (kind != OrganiseKind.note) _poke();
    final madeId = id;
    // How it was made: Undo removes it for good only while it's still so.
    String? made;
    try {
      made = await _results.state(kind.entity, madeId);
    } on Object catch (e, st) {
      // (then Undo keeps it in the Archive: never loses a change)
      log.error('reading what an Inbox item became failed', e, st);
    }
    final view = _container.read(environmentFilterProvider);
    final shown = inboxQuote(name);
    // One action fits the toast: Undo matters more than Open, so a side
    // the view hides is named in the text instead.
    Toast.successOn(
      _messenger,
      [
        view.matches(env)
            ? 'Made “$shown” ${kind.what}.'
            : 'Made “$shown” ${kind.what}, on the ${env.label} side '
                  '(you’re viewing ${view.label}).',
        ?detail,
      ].join(' '),
      undo: true,
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => _unorganise(item, kind, madeId, made),
      ),
    );
    return true;
  }

  /// Undoes making [item] a [kind]: what it became is deleted and the item waits
  /// in the Inbox again, together.
  ///
  /// [madeId] untouched since it was made (still [made]) is removed for
  /// good; changed since, it's kept in the Archive.
  Future<void> _unorganise(
    InboxItem item,
    OrganiseKind kind,
    String madeId,
    String? made,
  ) async {
    try {
      final back = await _repo.unorganise(
        item.id,
        (type, id) =>
            _results.remove(type, id, madeState: id == madeId ? made : null),
      );
      if (back) {
        if (kind != OrganiseKind.note) _poke();
      } else {
        Toast.errorOn(
          _messenger,
          '“${inboxQuote(item.content)}” is already back in your Inbox.',
        );
      }
    } on Object catch (e, st) {
      log.error('undoing an Inbox organise failed', e, st);
      Toast.errorOn(
        _messenger,
        'Couldn’t undo that: $e. Nothing was changed. Delete what was made '
        'from its page, and capture the text again if you still need it.',
      );
    }
  }

  /// Wakes the reminder scheduler: a reminder may have come or gone.
  void _poke() {
    try {
      _container.read(reminderSchedulerProvider).poke();
    } on Object catch (e, st) {
      log.error('waking the reminder scheduler failed', e, st);
    }
  }
}
