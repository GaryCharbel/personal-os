import 'package:drift/drift.dart';

import '../../domain/models/purge_impact.dart';
import '../db/app_database.dart';
import 'attachment_repository.dart';
import 'event_repository.dart';
import 'reminder_repository.dart';

/// Delete forever, from the Archive: one deleted item and everything that
/// belongs to it, in one transaction; its attachment files are removed only
/// after that commits. Only an item that is deleted (in the Archive) can go:
/// anything else, or one that is already gone, gives null and nothing
/// changes.
///
/// What goes with each kind:
/// - a task: its subtasks and checklist, dependencies (both ways), tag
///   links, reminders (with their queued notifications and attachments),
///   attachments and history. Notes, events and focus sessions linked to
///   it stay, without the link.
/// - a project: its milestones, tag links, attachments and history. Its
///   tasks stay without it, the deleted ones in the Archive (each was
///   deleted on its own: deleting a project leaves its tasks alone), and
///   so do its notes, events and focus sessions.
/// - an event: its whole series with the dates left out of it, its
///   reminder and history. An occurrence changed on its own ("only this
///   one") is a separate event with no link back, so it stays.
/// - a reminder: its queued notification and history. A reminder that
///   belongs to an event isn't in the Archive: it goes with its event.
/// - a note: its tag links and history; its task and project stay.
/// - a habit: its logged days (and any attachments and history, though
///   habits keep none today). Nothing else points at a habit.
/// - an Inbox item or a Finance entry: only itself (and any attachments
///   and history, though they keep none today). A Finance entry's
///   recurring item stays.
///
/// Every row that goes is deleted, and every link cleared, by the purge
/// itself rather than by the foreign keys' cascades. Tags themselves always
/// stay. There are no sync markers to update: a
/// backup is a copy of the whole database, so the next one simply doesn't
/// have the item.
class ArchivePurgeRepository {
  ArchivePurgeRepository(
    this._db,
    this._attachments, {
    ReminderRepository? reminders,
  }) : _reminders = reminders;

  final AppDatabase _db;
  final AttachmentRepository _attachments;

  /// Told when queued notifications go, so the scheduler re-plans.
  final ReminderRepository? _reminders;

  /// What deleting [type] [id] for good takes with it and what stays, or
  /// null when it isn't in the Archive (live, or already gone).
  Future<PurgeImpact?> impactOf(EntityType type, String id) =>
      _db.transaction(() async {
        if (!await _inArchive(type, id)) return null;
        return _impact(type, id);
      });

  Future<PurgeImpact> _impact(EntityType type, String id) => switch (type) {
    EntityType.task => _taskImpact(id),
    EntityType.project => _projectImpact(id),
    EntityType.event => _eventImpact(id),
    EntityType.reminder => _reminderImpact(id),
    EntityType.note => _noteImpact(id),
    EntityType.habit => _habitImpact(id),
    // Nothing belongs to an Inbox item.
    EntityType.inbox => _ownImpact(EntityType.inbox, id),
    // Nothing belongs to a Finance entry (its recurring item, if any, is
    // what it came from and stays).
    EntityType.finance => _ownImpact(EntityType.finance, id),
  };

