import 'package:drift/drift.dart';

import '../../core/utils/dates.dart';
import '../../domain/models/recurrence_rule.dart';
import '../../domain/services/category_suggester.dart';
import '../../domain/services/day_arithmetic.dart';
import '../db/app_database.dart';
import 'activity_repository.dart';
import 'attachment_repository.dart';
import 'task_reminder_sync.dart';

enum TaskSort {
  manual('Manual'),
  deadline('Deadline'),
  priority('Priority'),
  created('Newest');

  const TaskSort(this.label);
  final String label;
}

/// One finished task as Analytics counts it (see
/// [TaskRepository.watchCompletedBetween]).
typedef CompletedTask = ({
  DateTime completedAt,
  LifeEnvironment environment,
  String? projectId,
  int? estimatedMinutes,
  int? actualMinutes,
});

/// The open tasks nobody has changed for a while (see
/// [TaskRepository.watchNeglected]): the oldest [tasks], at most the
/// limit, and the [ids] of all of them, listed or not.
typedef NeglectedTasks = ({List<Task> tasks, List<String> ids});

/// What a move to the other side took along (see
/// [TaskRepository.moveToEnvironment]): the linked calendar [events] and
/// [notes] that aren't deleted, how many of those left a project that
/// stayed on the old side ([leftProject]), and how many blocked-by links
/// to tasks on the old side were removed ([links]).
typedef MovedAlong = ({int events, int notes, int leftProject, int links});

/// Declarative task filter used by every task view.
class TaskQuery {
  const TaskQuery({
    this.environment,
    this.statuses,
    this.projectId,
    this.priorities,
    this.search,
    this.dueFrom,
    this.dueBefore,
    this.tagId,
    this.category,
    this.includeArchived = false,
    this.sort = TaskSort.manual,
    this.limit,
  });

  final LifeEnvironment? environment;
  final Set<TaskStatus>? statuses;
  final String? projectId;
  final Set<Priority>? priorities;
  final String? search;
  final DateTime? dueFrom;
  final DateTime? dueBefore;
  final String? tagId;
  final String? category;
  final bool includeArchived;
  final TaskSort sort;
  final int? limit;

  TaskQuery copyWith({
    LifeEnvironment? Function()? environment,
    Set<TaskStatus>? Function()? statuses,
    String? Function()? projectId,
    Set<Priority>? Function()? priorities,
    String? Function()? search,
    DateTime? Function()? dueFrom,
    DateTime? Function()? dueBefore,
    String? Function()? tagId,
    String? Function()? category,
    bool? includeArchived,
    TaskSort? sort,
  }) => TaskQuery(
    environment: environment != null ? environment() : this.environment,
    statuses: statuses != null ? statuses() : this.statuses,
    projectId: projectId != null ? projectId() : this.projectId,
    priorities: priorities != null ? priorities() : this.priorities,
    search: search != null ? search() : this.search,
    dueFrom: dueFrom != null ? dueFrom() : this.dueFrom,
    dueBefore: dueBefore != null ? dueBefore() : this.dueBefore,
    tagId: tagId != null ? tagId() : this.tagId,
    category: category != null ? category() : this.category,
    includeArchived: includeArchived ?? this.includeArchived,
    sort: sort ?? this.sort,
    limit: limit,
  );

  @override
  bool operator ==(Object other) =>
      other is TaskQuery &&
      other.environment == environment &&
      _setEq(other.statuses, statuses) &&
      other.projectId == projectId &&
      _setEq(other.priorities, priorities) &&
      other.search == search &&
      other.dueFrom == dueFrom &&
      other.dueBefore == dueBefore &&
      other.tagId == tagId &&
      other.category == category &&
      other.includeArchived == includeArchived &&
      other.sort == sort &&
      other.limit == limit;

  @override
  int get hashCode => Object.hash(
    environment,
    statuses == null ? null : Object.hashAllUnordered(statuses!),
    projectId,
    priorities == null ? null : Object.hashAllUnordered(priorities!),
    search,
    dueFrom,
    dueBefore,
    tagId,
    category,
    includeArchived,
    sort,
    limit,
  );

  static bool _setEq<T>(Set<T>? a, Set<T>? b) =>
      (a == null && b == null) ||
      (a != null && b != null && a.length == b.length && a.containsAll(b));
}

/// A task with everything the detail panel needs.
class TaskDetail {
  const TaskDetail({
    required this.task,
    required this.subtasks,
    required this.tags,
    required this.dependsOn,
    required this.project,
  });
  final Task task;
  final List<Subtask> subtasks;
  final List<Tag> tags;
  final List<Task> dependsOn;
  final Project? project;
}

class TaskRepository {
  TaskRepository(
    this._db,
    this._activity, {
    TaskReminderSync? reminders,
    AttachmentRepository? attachments,
  }) : _reminderSync = reminders,
       _attachments = attachments;
  final AppDatabase _db;
  final ActivityRepository _activity;

  /// Moves task reminders along with the task (optional: tests of task logic
  /// alone don't need it).
  final TaskReminderSync? _reminderSync;

  /// Deletes attached files along with tasks deleted for good.
  final AttachmentRepository? _attachments;

  $TasksTable get _t => _db.tasks;

  // ------------------------------------------------------------- queries

  Stream<List<Task>> watch(TaskQuery q) => _select(q).watch();
  Future<List<Task>> fetch(TaskQuery q) => _select(q).get();

