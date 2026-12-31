import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/glass.dart';
import '../../../../data/db/app_database.dart';
import '../../application/task_actions.dart';
import '../../application/task_list.dart';

/// One task in the list: tick, priority, title, then its details on a second
/// line that wraps (never overflows at the minimum window size).
class TaskRow extends ConsumerWidget {
  const TaskRow({
    super.key,
    required this.task,
    required this.group,
    required this.tags,
    required this.progress,
    required this.project,
    required this.selected,
    required this.showEnvironment,
    this.order = const [],
  });

  /// Ids of the tasks as shown, for Shift-click ranges.
  final List<String> order;

  final Task task;
  final TaskGroup group;
  final List<Tag> tags;
  final (int, int)? progress;
  final Project? project;
  final bool selected;
  final bool showEnvironment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final done = !task.status.isOpen;
    final formats = ref.watch(dateFormatsProvider);
    final now = ref.watch(nowProvider);
    final actions = TaskActions.of(context);
    final blocked =
        task.status.isOpen &&
        (ref.watch(blockedIdsProvider).value?.contains(task.id) ?? false);
    final attachments =
        ref.watch(attachmentCountsProvider).value?[task.id] ?? 0;
    final multi = ref.watch(multiSelectionProvider);
    final picked = multi.contains(task.id);

    final meta = <Widget>[
      if (task.dueAt != null)
        Pill(
          icon: Icons.event_rounded,
          label: formats.due(task.dueAt!, hasTime: task.hasDueTime, now: now),
          color: switch (group) {
            TaskGroup.overdue => AppPalette.danger,
            TaskGroup.today => g.accent,
            _ => null,
          },
        ),
      if (task.status == TaskStatus.inProgress ||
          task.status == TaskStatus.waiting ||
          task.status == TaskStatus.inbox)
        Pill(label: task.status.label, color: AppPalette.cyan),
      if (blocked)
        Pill(
          icon: Icons.lock_clock_rounded,
          label: 'Blocked',
          color: AppPalette.warning,
          textColor: AppPalette.warningText(isDark: g.isDark),
        ),
      if (task.recurrence != null)
        const Pill(icon: Icons.repeat_rounded, label: 'Repeats'),
      if (attachments > 0)
        Pill(icon: Icons.attach_file_rounded, label: '$attachments'),
      if (progress case (final d, final t) when t > 0)
        Pill(
          icon: Icons.checklist_rounded,
          label: '$d/$t',
          color: d == t ? AppPalette.success : null,
        ),
      if (project != null)
        Pill(
          icon: Icons.folder_rounded,
          label: project!.name,
          color: Color(project!.color),
        ),
      if (task.category != null) Pill(label: task.category!),
      for (final tag in tags.take(3))
        Pill(label: '#${tag.name}', color: Color(tag.color)),
      if (tags.length > 3) Pill(label: '+${tags.length - 3}'),
      if (task.estimatedMinutes != null)
        Pill(
          icon: Icons.timer_outlined,
          label: formatMinutes(task.estimatedMinutes!),
        ),
      if (showEnvironment)
        Pill(
          label: task.environment.label,
          color: AppPalette.environment(task.environment),
        ),
    ];

    // Keyboard selection on a focused row: Ctrl+Space adds or removes it,
    // Shift+Space extends a range to it.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space, control: true): () =>
            ref.read(multiSelectionProvider.notifier).toggle(task.id),
        const SingleActivator(LogicalKeyboardKey.space, shift: true): () =>
            ref.read(multiSelectionProvider.notifier).range(task.id, order),
      },
      child: Semantics(
        selected: selected || picked,
        label: task.title,
        child: GlassCard(
          selected: selected || picked,
          padding: const EdgeInsets.symmetric(
            horizontal: Insets.lg,
            vertical: Insets.md,
          ),
          // Click opens the details; Ctrl-click / Shift-click select several
          // for bulk actions.
          onTap: () {
            final keys = HardwareKeyboard.instance;
            final selection = ref.read(multiSelectionProvider.notifier);
            if (keys.isControlPressed || keys.isMetaPressed) {
              selection.toggle(task.id);
            } else if (keys.isShiftPressed) {
              selection.range(task.id, order);
            } else {
              // This task becomes the start of a Shift-click range.
              selection.clear(anchor: task.id);
              ref.read(selectedTaskProvider.notifier).select(task.id);
            }
          },
          onSecondaryTapDown: (d) =>
              showTaskMenu(context, task, d.globalPosition),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedCheck(
                checked: done,
                onChanged: (_) => actions.toggleComplete(context, task),
                semanticLabel: done
                    ? 'Reopen ${task.title}'
                    : 'Complete ${task.title}',
              ),
              const SizedBox(width: Insets.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Always the same width, so titles line up whether
                        // or not a task has a priority.
                        PriorityDot(priority: task.priority),
                        const SizedBox(width: Insets.sm),
                        Expanded(
                          child: Text(
                            task.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: done ? g.textSecondary : g.textPrimary,
                              decoration: done
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: Insets.xs + 2),
                      Wrap(spacing: 6, runSpacing: 6, children: meta),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Right-click menu for a task.
Future<void> showTaskMenu(
  BuildContext context,
  Task task,
  Offset position,
) async {
  final actions = TaskActions.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final other = task.environment == LifeEnvironment.work
      ? LifeEnvironment.personal
      : LifeEnvironment.work;
  final archived = task.status == TaskStatus.archived;
  final onMyDay = task.myDayDate == dayKey(container.read(todayProvider));
  final choice = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(
      position.dx,
      position.dy,
      position.dx,
      position.dy,
    ),
    items: [
      const PopupMenuItem(value: 'open', child: Text('Open details')),
      PopupMenuItem(
        value: 'complete',
        child: Text(task.status.isOpen ? 'Complete' : 'Reopen'),
      ),
      // Change status without dragging (keyboard: Shift+F10 on a card).
      for (final s in TaskStatus.board)
        if (s != task.status)
          PopupMenuItem(
            value: 'status:${s.name}',
            child: Text('Move to ${s.label}'),
          ),
      if (task.status.isOpen)
        const PopupMenuItem(value: 'focus', child: Text('Focus on this')),
      if (!archived)
        PopupMenuItem(
          value: 'myday',
          child: Text(onMyDay ? 'Remove from My Day' : 'Add to My Day'),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
      PopupMenuItem(value: 'move', child: Text('Move to ${other.label}')),
      PopupMenuItem(
        value: 'archive',
        child: Text(archived ? 'Unarchive' : 'Archive'),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem(
        value: 'delete',
        child: Text('Delete…', style: TextStyle(color: AppPalette.danger)),
      ),
    ],
  );
  if (choice == null || !context.mounted) return;
  if (choice.startsWith('status:')) {
    final to = TaskStatus.values.byName(choice.substring('status:'.length));
    await actions.moveOnBoard(task, to);
    return;
  }
  switch (choice) {
    case 'open':
      container.read(selectedTaskProvider.notifier).select(task.id);
    case 'complete':
      await actions.toggleComplete(context, task);
    case 'focus':
      await actions.focusOn(context, task);
    case 'myday':
      await actions.toggleMyDay(task);
    case 'duplicate':
      await actions.duplicate(context, task);
    case 'move':
      await actions.moveTo(context, task, other);
    case 'archive':
      await actions.setArchived(context, task, archived: !archived);
    case 'delete':
      await actions.delete(context, task);
  }
}