  /// Deletes [type] [id] for good, with what [impactOf] says goes with it,
  /// in one transaction; then removes its attachment files. Null when it
  /// isn't in the Archive (nothing changed). When [shown] (what the person
  /// was asked about) is no longer what goes with it, nothing changes and
  /// the outcome is [PurgeOutcome.changed]. A file that can't be removed
  /// doesn't fail it: [PurgeOutcome.leftFiles] says where it is. A failure
  /// in the database part throws and changes nothing, files included.
  Future<PurgeOutcome?> purge(
    EntityType type,
    String id, {
    PurgeImpact? shown,
  }) async {
    final done = await _db.transaction<_Purged?>(() async {
      if (!await _inArchive(type, id)) return null;
      if (shown != null && await _impact(type, id) != shown) {
        return const _Purged(changed: true);
      }
      return switch (type) {
        EntityType.task => _purgeTasks([id]),
        EntityType.project => _purgeProject(id),
        EntityType.event => _purgeEvent(id),
        EntityType.reminder => _purgeReminders([id]),
        EntityType.note => _purgeNote(id),
        EntityType.habit => _purgeHabits([id]),
        EntityType.inbox => _purgeInbox([id]),
        EntityType.finance => _purgeFinance([id]),
      };
    });
    if (done == null) return null;
    if (done.changed) return const PurgeOutcome.changed();
    if (done.queued > 0) _reminders?.queueChanged();
    return PurgeOutcome(leftFiles: await _attachments.removeFiles(done.files));
  }

  /// What emptying the Archive deletes for good: every item the Archive
  /// page shows, or only [env]'s (the Work/Personal view), with what goes
  /// with them and what stays, each counted once. The same rules as one
  /// item's [purge]: a project's tasks that aren't among them stay, an
  /// event's reminder goes with it, an occurrence changed on its own stays.
  /// One difference, in a side view: a task's reminder from the other side
  /// (a moved task's) that is in the Archive itself isn't that side's to
  /// delete, so it stays there, without its task
  /// ([PurgePart.otherSideReminder]); a live one goes with its task.
  /// Moving a task now takes its reminders along and start-up repairs
  /// stranded ones, so this is a guard: it applies only if such a reminder
  /// exists anyway (older data not yet repaired).
  Future<EmptyImpact> emptyImpactOf({LifeEnvironment? env}) =>
      _db.transaction(() => _emptyImpact(_Sets(env)));

  /// Empties the Archive (only [env]'s items when given): every item
  /// [emptyImpactOf] counts, with what goes with each, in one transaction;
  /// then removes their attachment files. When [shown] (what the person
  /// was asked about) isn't what would go now, nothing changes and the
  /// outcome is [PurgeOutcome.changed]. A file that can't be removed
  /// doesn't fail it: [PurgeOutcome.leftFiles] says where it is. A failure
  /// in the database part throws and changes nothing, files included.
  Future<PurgeOutcome> empty({
    LifeEnvironment? env,
    required EmptyImpact shown,
  }) async {
    final sets = _Sets(env);
    final done = await _db.transaction<_Purged>(() async {
      if (await _emptyImpact(sets) != shown) {
        return const _Purged(changed: true);
      }
      // Reminders first (a task's own go with it), then tasks before
      // projects, so a project only unlinks tasks that stay.
      var done = const _Purged();
      for (final ids in _chunks(await _select(sets.reminders))) {
        done += await _purgeReminders(ids);
      }
      // In a side view, a task's reminder left on the other side (older
      // data only) that is in the Archive itself stays there, without its
      // task. A live one goes with its task, as with one item's delete.
      if (sets.keptReminder case final kept?) {
        await _db.customUpdate(
          'UPDATE reminders SET task_id = NULL, updated_at = ? '
          'WHERE task_id IN (${sets.tasks}) AND $kept',
          variables: [Variable.withDateTime(DateTime.now())],
          updates: {_db.reminders},
        );
      }
      for (final ids in _chunks(await _select(sets.tasks))) {
        done += await _purgeTasks(ids);
      }
      for (final id in await _select(sets.projects)) {
        done += await _purgeProject(id);
      }
      for (final id in await _select(sets.events)) {
        done += await _purgeEvent(id);
      }
      for (final id in await _select(sets.notes)) {
        done += await _purgeNote(id);
      }
      for (final ids in _chunks(await _select(sets.habits))) {
        done += await _purgeHabits(ids);
      }
      for (final ids in _chunks(await _select(sets.inbox))) {
        done += await _purgeInbox(ids);
      }
      for (final ids in _chunks(await _select(sets.finance))) {
        done += await _purgeFinance(ids);
      }
      return done;
    });
    if (done.changed) return const PurgeOutcome.changed();
    if (done.queued > 0) _reminders?.queueChanged();
    return PurgeOutcome(leftFiles: await _attachments.removeFiles(done.files));
  }

