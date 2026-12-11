import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/task_repository.dart';

/// Date window filter for the task list.
enum DuePreset {
  any('Any date'),
  overdue('Overdue'),
  today('Today'),
  week('Next 7 days'),
  noDate('No date');

  const DuePreset(this.label);
  final String label;
}

/// Sections of the task list, in display order.
enum TaskGroup {
  overdue('Overdue'),
  today('Today'),
  upcoming('Upcoming'),
  noDate('No date'),
  completed('Completed');

  const TaskGroup(this.label);
  final String label;
}

/// Where a task belongs in the list at [now]. A task with a time is overdue
/// once that time has passed; a date-only task only once its day is over.
TaskGroup groupFor(Task t, DateTime now) {
  if (!t.status.isOpen) return TaskGroup.completed;
  final due = t.dueAt?.toLocal();
  if (due == null) return TaskGroup.noDate;
  final today = now.startOfDay;
  if (t.hasDueTime ? due.isBefore(now) : due.startOfDay.isBefore(today)) {
    return TaskGroup.overdue;
  }
  if (due.startOfDay == today) return TaskGroup.today;
  return TaskGroup.upcoming;
}

/// Whether [t] passes the date window [preset] at [now].
bool matchesDue(Task t, DuePreset preset, DateTime now) {
  final group = groupFor(t, now);
  final due = t.dueAt?.toLocal();
  return switch (preset) {
    DuePreset.any => true,
    DuePreset.overdue => group == TaskGroup.overdue,
    DuePreset.today => group == TaskGroup.overdue || group == TaskGroup.today,
    DuePreset.week =>
      due != null && due.isBefore(now.startOfDay.addDays(7)) && t.status.isOpen,
    DuePreset.noDate => due == null,
  };
}

/// Filters and sorting of the task list (per session; the environment comes
/// from the shared ALL | WORK | PERSONAL toggle).
@immutable
class TaskFilters {
  const TaskFilters({
    this.search = '',
    this.priorities = const {},
    this.category,
    this.projectId,
    this.due = DuePreset.any,
    this.sort = TaskSort.manual,
    this.showCompleted = false,
  });

  final String search;
  final Set<Priority> priorities;
  final String? category;
  final String? projectId;
  final DuePreset due;
  final TaskSort sort;
  final bool showCompleted;

  /// Anything narrowing the list (sorting and "show completed" don't count).
  bool get isNarrowed =>
      search.trim().isNotEmpty ||
      priorities.isNotEmpty ||
      category != null ||
      projectId != null ||
      due != DuePreset.any;

  TaskFilters copyWith({
    String? search,
    Set<Priority>? priorities,
    String? Function()? category,
    String? Function()? projectId,
    DuePreset? due,
    TaskSort? sort,
    bool? showCompleted,
  }) => TaskFilters(
    search: search ?? this.search,
    priorities: priorities ?? this.priorities,
    category: category != null ? category() : this.category,
    projectId: projectId != null ? projectId() : this.projectId,
    due: due ?? this.due,
    sort: sort ?? this.sort,
    showCompleted: showCompleted ?? this.showCompleted,
  );

  @override
  bool operator ==(Object other) =>
      other is TaskFilters &&
      other.search == search &&
      setEquals(other.priorities, priorities) &&
      other.category == category &&
      other.projectId == projectId &&
      other.due == due &&
      other.sort == sort &&
      other.showCompleted == showCompleted;

  @override
  int get hashCode => Object.hash(
    search,
    Object.hashAllUnordered(priorities),
    category,
    projectId,
    due,
    sort,
    showCompleted,
  );
}

class TaskFiltersController extends Notifier<TaskFilters> {
  @override
  TaskFilters build() => const TaskFilters();

  void update(TaskFilters Function(TaskFilters f) change) =>
      state = change(state);

  /// Clears everything that narrows the list, keeping sort and "show
  /// completed".
  void clear() =>
      state = TaskFilters(sort: state.sort, showCompleted: state.showCompleted);
}

final taskFiltersProvider =
    NotifierProvider<TaskFiltersController, TaskFilters>(
      TaskFiltersController.new,
    );

/// The repository query for [filters] in [env] (date windows are applied
/// afterwards, see [matchesDue]).
TaskQuery queryFor(TaskFilters filters, LifeEnvironment? env) => TaskQuery(
  environment: env,
  statuses: filters.showCompleted
      ? null
      : TaskStatus.values.where((s) => s.isOpen).toSet(),
  priorities: filters.priorities.isEmpty ? null : filters.priorities,
  category: filters.category,
  projectId: filters.projectId,
  search: filters.search.trim().isEmpty ? null : filters.search.trim(),
  sort: filters.sort,
);

/// The tasks the list shows: current environment, filters and date window.
final visibleTasksProvider = StreamProvider<List<Task>>((ref) {
  final env = ref.watch(environmentFilterProvider).environment;
  final filters = ref.watch(taskFiltersProvider);
  final repo = ref.watch(taskRepositoryProvider);
  // Date windows depend on the time (a task becomes overdue, midnight moves
  // "today"), so re-evaluate as the clock ticks, not only when data changes.
  final now = filters.due == DuePreset.any ? null : ref.watch(nowProvider);
  return repo.watch(queryFor(filters, env)).map((tasks) {
    if (now == null) return tasks;
    return [
      for (final t in tasks)
        if (matchesDue(t, filters.due, now)) t,
    ];
  });
});

