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
    EntityType.habit => throw UnsupportedError(
      'Habits are not in the Archive yet.',
    ),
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
        EntityType.habit => throw UnsupportedError(
          'Habits are not in the Archive yet.',
        ),
      };
    });
    if (done == null) return null;
    if (done.changed) return const PurgeOutcome.changed();
    if (done.queued > 0) _reminders?.queueChanged();
    return PurgeOutcome(leftFiles: await _attachments.removeFiles(done.files));
  }

  // ------------------------------------------------------------- reading

  Future<bool> _inArchive(EntityType type, String id) async {
    final row = await _db
        .customSelect(
          'SELECT deleted_at FROM ${_table(type)} WHERE id = ?'
          '${type == EntityType.reminder ? ' AND event_id IS NULL' : ''}',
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