  /// [ids] in lists short enough for one statement's variables.
  static Iterable<List<String>> _chunks(List<String> ids) sync* {
    const size = 400;
    for (var i = 0; i < ids.length; i += size) {
      yield ids.sublist(i, i + size > ids.length ? ids.length : i + size);
    }
  }

  Future<EmptyImpact> _emptyImpact(_Sets s) async {
    Future<int> n(String sql) => _count(sql, const []);
    // Every reminder that goes: the Archive's own, and those of its tasks
    // and events.
    final allReminders =
        'SELECT id FROM reminders WHERE id IN (${s.reminders}) '
        'OR (task_id IN (${s.tasks})'
        '${s.keptReminder == null ? '' : ' AND NOT (${s.keptReminder})'}) '
        'OR event_id IN (${s.events})';
    String owned(EntityType type, String ids) =>
        "(owner_type = '${type.name}' AND owner_id IN ($ids))";
    String logged(EntityType type, String ids) =>
        "(entity_type = '${type.name}' AND entity_id IN ($ids))";
    final kinds = [
      (EntityType.task, s.tasks),
      (EntityType.project, s.projects),
      (EntityType.event, s.events),
      (EntityType.reminder, allReminders),
      (EntityType.note, s.notes),
      (EntityType.habit, s.habits),
      (EntityType.inbox, s.inbox),
      (EntityType.finance, s.finance),
    ];
    final keys = <String>{};
    final items = <EntityType, int>{};
    for (final (type, sql) in [
      (EntityType.task, s.tasks),
      (EntityType.project, s.projects),
      (EntityType.event, s.events),
      (EntityType.reminder, s.reminders),
      (EntityType.note, s.notes),
      (EntityType.habit, s.habits),
      (EntityType.inbox, s.inbox),
      (EntityType.finance, s.finance),
    ]) {
      final ids = await _select(sql);
      items[type] = ids.length;
      keys.addAll([for (final id in ids) '${type.name}:$id']);
    }
    final series = await _db
        .customSelect(
          'SELECT * FROM events WHERE id IN (${s.events}) '
          'AND recurrence IS NOT NULL',
          readsFrom: {_db.events},
        )
        .map((r) => _db.events.map(r.data))
        .get();
    final linked = 'task_id IN (${s.tasks}) OR project_id IN (${s.projects})';
    return EmptyImpact(
      items: _nonZeroBy(items),
      keys: keys,
      noSide: s.side.isEmpty
          ? 0
          : await n(
              'inbox_items WHERE id IN (${s.inbox}) '
              'AND environment IS NULL',
            ),
      repeating: series.length,
      goes: _nonZero({
        PurgePart.milestone: await n(
          'milestones WHERE project_id IN (${s.projects})',
        ),
        PurgePart.habitLog: await n(
          'habit_logs WHERE habit_id IN (${s.habits})',
        ),
        PurgePart.subtask: await n(
          "subtasks WHERE kind = 'subtask' AND task_id IN (${s.tasks})",
        ),
        PurgePart.checklistItem: await n(
          "subtasks WHERE kind = 'checklist' AND task_id IN (${s.tasks})",
        ),
        // Those not on the page themselves (an event's, say).
        PurgePart.reminder: await n(
          'reminders WHERE id IN ($allReminders) '
          'AND id NOT IN (${s.reminders})',
        ),
        PurgePart.queuedNotification: await n(
          "notification_queue WHERE status = 'pending' "
          'AND reminder_id IN ($allReminders)',
        ),
        PurgePart.attachment: await n(
          'attachments WHERE '
          '${kinds.map((k) => owned(k.$1, k.$2)).join(' OR ')}',
        ),
        PurgePart.dependency: await n(
          'task_dependencies WHERE task_id IN (${s.tasks}) '
          'OR depends_on_id IN (${s.tasks})',
        ),
        PurgePart.tag:
            await n('task_tags WHERE task_id IN (${s.tasks})') +
            await n('project_tags WHERE project_id IN (${s.projects})') +
            await n('note_tags WHERE note_id IN (${s.notes})'),
        PurgePart.history: await n(
          'activity_logs WHERE '
          '${kinds.map((k) => logged(k.$1, k.$2)).join(' OR ')}',
        ),
      }),
      kept: _nonZero({
        PurgePart.liveTask: await n(
          'tasks WHERE project_id IN (${s.projects}) AND deleted_at IS NULL',
        ),
        // In the Archive but not in this view: they stay there.
        PurgePart.deletedTask: await n(
          'tasks WHERE project_id IN (${s.projects}) '
          'AND deleted_at IS NOT NULL AND id NOT IN (${s.tasks})',
        ),
        PurgePart.note: await n(
          'notes WHERE ($linked) AND id NOT IN (${s.notes})',
        ),
        PurgePart.event: await n(
          'events WHERE ($linked) AND id NOT IN (${s.events})',
        ),
        PurgePart.focusSession: await n('focus_sessions WHERE $linked'),
        PurgePart.skippedOccurrence: series.fold(
          0,
          (sum, e) => sum + EventRepository.skippedOf(e).length,
        ),
        // The notes' own tasks and projects that don't go with them.
        PurgePart.ownTask: await n(
          'tasks WHERE id IN (SELECT task_id FROM notes '
          'WHERE id IN (${s.notes})) AND id NOT IN (${s.tasks})',
        ),
        PurgePart.ownProject: await n(
          'projects WHERE id IN (SELECT project_id FROM notes '
          'WHERE id IN (${s.notes})) AND id NOT IN (${s.projects})',
        ),
        // On the page, but archived, not deleted: Empty leaves them.
        PurgePart.archivedTask: await n(
          "tasks WHERE status = 'archived' AND deleted_at IS NULL"
          '${s.side}',
        ),
        PurgePart.otherSideReminder: s.keptReminder == null
            ? 0
            : await n(
                'reminders WHERE task_id IN (${s.tasks}) '
                'AND ${s.keptReminder}',
              ),
      }),
    );
  }