/// [tasks] split into list sections, in order, skipping empty ones.
List<(TaskGroup, List<Task>)> groupTasks(List<Task> tasks, DateTime now) {
  final groups = <TaskGroup, List<Task>>{};
  for (final t in tasks) {
    groups.putIfAbsent(groupFor(t, now), () => []).add(t);
  }
  return [
    for (final g in TaskGroup.values)
      if (groups[g] case final list?) (g, list),
  ];
}

/// taskId → tags, for rendering rows.
final taskTagsProvider = StreamProvider<Map<String, List<Tag>>>(
  (ref) => ref.watch(taskRepositoryProvider).watchAllTaskTags(),
);

/// taskId → (done, total) subtasks.
final subtaskProgressProvider = StreamProvider<Map<String, (int, int)>>(
  (ref) => ref.watch(taskRepositoryProvider).watchSubtaskProgress(),
);

/// Every project (both environments), by id, for labels.
final projectsByIdProvider = StreamProvider<Map<String, Project>>(
  (ref) => ref
      .watch(projectRepositoryProvider)
      .watchAll()
      .map((list) => {for (final p in list) p.id: p}),
);

/// Projects in one environment, for pickers and filters.
final projectsInProvider =
    StreamProvider.family<List<Project>, LifeEnvironment?>(
      (ref, env) =>
          ref.watch(projectRepositoryProvider).watchAll(environment: env),
    );

/// Categories used in one environment.
final categoriesInProvider =
    StreamProvider.family<List<String>, LifeEnvironment?>(
      (ref, env) => ref.watch(taskRepositoryProvider).watchCategories(env),
    );

/// Tags in one environment.
final tagsInProvider = StreamProvider.family<List<Tag>, LifeEnvironment?>(
  (ref, env) => ref.watch(tagRepositoryProvider).watchAll(environment: env),
);

// ------------------------------------------------------------------ views

enum TaskView {
  list('List'),
  board('Board');

  const TaskView(this.label);
  final String label;
}

class TaskViewController extends Notifier<TaskView> {
  @override
  TaskView build() => TaskView.list;

  void set(TaskView view) => state = view;
}

final taskViewProvider = NotifierProvider<TaskViewController, TaskView>(
  TaskViewController.new,
);

// ------------------------------------------------------------------ board

/// Completed tasks stay on the board this many days, so the column doesn't
/// grow forever (the list's "Completed" filter shows all of them).
const boardCompletedDays = 14;

/// Tasks split into board columns ([TaskStatus.board] order), each in its
/// manual order. Completed tasks older than [boardCompletedDays] are left
/// out.
Map<TaskStatus, List<Task>> boardColumns(List<Task> tasks, DateTime now) {
  final since = now.startOfDay.addDays(-boardCompletedDays);
  final columns = {for (final s in TaskStatus.board) s: <Task>[]};
  for (final t in tasks) {
    final column = columns[t.status];
    if (column == null) continue; // archived
    if (t.status == TaskStatus.completed &&
        (t.completedAt == null || t.completedAt!.toLocal().isBefore(since))) {
      continue;
    }
    column.add(t);
  }
  for (final c in columns.values) {
    c.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  }
  return columns;
}

/// The board: every status, the same filters as the list (its sort and
/// "show completed" don't apply: the board is in manual order).
final boardTasksProvider = StreamProvider<Map<TaskStatus, List<Task>>>((ref) {
  final env = ref.watch(environmentFilterProvider).environment;
  final filters = ref.watch(taskFiltersProvider);
  final repo = ref.watch(taskRepositoryProvider);
  // Rebuilding this provider restarts the query and the board's columns
  // (losing a half-typed quick add or a drag), so depend on time only as
  // much as needed: the day for the Completed window, the minute only when a
  // date filter is on.
  final today = ref.watch(todayProvider);
  final now = filters.due == DuePreset.any ? null : ref.watch(nowProvider);
  final query = queryFor(
    filters.copyWith(showCompleted: true, sort: TaskSort.manual),
    env,
  );
  return repo.watch(query).map((tasks) {
    final visible = now == null
        ? tasks
        : [
            for (final t in tasks)
              if (matchesDue(t, filters.due, now)) t,
          ];
    return boardColumns(visible, today);
  });
});

/// Sort orders for dropping [movingId] at [index] of [column] (the slot
/// before the card currently at [index]; `column.length` = the end). Index is
/// counted with the moving card still in the column, as the user sees it.
/// Returns the card that will be above (`after`) and below (`before`), the
/// values [TaskRepository.move] expects.
({double? after, double? before}) neighboursAt(
  List<Task> column,
  int index,
  String movingId,
) {
  final from = column.indexWhere((t) => t.id == movingId);
  final others = [
    for (final t in column)
      if (t.id != movingId) t,
  ];
  // Taking the card out shifts every slot below it up by one.
  final i = (from != -1 && from < index ? index - 1 : index).clamp(
    0,
    others.length,
  );
  return (
    after: i > 0 ? others[i - 1].sortOrder : null,
    before: i < others.length ? others[i].sortOrder : null,
  );
}

/// The task open in the details panel.
class SelectedTaskController extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

final selectedTaskProvider = NotifierProvider<SelectedTaskController, String?>(
  SelectedTaskController.new,
);
