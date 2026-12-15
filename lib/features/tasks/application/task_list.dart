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

/// Every project (both environments), by id, for labels. Archived ones
/// too: a task keeps its project's name when the project is archived.
final projectsByIdProvider = StreamProvider<Map<String, Project>>(
  (ref) => ref
      .watch(projectRepositoryProvider)
      .watchAll(includeArchived: true)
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
  board('Board'),
  calendar('Calendar'),
  timeline('Timeline');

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

// --------------------------------------------------------------- calendar

/// First day of the month the task calendar shows.
class TaskCalendarMonthController extends Notifier<DateTime> {
  @override
  // Watching today re-anchors the calendar when the date changes (app left
  // open overnight).
  DateTime build() => ref.watch(todayProvider).startOfMonth;

  void set(DateTime month) => state = month.startOfMonth;
  void shift(int months) => state = DateTime(state.year, state.month + months);
}

final taskCalendarMonthProvider =
    NotifierProvider<TaskCalendarMonthController, DateTime>(
      TaskCalendarMonthController.new,
    );

/// The calendar grid: six weeks from the week containing the 1st.
DateTime calendarGridStart(DateTime month, int weekStart) =>
    month.startOfMonth.startOfWeek(weekStart);

/// Tasks due in the six-week grid, by local day key, earliest first. Same
/// filters as the list (date windows don't apply: the calendar is one).
final calendarTasksProvider = StreamProvider<Map<String, List<Task>>>((ref) {
  final env = ref.watch(environmentFilterProvider).environment;
  final filters = ref.watch(taskFiltersProvider);
  final month = ref.watch(taskCalendarMonthProvider);
  final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
  final start = calendarGridStart(month, weekStart);
  final query = queryFor(filters.copyWith(sort: TaskSort.deadline), env);
  return ref
      .watch(taskRepositoryProvider)
      .watch(
        TaskQuery(
          environment: query.environment,
          statuses: query.statuses,
          priorities: query.priorities,
          category: query.category,
          projectId: query.projectId,
          search: query.search,
          dueFrom: start,
          dueBefore: start.addDays(42),
          sort: TaskSort.deadline,
        ),
      )
      .map(tasksByDay);
});

/// [tasks] keyed by their local due day, keeping their order.
Map<String, List<Task>> tasksByDay(List<Task> tasks) {
  final days = <String, List<Task>>{};
  for (final t in tasks) {
    final due = t.dueAt;
    if (due == null) continue;
    days.putIfAbsent(dayKey(due.toLocal()), () => []).add(t);
  }
  return days;
}

// --------------------------------------------------------------- timeline

/// Days the timeline shows at once (fits the minimum window size).
const timelineDays = 14;

/// First day the timeline shows.
class TimelineStartController extends Notifier<DateTime> {
  @override
  // Re-anchors when the date or the week-start setting changes.
  DateTime build() => ref
      .watch(todayProvider)
      .startOfWeek(ref.watch(settingsProvider.select((s) => s.weekStart)));

  void shiftWeeks(int weeks) => state = state.addDays(7 * weeks);
  void toToday() => state = ref
      .read(todayProvider)
      .startOfWeek(ref.read(settingsProvider).weekStart);
}

final timelineStartProvider =
    NotifierProvider<TimelineStartController, DateTime>(
      TimelineStartController.new,
    );

/// Where a task's bar sits in a [days]-day window from [windowStart]: first
/// and last column (inclusive), and whether it runs past either edge. Null
/// when the task has no dates or lies outside the window. A task with only
/// one of start/due is a one-day bar on that day.
({int first, int last, bool clippedStart, bool clippedEnd})? timelineSpan(
  Task t,
  DateTime windowStart,
  int days,
) {
  final from = (t.startDate ?? t.dueAt)?.toLocal().startOfDay;
  final to = (t.dueAt ?? t.startDate)?.toLocal().startOfDay;
  if (from == null || to == null) return null;
  final a = from.isAfter(to) ? to : from;
  final b = from.isAfter(to) ? from : to;
  int index(DateTime d) => DateTime.utc(d.year, d.month, d.day)
      .difference(
        DateTime.utc(windowStart.year, windowStart.month, windowStart.day),
      )
      .inDays;
  final first = index(a);
  final last = index(b);
  if (last < 0 || first >= days) return null;
  return (
    first: first.clamp(0, days - 1),
    last: last.clamp(0, days - 1),
    clippedStart: first < 0,
    clippedEnd: last >= days,
  );
}

/// Tasks with a bar in the timeline window, ordered by where they start.
final timelineTasksProvider = StreamProvider<List<Task>>((ref) {
  final env = ref.watch(environmentFilterProvider).environment;
  final filters = ref.watch(taskFiltersProvider);
  final start = ref.watch(timelineStartProvider);
  final query = queryFor(filters.copyWith(sort: TaskSort.deadline), env);
  return ref.watch(taskRepositoryProvider).watch(query).map((tasks) {
    // Each span computed once, then sorted.
    final inWindow = [
      for (final t in tasks)
        if (timelineSpan(t, start, timelineDays) case final span?) (t, span),
    ];
    inWindow.sort((a, b) {
      final c = a.$2.first.compareTo(b.$2.first);
      return c != 0 ? c : a.$2.last.compareTo(b.$2.last);
    });
    return [for (final (t, _) in inWindow) t];
  });
});

// -------------------------------------------------------- multi-select

/// Tasks selected for a bulk action (Ctrl/Shift-click in the list). Separate
/// from the one task open in the details.
class MultiSelection extends Notifier<Set<String>> {
  /// Where a Shift-click range starts.
  String? _anchor;

  @override
  Set<String> build() => const {};

  void toggle(String id) {
    _anchor = id;
    state = state.contains(id) ? ({...state}..remove(id)) : {...state, id};
  }

  /// Selects from the last clicked task to [id], in [order] (the list as
  /// shown), adding to what's selected.
  void range(String id, List<String> order) {
    final from = _anchor == null ? -1 : order.indexOf(_anchor!);
    final to = order.indexOf(id);
    if (from == -1 || to == -1) return toggle(id);
    final (a, b) = from <= to ? (from, to) : (to, from);
    state = {...state, ...order.sublist(a, b + 1)};
  }

  void selectAll(Iterable<String> ids) {
    state = ids.toSet();
    _anchor = null;
  }

  /// Clears the selection. [anchor] is where a following Shift-click range
  /// starts (the task that was just clicked).
  void clear({String? anchor}) {
    state = const {};
    _anchor = anchor;
  }
}

final multiSelectionProvider = NotifierProvider<MultiSelection, Set<String>>(
  MultiSelection.new,
);

/// taskId → number of attached files.
final attachmentCountsProvider = StreamProvider<Map<String, int>>(
  (ref) => ref.watch(attachmentRepositoryProvider).watchCounts(EntityType.task),
);

/// Tasks waiting on at least one unfinished task.
final blockedIdsProvider = StreamProvider<Set<String>>(
  (ref) => ref.watch(taskRepositoryProvider).watchBlockedIds(),
);

/// The task open in the details panel.
class SelectedTaskController extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

final selectedTaskProvider = NotifierProvider<SelectedTaskController, String?>(
  SelectedTaskController.new,
);
