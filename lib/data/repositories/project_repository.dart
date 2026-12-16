import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'activity_repository.dart';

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

  /// Moves a project (and all its tasks and notes) to the other environment.
  Future<void> moveToEnvironment(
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
    await (_db.update(_db.notes)..where((n) => n.projectId.equals(id))).write(
      NotesCompanion(environment: Value(env), updatedAt: Value(now)),
    );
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
      ..where(_db.notes.projectId.equals(id));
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
  });

  Future<void> softDelete(String id) => _db.transaction(() async {
    final now = DateTime.now();
    await (_db.update(_p)..where((p) => p.id.equals(id))).write(
      ProjectsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await _activity.log(EntityType.project, id, 'deleted', projectId: id);
  });

  Future<void> restore(String id) => _db.transaction(() async {
    await (_db.update(_p)..where((p) => p.id.equals(id))).write(
      ProjectsCompanion(
        deletedAt: const Value(null),
        updatedAt: Value(DateTime.now()),
      ),
    );
    await _activity.log(EntityType.project, id, 'restored', projectId: id);
  });

  Future<void> purge(String id) =>
      (_db.delete(_p)..where((p) => p.id.equals(id))).go();

  Stream<List<Project>> watchDeleted() =>
      (_db.select(_p)..where((p) => p.deletedAt.isNotNull())).watch();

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
  /// it's gone. A date on the same day keeps the stored instant.
  Future<bool> editMilestone(
    String id, {
    required String title,
    required DateTime? dueDate,
  }) => _db.transaction(() async {
    final now = await getMilestone(id);
    if (now == null) return false;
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
    await _activity.log(
      EntityType.project,
      now.projectId,
      'milestone edited',
      details: name,
      projectId: now.projectId,
    );
    return true;
  });

  /// Marks [m] reached (or not), with its history entry.
  Future<void> setMilestoneReached(Milestone m, {required bool reached}) =>
      _db.transaction(() async {
        await updateMilestone(
          m.id,
          MilestonesCompanion(
            completedAt: Value(reached ? DateTime.now() : null),
          ),
        );
        await _activity.log(
          EntityType.project,
          m.projectId,
          reached ? 'milestone reached' : 'milestone reopened',
          details: m.title,
          projectId: m.projectId,
        );
      });

  Future<void> toggleMilestone(Milestone m) =>
      setMilestoneReached(m, reached: m.completedAt == null);

  /// Removes [m], with its history entry.
  Future<void> deleteMilestone(Milestone m) => _db.transaction(() async {
    await (_db.delete(_db.milestones)..where((x) => x.id.equals(m.id))).go();
    await _activity.log(
      EntityType.project,
      m.projectId,
      'milestone removed',
      details: m.title,
      projectId: m.projectId,
    );
  });

  /// Puts back a milestone removed with [deleteMilestone], as it was.
  Future<void> restoreMilestone(Milestone m) => _db.transaction(() async {
    await _db
        .into(_db.milestones)
        .insert(m.toCompanion(false), mode: InsertMode.insertOrIgnore);
    await _activity.log(
      EntityType.project,
      m.projectId,
      'milestone restored',
      details: m.title,
      projectId: m.projectId,
    );
  });

  // ----------------------------------------------------------------- tags

  Stream<List<Tag>> watchProjectTags(String projectId) {
    final q = _db.select(_db.tags).join([
      innerJoin(_db.projectTags, _db.projectTags.tagId.equalsExp(_db.tags.id)),
    ])..where(_db.projectTags.projectId.equals(projectId));
    return q.watch().map(
      (rows) => rows.map((r) => r.readTable(_db.tags)).toList(),
    );
  }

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
