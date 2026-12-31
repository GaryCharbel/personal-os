import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/project_repository.dart';
import '../../notes/presentation/project_linked_notes.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/task_details_host.dart';
import '../application/project_dashboard.dart';
import '../application/projects.dart';
import 'milestones_card.dart';
import 'project_editor.dart';
import 'project_notes_card.dart';

/// One project's dashboard: how far along it is, its open tasks, and what
/// happened to it.
class ProjectScreen extends ConsumerStatefulWidget {
  const ProjectScreen({super.key, required this.projectId});

  final String projectId;

  @override
  ConsumerState<ProjectScreen> createState() => _ProjectScreenState();
}

class _ProjectScreenState extends ConsumerState<ProjectScreen>
    with TaskDetailsHost {
  @override
  void initState() {
    super.initState();
    initTaskDetails();
  }

  @override
  void dispose() {
    disposeTaskDetails();
    super.dispose();
  }

  void _back() => context.go('/projects');

  @override
  Widget build(BuildContext context) {
    listenTaskDetails();
    final project = ref.watch(projectProvider(widget.projectId));
    final back = IconButton(
      key: const Key('project-back'),
      tooltip: 'All projects',
      icon: const Icon(Icons.arrow_back_rounded),
      onPressed: _back,
    );
    return project.when(
      skipLoadingOnReload: true,
      loading: () => const LoadingState(),
      error: (e, _) => ErrorState(
        error: e,
        what: "Couldn't load this project.",
        onRetry: () => ref.invalidate(projectProvider(widget.projectId)),
      ),
      data: (p) {
        if (p == null || p.deletedAt != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(title: 'Project', leading: back),
              Expanded(
                child: EmptyState(
                  key: const Key('project-gone'),
                  icon: Icons.folder_off_rounded,
                  title: 'This project no longer exists',
                  message:
                      'It was deleted. Its tasks are still in Tasks, and '
                      'its notes in Notes.',
                  action: FilledButton(
                    onPressed: _back,
                    child: const Text('All projects'),
                  ),
                ),
              ),
            ],
          );
        }
        return _dashboard(p, back);
      },
    );
  }

  Widget _dashboard(Project p, Widget back) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    // The task numbers, once they're in: never "No tasks yet" while they
    // load, or when they couldn't be loaded.
    final numbers = ref.watch(projectProgressProvider);
    final progress = numbers.value?[p.id] ?? ProjectProgress.empty;
    final closed =
        p.status == ProjectStatus.completed ||
        p.status == ProjectStatus.archived;
    final overdue = closed ? 0 : progress.overdue;
    final late = isPastDeadline(p, today);
    final deadline = p.deadline?.toLocal();
    // (a finished project's deadline is in the past tense too, unalarmed)
    final passed =
        deadline != null &&
        DateTime(deadline.year, deadline.month, deadline.day).isBefore(today);
    final start = p.startDate?.toLocal();
    // "today", "tomorrow", "Friday", "25 Dec", "10 Jan 2027".
    String day(DateTime d) {
      final word = formats.relativeDay(d, now: today);
      return const {'Today', 'Tomorrow', 'Yesterday'}.contains(word)
          ? word.toLowerCase()
          : word;
    }

    final dates = [
      p.environment.label,
      if (start != null)
        '${start.isAfter(today) ? 'Starts' : 'Started'} ${day(start)}',
      if (deadline != null) '${passed ? 'Was due' : 'Due'} ${day(deadline)}',
      if (p.priority != Priority.none) '${p.priority.label} priority',
    ].join(' · ');
    final tiles = [
      StatTile(
        key: const Key('project-tile-progress'),
        label: 'Progress',
        value: progress.total == 0 ? '–' : '${(progress.ratio * 100).round()}%',
        footnote: progress.total == 0
            ? 'No tasks yet'
            : '${progress.completed} of ${progress.total} tasks',
        icon: Icons.donut_large_rounded,
        color: Color(p.color | 0xFF000000),
      ),
      StatTile(
        key: const Key('project-tile-completed'),
        label: 'Completed',
        value: '${progress.completed}',
        icon: Icons.check_circle_rounded,
        color: AppPalette.success,
      ),
      StatTile(
        key: const Key('project-tile-remaining'),
        label: 'Remaining',
        value: '${progress.remaining}',
        icon: Icons.radio_button_unchecked_rounded,
      ),
      StatTile(
        key: const Key('project-tile-overdue'),
        label: 'Overdue',
        value: '$overdue',
        icon: Icons.error_outline_rounded,
        color: overdue > 0 ? AppPalette.danger : null,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: p.name,
          leading: back,
          info:
              'How far along the project is, its milestones, its open '
              'tasks (soonest '
              'deadline first; click one for its details) and what '
              'happened to it. Add a task to it from the task’s details.',
          actions: [
            Pill(
              label: p.status.label,
              color: late ? AppPalette.warning : null,
              textColor: late ? AppPalette.warningText(isDark: g.isDark) : null,
              // In the page header, straight on the page.
              onCard: false,
            ),
            Tooltip(
              message: 'Change its name, status, dates, colour…',
              child: OutlinedButton.icon(
                key: const Key('project-edit'),
                onPressed: () => showProjectEditor(context, project: p),
                icon: const Icon(Icons.edit_rounded, size: 18),
                label: const Text('Edit'),
              ),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            key: const Key('project-dashboard'),
            padding: const EdgeInsets.fromLTRB(
              Insets.xxl,
              0,
              Insets.xxl,
              Insets.xxl,
            ),
            children: [
              Text(
                dates,
                key: const Key('project-dates'),
                style: context.text.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: late
                      ? AppPalette.warningText(isDark: g.isDark)
                      : g.textSecondary,
                ),
              ),
              if (p.description.trim().isNotEmpty) ...[
                const SizedBox(height: Insets.xs),
                Text(
                  p.description.trim(),
                  key: const Key('project-description-text'),
                  style: context.text.bodyMedium,
                ),
              ],
              const SizedBox(height: Insets.lg),
              if (!numbers.hasValue)
                SizedBox(
                  key: const Key('project-tiles-pending'),
                  height: 120,
                  child: numbers.hasError
                      ? ErrorState(
                          error: numbers.error!,
                          what: "Couldn't load this project's numbers.",
                          onRetry: () =>
                              ref.invalidate(projectProgressProvider),
                        )
                      : const LoadingState(),
                )
              else
                // As many tiles per row as fit (no overflow at 1100x700).
                LayoutBuilder(
                  builder: (context, c) {
                    const gap = Insets.md;
                    final perRow = c.maxWidth >= 4 * 180 + 3 * gap ? 4 : 2;
                    return Column(
                      children: [
                        for (var i = 0; i < tiles.length; i += perRow) ...[
                          if (i > 0) const SizedBox(height: gap),
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final (j, t)
                                    in tiles.skip(i).take(perRow).indexed) ...[
                                  if (j > 0) const SizedBox(width: gap),
                                  Expanded(child: t),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              const SizedBox(height: Insets.lg),
              MilestonesCard(projectId: p.id),
              const SizedBox(height: Insets.lg),
              _OpenTasks(
                projectId: p.id,
                remaining: numbers.hasValue ? progress.remaining : null,
              ),
              const SizedBox(height: Insets.lg),
              ProjectNotesCard(project: p),
              const SizedBox(height: Insets.lg),
              ProjectLinkedNotes(project: p),
              const SizedBox(height: Insets.lg),
              _Activity(projectId: p.id),
            ],
          ),
        ),
      ],
    );
  }
}

class _OpenTasks extends ConsumerWidget {
  const _OpenTasks({required this.projectId, required this.remaining});

  final String projectId;

  /// Every open task of the project (the list shows the first ones);
  /// null while that isn't known.
  final int? remaining;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final tasks = ref.watch(projectOpenTasksProvider(projectId));
    final formats = ref.watch(dateFormatsProvider);
    final now = ref.watch(nowProvider);
    return SectionCard(
      key: const Key('project-tasks'),
      title: 'Open tasks',
      info: 'What’s left to do, soonest deadline first',
      child: tasks.when(
        skipLoadingOnReload: true,
        loading: () => const LoadingState(),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load this project's tasks.",
          onRetry: () => ref.invalidate(projectOpenTasksProvider(projectId)),
        ),
        data: (tasks) => tasks.isEmpty
            ? const EmptyState(
                key: Key('project-tasks-empty'),
                compact: true,
                icon: Icons.task_alt_rounded,
                title: 'Nothing open',
                message: 'Add a task to this project from the task’s details.',
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final t in tasks)
                    _TaskRow(
                      task: t,
                      due: t.dueAt == null
                          ? null
                          : formats.due(
                              t.dueAt!,
                              hasTime: t.hasDueTime,
                              now: now,
                            ),
                      late: groupFor(t, now) == TaskGroup.overdue,
                    ),
                  if (remaining case final all? when all > tasks.length)
                    Padding(
                      key: const Key('project-tasks-more'),
                      padding: const EdgeInsets.only(top: Insets.xs),
                      child: Text(
                        'And ${all - tasks.length} more in Tasks',
                        style: context.text.labelMedium?.copyWith(
                          color: g.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _TaskRow extends ConsumerWidget {
  const _TaskRow({required this.task, required this.due, required this.late});

  final Task task;
  final String? due;
  final bool late;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    return Semantics(
      button: true,
      child: InkWell(
        key: ValueKey('project-task-${task.id}'),
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: () => ref.read(selectedTaskProvider.notifier).select(task.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Insets.xs,
            vertical: 6,
          ),
          child: Row(
            children: [
              PriorityDot(priority: task.priority),
              const SizedBox(width: Insets.md),
              Expanded(
                child: Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: g.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: Insets.md),
              Text(
                due == null
                    ? task.status.label
                    : '${late ? 'Overdue · ' : ''}$due',
                style: context.text.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: late
                      ? AppPalette.warningText(isDark: g.isDark)
                      : g.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Activity extends ConsumerWidget {
  const _Activity({required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final activity = ref.watch(projectActivityProvider(projectId));
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    return SectionCard(
      key: const Key('project-activity'),
      title: 'Activity',
      info:
          'The last $dashboardActivityLimit things that happened to the '
          'project and its tasks, newest first',
      child: activity.when(
        skipLoadingOnReload: true,
        loading: () => const LoadingState(),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load this project's history.",
          onRetry: () => ref.invalidate(projectActivityProvider(projectId)),
        ),
        data: (entries) => entries.isEmpty
            ? const EmptyState(
                compact: true,
                icon: Icons.history_rounded,
                title: 'Nothing yet',
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final a in entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Insets.xs,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              activityLine(a),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodyMedium,
                            ),
                          ),
                          const SizedBox(width: Insets.md),
                          Text(
                            '${formats.relativeDay(a.createdAt, now: today)} '
                            '${formats.time(a.createdAt.toLocal())}',
                            style: context.text.labelMedium?.copyWith(
                              color: g.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
