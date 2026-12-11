import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../capture/presentation/quick_capture_dialog.dart';
import '../application/task_actions.dart';
import '../application/task_list.dart';
import 'task_detail_panel.dart';
import 'widgets/bulk_bar.dart';
import 'widgets/task_board.dart';
import 'widgets/task_calendar.dart';
import 'widgets/task_filter_bar.dart';
import 'widgets/task_row.dart';
import 'widgets/task_timeline.dart';

/// Ctrl+N: focus the add bar.
class NewTaskIntent extends Intent {
  const NewTaskIntent();
}

/// Ctrl+A: select every task shown (list view).
class SelectAllTasksIntent extends Intent {
  const SelectAllTasksIntent();
}

/// Escape: clear the multi-selection.
class ClearSelectionIntent extends Intent {
  const ClearSelectionIntent();
}

/// True while the user is typing in a text field: then Ctrl+A and Escape
/// belong to the field (select its text, dismiss), not to the task list.
bool _editingText() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context != null &&
      (context.widget is EditableText ||
          context.findAncestorWidgetOfExactType<EditableText>() != null);
}

/// A shortcut action that steps aside (lets the key through) while a text
/// field has focus.
class _ListAction<T extends Intent> extends CallbackAction<T> {
  _ListAction({required super.onInvoke});

  @override
  bool isEnabled(T intent) => !_editingText();

  @override
  bool consumesKey(T intent) => !_editingText();
}

