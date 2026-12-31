import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'activity_repository.dart';
import 'task_repository.dart' show MovedAlong;

/// Aggregated numbers for a project card / dashboard.
class ProjectProgress {
  const ProjectProgress({
    required this.total,
    required this.completed,
    required this.overdue,
  });
  final int total;
  final int completed;
  final int overdue;

  int get remaining => total - completed;
  double get ratio => total == 0 ? 0 : completed / total;
  static const empty = ProjectProgress(total: 0, completed: 0, overdue: 0);
}

class ProjectRepository {
  ProjectRepository(this._db, this._activity);

  /// Changes to a project's notes this soon after the last one (with
  /// nothing else in between) share its history entry.
  static const notesSitting = Duration(minutes: 10);
  final AppDatabase _db;
  final ActivityRepository _activity;

  $ProjectsTable get _p => _db.projects;

  Stream<List<Project>> watchAll({
    LifeEnvironment? environment,
    bool includeArchived = false,
  }) {
    final s = _db.select(_p)..where((p) => p.deletedAt.isNull());
    if (environment != null) {
      s.where((p) => p.environment.equalsValue(environment));
    }
    if (!includeArchived) {
      s.where((p) => p.status.equalsValue(ProjectStatus.archived).not());
    }
    s.orderBy([
      (p) => OrderingTerm.asc(p.sortOrder),
      (p) => OrderingTerm.asc(p.name),
    ]);
    return s.watch();
  }

  Stream<Project?> watchProject(String id) =>
      (_db.select(_p)..where((p) => p.id.equals(id))).watchSingleOrNull();

  Future<Project?> getProject(String id) =>
      (_db.select(_p)..where((p) => p.id.equals(id))).getSingleOrNull();

  /// projectId → progress, from its live tasks (not deleted, not archived).
  /// Overdue as the task list has it at [now]: a task with a time once that
  /// time has passed, a date-only task once its day is over.
  Stream<Map<String, ProjectProgress>> watchProgress({DateTime? now}) {
    final t = _db.tasks;
    // Stored times are whole seconds: compare with [now] rounded up, so a
    // task due at 9:00:00 is late at 9:00:00.003, as in the task list.
    final exact = now ?? DateTime.now();
    final at = exact.millisecond == 0 && exact.microsecond == 0
        ? exact
        : exact
              .subtract(
                Duration(
                  milliseconds: exact.millisecond,
                  microseconds: exact.microsecond,
                ),
              )
              .add(const Duration(seconds: 1));
    final today = DateTime(at.year, at.month, at.day);
    final total = t.id.count();
    final completed = t.status
        .equalsValue(TaskStatus.completed)
        .cast<int>()
        .sum();
    final late =
        (t.hasDueTime & t.dueAt.isSmallerThanValue(at)) |
        (t.hasDueTime.not() & t.dueAt.isSmallerThanValue(today));
    final overdue =
        (late &
                t.status.isIn([
                  TaskStatus.completed.name,
                  TaskStatus.archived.name,
                ]).not())
            .cast<int>()
            .sum();
    final q = _db.selectOnly(t)
      ..addColumns([t.projectId, total, completed, overdue])
      ..where(
        t.projectId.isNotNull() &
            t.deletedAt.isNull() &
            t.status.equalsValue(TaskStatus.archived).not(),
      )
      ..groupBy([t.projectId]);
    return q.watch().map(
      (rows) => {
        for (final r in rows)
          r.read(t.projectId)!: ProjectProgress(
            total: r.read(total) ?? 0,
            completed: r.read(completed) ?? 0,
            overdue: r.read(overdue) ?? 0,
          ),
      },
    );
  }

  Future<String> create({
    required String name,
    required LifeEnvironment environment,
    String description = '',
    ProjectStatus status = ProjectStatus.active,
    Priority priority = Priority.none,
    int? color,
    DateTime? startDate,
    DateTime? deadline,
  }) async {
    final id = newId();
    // The project and its "created" entry are saved together.
    await _db.transaction(() async {
      await _db
          .into(_p)
          .insert(
            ProjectsCompanion.insert(
              id: Value(id),
              name: name.trim(),
              environment: environment,
              description: Value(description),
              status: Value(status),
              priority: Value(priority),
              color: color == null ? const Value.absent() : Value(color),
              startDate: Value(startDate),
              deadline: Value(deadline),
            ),
          );
      await _activity.log(
        EntityType.project,
        id,
        'created',
        details: name,
        projectId: id,
      );
    });
    return id;
  }

