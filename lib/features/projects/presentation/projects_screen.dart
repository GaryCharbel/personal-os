import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/project_repository.dart';
import '../application/project_actions.dart';
import '../application/projects.dart';
import 'project_editor.dart';

/// Every project by status, with how far along its tasks are. Follows the
/// Work/Personal view.
class ProjectsScreen extends ConsumerWidget {
  const ProjectsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(projectsPageProvider);
    final showArchived = ref.watch(showArchivedProjectsProvider);
    void add() => showProjectEditor(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN): add,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): add,
      },
      child: Focus(
        autofocus: true,
        child: _page(context, ref, page, showArchived, add),
      ),
    );
  }

  Widget _page(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<ProjectsPage> page,
    bool showArchived,
    VoidCallback add,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: 'Projects',
          info:
              'Every project by status, with how many of its tasks are '
              'done and how many are overdue. Follows the Work/Personal '
              'view. Click one for its dashboard; edit it, move it to '
              'another status, or delete it (its tasks are kept), from '
              'its row. Archived '
              'projects are hidden until you show them. Add one with N.',
          actions: [
            IconButton(
              key: const Key('projects-show-archived'),
              isSelected: showArchived,
              tooltip: showArchived
                  ? 'Hide archived projects'
                  : 'Show archived projects',
              icon: const Icon(Icons.inventory_2_outlined, size: 20),
              selectedIcon: const Icon(Icons.inventory_2_rounded, size: 20),
              onPressed: () =>
                  ref.read(showArchivedProjectsProvider.notifier).toggle(),
            ),
            Tooltip(
              message: 'New project (N)',
              child: FilledButton.icon(
                key: const Key('projects-new'),
                onPressed: add,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New project'),
              ),
            ),
          ],
        ),
        Expanded(
          child: page.when(
            skipLoadingOnReload: true,
            loading: () => const LoadingState(),
            error: (e, _) => ErrorState(
              error: e,
              what: "Couldn't load your projects.",
              onRetry: () {
                ref.invalidate(projectsListProvider);
                ref.invalidate(projectProgressProvider);
              },
            ),
            data: (page) => page.groups.isEmpty
                ? EmptyState(
                    key: const Key('projects-empty'),
                    icon: Icons.folder_open_rounded,
                    title: page.archivedHidden > 0
                        ? 'Only archived projects'
                        : 'No projects yet',
                    message: page.archivedHidden > 0
                        ? 'Show them with the archive button above.'
                        : 'Add one with N, or from a task’s details.',
                  )
                : ListView(
                    key: const Key('projects-list'),
                    padding: const EdgeInsets.fromLTRB(
                      Insets.xxl,
                      0,
                      Insets.xxl,
                      Insets.xxl,
                    ),
                    children: [
                      for (final g in page.groups) ...[
                        _GroupCard(group: g),
                        const SizedBox(height: Insets.lg),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group});

  final ProjectGroup group;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return GlassCard(
      key: ValueKey('projects-group-${group.status.name}'),
      padding: const EdgeInsets.fromLTRB(
        Insets.lg,
        Insets.md,
        Insets.md,
        Insets.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                group.status.label,
                style: context.text.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: g.textPrimary,
                ),
              ),
              const SizedBox(width: Insets.sm),
              Pill(label: '${group.projects.length}'),
            ],
          ),
          const SizedBox(height: Insets.xs),
          for (final e in group.projects)
            _ProjectRow(project: e.project, progress: e.progress),
        ],
      ),
    );
  }
}

IconData _statusIcon(ProjectStatus s) => switch (s) {
  ProjectStatus.planning => Icons.edit_note_rounded,
  ProjectStatus.active => Icons.play_circle_outline_rounded,
  ProjectStatus.onHold => Icons.pause_circle_outline_rounded,
  ProjectStatus.completed => Icons.check_circle_outline_rounded,
  ProjectStatus.archived => Icons.inventory_2_outlined,
};

class _ProjectRow extends ConsumerWidget {
  const _ProjectRow({required this.project, required this.progress});