class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key});

  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  final _addFocus = FocusNode(debugLabel: 'add task');
  late final RightPanelOverride _panel;

  /// What this screen put in the side panel (cleared only by this screen).
  Widget? _shown;

  @override
  void initState() {
    super.initState();
    _panel = ref.read(rightPanelOverrideProvider.notifier);
    // Reopening the screen keeps the task that was open.
    final open = ref.read(selectedTaskProvider);
    if (open != null) {
      _shown = TaskDetailPanel(taskId: open);
      scheduleMicrotask(() => _panel.show(_shown));
    }
  }

  @override
  void dispose() {
    _addFocus.dispose();
    // The details belong to this screen: leaving it restores the normal
    // panel. Providers can't change while the tree is being torn down.
    final shown = _shown;
    scheduleMicrotask(() => _panel.clearIf(shown));
    super.dispose();
  }

  /// True when opening a task's details is what opened the floating panel
  /// (narrow windows): closing the details closes it again.
  bool _openedOverlay = false;

  void _showDetails(String? id) {
    _shown = id == null ? null : TaskDetailPanel(taskId: id);
    _panel.show(_shown);
    if (id == null) {
      if (_openedOverlay) {
        _openedOverlay = false;
        ref.read(panelOverlayProvider.notifier).close();
      }
      return;
    }
    // Make sure the panel is visible.
    final width = MediaQuery.sizeOf(context).width;
    if (width >= panelDockMinWidth) {
      if (!ref.read(settingsProvider).rightPanelOpen) {
        ref
            .read(settingsProvider.notifier)
            .update((s) => s.copyWith(rightPanelOpen: true));
      }
    } else if (!ref.read(panelOverlayProvider)) {
      ref.read(panelOverlayProvider.notifier).toggle();
      _openedOverlay = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(selectedTaskProvider, (_, id) => _showDetails(id));
    // Closed by hand (its own button, or the window got wide): it's no
    // longer ours to close.
    ref.listen(panelOverlayProvider, (_, open) {
      if (!open) _openedOverlay = false;
    });
    final view = ref.watch(taskViewProvider);
    // A selection belongs to what's on screen: switching view or
    // environment drops it.
    ref.listen(taskViewProvider, (_, _) {
      ref.read(multiSelectionProvider.notifier).clear();
    });
    ref.listen(environmentFilterProvider, (_, _) {
      ref.read(multiSelectionProvider.notifier).clear();
    });
    // Also when the filters change: tasks hidden by a filter shouldn't stay
    // selected and pop back up later.
    ref.listen(taskFiltersProvider, (_, _) {
      ref.read(multiSelectionProvider.notifier).clear();
    });
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.keyN, control: true):
            NewTaskIntent(),
        SingleActivator(LogicalKeyboardKey.keyA, control: true):
            SelectAllTasksIntent(),
        SingleActivator(LogicalKeyboardKey.keyA, meta: true):
            SelectAllTasksIntent(),
        SingleActivator(LogicalKeyboardKey.escape): ClearSelectionIntent(),
      },
      child: Actions(
        actions: {
          NewTaskIntent: CallbackAction<NewTaskIntent>(
            onInvoke: (_) => _addFocus.requestFocus(),
          ),
          // Text fields handle Ctrl+A / Escape themselves when focused.
          SelectAllTasksIntent: _ListAction<SelectAllTasksIntent>(
            onInvoke: (_) {
              if (ref.read(taskViewProvider) != TaskView.list) return null;
              final shown = ref.read(visibleTasksProvider).value ?? const [];
              ref
                  .read(multiSelectionProvider.notifier)
                  .selectAll(shown.map((t) => t.id));
              return null;
            },
          ),
          ClearSelectionIntent: _ListAction<ClearSelectionIntent>(
            onInvoke: (_) {
              ref.read(multiSelectionProvider.notifier).clear();
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: 'Tasks',
                info:
                    'Add with Ctrl+N and Enter. Click a task to edit it; '
                    'right-click for more. On the board, drag cards between '
                    'columns.',
                actions: [
                  IconButton.filledTonal(
                    key: const Key('open-quick-capture'),
                    tooltip:
                        'Quick capture (Ctrl+Space): type a task the way '
                        'you’d say it, check what was understood, add it',
                    onPressed: () => showQuickCapture(context),
                    icon: const Icon(Icons.bolt_rounded),
                  ),
                  const SizedBox(width: Insets.md),
                  SegmentToggle<TaskView>(
                    value: view,
                    onChanged: ref.read(taskViewProvider.notifier).set,
                    options: const [
                      SegmentOption(
                        TaskView.list,
                        'List',
                        icon: Icons.view_list_rounded,
                        tooltip: 'List grouped by due date',
                      ),
                      SegmentOption(
                        TaskView.board,
                        'Board',
                        icon: Icons.view_kanban_rounded,
                        tooltip: 'Board with a column per status',
                      ),
                      SegmentOption(
                        TaskView.calendar,
                        'Calendar',
                        icon: Icons.calendar_month_rounded,
                        tooltip: 'Month calendar; drag a task to another day',
                      ),
                      SegmentOption(
                        TaskView.timeline,
                        'Timeline',
                        icon: Icons.view_timeline_rounded,
                        tooltip: 'Two weeks of start-to-due bars',
                      ),
                    ],
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Insets.xxl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AddTaskBar(focusNode: _addFocus),
                    const SizedBox(height: Insets.md),
                    const TaskFilterBar(),
                  ],
                ),
              ),
              const SizedBox(height: Insets.md),
              Expanded(
                child: switch (view) {
                  TaskView.list => const _TaskList(),
                  TaskView.board => const TaskBoard(),
                  TaskView.calendar => const TaskCalendar(),
                  TaskView.timeline => const TaskTimeline(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The always-visible "type a task, press Enter" field.
class AddTaskBar extends ConsumerStatefulWidget {
  const AddTaskBar({super.key, required this.focusNode});
  final FocusNode focusNode;

  @override
  ConsumerState<AddTaskBar> createState() => _AddTaskBarState();
}

class _AddTaskBarState extends ConsumerState<AddTaskBar> {
  final _controller = TextEditingController();

  /// Chosen environment when the view shows ALL (otherwise the view's).
  LifeEnvironment? _chosen;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  LifeEnvironment get _environment =>
      ref.read(environmentFilterProvider).environment ??
      _chosen ??
      ref.read(settingsProvider).defaultCaptureEnvironment;

  Future<void> _submit() async {
    if (_busy || _controller.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final id = await TaskActions.of(
      context,
    ).create(context, _controller.text, _environment);
    if (!mounted) return;
    setState(() => _busy = false);
    if (id != null) {
      _controller.clear();
      widget.focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewEnv = ref.watch(environmentFilterProvider).environment;
    final env =
        viewEnv ??
        _chosen ??
        ref.watch(settingsProvider).defaultCaptureEnvironment;
    return GlassSurface(
      padding: const EdgeInsets.symmetric(horizontal: Insets.md),
      radius: Radii.md,
      child: Row(
        children: [
          Icon(Icons.add_rounded, color: context.glass.accent),
          const SizedBox(width: Insets.sm),
          Expanded(
            child: TextField(
              key: const Key('add-task-field'),
              controller: _controller,
              focusNode: widget.focusNode,
              enabled: !_busy,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                hintText:
                    'Add a ${env.label.toLowerCase()} task and press Enter',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
          if (viewEnv == null)
            Tooltip(
              message: 'Which environment new tasks go to',
              child: EnvironmentToggle(
                value: env == LifeEnvironment.work
                    ? EnvironmentFilter.work
                    : EnvironmentFilter.personal,
                includeAll: false,
                onChanged: (f) => setState(() => _chosen = f.environment),
              ),
            ),
        ],
      ),
    );
  }
}

class _TaskList extends ConsumerWidget {
  const _TaskList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(visibleTasksProvider);
    final filters = ref.watch(taskFiltersProvider);
    return tasks.when(
      // Keep the list on screen while a filter change reloads it.
      skipLoadingOnReload: true,
      loading: () => const LoadingState(),
      error: (e, _) => ErrorState(
        error: e,
        what: "Your tasks couldn't be loaded.",
        onRetry: () => ref.invalidate(visibleTasksProvider),
      ),
      data: (list) {
        if (list.isEmpty) {
          return filters.isNarrowed
              ? EmptyState(
                  icon: Icons.filter_alt_off_rounded,
                  title: 'No tasks match these filters',
                  action: TextButton.icon(
                    onPressed: () =>
                        ref.read(taskFiltersProvider.notifier).clear(),
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    label: const Text('Clear filters'),
                  ),
                )
              : const EmptyState(
                  icon: Icons.task_alt_rounded,
                  title: 'Nothing to do yet',
                  message:
                      'Type a task in the bar above and press Enter. '
                      'Ctrl+N jumps there from anywhere on this page.',
                );
        }
        final groups = groupTasks(list, ref.watch(nowProvider));
        final order = [
          for (final (_, items) in groups)
            for (final t in items) t.id,
        ];
        final multi = ref.watch(multiSelectionProvider);
        final picked = [
          for (final t in list)
            if (multi.contains(t.id)) t,
        ];
        final tags = ref.watch(taskTagsProvider).value ?? const {};
        final progress = ref.watch(subtaskProgressProvider).value ?? const {};
        final projects = ref.watch(projectsByIdProvider).value ?? const {};
        final selected = ref.watch(selectedTaskProvider);
        final showEnv =
            ref.watch(environmentFilterProvider).environment == null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (picked.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Insets.xxl,
                  0,
                  Insets.xxl,
                  Insets.sm,
                ),
                child: BulkBar(tasks: picked),
              ),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  for (final (group, items) in groups) ...[
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        Insets.xxl,
                        Insets.md,
                        Insets.xxl,
                        Insets.sm,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _GroupHeader(group: group, count: items.length),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Insets.xxl,
                      ),
                      sliver: SliverList.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: Insets.sm),
                        itemBuilder: (context, i) {
                          final t = items[i];
                          return TaskRow(
                            key: ValueKey(t.id),
                            task: t,
                            group: group,
                            tags: tags[t.id] ?? const [],
                            progress: progress[t.id],
                            project: t.projectId == null
                                ? null
                                : projects[t.projectId],
                            selected: t.id == selected,
                            showEnvironment: showEnv,
                            order: order,
                          );
                        },
                      ),
                    ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: Insets.xxl)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.group, required this.count});
  final TaskGroup group;
  final int count;

  @override
  Widget build(BuildContext context) {
    final color = switch (group) {
      TaskGroup.overdue => AppPalette.danger,
      TaskGroup.today => context.glass.accent,
      _ => context.glass.textSecondary,
    };
    return Row(
      children: [
        Text(
          group.label.toUpperCase(),
          style: context.text.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(width: Insets.sm),
        Text(
          '$count',
          style: context.text.labelMedium?.copyWith(
            color: context.glass.textPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