  /// A change and its history entry are saved together (one transaction).
  Future<void> update(
    String id,
    ProjectsCompanion changes, {
    String? activity,
  }) => _db.transaction(() async {
    await (_db.update(_p)..where((p) => p.id.equals(id))).write(
      changes.copyWith(updatedAt: Value(DateTime.now())),
    );
    if (activity != null) {
      await _activity.log(EntityType.project, id, activity, projectId: id);
    }
  });

  /// Changes what the editor edits. False (and nothing written) when the
  /// project is gone. Its side (Work/Personal) isn't changed here: that
  /// moves its tasks and notes ([moveToEnvironment]).
  ///
  /// Only what differs is written and logged: saving it unchanged does
  /// nothing, and a date on the same day keeps the stored instant (one
  /// stored with a time, or in another time zone, isn't rewritten by an
  /// unrelated edit).
  Future<bool> edit(
    String id, {
    required String name,
    required String description,
    required ProjectStatus status,
    required Priority priority,
    required int color,
    required DateTime? startDate,
    required DateTime? deadline,
  }) => _db.transaction(() async {
    final now = await getProject(id);
    if (now == null || now.deletedAt != null) return false;
    DateTime? day(DateTime? stored, DateTime? wanted) {
      if (stored == null || wanted == null) return wanted;
      final a = stored.toLocal(), b = wanted.toLocal();
      final same = a.year == b.year && a.month == b.month && a.day == b.day;
      return same ? stored : wanted;
    }

    final start = day(now.startDate, startDate);
    final end = day(now.deadline, deadline);
    final title = name.trim();
    final fields =
        now.name != title ||
        now.description != description ||
        now.priority != priority ||
        now.color != color ||
        now.startDate != start ||
        now.deadline != end;
    final moved = now.status != status;
    if (!fields && !moved) return true;
    await update(
      id,
      ProjectsCompanion(
        name: Value(title),
        description: Value(description),
        status: Value(status),
        priority: Value(priority),
        color: Value(color),
        startDate: Value(start),
        deadline: Value(end),
      ),
      activity: fields ? 'edited' : null,
    );
    if (moved) {
      await _activity.log(
        EntityType.project,
        id,
        'status → ${status.label}',
        projectId: id,
      );
    }
    return true;
  });

  Future<void> setStatus(String id, ProjectStatus status) => update(
    id,
    ProjectsCompanion(status: Value(status)),
    activity: 'status → ${status.label}',
  );