  final Project project;
  final ProjectProgress progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final p = project;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final allShown = ref.watch(environmentFilterProvider).environment == null;
    final faded =
        p.status == ProjectStatus.completed ||
        p.status == ProjectStatus.archived;
    final color = Color(p.color | 0xFF000000);
    final deadline = p.deadline?.toLocal();
    final late = isPastDeadline(p, today);
    final String? due;
    if (deadline == null) {
      due = null;
    } else {
      final day = formats.relativeDay(deadline, now: today);
      final word = const {'Today', 'Tomorrow', 'Yesterday'}.contains(day)
          ? day.toLowerCase()
          : day;
      due = late ? 'Was due $word' : 'Due $word';
    }
    final overdue = faded ? 0 : progress.overdue;
    final details = [
      if (allShown) p.environment.label,
      ?due,
      if (progress.total == 0)
        'No tasks yet'
      else if (progress.remaining == 0)
        progress.total == 1
            ? 'Its task is done'
            : 'All ${progress.total} tasks done'
      else if (progress.total == 1)
        '1 task left'
      else
        '${progress.remaining} of ${progress.total} tasks left',
      if (overdue > 0) '$overdue overdue',
    ].join(' · ');
    final warn = late || overdue > 0;
    final percent = (progress.ratio * 100).round();

    return Padding(
      key: ValueKey('project-${p.id}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: faded ? color.withValues(alpha: 0.45) : color,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: Insets.md),
          Expanded(
            // Clicking it opens its dashboard.
            child: Semantics(
              button: true,
              label: 'Open ${p.name}',
              child: InkWell(
                key: ValueKey('project-open-${p.id}'),
                borderRadius: BorderRadius.circular(Radii.sm),
                onTap: () => context.go(
                  Uri(
                    path: '/projects',
                    queryParameters: {'id': p.id},
                  ).toString(),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: faded ? g.textSecondary : g.textPrimary,
                            ),
                          ),
                        ),
                        if (p.priority != Priority.none) ...[
                          const SizedBox(width: Insets.sm),
                          PriorityDot(priority: p.priority),
                        ],
                      ],
                    ),
                    Tooltip(
                      message: details,
                      waitDuration: const Duration(milliseconds: 500),
                      child: Text(
                        details,
                        key: ValueKey('project-details-${p.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelMedium?.copyWith(
                          color: warn
                              ? AppPalette.warningText(isDark: g.isDark)
                              : g.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: Insets.md),
          Semantics(
            label: progress.total == 0
                ? 'No tasks'
                : '${progress.completed} of ${progress.total} tasks done',
            child: ExcludeSemantics(
              child: Row(
                children: [
                  SizedBox(
                    width: 120,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.sm),
                      child: LinearProgressIndicator(
                        key: ValueKey('project-progress-${p.id}'),
                        value: progress.ratio,
                        minHeight: 8,
                        color: faded ? color.withValues(alpha: 0.55) : color,
                        backgroundColor: g.textSecondary.withValues(
                          alpha: 0.18,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 52,
                    child: Text(
                      progress.total == 0 ? '–' : '$percent%',
                      textAlign: TextAlign.end,
                      style: context.text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: faded ? g.textSecondary : g.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: Insets.sm),
          IconButton(
            key: ValueKey('project-edit-${p.id}'),
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined, size: 20),
            onPressed: () => showProjectEditor(context, project: p),
          ),
          PopupMenuButton<ProjectStatus>(
            key: ValueKey('project-status-${p.id}'),
            tooltip: 'Move to another status',
            icon: const Icon(Icons.swap_horiz_rounded, size: 20),
            onSelected: (s) => ProjectActions.of(context).setStatus(p, s),
            itemBuilder: (_) => [
              for (final s in projectStatusOrder)
                if (s != p.status)
                  PopupMenuItem(
                    value: s,
                    child: Row(
                      children: [
                        Icon(_statusIcon(s), size: 18),
                        const SizedBox(width: Insets.sm),
                        Text(s.label),
                      ],
                    ),
                  ),
            ],
          ),
          IconButton(
            key: ValueKey('project-delete-${p.id}'),
            tooltip: 'Delete (its tasks are kept)',
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            onPressed: () => ProjectActions.of(context).delete(p),
          ),
        ],
      ),
    );
  }
}
