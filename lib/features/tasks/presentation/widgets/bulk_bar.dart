import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/glass.dart';
import '../../../../data/db/app_database.dart';
import '../../application/task_actions.dart';
import '../../application/task_list.dart';

/// Actions for the tasks selected with Ctrl/Shift-click. Wraps onto a second
/// line on narrow windows.
class BulkBar extends ConsumerWidget {
  const BulkBar({super.key, required this.tasks});

  /// The selected tasks that are currently shown.
  final List<Task> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final actions = TaskActions.of(context);
    final allDone = tasks.every((t) => !t.status.isOpen);
    final today = DateTime.now().startOfDay;

    Future<void> pickDue() async {
      final picked = await showDatePicker(
        context: context,
        initialDate: today,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );
      if (picked != null) await actions.setDueMany(tasks, picked);
    }

    return GlassSurface(
      key: const Key('bulk-bar'),
      radius: Radii.md,
      padding: const EdgeInsets.symmetric(horizontal: Insets.md, vertical: 6),
      tint: g.accent.withValues(alpha: 0.10),
      child: Wrap(
        spacing: Insets.sm,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${tasks.length} selected',
            style: context.text.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: Insets.sm),
          TextButton.icon(
            onPressed: () => actions.completeMany(tasks, done: !allDone),
            icon: Icon(
              allDone ? Icons.undo_rounded : Icons.check_circle_rounded,
              size: 18,
            ),
            label: Text(allDone ? 'Reopen' : 'Complete'),
          ),
          PopupMenuButton<Priority>(
            tooltip: 'Set the priority of all selected',
            onSelected: (p) => actions.setPriorityMany(tasks, p),
            itemBuilder: (_) => [
              for (final p in Priority.values)
                PopupMenuItem(
                  value: p,
                  child: Row(
                    children: [
                      PriorityDot(priority: p),
                      const SizedBox(width: Insets.sm),
                      Text(p.label),
                    ],
                  ),
                ),
            ],
            child: const _BarLabel(icon: Icons.flag_rounded, label: 'Priority'),
          ),
          PopupMenuButton<String>(
            tooltip: 'Give all selected the same due date',
            onSelected: (v) => switch (v) {
              'today' => actions.setDueMany(tasks, today),
              'tomorrow' => actions.setDueMany(tasks, today.addDays(1)),
              'week' => actions.setDueMany(tasks, today.addDays(7)),
              'none' => actions.setDueMany(tasks, null),
              _ => pickDue(),
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'today', child: Text('Today')),
              PopupMenuItem(value: 'tomorrow', child: Text('Tomorrow')),
              PopupMenuItem(value: 'week', child: Text('In a week')),
              PopupMenuItem(value: 'pick', child: Text('Pick a date…')),
              PopupMenuDivider(),
              PopupMenuItem(value: 'none', child: Text('No due date')),
            ],
            child: const _BarLabel(icon: Icons.event_rounded, label: 'Due'),
          ),
          PopupMenuButton<LifeEnvironment>(
            tooltip: 'Move all selected to Work or Personal',
            onSelected: (e) => actions.moveMany(tasks, e),
            itemBuilder: (_) => [
              for (final e in LifeEnvironment.values)
                PopupMenuItem(value: e, child: Text('Move to ${e.label}')),
            ],
            child: const _BarLabel(
              icon: Icons.swap_horiz_rounded,
              label: 'Move',
            ),
          ),
          TextButton.icon(
            onPressed: () => actions.archiveMany(tasks),
            icon: const Icon(Icons.archive_rounded, size: 18),
            label: const Text('Archive'),
          ),
          TextButton.icon(
            onPressed: () => actions.deleteMany(context, tasks),
            style: TextButton.styleFrom(foregroundColor: AppPalette.danger),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: const Text('Delete…'),
          ),
          IconButton(
            tooltip: 'Clear the selection (Esc)',
            onPressed: ref.read(multiSelectionProvider.notifier).clear,
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

class _BarLabel extends StatelessWidget {
  const _BarLabel({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: g.accent),
          const SizedBox(width: 6),
          Text(
            label,
            style: context.text.labelLarge?.copyWith(
              color: g.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
          Icon(Icons.expand_more_rounded, size: 16, color: g.accent),
        ],
      ),
    );
  }
}