  /// Moves a project (and all its tasks, their reminders, and its notes and
  /// calendar events) to the other environment.
  /// A note is on its task's side: a note of the project whose task is not
  /// one of the project's stays with that task and leaves the project, and
  /// a note of one of its tasks comes along and leaves any other project.
  /// Calendar events follow the same rule ([_moveEvents]).
  /// Each project a note or event leaves says so in its history.
  /// Blocked-by links between its tasks and tasks that stay on the old side
  /// are dropped, as when a task moves on its own.
  /// Returns the events and notes that came along (one that stays with its
  /// task isn't among them) and the blocked-by links removed, for the
  /// message.
  Future<MovedAlong> moveToEnvironment(
    String id,
    LifeEnvironment env,
  ) => _db.transaction(() async {
    await update(
      id,
      ProjectsCompanion(environment: Value(env)),
      activity: 'moved to ${env.label}',
    );
    final now = DateTime.now();
    await (_db.update(_db.tasks)..where((t) => t.projectId.equals(id))).write(
      TasksCompanion(environment: Value(env), updatedAt: Value(now)),
    );
    final tasksOfProject = _db.selectOnly(_db.tasks)
      ..addColumns([_db.tasks.id])
      ..where(_db.tasks.projectId.equals(id));
    // Blocked-by links only ever join tasks of one environment (same rule
    // as TaskRepository.moveToEnvironment): drop links (either way) to
    // tasks that stay on the other side. Links between its own tasks stay.
    final otherSide = _db.selectOnly(_db.tasks)
      ..addColumns([_db.tasks.id])
      ..where(_db.tasks.environment.equalsValue(env).not());
    final links =
        await (_db.delete(_db.taskDependencies)..where(
              (d) =>
                  (d.taskId.isInQuery(tasksOfProject) &
                      d.dependsOnId.isInQuery(otherSide)) |
                  (d.dependsOnId.isInQuery(tasksOfProject) &
                      d.taskId.isInQuery(otherSide)),
            ))
            .go();
    // Its tasks' reminders go with them, dismissed and archived ones too
    // (a reminder is on its task's side; the queue depends only on times).
    await (_db.update(_db.reminders)
          ..where((r) => r.taskId.isInQuery(tasksOfProject)))
        .write(RemindersCompanion(environment: Value(env)));
    final events = await _moveEvents(id, env, tasksOfProject);
    // A note of the project linked to a task elsewhere stays with its task.
    final staying =
        await (_db.select(_db.notes)..where(
              (n) =>
                  n.projectId.equals(id) &
                  n.taskId.isNotNull() &
                  n.taskId.isNotInQuery(tasksOfProject),
            ))
            .get();
    // A note of one of its tasks that was in another project comes along.
    final leavingOther =
        await (_db.select(_db.notes)..where(
              (n) =>
                  n.taskId.isInQuery(tasksOfProject) &
                  n.projectId.isNotNull() &
                  n.projectId.equals(id).not(),
            ))
            .get();
    if (staying.isNotEmpty) {
      await (_db.update(_db.notes)
            ..where((n) => n.id.isIn(staying.map((s) => s.id))))
          .write(const NotesCompanion(projectId: Value(null)));
    }
    await (_db.update(_db.notes)..where((n) => n.projectId.equals(id))).write(
      // (not an edit of the note: it keeps its place and "edited" time)
      NotesCompanion(environment: Value(env)),
    );
    // The notes of its tasks go too (a note is on its task's side); one
    // that was in another project leaves that project behind.
    await (_db.update(_db.notes)..where(
          (n) =>
              n.taskId.isInQuery(tasksOfProject) &
              (n.projectId.isNull() | n.projectId.equals(id).not()),
        ))
        .write(
          NotesCompanion(environment: Value(env), projectId: const Value(null)),
        );
    for (final n in [...staying, ...leavingOther]) {
      await _activity.log(
        EntityType.note,
        n.id,
        'unlinked',
        details: n.title,
        projectId: n.projectId,
      );
    }
    await (_db.delete(
      _db.projectTags,
    )..where((pt) => pt.projectId.equals(id))).go();
    // Environments never share tags or categories (same rule as
    // TaskRepository.moveToEnvironment): drop the old environment's ones.
    final foreignTags = _db.selectOnly(_db.tags)
      ..addColumns([_db.tags.id])
      ..where(_db.tags.environment.equalsValue(env).not());
    final projectTasks = _db.selectOnly(_db.tasks)
      ..addColumns([_db.tasks.id])
      ..where(_db.tasks.projectId.equals(id));
    final projectNotes = _db.selectOnly(_db.notes)
      ..addColumns([_db.notes.id])
      ..where(
        _db.notes.projectId.equals(id) |
            _db.notes.taskId.isInQuery(projectTasks),
      );
    await (_db.delete(_db.taskTags)..where(
          (tt) =>
              tt.taskId.isInQuery(projectTasks) &
              tt.tagId.isInQuery(foreignTags),
        ))
        .go();
    await (_db.delete(_db.noteTags)..where(
          (nt) =>
              nt.noteId.isInQuery(projectNotes) &
              nt.tagId.isInQuery(foreignTags),
        ))
        .go();
    await (_db.update(_db.tasks)..where((t) => t.projectId.equals(id))).write(
      const TasksCompanion(category: Value(null)),
    );
    final notesAlong =
        await (_db.select(_db.notes)..where(
              (n) =>
                  (n.projectId.equals(id) |
                      n.taskId.isInQuery(tasksOfProject)) &
                  n.deletedAt.isNull(),
            ))
            .get();
    return (
      events: events.along,
      notes: notesAlong.length,
      leftProject:
          events.leftProject +
          leavingOther.where((n) => n.deletedAt == null).length,
      links: links,
    );
  });