  /// The ids [sql] (a whole `SELECT id …`) gives.
  Future<List<String>> _select(String sql) async => [
    for (final r in await _db.customSelect(sql).get()) r.read<String>('id'),
  ];

  static Map<EntityType, int> _nonZeroBy(Map<EntityType, int> m) => {
    for (final e in m.entries)
      if (e.value > 0) e.key: e.value,
  };

  // ------------------------------------------------------------- reading

  Future<bool> _inArchive(EntityType type, String id) async {
    final row = await _db
        .customSelect(
          'SELECT deleted_at FROM ${_table(type)} WHERE id = ?'
          '${switch (type) {
            EntityType.reminder => ' AND event_id IS NULL',
            // (a processed item isn't a deleted one)
            EntityType.inbox => ' AND processed_at IS NULL',
            _ => '',
          }}',
          variables: [Variable.withString(id)],
        )
        .getSingleOrNull();
    return row != null && row.data['deleted_at'] != null;
  }

  static String _table(EntityType type) => switch (type) {
    EntityType.task => 'tasks',
    EntityType.project => 'projects',
    EntityType.event => 'events',
    EntityType.reminder => 'reminders',
    EntityType.note => 'notes',
    EntityType.habit => 'habits',
    EntityType.inbox => 'inbox_items',
    EntityType.finance => 'money_transactions',
  };

  /// `(?, ?, …)` for [ids], with their variables.
  static (String, List<Variable<Object>>) _in(List<String> ids) => (
    '(${List.filled(ids.length, '?').join(', ')})',
    [for (final id in ids) Variable.withString(id)],
  );

  Future<int> _count(String sql, List<Variable<Object>> vars) async {
    final row = await _db
        .customSelect('SELECT COUNT(*) AS c FROM $sql', variables: vars)
        .getSingle();
    return row.read<int>('c');
  }

  Future<List<String>> _ids(String sql, List<Variable<Object>> vars) async {
    final rows = await _db
        .customSelect('SELECT id FROM $sql', variables: vars)
        .get();
    return [for (final r in rows) r.read<String>('id')];
  }

  Future<int> _countIn(String table, String column, List<String> ids) {
    final (list, vars) = _in(ids);
    return _count('$table WHERE $column IN $list', vars);
  }

  Future<int> _history(EntityType type, List<String> ids) {
    final (list, vars) = _in(ids);
    return _count(
      "activity_logs WHERE entity_type = '${type.name}' AND entity_id IN $list",
      vars,
    );
  }

  Future<int> _attachmentsOf(EntityType type, List<String> ids) {
    final (list, vars) = _in(ids);
    return _count(
      "attachments WHERE owner_type = '${type.name}' AND owner_id IN $list",
      vars,
    );
  }

  Future<int> _queued(List<String> reminderIds) {
    final (list, vars) = _in(reminderIds);
    return _count(
      "notification_queue WHERE status = 'pending' AND reminder_id IN $list",
      vars,
    );
  }

  Future<List<String>> _remindersOf(String column, List<String> ids) {
    final (list, vars) = _in(ids);
    return _ids('reminders WHERE $column IN $list', vars);
  }

  static Map<PurgePart, int> _nonZero(Map<PurgePart, int> m) => {
    for (final e in m.entries)
      if (e.value > 0) e.key: e.value,
  };

  Future<PurgeImpact> _taskImpact(String id) async {
    final ids = [id];
    final reminders = await _remindersOf('task_id', ids);
    final sub = _in(ids);
    return PurgeImpact(
      goes: _nonZero({
        PurgePart.subtask: await _count(
          "subtasks WHERE kind = 'subtask' AND task_id IN ${sub.$1}",
          sub.$2,
        ),
        PurgePart.checklistItem: await _count(
          "subtasks WHERE kind = 'checklist' AND task_id IN ${sub.$1}",
          sub.$2,
        ),
        PurgePart.reminder: reminders.length,
        PurgePart.queuedNotification: await _queued(reminders),
        PurgePart.attachment:
            await _attachmentsOf(EntityType.task, ids) +
            await _attachmentsOf(EntityType.reminder, reminders),
        PurgePart.history:
            await _history(EntityType.task, ids) +
            await _history(EntityType.reminder, reminders),
        PurgePart.tag: await _countIn('task_tags', 'task_id', ids),
        PurgePart.dependency: await _count(
          'task_dependencies WHERE task_id = ? OR depends_on_id = ?',
          [Variable.withString(id), Variable.withString(id)],
        ),
      }),
      kept: _nonZero({
        PurgePart.note: await _countIn('notes', 'task_id', ids),
        PurgePart.event: await _countIn('events', 'task_id', ids),
        PurgePart.focusSession: await _countIn(
          'focus_sessions',
          'task_id',
          ids,
        ),
      }),
    );
  }

  Future<PurgeImpact> _projectImpact(String id) async {
    final ids = [id];
    Future<int> tasks(String deleted) => _count(
      'tasks WHERE project_id = ? AND deleted_at IS $deleted',
      [Variable.withString(id)],
    );
    return PurgeImpact(
      goes: _nonZero({
        PurgePart.milestone: await _countIn('milestones', 'project_id', ids),
        PurgePart.tag: await _countIn('project_tags', 'project_id', ids),
        PurgePart.attachment: await _attachmentsOf(EntityType.project, ids),
        PurgePart.history: await _history(EntityType.project, ids),
      }),
      kept: _nonZero({
        PurgePart.liveTask: await tasks('NULL'),
        PurgePart.deletedTask: await tasks('NOT NULL'),
        PurgePart.note: await _countIn('notes', 'project_id', ids),
        PurgePart.event: await _countIn('events', 'project_id', ids),
        PurgePart.focusSession: await _countIn(
          'focus_sessions',
          'project_id',
          ids,
        ),
      }),
    );
  }

  Future<PurgeImpact> _eventImpact(String id) async {
    final e = await (_db.select(
      _db.events,
    )..where((e) => e.id.equals(id))).getSingle();
    final reminders = await _remindersOf('event_id', [id]);
    return PurgeImpact(
      repeats: e.recurrence != null,
      // Dates left out of the series: deleted ones, or ones changed on
      // their own (separate events, which stay).
      kept: _nonZero({
        PurgePart.skippedOccurrence: e.recurrence == null
            ? 0
            : EventRepository.skippedOf(e).length,
      }),
      goes: _nonZero({
        PurgePart.reminder: reminders.length,
        PurgePart.queuedNotification: await _queued(reminders),
        PurgePart.attachment:
            await _attachmentsOf(EntityType.event, [id]) +
            await _attachmentsOf(EntityType.reminder, reminders),
        PurgePart.history:
            await _history(EntityType.event, [id]) +
            await _history(EntityType.reminder, reminders),
      }),
    );
  }

  Future<PurgeImpact> _reminderImpact(String id) async => PurgeImpact(
    goes: _nonZero({
      PurgePart.queuedNotification: await _queued([id]),
      PurgePart.attachment: await _attachmentsOf(EntityType.reminder, [id]),
      PurgePart.history: await _history(EntityType.reminder, [id]),
    }),
  );

  Future<PurgeImpact> _noteImpact(String id) async {
    final n = await (_db.select(
      _db.notes,
    )..where((n) => n.id.equals(id))).getSingle();
    return PurgeImpact(
      goes: _nonZero({
        PurgePart.tag: await _countIn('note_tags', 'note_id', [id]),
        PurgePart.attachment: await _attachmentsOf(EntityType.note, [id]),
        PurgePart.history: await _history(EntityType.note, [id]),
      }),
      kept: _nonZero({
        PurgePart.ownTask: n.taskId == null ? 0 : 1,
        PurgePart.ownProject: n.projectId == null ? 0 : 1,
      }),
    );
  }

  /// Only [type] [id]'s own attachments and history (an Inbox item and a
  /// Finance entry have none today, so nothing).
  Future<PurgeImpact> _ownImpact(EntityType type, String id) async =>
      PurgeImpact(
        goes: _nonZero({
          PurgePart.attachment: await _attachmentsOf(type, [id]),
          PurgePart.history: await _history(type, [id]),
        }),
      );

  Future<PurgeImpact> _habitImpact(String id) async => PurgeImpact(
    goes: _nonZero({
      PurgePart.habitLog: await _countIn('habit_logs', 'habit_id', [id]),
      PurgePart.attachment: await _attachmentsOf(EntityType.habit, [id]),
      PurgePart.history: await _history(EntityType.habit, [id]),
    }),
  );

  // ------------------------------------------------------------- purging

  /// Deletes the attachment records of [type] [ids] and returns them, so
  /// their files can be removed once the transaction commits.
  Future<List<Attachment>> _takeAttachments(
    EntityType type,
    List<String> ids,
  ) async {
    if (ids.isEmpty) return const [];
    final rows = await (_db.select(
      _db.attachments,
    )..where((a) => a.ownerType.equalsValue(type) & a.ownerId.isIn(ids))).get();
    if (rows.isNotEmpty) {
      await (_db.delete(
        _db.attachments,
      )..where((a) => a.id.isIn([for (final r in rows) r.id]))).go();
    }
    return rows;
  }

  Future<void> _dropHistory(EntityType type, List<String> ids) async {
    if (ids.isEmpty) return;
    await (_db.delete(_db.activityLogs)
          ..where((a) => a.entityType.equalsValue(type) & a.entityId.isIn(ids)))
        .go();
  }

  /// Deletes reminders [ids] with their queue, attachments and history.
  Future<_Purged> _purgeReminders(List<String> ids) async {
    if (ids.isEmpty) return const _Purged();
    final queued = await _queued(ids);
    await (_db.delete(
      _db.notificationQueue,
    )..where((q) => q.reminderId.isIn(ids))).go();
    final files = await _takeAttachments(EntityType.reminder, ids);
    await _dropHistory(EntityType.reminder, ids);
    await (_db.delete(_db.reminders)..where((r) => r.id.isIn(ids))).go();
    return _Purged(files: files, queued: queued);
  }

  Future<_Purged> _purgeTasks(List<String> ids) async {
    if (ids.isEmpty) return const _Purged();
    final reminders = await _purgeReminders(await _remindersOf('task_id', ids));
    await (_db.delete(_db.subtasks)..where((s) => s.taskId.isIn(ids))).go();
    await (_db.delete(
      _db.taskDependencies,
    )..where((d) => d.taskId.isIn(ids) | d.dependsOnId.isIn(ids))).go();
    await (_db.delete(_db.taskTags)..where((t) => t.taskId.isIn(ids))).go();
    await (_db.update(_db.notes)..where((n) => n.taskId.isIn(ids))).write(
      const NotesCompanion(taskId: Value(null)),
    );
    await (_db.update(_db.events)..where((e) => e.taskId.isIn(ids))).write(
      const EventsCompanion(taskId: Value(null)),
    );
    await (_db.update(_db.focusSessions)..where((f) => f.taskId.isIn(ids)))
        .write(const FocusSessionsCompanion(taskId: Value(null)));
    final files = await _takeAttachments(EntityType.task, ids);
    await _dropHistory(EntityType.task, ids);
    await (_db.delete(_db.tasks)..where((t) => t.id.isIn(ids))).go();
    return reminders + _Purged(files: files);
  }

  Future<_Purged> _purgeProject(String id) async {
    // Its tasks, deleted ones too, stay without it.
    await (_db.update(_db.tasks)..where((t) => t.projectId.equals(id))).write(
      const TasksCompanion(projectId: Value(null)),
    );
    await (_db.update(_db.notes)..where((n) => n.projectId.equals(id))).write(
      const NotesCompanion(projectId: Value(null)),
    );
    await (_db.update(_db.events)..where((e) => e.projectId.equals(id))).write(
      const EventsCompanion(projectId: Value(null)),
    );
    await (_db.update(_db.focusSessions)..where((f) => f.projectId.equals(id)))
        .write(const FocusSessionsCompanion(projectId: Value(null)));
    await (_db.delete(
      _db.milestones,
    )..where((m) => m.projectId.equals(id))).go();
    await (_db.delete(
      _db.projectTags,
    )..where((t) => t.projectId.equals(id))).go();
    final files = await _takeAttachments(EntityType.project, [id]);
    await _dropHistory(EntityType.project, [id]);
    // The history of what stays isn't the project's any more.
    await (_db.update(_db.activityLogs)..where((a) => a.projectId.equals(id)))
        .write(const ActivityLogsCompanion(projectId: Value(null)));
    await (_db.delete(_db.projects)..where((p) => p.id.equals(id))).go();
    return _Purged(files: files);
  }

  Future<_Purged> _purgeEvent(String id) async {
    final reminders = await _purgeReminders(
      await _remindersOf('event_id', [id]),
    );
    final files = await _takeAttachments(EntityType.event, [id]);
    await _dropHistory(EntityType.event, [id]);
    await (_db.delete(_db.events)..where((e) => e.id.equals(id))).go();
    return reminders + _Purged(files: files);
  }

  Future<_Purged> _purgeNote(String id) async {
    await (_db.delete(_db.noteTags)..where((t) => t.noteId.equals(id))).go();
    final files = await _takeAttachments(EntityType.note, [id]);
    await _dropHistory(EntityType.note, [id]);
    await (_db.delete(_db.notes)..where((n) => n.id.equals(id))).go();
    return _Purged(files: files);
  }

  Future<_Purged> _purgeHabits(List<String> ids) async {
    if (ids.isEmpty) return const _Purged();
    await (_db.delete(_db.habitLogs)..where((l) => l.habitId.isIn(ids))).go();
    final files = await _takeAttachments(EntityType.habit, ids);
    await _dropHistory(EntityType.habit, ids);
    await (_db.delete(_db.habits)..where((h) => h.id.isIn(ids))).go();
    return _Purged(files: files);
  }

  Future<_Purged> _purgeInbox(List<String> ids) async {
    if (ids.isEmpty) return const _Purged();
    final files = await _takeAttachments(EntityType.inbox, ids);
    await _dropHistory(EntityType.inbox, ids);
    await (_db.delete(_db.inboxItems)..where((i) => i.id.isIn(ids))).go();
    return _Purged(files: files);
  }

  Future<_Purged> _purgeFinance(List<String> ids) async {
    if (ids.isEmpty) return const _Purged();
    final files = await _takeAttachments(EntityType.finance, ids);
    await _dropHistory(EntityType.finance, ids);
    await (_db.delete(
      _db.moneyTransactions,
    )..where((t) => t.id.isIn(ids))).go();
    return _Purged(files: files);
  }
}