  SimpleSelectStatement<$TasksTable, Task> _select(TaskQuery q) {
    final s = _db.select(_t)..where((t) => t.deletedAt.isNull());
    if (!q.includeArchived) {
      s.where((t) => t.status.equalsValue(TaskStatus.archived).not());
    }
    if (q.environment != null) {
      s.where((t) => t.environment.equalsValue(q.environment!));
    }
    if (q.statuses != null && q.statuses!.isNotEmpty) {
      s.where((t) => t.status.isIn(q.statuses!.map((e) => e.name)));
    }
    if (q.projectId != null) s.where((t) => t.projectId.equals(q.projectId!));
    if (q.priorities != null && q.priorities!.isNotEmpty) {
      s.where((t) => t.priority.isIn(q.priorities!.map((e) => e.name)));
    }
    if (q.category != null) s.where((t) => t.category.equals(q.category!));
    if (q.dueFrom != null) {
      s.where((t) => t.dueAt.isBiggerOrEqualValue(q.dueFrom!));
    }
    if (q.dueBefore != null) {
      s.where((t) => t.dueAt.isSmallerThanValue(q.dueBefore!));
    }
    final search = q.search?.trim();
    if (search != null && search.isNotEmpty) {
      // %, _ and \ in the search are literal characters, not wildcards.
      final escaped = search
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      final like = '%$escaped%';
      s.where(
        (t) =>
            t.title.like(like, escapeChar: r'\') |
            t.description.like(like, escapeChar: r'\') |
            t.notes.like(like, escapeChar: r'\'),
      );
    }
    if (q.tagId != null) {
      s.where(
        (t) => existsQuery(
          _db.select(_db.taskTags)..where(
            (tt) => tt.taskId.equalsExp(t.id) & tt.tagId.equals(q.tagId!),
          ),
        ),
      );
    }
    s.orderBy(switch (q.sort) {
      TaskSort.manual => [
        (t) => OrderingTerm.asc(t.sortOrder),
        (t) => OrderingTerm.desc(t.createdAt),
      ],
      TaskSort.deadline => [
        (t) => OrderingTerm(expression: t.dueAt, nulls: NullsOrder.last),
        (t) => OrderingTerm.asc(t.sortOrder),
      ],
      TaskSort.priority => [
        (t) => OrderingTerm.desc(_priorityWeight(t)),
        (t) => OrderingTerm(expression: t.dueAt, nulls: NullsOrder.last),
      ],
      TaskSort.created => [(t) => OrderingTerm.desc(t.createdAt)],
    });
    if (q.limit != null) s.limit(q.limit!);
    return s;
  }

  static Expression<int> _priorityWeight($TasksTable t) => CaseWhenExpression(
    cases: [
      for (final p in Priority.values)
        CaseWhen(t.priority.equalsValue(p), then: Constant(p.weight)),
    ],
    orElse: const Constant(0),
  );

  Stream<Task?> watchTask(String id) =>
      (_db.select(_t)..where((t) => t.id.equals(id))).watchSingleOrNull();

  Future<Task?> getTask(String id) =>
      (_db.select(_t)..where((t) => t.id.equals(id))).getSingleOrNull();

  Stream<List<Subtask>> watchSubtasks(String taskId) =>
      (_db.select(_db.subtasks)
            ..where((s) => s.taskId.equals(taskId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch();

  /// Subtask progress for many tasks at once: taskId → (done, total).
  Stream<Map<String, (int, int)>> watchSubtaskProgress() {
    final done = _db.subtasks.isDone.cast<int>().sum();
    final total = _db.subtasks.id.count();
    final q = _db.selectOnly(_db.subtasks)
      ..addColumns([_db.subtasks.taskId, done, total])
      ..where(_db.subtasks.kind.equalsValue(SubtaskKind.subtask))
      ..groupBy([_db.subtasks.taskId]);
    return q.watch().map(
      (rows) => {
        for (final r in rows)
          r.read(_db.subtasks.taskId)!: (r.read(done) ?? 0, r.read(total) ?? 0),
      },
    );
  }

  Stream<List<Tag>> watchTaskTags(String taskId) {
    final q = _db.select(_db.tags).join([
      innerJoin(_db.taskTags, _db.taskTags.tagId.equalsExp(_db.tags.id)),
    ])..where(_db.taskTags.taskId.equals(taskId));
    return q.watch().map(
      (rows) => rows.map((r) => r.readTable(_db.tags)).toList(),
    );
  }

  /// taskId → tags, for list rendering.
  Stream<Map<String, List<Tag>>> watchAllTaskTags() {
    final q = _db.select(_db.taskTags).join([
      innerJoin(_db.tags, _db.tags.id.equalsExp(_db.taskTags.tagId)),
    ]);
    return q.watch().map((rows) {
      final map = <String, List<Tag>>{};
      for (final r in rows) {
        map
            .putIfAbsent(r.readTable(_db.taskTags).taskId, () => [])
            .add(r.readTable(_db.tags));
      }
      return map;
    });
  }

  Stream<List<Task>> watchDependencies(String taskId) {
    final q =
        _db.select(_t).join([
          innerJoin(
            _db.taskDependencies,
            _db.taskDependencies.dependsOnId.equalsExp(_t.id),
          ),
        ])..where(
          _db.taskDependencies.taskId.equals(taskId) & _t.deletedAt.isNull(),
        );
    return q.watch().map((rows) => rows.map((r) => r.readTable(_t)).toList());
  }

  /// Distinct categories used in an environment (for filters/autocomplete).
  Stream<List<String>> watchCategories(LifeEnvironment? env) {
    final q = _db.selectOnly(_t, distinct: true)
      ..addColumns([_t.category])
      ..where(_t.category.isNotNull() & _t.deletedAt.isNull());
    if (env != null) q.where(_t.environment.equalsValue(env));
    return q.watch().map(
      (rows) =>
          rows
              .map((r) => r.read(_t.category)!)
              .where((c) => c.isNotEmpty)
              .toList()
            ..sort(),
    );
  }

  /// How often each category is used in [env], per project (null project =
  /// tasks without one). For suggesting a category to new tasks.
  Stream<List<CategoryUsage>> watchCategoryUsage(LifeEnvironment env) {
    final count = _t.id.count();
    final q = _db.selectOnly(_t)
      ..addColumns([_t.category, _t.projectId, count])
      ..where(
        _t.category.isNotNull() &
            _t.deletedAt.isNull() &
            _t.environment.equalsValue(env),
      )
      ..groupBy([_t.category, _t.projectId]);
    return q.watch().map(
      (rows) => [
        for (final r in rows)
          if (r.read(_t.category)!.trim().isNotEmpty)
            CategoryUsage(
              r.read(_t.category)!,
              r.read(count) ?? 0,
              projectId: r.read(_t.projectId),
            ),
      ],
    );
  }

  // ------------------------------------------------------------ mutations

  Future<String> create({
    required String title,
    required LifeEnvironment environment,
    String description = '',
    String? category,
    String? projectId,
    Priority priority = Priority.none,
    TaskStatus status = TaskStatus.todo,
    DateTime? startDate,
    DateTime? dueAt,
    bool hasDueTime = false,
    int? estimatedMinutes,
    String? notes,
    RecurrenceRule? recurrence,
    DateTime? seriesStart,
    String? myDayDate,
    List<String> tagIds = const [],
  }) async {
    final id = newId();
    await _db.transaction(() async {
      final minOrder = await _minSortOrder(status);
      await _db
          .into(_t)
          .insert(
            TasksCompanion.insert(
              id: Value(id),
              title: title.trim(),
              environment: environment,
              description: Value(description),
              category: Value(_blankToNull(category)),
              projectId: Value(projectId),
              priority: Value(priority),
              status: Value(status),
              startDate: Value(startDate),
              dueAt: Value(dueAt),
              hasDueTime: Value(hasDueTime && dueAt != null),
              estimatedMinutes: Value(estimatedMinutes),
              notes: Value(notes ?? ''),
              recurrence: Value(recurrence?.encode()),
              seriesStart: Value(
                recurrence == null ? null : (seriesStart ?? dueAt ?? startDate),
              ),
              myDayDate: Value(myDayDate),
              sortOrder: Value(minOrder - 1),
            ),
          );
      for (final tagId in tagIds) {
        await _db
            .into(_db.taskTags)
            .insert(
              TaskTagsCompanion.insert(taskId: id, tagId: tagId),
              mode: InsertMode.insertOrIgnore,
            );
      }
      await _activity.log(
        EntityType.task,
        id,
        'created',
        details: title,
        projectId: projectId,
      );
    });
    return id;
  }

  Future<double> _minSortOrder(TaskStatus status) async {
    final min = _t.sortOrder.min();
    final row =
        await (_db.selectOnly(_t)
              ..addColumns([min])
              ..where(_t.status.equalsValue(status)))
            .getSingle();
    return row.read(min) ?? 0;
  }

  /// Generic partial update. `updatedAt` is always bumped. The change, its
  /// reminders' new title and its history entry are saved together (one
  /// transaction): a failure in any leaves the task as it was.
  Future<void> update(String id, TasksCompanion changes, {String? activity}) =>
      _db.transaction(() async {
        await (_db.update(_t)..where((t) => t.id.equals(id))).write(
          changes.copyWith(updatedAt: Value(DateTime.now())),
        );
        if (changes.title.present) {
          await _reminderSync?.renamed(id, changes.title.value);
        }
        if (activity != null) {
          final task = await getTask(id);
          await _activity.log(
            EntityType.task,
            id,
            activity,
            projectId: task?.projectId,
            details: task?.title ?? '',
          );
        }
      });

  /// Changes status, maintaining completedAt/archivedAt. Completing a
  /// recurring task spawns its next occurrence. Returns the spawned id.
  Future<String?> setStatus(String id, TaskStatus status) async {
    String? spawned;
    await _db.transaction(() async {
      final task = await getTask(id);
      if (task == null || task.status == status) return;
      final now = DateTime.now();
      final archiving = status == TaskStatus.archived;
      final leavingArchive = task.status == TaskStatus.archived;
      // Unarchiving a finished task brings it back finished, as it was: same
      // completion date, and no new copy of a recurring task (that was made
      // when it was first completed).
      final restoringDone =
          leavingArchive &&
          status == TaskStatus.completed &&
          task.completedAt != null &&
          // Archived before v3 recorded it: finished if it has a date.
          (task.archivedFrom ?? TaskStatus.completed) == TaskStatus.completed;
      await update(
        id,
        TasksCompanion(
          status: Value(status),
          // Archiving keeps when a task was finished; reopening clears it.
          completedAt: Value(switch (status) {
            TaskStatus.completed => restoringDone ? task.completedAt : now,
            TaskStatus.archived => task.completedAt,
            _ => null,
          }),
          archivedAt: Value(archiving ? now : null),
          // Remembered so unarchiving can restore it.
          archivedFrom: Value(archiving ? task.status : null),
        ),
      );
      final verb = switch (status) {
        _ when leavingArchive => 'unarchived',
        TaskStatus.completed => 'completed',
        TaskStatus.archived => 'archived',
        _ when task.status == TaskStatus.completed => 'reopened',
        _ => 'moved to ${status.label}',
      };
      await _activity.log(
        EntityType.task,
        id,
        verb,
        details: task.title,
        projectId: task.projectId,
      );
      if (status == TaskStatus.completed &&
          task.status != TaskStatus.completed &&
          !restoringDone) {
        spawned = await _spawnNextOccurrence(task, now);
      }
      // Back to an open status: reminders whose time passed meanwhile are
      // not fired late as "missed".
      if (status.isOpen && !task.status.isOpen) {
        await _reminderSync?.reopened(id);
      }
    });
    return spawned;
  }

  Future<String?> toggleComplete(String id) async {
    final task = await getTask(id);
    if (task == null) return null;
    return setStatus(
      id,
      task.status == TaskStatus.completed
          ? TaskStatus.todo
          : TaskStatus.completed,
    );
  }

  Future<String?> _spawnNextOccurrence(Task task, DateTime now) async {
    final rule = RecurrenceRule.decode(task.recurrence);
    if (rule == null) return null;
    final anchor = task.dueAt?.toLocal() ?? task.startDate?.toLocal() ?? now;
    // Occurrences are always computed from the series start, never from the
    // copy being completed: that keeps `count` and month-end days correct.
    final seriesAnchor = task.seriesStart?.toLocal() ?? anchor;
    // The next copy must be due after both the completed one and "now", so
    // finishing an overdue daily task doesn't create another overdue copy.
    // Date-only tasks count today as used up.
    final reference = task.hasDueTime
        ? now
        : now.endOfDay.subtract(const Duration(milliseconds: 1));
    final after = anchor.isAfter(reference) ? anchor : reference;
    final next = rule.nextAfter(seriesAnchor, after);
    if (next == null) return null;
    // Completing, reopening and completing again must not create a second
    // copy of the same occurrence.
    final rootId = task.recurrenceParentId ?? task.id;
    final existing =
        await (_db.select(_db.tasks)
              ..where(
                (t) =>
                    t.deletedAt.isNull() &
                    t.id.isNotValue(task.id) &
                    (t.recurrenceParentId.equals(rootId) |
                        t.id.equals(rootId)) &
                    t.dueAt.equals(next),
              )
              ..limit(1))
            .get();
    if (existing.isNotEmpty) return null;
    final shift = task.startDate != null && task.dueAt != null
        ? task.dueAt!.difference(task.startDate!)
        : null;
    final id = await create(
      title: task.title,
      environment: task.environment,
      description: task.description,
      category: task.category,
      projectId: task.projectId,
      priority: task.priority,
      status: TaskStatus.todo,
      startDate: shift == null ? null : next.subtract(shift),
      dueAt: next,
      hasDueTime: task.hasDueTime,
      estimatedMinutes: task.estimatedMinutes,
      notes: task.notes,
      recurrence: rule,
      seriesStart: seriesAnchor,
      tagIds: (await _tagIdsFor(task.id)),
    );
    await update(
      id,
      TasksCompanion(
        recurrenceParentId: Value(task.recurrenceParentId ?? task.id),
      ),
    );
    await _reminderSync?.copyToNext(task, id, next);
    // Carry the checklist over, unticked.
    final subtasks = await (_db.select(
      _db.subtasks,
    )..where((s) => s.taskId.equals(task.id))).get();
    for (final s in subtasks) {
      await _db
          .into(_db.subtasks)
          .insert(
            SubtasksCompanion.insert(
              taskId: id,
              title: s.title,
              kind: Value(s.kind),
              sortOrder: Value(s.sortOrder),
            ),
          );
    }
    return id;
  }

  Future<List<String>> _tagIdsFor(String taskId) async => (await (_db.select(
    _db.taskTags,
  )..where((t) => t.taskId.equals(taskId))).get()).map((e) => e.tagId).toList();

  /// What a task looks like right now, for telling later whether anyone
  /// touched it: its row, checklist, reminders, tags and attachments.
  Future<String> fingerprint(String id) async {
    final t = await getTask(id);
    if (t == null) return '';
    final subtasks = await (_db.select(
      _db.subtasks,
    )..where((x) => x.taskId.equals(id))).get();
    final reminders = await (_db.select(
      _db.reminders,
    )..where((x) => x.taskId.equals(id))).get();
    final attachments =
        await (_db.select(_db.attachments)..where(
              (x) =>
                  x.ownerType.equalsValue(EntityType.task) &
                  x.ownerId.equals(id),
            ))
            .get();
    // Links that don't touch the task row itself: a dependency either way,
    // a note, event or focus session made for it.
    final dependencies = await (_db.select(
      _db.taskDependencies,
    )..where((x) => x.taskId.equals(id) | x.dependsOnId.equals(id))).get();
    Future<List<String>> linked<T extends HasResultSet, R>(
      ResultSetImplementation<T, R> table,
      Expression<String> Function(T) taskId,
      String Function(R) idOf,
    ) async => [
      for (final r in await (_db.select(
        table,
      )..where((x) => taskId(x).equals(id))).get())
        idOf(r),
    ]..sort();
    return [
      t.status.name,
      t.updatedAt.toIso8601String(),
      '${t.deletedAt}',
      for (final x in subtasks) '${x.id}/${x.title}/${x.isDone}/${x.sortOrder}',
      for (final x in reminders) '${x.id}/${x.updatedAt.toIso8601String()}',
      ...(await _tagIdsFor(id))..sort(),
      'files:${attachments.length}',
      for (final d in dependencies) 'dep:${d.taskId}>${d.dependsOnId}',
      'notes:${(await linked(_db.notes, (n) => n.taskId, (n) => n.id)).join(',')}',
      'events:${(await linked(_db.events, (e) => e.taskId, (e) => e.id)).join(',')}',
      'focus:${(await linked(_db.focusSessions, (f) => f.taskId, (f) => f.id)).join(',')}',
    ].join('|');
  }

  /// Undoes completing [before] (the tasks as they were): each goes back to
  /// its status and place, and the next copies completing made ([spawned]:
  /// task id -> (its copy's id, the copy's [fingerprint] when made)) are
  /// removed with their reminders, checklist and history.
  ///
  /// Only what is still as completing left it is undone: a task completed
  /// and then archived or deleted stays so, and a next copy someone has
  /// already changed (edited, ticked, given a file) is kept. A copy is also
  /// kept when its task can't be reopened, so a series never ends up with
  /// neither. Returns how many next copies were kept.
  Future<int> undoComplete(
    List<Task> before,
    Map<String, ({String id, String fingerprint})> spawned,
  ) => _db.transaction(() async {
    final reopened = <String>{};
    for (final was in before) {
      final now = await getTask(was.id);
      if (now == null ||
          now.deletedAt != null ||
          now.status != TaskStatus.completed) {
        continue;
      }
      await setStatus(was.id, was.status);
      await update(was.id, TasksCompanion(sortOrder: Value(was.sortOrder)));
      reopened.add(was.id);
    }
    final remove = [
      for (final MapEntry(key: of, value: copy) in spawned.entries)
        if (reopened.contains(of) &&
            await fingerprint(copy.id) == copy.fingerprint)
          copy.id,
    ];
    for (final copy in remove) {
      await _db.dismissRemindersWhere((r) => r.taskId.equals(copy));
    }
    if (remove.isNotEmpty) {
      await _removeUntouchedCopies(remove);
      await (_db.delete(_db.activityLogs)..where(
            (a) =>
                a.entityType.equalsValue(EntityType.task) &
                a.entityId.isIn(remove),
          ))
          .go();
    }
    return spawned.length - remove.length;
  });

  /// Sets [status] on many tasks in one transaction. Returns the next
  /// copies created by completing recurring tasks: task id -> its copy's id.
  Future<Map<String, String>> setStatusMany(
    Iterable<String> ids,
    TaskStatus status,
  ) => _db.transaction(() async {
    final spawned = <String, String>{};
    for (final id in ids) {
      if (await setStatus(id, status) case final copy?) spawned[id] = copy;
    }
    return spawned;
  });

  /// Puts tasks on the My Day list of [day] (a `yyyy-MM-dd` key), or takes
  /// them off with null. A task is on at most one day's list; yesterday's
  /// picks simply aren't today's (nothing to reset).
  Future<void> setMyDay(Iterable<String> ids, String? day) =>
      _db.transaction(() async {
        for (final id in ids) {
          // Planning, not an edit: no activity entry.
          await update(id, TasksCompanion(myDayDate: Value(day)));
        }
      });

  /// The tasks on [day]'s My Day list (not deleted or archived): open ones
  /// first by priority then due date, completed ones after.
  Stream<List<Task>> watchMyDay(String day) =>
      (_db.select(_t)..where(
            (t) =>
                t.myDayDate.equals(day) &
                t.deletedAt.isNull() &
                t.status.equalsValue(TaskStatus.archived).not(),
          ))
          .watch()
          .map((list) => list..sort(_myDayOrder));

  /// Open tasks you can act on (not Waiting) that aren't on [day]'s My Day
  /// list (not deleted): the pool My Day suggestions are picked from.
  Stream<List<Task>> watchMyDayCandidates(String day) =>
      (_db.select(_t)..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.isInValues([
                  TaskStatus.inbox,
                  TaskStatus.todo,
                  TaskStatus.inProgress,
                ]) &
                (t.myDayDate.isNull() | t.myDayDate.equals(day).not()),
          ))
          .watch();

  /// How many neglected tasks [watchNeglected] lists at most.
  static const neglectedLimit = 20;

  /// Open tasks (Inbox, To do, In progress or Waiting; not deleted) last
  /// changed before [before] that are already due, oldest change first, in
  /// one Work/Personal view ([environment]; null: both). A task that starts
  /// or is due at [tomorrow] (the start of the day after today) or later is
  /// not due yet and is left out; a due date without a time is stored at
  /// the start of its day, so it compares the same way. Lists at most
  /// [limit] of them and returns the ids of them all. Every change to a
  /// task moves its `updatedAt`, so a task leaves the list as soon as it
  /// is touched.
  Stream<NeglectedTasks> watchNeglected(
    DateTime before, {
    required DateTime tomorrow,
    LifeEnvironment? environment,
    int limit = neglectedLimit,
  }) {
    Expression<bool> neglected($TasksTable t) {
      final open =
          t.deletedAt.isNull() &
          t.status.isInValues([
            TaskStatus.inbox,
            TaskStatus.todo,
            TaskStatus.inProgress,
            TaskStatus.waiting,
          ]) &
          t.updatedAt.isSmallerThanValue(before) &
          (t.startDate.isNull() | t.startDate.isSmallerThanValue(tomorrow)) &
          (t.dueAt.isNull() | t.dueAt.isSmallerThanValue(tomorrow));
      return environment == null
          ? open
          : open & t.environment.equalsValue(environment);
    }

    final all = _db.selectOnly(_t)
      ..addColumns([_t.id])
      ..where(neglected(_t));
    final list = _db.select(_t)
      ..where(neglected)
      ..orderBy([
        (t) => OrderingTerm.asc(t.updatedAt),
        (t) => OrderingTerm.asc(t.createdAt),
        (t) => OrderingTerm.asc(t.id),
      ])
      ..limit(limit);
    // Both read the tasks table only: the ids are read whenever the list
    // changes, so the two always agree.
    return list.watch().asyncMap(
      (tasks) async => (
        tasks: tasks,
        ids: [for (final r in await all.get()) r.read(_t.id)!],
      ),
    );
  }

  /// Open tasks due in [start]..[end) (not deleted or archived), by due
  /// time: the Overview's "next 7 days".
  Stream<List<Task>> watchOpenDueBetween(DateTime start, DateTime end) =>
      (_db.select(_t)
            ..where(
              (t) =>
                  t.deletedAt.isNull() &
                  t.status.isInValues([
                    TaskStatus.inbox,
                    TaskStatus.todo,
                    TaskStatus.inProgress,
                    TaskStatus.waiting,
                  ]) &
                  t.dueAt.isBiggerOrEqualValue(start) &
                  t.dueAt.isSmallerThanValue(end),
            )
            ..orderBy([(t) => OrderingTerm.asc(t.dueAt)]))
          .watch();

  /// The tasks that make up a day [start]..[end) (local day bounds): open
  /// ones due before [end] (today's and overdue) or on [day]'s My Day list,
  /// and the ones completed during it. Not deleted or archived.
  Stream<List<Task>> watchDayTasks(DateTime start, DateTime end, String day) {
    const open = [
      TaskStatus.inbox,
      TaskStatus.todo,
      TaskStatus.inProgress,
      TaskStatus.waiting,
    ];
    return (_db.select(_t)..where(
          (t) =>
              t.deletedAt.isNull() &
              ((t.status.isInValues(open) &
                      (t.dueAt.isSmallerThanValue(end) |
                          t.myDayDate.equals(day))) |
                  (t.status.equalsValue(TaskStatus.completed) &
                      t.completedAt.isBiggerOrEqualValue(start) &
                      t.completedAt.isSmallerThanValue(end))),
        ))
        .watch();
  }

  /// Tasks finished in [start]..[end), for Analytics and the Overview's
  /// "Completed today" (one rule for both): only the columns they count.
  /// Tasks still finished count, archived ones included (archiving
  /// keeps when a task was finished); reopened tasks (no completion date
  /// any more) and deleted ones don't. Bucketing into local days is left to
  /// the caller: instants are UTC, and days in SQL would break on a
  /// daylight-saving change.
  Stream<List<CompletedTask>> watchCompletedBetween(
    DateTime start,
    DateTime end,
  ) {
    final q = _db.selectOnly(_t)
      ..addColumns([
        _t.completedAt,
        _t.environment,
        _t.projectId,
        _t.estimatedMinutes,
        _t.actualMinutes,
      ])
      ..where(
        _t.deletedAt.isNull() &
            _t.completedAt.isBiggerOrEqualValue(start) &
            _t.completedAt.isSmallerThanValue(end),
      )
      ..orderBy([OrderingTerm.asc(_t.completedAt)]);
    return q.watch().map(
      (rows) => [
        for (final r in rows)
          (
            completedAt: r.read(_t.completedAt)!,
            environment: r.readWithConverter<LifeEnvironment, String>(
              _t.environment,
            )!,
            projectId: r.read(_t.projectId),
            estimatedMinutes: r.read(_t.estimatedMinutes),
            actualMinutes: r.read(_t.actualMinutes),
          ),
      ],
    );
  }

  /// Undoes adding tasks to [today]'s list in one transaction: each task
  /// still on today's list gets back its previous day; tasks changed since
  /// (removed, moved to another day) are left as they are.
  Future<void> restoreMyDay(Map<String, String?> previous, String today) =>
      _db.transaction(() async {
        for (final MapEntry(key: id, value: day) in previous.entries) {
          final t = await getTask(id);
          if (t != null && t.myDayDate == today) {
            await update(id, TasksCompanion(myDayDate: Value(day)));
          }
        }
      });

  static int _myDayOrder(Task a, Task b) {
    final doneA = a.status == TaskStatus.completed ? 1 : 0;
    final doneB = b.status == TaskStatus.completed ? 1 : 0;
    if (doneA != doneB) return doneA - doneB;
    final p = b.priority.weight.compareTo(a.priority.weight);
    if (p != 0) return p;
    final da = a.dueAt, db = b.dueAt;
    if (da != null || db != null) {
      if (da == null) return 1;
      if (db == null) return -1;
      final d = da.compareTo(db);
      if (d != 0) return d;
    }
    return a.createdAt.compareTo(b.createdAt);
  }

  /// Gives each task its own priority, in one transaction (undoing a bulk
  /// priority change).
  Future<void> setPriorities(Map<String, Priority> priorities) =>
      _db.transaction(() async {
        for (final MapEntry(key: id, value: p) in priorities.entries) {
          await update(id, TasksCompanion(priority: Value(p)));
        }
      });

  Future<void> setPriority(Iterable<String> ids, Priority priority) =>
      _db.transaction(() async {
        for (final id in ids) {
          await update(
            id,
            TasksCompanion(priority: Value(priority)),
            activity: 'priority → ${priority.label}',
          );
        }
      });

  /// Moves a task by whole calendar days (dragging it to another day): the
  /// due date and the start date both move, the time of day stays the same
  /// (also across daylight-saving changes). A recurring series restarts from
  /// the new date, as with [setDue]. Returns false if the task has no due
  /// date to move.
  Future<bool> shiftDays(String id, int days) => _db.transaction(() async {
    final task = await getTask(id);
    final due = task?.dueAt?.toLocal();
    if (task == null || due == null) return false;
    if (days == 0) return true;
    final newDue = shiftDate(due, days, timed: task.hasDueTime);
    await update(
      id,
      TasksCompanion(
        dueAt: Value(newDue),
        startDate: Value(
          // A date (picked without a time): its day start stays one.
          task.startDate == null
              ? null
              : addCalendarDays(task.startDate!.toLocal(), days),
        ),
        seriesStart: task.recurrence != null
            ? Value(newDue)
            : const Value.absent(),
      ),
      activity: 'rescheduled',
    );
    await _reminderSync?.dueMoved(id, task.dueAt, newDue);
    return true;
  });

  /// [d] (local) moved by [days] calendar days for [shiftDays]. Pure.
  ///
  /// A [timed] value keeps its time of day. A date without a time lands on
  /// the new day's start: where a day's midnight is skipped it's stored at
  /// 01:00, which mustn't follow it onto other days.
  static DateTime shiftDate(
    DateTime d,
    int days, {
    required bool timed,
    WallClock local = DateTime.new,
  }) => timed
      ? local(d.year, d.month, d.day + days, d.hour, d.minute, d.second)
      : addCalendarDays(d, days, local: local);

  /// Puts a task's dates back exactly as they were (undoing a [shiftDays]):
  /// one write, so nothing is half-restored, and the original instants, so a
  /// daylight-saving day in between can't move the time by an hour.
  Future<void> restoreDates(
    String id, {
    required DateTime? dueAt,
    required DateTime? startDate,
    required DateTime? seriesStart,
  }) => _db.transaction(() async {
    final current = await getTask(id);
    await update(
      id,
      TasksCompanion(
        dueAt: Value(dueAt),
        startDate: Value(startDate),
        seriesStart: Value(seriesStart),
      ),
      activity: 'reschedule undone',
    );
    await _reminderSync?.dueMoved(id, current?.dueAt, dueAt);
  });

  /// Sets or clears (null) how a task repeats. The series counts from the
  /// task's due date (or start date): returns false, changing nothing, when
  /// it has neither, since there's nothing to repeat from.
  Future<bool> setRecurrence(String id, RecurrenceRule? rule) async {
    final task = await getTask(id);
    if (task == null) return false;
    final anchor = task.dueAt ?? task.startDate;
    if (rule != null && anchor == null) return false;
    await update(
      id,
      TasksCompanion(
        recurrence: Value(rule?.encode()),
        seriesStart: Value(rule == null ? null : anchor),
      ),
      activity: rule == null ? 'stopped repeating' : rule.describe(),
    );
    return true;
  }

  /// Reschedules a task. For a recurring task the series restarts from the
  /// new date (the user moved the pattern, not just this copy).
  Future<void> setDue(String id, DateTime? dueAt, {bool hasTime = false}) =>
      _db.transaction(() async {
        final task = await getTask(id);
        final recurring = task?.recurrence != null;
        final timed = dueAt != null && hasTime;
        await update(
          id,
          TasksCompanion(
            dueAt: Value(dueAt),
            hasDueTime: Value(timed),
            seriesStart: recurring ? Value(dueAt) : const Value.absent(),
          ),
          activity: dueAt == null ? 'deadline cleared' : 'deadline changed',
        );
        // Switching between a date-only and a timed due date moves reminders by
        // whole days only (a 9:00 "that morning" reminder stays at 9:00).
        await _reminderSync?.dueMoved(
          id,
          task?.dueAt,
          dueAt,
          daysOnly: task != null && task.hasDueTime != timed,
        );
      });

  /// Moves a task in the Kanban/list: new status + position between the
  /// cards that will be above it ([after]) and below it ([before]).
  ///
  /// One transaction: the task never ends up with the new status at its old
  /// position. Returns the id of the next copy when this completes a
  /// recurring task.
  Future<String?> move(
    String id, {
    TaskStatus? status,
    double? before,
    double? after,
  }) => _db.transaction(() async {
    String? spawned;
    final task = await getTask(id);
    if (task == null) return null;
    if (status != null && task.status != status) {
      spawned = await setStatus(id, status);
    }
    var order = await _orderBetween(after: after, before: before);
    if (order == null) {
      // Repeated drops into the same gap ran out of precision: space the
      // column out again (1, 2, 3…), then place the card between the same
      // two neighbours.
      final column = status ?? task.status;
      final aboveId = await _idWithOrder(column, after, except: id);
      final belowId = await _idWithOrder(column, before, except: id);
      await _renumber(column, keep: id);
      order = await _orderBetween(
        after: aboveId == null ? null : (await getTask(aboveId))?.sortOrder,
        before: belowId == null ? null : (await getTask(belowId))?.sortOrder,
      );
    }
    await update(id, TasksCompanion(sortOrder: Value(order!)));
    return spawned;
  });

  /// The order between two neighbours, or null when there's no number left
  /// strictly between them.
  Future<double?> _orderBetween({double? after, double? before}) async {
    if (after != null && before != null) {
      final mid = (after + before) / 2;
      return mid > after && mid < before ? mid : null;
    }
    if (before != null) return before - 1;
    if (after != null) return after + 1;
    // Nothing visible around it (empty column, or the rest hidden by
    // filters): go above everything, so it can't tie with a hidden card.
    final min = _t.sortOrder.min();
    final row = await (_db.selectOnly(_t)..addColumns([min])).getSingle();
    return (row.read(min) ?? 0) - 1;
  }

  /// Renumbers a status column 1, 2, 3… in its current order, except [keep]
  /// (the card being placed).
  Future<void> _renumber(TaskStatus status, {required String keep}) async {
    final column =
        await (_db.select(_t)
              ..where(
                (t) => t.status.equalsValue(status) & t.id.equals(keep).not(),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
            .get();
    for (final (i, t) in column.indexed) {
      await (_db.update(_t)..where((x) => x.id.equals(t.id))).write(
        TasksCompanion(sortOrder: Value((i + 1).toDouble())),
      );
    }
  }

  /// The task in [status] whose order is [order] (a drop's neighbour).
  Future<String?> _idWithOrder(
    TaskStatus status,
    double? order, {
    required String except,
  }) async {
    if (order == null) return null;
    final row =
        await (_db.select(_t)
              ..where(
                (t) =>
                    t.status.equalsValue(status) &
                    t.sortOrder.equals(order) &
                    t.id.equals(except).not(),
              )
              ..limit(1))
            .getSingleOrNull();
    return row?.id;
  }

  /// Moves tasks to the other environment, with their reminders and the
  /// notes and calendar events (and those events' reminders) linked to
  /// them.
  /// Project links and tags that belong to the old environment are dropped
  /// (environments never share them), and so are blocked-by links to tasks
  /// that stay on the old side; links between two of the moved tasks stay.
  /// Returns what came along, for the message.
  Future<MovedAlong> moveToEnvironment(
    Iterable<String> ids,
    LifeEnvironment env,
  ) => _db.transaction(() async {
    var events = 0, notes = 0, leftProject = 0;
    final moved = <String>[];
    for (final id in ids) {
      final task = await getTask(id);
      if (task == null || task.environment == env) continue;
      await update(
        id,
        TasksCompanion(
          environment: Value(env),
          projectId: const Value(null),
          category: const Value(null),
        ),
      );
      await (_db.delete(_db.taskTags)..where(
            (tt) =>
                tt.taskId.equals(id) &
                tt.tagId.isInQuery(
                  _db.selectOnly(_db.tags)
                    ..addColumns([_db.tags.id])
                    ..where(_db.tags.environment.equalsValue(env).not()),
                ),
          ))
          .go();
      moved.add(id);
      // Its reminders go with it, dismissed and archived ones too (a
      // reminder is on its task's side). Not an edit of the reminder, and
      // its delivery depends only on its time, so the queue stays as is.
      await (_db.update(_db.reminders)..where((r) => r.taskId.equals(id)))
          .write(RemindersCompanion(environment: Value(env)));
      // Its calendar events go with it, deleted ones too (an event is on
      // its task's side), without the project that stays on the other
      // side, and so do their reminders. Not an edit of the event.
      final eventsOfTask = await (_db.select(
        _db.events,
      )..where((e) => e.taskId.equals(id))).get();
      final eventsLeaving = [
        for (final e in eventsOfTask)
          if (e.projectId != null) e,
      ];
      await (_db.update(_db.events)..where((e) => e.taskId.equals(id))).write(
        EventsCompanion(environment: Value(env), projectId: const Value(null)),
      );
      await (_db.update(_db.reminders)..where(
            (r) => r.eventId.isInQuery(
              _db.selectOnly(_db.events)
                ..addColumns([_db.events.id])
                ..where(_db.events.taskId.equals(id)),
            ),
          ))
          .write(RemindersCompanion(environment: Value(env)));
      for (final e in eventsLeaving) {
        await _activity.log(
          EntityType.event,
          e.id,
          'unlinked',
          details: e.title,
          projectId: e.projectId,
        );
      }
      // Its notes go with it (a note is on its task's side): without
      // the project and tags that stay on the other side. Each project a
      // note leaves says so in its history.
      final notesOfTask = await (_db.select(
        _db.notes,
      )..where((n) => n.taskId.equals(id))).get();
      final leaving = [
        for (final n in notesOfTask)
          if (n.projectId != null) n,
      ];
      await (_db.update(_db.notes)..where((n) => n.taskId.equals(id))).write(
        NotesCompanion(environment: Value(env), projectId: const Value(null)),
      );
      for (final n in leaving) {
        await _activity.log(
          EntityType.note,
          n.id,
          'unlinked',
          details: n.title,
          projectId: n.projectId,
        );
      }
      await (_db.delete(_db.noteTags)..where(
            (nt) =>
                nt.noteId.isInQuery(
                  _db.selectOnly(_db.notes)
                    ..addColumns([_db.notes.id])
                    ..where(_db.notes.taskId.equals(id)),
                ) &
                nt.tagId.isInQuery(
                  _db.selectOnly(_db.tags)
                    ..addColumns([_db.tags.id])
                    ..where(_db.tags.environment.equalsValue(env).not()),
                ),
          ))
          .go();
      await _activity.log(
        EntityType.task,
        id,
        'moved to ${env.label}',
        details: task.title,
        // (the project it left, read before the move took it off: its
        // history shows the task going)
        projectId: task.projectId,
      );
      // (the deleted ones went too, but aren't news)
      events += eventsOfTask.where((e) => e.deletedAt == null).length;
      notes += notesOfTask.where((n) => n.deletedAt == null).length;
      leftProject +=
          eventsLeaving.where((e) => e.deletedAt == null).length +
          leaving.where((n) => n.deletedAt == null).length;
    }
    // Blocked-by links only ever join tasks of one environment: drop links
    // (either way) to tasks that stay on the other side. Only now that all
    // of them have moved, so a link between two moved tasks stays (#280).
    var links = 0;
    if (moved.isNotEmpty) {
      final otherSide = _db.selectOnly(_t)
        ..addColumns([_t.id])
        ..where(_t.environment.equalsValue(env).not());
      links =
          await (_db.delete(_db.taskDependencies)..where(
                (d) =>
                    (d.taskId.isIn(moved) &
                        d.dependsOnId.isInQuery(otherSide)) |
                    (d.dependsOnId.isIn(moved) & d.taskId.isInQuery(otherSide)),
              ))
              .go();
    }
    return (
      events: events,
      notes: notes,
      leftProject: leftProject,
      links: links,
    );
  });

  Future<String> duplicate(String id) async {
    final task = await getTask(id);
    if (task == null) throw StateError('Task not found');
    late String copyId;
    await _db.transaction(() async {
      copyId = await create(
        title: '${task.title} (copy)',
        environment: task.environment,
        description: task.description,
        category: task.category,
        projectId: task.projectId,
        priority: task.priority,
        status: task.status.isOpen ? task.status : TaskStatus.todo,
        startDate: task.startDate,
        dueAt: task.dueAt,
        hasDueTime: task.hasDueTime,
        estimatedMinutes: task.estimatedMinutes,
        notes: task.notes,
        recurrence: RecurrenceRule.decode(task.recurrence),
        tagIds: await _tagIdsFor(id),
      );
      final subtasks = await (_db.select(
        _db.subtasks,
      )..where((s) => s.taskId.equals(id))).get();
      for (final s in subtasks) {
        await _db
            .into(_db.subtasks)
            .insert(
              SubtasksCompanion.insert(
                taskId: copyId,
                title: s.title,
                kind: Value(s.kind),
                isDone: Value(s.isDone),
                sortOrder: Value(s.sortOrder),
              ),
            );
      }
    });
    return copyId;
  }

  Future<void> archive(Iterable<String> ids) =>
      setStatusMany(ids, TaskStatus.archived);

  /// The status archived task [t] comes back with: the one it had when it
  /// was archived (a finished task stays finished). One archived before
  /// that was recorded comes back finished if it has a completion date,
  /// otherwise To Do. Pure.
  static TaskStatus unarchivedStatusOf(Task t) {
    final back =
        t.archivedFrom ??
        (t.completedAt != null ? TaskStatus.completed : TaskStatus.todo);
    return back == TaskStatus.archived ? TaskStatus.todo : back;
  }

  /// Brings archived tasks back with [unarchivedStatusOf]. Tasks that
  /// aren't archived, or are deleted (those are restored from the Archive's
  /// Tasks group first), are skipped. True when at least one came back.
  Future<bool> unarchive(Iterable<String> ids) => _db.transaction(() async {
    var any = false;
    for (final id in ids) {
      final task = await getTask(id);
      if (task == null ||
          task.deletedAt != null ||
          task.status != TaskStatus.archived) {
        continue;
      }
      any = true;
      await setStatus(id, unarchivedStatusOf(task));
    }
    return any;
  });

  /// Archived tasks that aren't deleted, the most recently archived first,
  /// live (the Archive page's Archived tasks).
  Stream<List<Task>> watchArchived() =>
      (_db.select(_t)
            ..where(
              (t) =>
                  t.deletedAt.isNull() &
                  t.status.equalsValue(TaskStatus.archived),
            )
            ..orderBy([
              (t) => OrderingTerm.desc(t.archivedAt),
              (t) => OrderingTerm.asc(t.id),
            ]))
          .watch();

  /// Soft delete: hidden everywhere, restorable from Archive.
  Future<void> softDelete(Iterable<String> ids) => _db.transaction(() async {
    final now = DateTime.now();
    await TaskReminderSync.markDeletesRestorable(_db, now);
    for (final id in ids) {
      final task = await getTask(id);
      await (_db.update(_t)..where((t) => t.id.equals(id))).write(
        TasksCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      // Cancel the active reminders attached to a deleted task (and their
      // queued notifications), stamped with the deletion time so [restore]
      // brings back exactly these. Completed or dismissed ones are left as
      // they are, and so are removed ones (in the Archive): they stay
      // active underneath, so restoring one brings it back working (quiet
      // while its task is deleted).
      await _db.dismissRemindersWhere(
        (r) =>
            r.taskId.equals(id) &
            r.deletedAt.isNull() &
            r.status.equalsValue(ReminderStatus.active),
        at: now,
      );
      // (with its title and project, so its project's history has it)
      await _activity.log(
        EntityType.task,
        id,
        'deleted',
        details: task?.title ?? '',
        projectId: task?.projectId,
      );
    }
  });

  /// Undeletes (Undo, or from the Archive). The reminders deleting dismissed
  /// come back too; ones whose time passed meanwhile count as delivered.
  /// Tasks that aren't deleted (already back, or deleted for good) are
  /// skipped. True when at least one came back.
  Future<bool> restore(Iterable<String> ids) => _db.transaction(() async {
    var any = false;
    for (final id in ids) {
      final deletedAt = (await getTask(id))?.deletedAt;
      if (deletedAt == null) continue;
      any = true;
      await (_db.update(_t)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          deletedAt: const Value(null),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await _reminderSync?.restored(id, deletedAt);
      final task = await getTask(id);
      await _activity.log(
        EntityType.task,
        id,
        'restored',
        details: task?.title ?? '',
        projectId: task?.projectId,
      );
    }
    return any;
  });

  /// Removes the repeating copies [ids] that completing spawned, when the
  /// completion is undone and they're untouched ([undoComplete]), with
  /// their attachments. (Archive → Delete forever is
  /// ArchivePurgeRepository.)
  Future<void> _removeUntouchedCopies(Iterable<String> ids) async {
    final list = ids.toList();
    await (_db.delete(_t)..where((t) => t.id.isIn(list))).go();
    // Attachments aren't linked by a foreign key (they can belong to several
    // kinds of things): remove their files and records explicitly.
    await _attachments?.removeAllFor(EntityType.task, list);
  }

  Stream<List<Task>> watchDeleted() =>
      (_db.select(_t)
            ..where((t) => t.deletedAt.isNotNull())
            ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]))
          .watch();

  // ------------------------------------------------------------- subtasks

  Future<void> addSubtask(
    String taskId,
    String title, {
    SubtaskKind kind = SubtaskKind.subtask,
  }) async {
    final max = _db.subtasks.sortOrder.max();
    final row =
        await (_db.selectOnly(_db.subtasks)
              ..addColumns([max])
              ..where(_db.subtasks.taskId.equals(taskId)))
            .getSingle();
    await _db
        .into(_db.subtasks)
        .insert(
          SubtasksCompanion.insert(
            taskId: taskId,
            title: title.trim(),
            kind: Value(kind),
            sortOrder: Value((row.read(max) ?? 0) + 1),
          ),
        );
    await _touch(taskId);
  }

  /// The checklist item's task, or null when the item is gone.
  Future<String?> _subtaskOwner(String subtaskId) async => (await (_db.select(
    _db.subtasks,
  )..where((s) => s.id.equals(subtaskId))).getSingleOrNull())?.taskId;

  /// Runs [change] on a checklist item and marks its task as changed, in
  /// one transaction: a change to the checklist is a change to the task
  /// (it is no longer "not touched"). An item that is gone changes nothing.
  Future<void> _changeSubtask(
    String subtaskId,
    Future<void> Function() change,
  ) => _db.transaction(() async {
    final taskId = await _subtaskOwner(subtaskId);
    if (taskId == null) return;
    await change();
    await _touch(taskId);
  });

  Future<void> toggleSubtask(String subtaskId, bool done) => _changeSubtask(
    subtaskId,
    () =>
        (_db.update(_db.subtasks)..where((s) => s.id.equals(subtaskId))).write(
          SubtasksCompanion(
            isDone: Value(done),
            updatedAt: Value(DateTime.now()),
          ),
        ),
  );

  Future<void> renameSubtask(String subtaskId, String title) => _changeSubtask(
    subtaskId,
    () =>
        (_db.update(_db.subtasks)..where((s) => s.id.equals(subtaskId))).write(
          SubtasksCompanion(
            title: Value(title.trim()),
            updatedAt: Value(DateTime.now()),
          ),
        ),
  );

  Future<void> deleteSubtask(String subtaskId) => _changeSubtask(
    subtaskId,
    () => (_db.delete(_db.subtasks)..where((s) => s.id.equals(subtaskId))).go(),
  );

  /// Puts a task's checklist in [orderedIds]' order and marks the task as
  /// changed, in one transaction.
  Future<void> reorderSubtasks(List<String> orderedIds) =>
      _db.transaction(() async {
        final owners = <String>{};
        for (var i = 0; i < orderedIds.length; i++) {
          final taskId = await _subtaskOwner(orderedIds[i]);
          if (taskId == null) continue;
          owners.add(taskId);
          await (_db.update(_db.subtasks)
                ..where((s) => s.id.equals(orderedIds[i])))
              .write(SubtasksCompanion(sortOrder: Value(i)));
        }
        for (final id in owners) {
          await _touch(id);
        }
      });

  // ---------------------------------------------------------- dependencies

  /// Adds "taskId depends on dependsOnId". Throws [ArgumentError] when the
  /// link would create a cycle.
  Future<void> addDependency(String taskId, String dependsOnId) async {
    if (taskId == dependsOnId) {
      throw ArgumentError('A task cannot depend on itself.');
    }
    if (await _reachable(from: dependsOnId, target: taskId)) {
      throw ArgumentError('That would create a circular dependency.');
    }
    await _db
        .into(_db.taskDependencies)
        .insert(
          TaskDependenciesCompanion.insert(
            taskId: taskId,
            dependsOnId: dependsOnId,
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }

  /// Ids of tasks waiting on at least one unfinished task (their
  /// dependencies that are open and not deleted).
  Stream<Set<String>> watchBlockedIds() {
    final blocker = _db.alias(_t, 'blocker');
    final q =
        _db.selectOnly(_db.taskDependencies).join([
            innerJoin(
              blocker,
              blocker.id.equalsExp(_db.taskDependencies.dependsOnId),
            ),
          ])
          ..addColumns([_db.taskDependencies.taskId])
          ..where(
            blocker.deletedAt.isNull() &
                blocker.status.isIn(
                  TaskStatus.values.where((s) => s.isOpen).map((s) => s.name),
                ),
          );
    return q.watch().map(
      (rows) => {for (final r in rows) r.read(_db.taskDependencies.taskId)!},
    );
  }

  /// Sets the same due date on many tasks (bulk reschedule) in one
  /// transaction. Returns the tasks as they were, for [restoreDatesMany].
  Future<List<Task>> setDueMany(
    Iterable<String> ids,
    DateTime? dueAt, {
    bool hasTime = false,
  }) => _db.transaction(() async {
    final before = <Task>[];
    for (final id in ids) {
      final task = await getTask(id);
      if (task == null) continue;
      before.add(task);
      await setDue(id, dueAt, hasTime: hasTime);
    }
    return before;
  });

  /// Undoes [setDueMany]: every task's dates exactly as they were.
  Future<void> restoreDatesMany(List<Task> before) => _db.transaction(() async {
    for (final t in before) {
      final current = await getTask(t.id);
      await _reminderSync?.dueMoved(
        t.id,
        current?.dueAt,
        t.dueAt,
        daysOnly: current != null && current.hasDueTime != t.hasDueTime,
      );
      await update(
        t.id,
        TasksCompanion(
          dueAt: Value(t.dueAt),
          hasDueTime: Value(t.hasDueTime),
          startDate: Value(t.startDate),
          seriesStart: Value(t.seriesStart),
        ),
      );
    }
  });

  Future<void> removeDependency(String taskId, String dependsOnId) =>
      (_db.delete(_db.taskDependencies)..where(
            (d) => d.taskId.equals(taskId) & d.dependsOnId.equals(dependsOnId),
          ))
          .go();

  Future<bool> _reachable({
    required String from,
    required String target,
  }) async {
    final all = await _db.select(_db.taskDependencies).get();
    final edges = <String, List<String>>{};
    for (final d in all) {
      edges.putIfAbsent(d.taskId, () => []).add(d.dependsOnId);
    }
    final seen = <String>{};
    final stack = [from];
    while (stack.isNotEmpty) {
      final n = stack.removeLast();
      if (n == target) return true;
      if (seen.add(n)) stack.addAll(edges[n] ?? const []);
    }
    return false;
  }

  // ------------------------------------------------------------------ tags

  Future<void> setTags(String taskId, Iterable<String> tagIds) =>
      _db.transaction(() async {
        await (_db.delete(
          _db.taskTags,
        )..where((t) => t.taskId.equals(taskId))).go();
        for (final tagId in tagIds) {
          await _db
              .into(_db.taskTags)
              .insert(
                TaskTagsCompanion.insert(taskId: taskId, tagId: tagId),
                mode: InsertMode.insertOrIgnore,
              );
        }
        await _touch(taskId);
      });

  /// Adds one tag, leaving the task's other tags as they are (safe even when
  /// the caller's view of the tag list is out of date).
  Future<void> addTag(String taskId, String tagId) => _db.transaction(() async {
    await _db
        .into(_db.taskTags)
        .insert(
          TaskTagsCompanion.insert(taskId: taskId, tagId: tagId),
          mode: InsertMode.insertOrIgnore,
        );
    await _touch(taskId);
  });

  /// Removes one tag from the task (the tag itself is kept).
  Future<void> removeTag(String taskId, String tagId) =>
      _db.transaction(() async {
        await (_db.delete(
          _db.taskTags,
        )..where((t) => t.taskId.equals(taskId) & t.tagId.equals(tagId))).go();
        await _touch(taskId);
      });

  Future<void> _touch(String id) =>
      (_db.update(_t)..where((t) => t.id.equals(id))).write(
        TasksCompanion(updatedAt: Value(DateTime.now())),
      );

  Future<TaskDetail?> detail(String id) async {
    final task = await getTask(id);
    if (task == null) return null;
    return TaskDetail(
      task: task,
      subtasks: await watchSubtasks(id).first,
      tags: await watchTaskTags(id).first,
      dependsOn: await watchDependencies(id).first,
      project: task.projectId == null
          ? null
          : await (_db.select(
              _db.projects,
            )..where((p) => p.id.equals(task.projectId!))).getSingleOrNull(),
    );
  }
}

String? _blankToNull(String? s) =>
    (s == null || s.trim().isEmpty) ? null : s.trim();