  /// Part of [moveToEnvironment], inside its transaction: the calendar
  /// events of project [id] and of its tasks go to [env] with
  /// their reminders, deleted ones too. An event is on its task's side: one
  /// of the project for a task elsewhere stays with that task and leaves
  /// the project, and one of its tasks filed under another project comes
  /// along and leaves that project. Not an edit of the event. Returns how
  /// many that aren't deleted came along, and how many of those left
  /// another project.
  Future<({int along, int leftProject})> _moveEvents(
    String id,
    LifeEnvironment env,
    BaseSelectStatement<TypedResult> tasksOfProject,
  ) async {
    final staying =
        await (_db.select(_db.events)..where(
              (e) =>
                  e.projectId.equals(id) &
                  e.taskId.isNotNull() &
                  e.taskId.isNotInQuery(tasksOfProject),
            ))
            .get();
    final leavingOther =
        await (_db.select(_db.events)..where(
              (e) =>
                  e.taskId.isInQuery(tasksOfProject) &
                  e.projectId.isNotNull() &
                  e.projectId.equals(id).not(),
            ))
            .get();
    if (staying.isNotEmpty) {
      await (_db.update(_db.events)
            ..where((e) => e.id.isIn(staying.map((s) => s.id))))
          .write(const EventsCompanion(projectId: Value(null)));
    }
    await (_db.update(_db.events)..where((e) => e.projectId.equals(id))).write(
      EventsCompanion(environment: Value(env)),
    );
    await (_db.update(_db.events)..where(
          (e) =>
              e.taskId.isInQuery(tasksOfProject) &
              (e.projectId.isNull() | e.projectId.equals(id).not()),
        ))
        .write(
          EventsCompanion(
            environment: Value(env),
            projectId: const Value(null),
          ),
        );
    // Their reminders follow (the queue depends only on times).
    await (_db.update(_db.reminders)..where(
          (r) => r.eventId.isInQuery(
            _db.selectOnly(_db.events)
              ..addColumns([_db.events.id])
              ..where(
                _db.events.projectId.equals(id) |
                    _db.events.taskId.isInQuery(tasksOfProject),
              ),
          ),
        ))
        .write(RemindersCompanion(environment: Value(env)));
    for (final e in [...staying, ...leavingOther]) {
      await _activity.log(
        EntityType.event,
        e.id,
        'unlinked',
        details: e.title,
        projectId: e.projectId,
      );
    }
    final along =
        await (_db.select(_db.events)..where(
              (e) =>
                  (e.projectId.equals(id) |
                      e.taskId.isInQuery(tasksOfProject)) &
                  e.deletedAt.isNull(),
            ))
            .get();
    return (
      along: along.length,
      leftProject: leavingOther.where((e) => e.deletedAt == null).length,
    );
  }