/// The Archive's items as subqueries (`SELECT id FROM …`), all of them or
/// only [env]'s, as the Archive page shows them: deleted, and for reminders
/// only those not belonging to an event (those come and go with it). The
/// view is written into the SQL: it's one of a fixed set of names, never
/// typed text.
class _Sets {
  _Sets(LifeEnvironment? env)
    : _env = env == null ? '' : " AND environment = '${env.name}'",
      _orNone = env == null
          ? ''
          : " AND (environment = '${env.name}' OR environment IS NULL)";

  final String _env;

  /// [_env] for Inbox items: one with no side belongs to both views.
  final String _orNone;

  /// In a side view, which of its tasks' reminders stay (unlinked)
  /// rather than go with them: those from the other side that are in the
  /// Archive themselves. Null in All (they all go).
  String? get keptReminder => _env.isEmpty
      ? null
      : '${_env.replaceFirst(' AND ', '').replaceFirst(' = ', ' <> ')} '
            'AND deleted_at IS NOT NULL';

  /// ` AND environment = '…'` in a side view, else nothing.
  String get side => _env;

  String _of(String table, [String more = '']) =>
      'SELECT id FROM $table WHERE deleted_at IS NOT NULL$more$_env';

  String get tasks => _of('tasks');
  String get projects => _of('projects');
  String get events => _of('events');
  String get reminders => _of('reminders', ' AND event_id IS NULL');
  String get notes => _of('notes');
  String get habits => _of('habits');

  /// Deleted Inbox items that weren't processed (a processed one isn't a
  /// deleted item), that side's and those with no side.
  String get inbox =>
      'SELECT id FROM inbox_items WHERE deleted_at IS NOT NULL '
      'AND processed_at IS NULL$_orNone';

  /// Deleted Finance entries (incomes and expenses), that side's.
  String get finance => _of('money_transactions');
}

/// What a purge's transaction took: attachment records whose files are
/// still to be removed, and how many queued notifications went.
class _Purged {
  const _Purged({this.files = const [], this.queued = 0, this.changed = false});

  final List<Attachment> files;
  final int queued;

  /// Nothing was done: what goes with it isn't what was shown.
  final bool changed;

  _Purged operator +(_Purged o) =>
      _Purged(files: [...files, ...o.files], queued: queued + o.queued);
}