  Future<void> softDelete(String id) => _db.transaction(() async {
    final now = DateTime.now();
    await (_db.update(_p)..where((p) => p.id.equals(id))).write(
      ProjectsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await _activity.log(EntityType.project, id, 'deleted', projectId: id);
  });

  /// Undeletes project [id] (Undo, or from the Archive). False when it
  /// isn't deleted (already back, or deleted for good).
  Future<bool> restore(String id) => _db.transaction(() async {
    final p = await getProject(id);
    if (p == null || p.deletedAt == null) return false;
    await (_db.update(_p)..where((p) => p.id.equals(id))).write(
      ProjectsCompanion(
        deletedAt: const Value(null),
        updatedAt: Value(DateTime.now()),
      ),
    );
    await _activity.log(EntityType.project, id, 'restored', projectId: id);
    return true;
  });

  /// Deleted projects, the most recently deleted first.
  Stream<List<Project>> watchDeleted() =>
      (_db.select(_p)
            ..where((p) => p.deletedAt.isNotNull())
            ..orderBy([(p) => OrderingTerm.desc(p.deletedAt)]))
          .watch();

  // ----------------------------------------------------------- milestones

  Stream<List<Milestone>> watchMilestones(String projectId) =>
      (_db.select(_db.milestones)
            ..where((m) => m.projectId.equals(projectId))
            ..orderBy([
              (m) =>
                  OrderingTerm(expression: m.dueDate, nulls: NullsOrder.last),
              (m) => OrderingTerm.asc(m.sortOrder),
            ]))
          .watch();

  /// Incomplete milestones across projects, soonest first.
  Stream<List<Milestone>> watchUpcomingMilestones({int limit = 20}) =>
      (_db.select(_db.milestones)
            ..where((m) => m.completedAt.isNull() & m.dueDate.isNotNull())
            ..orderBy([(m) => OrderingTerm.asc(m.dueDate)])
            ..limit(limit))
          .watch();

  Future<Milestone?> getMilestone(String id) => (_db.select(
    _db.milestones,
  )..where((m) => m.id.equals(id))).getSingleOrNull();

  /// Adds a milestone (saved with its history entry). Returns its id.
  Future<String> addMilestone(
    String projectId,
    String title, {
    DateTime? dueDate,
  }) async {
    final id = newId();
    await _db.transaction(() async {
      await _db
          .into(_db.milestones)
          .insert(
            MilestonesCompanion.insert(
              id: Value(id),
              projectId: projectId,
              title: title.trim(),
              dueDate: Value(dueDate),
            ),
          );
      await _activity.log(
        EntityType.project,
        projectId,
        'milestone added',
        details: title.trim(),
        projectId: projectId,
      );
    });
    return id;
  }

  Future<void> updateMilestone(String id, MilestonesCompanion changes) =>
      (_db.update(_db.milestones)..where((m) => m.id.equals(id))).write(
        changes.copyWith(updatedAt: Value(DateTime.now())),
      );

  /// Changes a milestone's title and date. False (nothing written) when
  /// it's gone, or its project is deleted. A date on the same day keeps
  /// the stored instant.
  Future<bool> editMilestone(
    String id, {
    required String title,
    required DateTime? dueDate,
  }) => _db.transaction(() async {
    final now = await getMilestone(id);
    if (now == null || !await _live(now.projectId)) return false;
    final stored = now.dueDate?.toLocal();
    final wanted = dueDate?.toLocal();
    final sameDay =
        stored != null &&
        wanted != null &&
        stored.year == wanted.year &&
        stored.month == wanted.month &&
        stored.day == wanted.day;
    final due = sameDay ? now.dueDate : dueDate;
    final name = title.trim();
    if (now.title == name && now.dueDate == due) return true;
    await updateMilestone(
      id,
      MilestonesCompanion(title: Value(name), dueDate: Value(due)),
    );
    await _milestoneLog(now.projectId, 'milestone edited', name);
    return true;
  });

  /// Whether project [id] is there and not deleted.
  Future<bool> _live(String id) async {
    final p = await getProject(id);
    return p != null && p.deletedAt == null;
  }

  Future<void> _milestoneLog(String projectId, String action, String title) =>
      _activity.log(
        EntityType.project,
        projectId,
        action,
        details: title,
        projectId: projectId,
      );

  /// Marks milestone [id] reached at [completedAt] (now, usually; an Undo
  /// puts back the time it had), or to reach again with null. Reads it
  /// afresh: false (nothing written or logged) when it's gone; nothing
  /// logged when it's already so.
  Future<bool> setMilestoneReached(String id, DateTime? completedAt) =>
      _db.transaction(() async {
        final now = await getMilestone(id);
        if (now == null) return false;
        if ((now.completedAt == null) == (completedAt == null)) return true;
        await updateMilestone(
          id,
          MilestonesCompanion(completedAt: Value(completedAt)),
        );
        await _milestoneLog(
          now.projectId,
          completedAt != null ? 'milestone reached' : 'milestone reopened',
          now.title,
        );
        return true;
      });

  /// Removes milestone [id]. Returns it as it was (for an Undo), or null
  /// (nothing logged) when it was already gone.
  Future<Milestone?> deleteMilestone(String id) => _db.transaction(() async {
    final now = await getMilestone(id);
    if (now == null) return null;
    await (_db.delete(_db.milestones)..where((x) => x.id.equals(id))).go();
    await _milestoneLog(now.projectId, 'milestone removed', now.title);
    return now;
  });

  /// Puts back a milestone removed with [deleteMilestone], as it was.
  /// False (nothing written or logged) when its project is gone or
  /// deleted; true when it's back (also when it already was).
  Future<bool> restoreMilestone(Milestone m) => _db.transaction(() async {
    if (!await _live(m.projectId)) return false;
    if (await getMilestone(m.id) != null) return true;
    await _db.into(_db.milestones).insert(m.toCompanion(false));
    await _milestoneLog(m.projectId, 'milestone restored', m.title);
    return true;
  });

  // ----------------------------------------------------------------- tags

  /// A project's tags, by name.
  Stream<List<Tag>> watchProjectTags(String projectId) {
    final q =
        _db.select(_db.tags).join([
            innerJoin(
              _db.projectTags,
              _db.projectTags.tagId.equalsExp(_db.tags.id),
            ),
          ])
          ..where(_db.projectTags.projectId.equals(projectId))
          ..orderBy([OrderingTerm.asc(_db.tags.name.lower())]);
    return q.watch().map(
      (rows) => rows.map((r) => r.readTable(_db.tags)).toList(),
    );
  }

  /// Tags project [id] with [name] (the tag of that name on the project's
  /// side, made if there isn't one). False (nothing written) when the
  /// project is gone or deleted; true also when it already had the tag.
  Future<bool> addTag(String id, String name) => _db.transaction(() async {
    final p = await getProject(id);
    if (p == null || p.deletedAt != null) return false;
    final clean = name.trim().replaceFirst(RegExp('^#'), '');
    if (clean.isEmpty) throw ArgumentError('Tag name cannot be empty.');
    // Matched here, not in SQL: SQLite lower-cases ASCII only, so "École"
    // would never match "école".
    final wanted = clean.toLowerCase();
    final sameSide = await (_db.select(
      _db.tags,
    )..where((t) => t.environment.equalsValue(p.environment))).get();
    final existing = sameSide
        .where((t) => t.name.toLowerCase() == wanted)
        .firstOrNull;
    final tag =
        existing ??
        await _db
            .into(_db.tags)
            .insertReturning(
              TagsCompanion.insert(name: clean, environment: p.environment),
            );
    await _db
        .into(_db.projectTags)
        .insert(
          ProjectTagsCompanion.insert(projectId: id, tagId: tag.id),
          mode: InsertMode.insertOrIgnore,
        );
    return true;
  });

  /// Takes tag [tagId] off project [projectId] (the tag itself stays).
  Future<void> removeTag(String projectId, String tagId) => (_db.delete(
    _db.projectTags,
  )..where((t) => t.projectId.equals(projectId) & t.tagId.equals(tagId))).go();

  /// Saves the project's notes. False (nothing written) when it's gone or
  /// deleted; unchanged notes write and log nothing.
  Future<bool> setNotes(String id, String notes) => _db.transaction(() async {
    final p = await getProject(id);
    if (p == null || p.deletedAt != null) return false;
    if (p.notes == notes) return true;
    // Notes save as they're typed: one history line per sitting, not one
    // per pause.
    final last =
        await (_db.select(_db.activityLogs)
              ..where((a) => a.projectId.equals(id))
              ..orderBy([
                (a) => OrderingTerm.desc(a.createdAt),
                (a) => OrderingTerm.desc(a.rowId),
              ])
              ..limit(1))
            .getSingleOrNull();
    final sameSitting =
        last != null &&
        last.action == 'notes edited' &&
        DateTime.now().difference(last.createdAt) < notesSitting;
    await update(
      id,
      ProjectsCompanion(notes: Value(notes)),
      activity: sameSitting ? null : 'notes edited',
    );
    return true;
  });

  Future<void> setTags(String projectId, Iterable<String> tagIds) =>
      _db.transaction(() async {
        await (_db.delete(
          _db.projectTags,
        )..where((t) => t.projectId.equals(projectId))).go();
        for (final tagId in tagIds) {
          await _db
              .into(_db.projectTags)
              .insert(
                ProjectTagsCompanion.insert(projectId: projectId, tagId: tagId),
                mode: InsertMode.insertOrIgnore,
              );
        }
      });
}
