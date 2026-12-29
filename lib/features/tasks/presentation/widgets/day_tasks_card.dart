import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/widgets/common.dart';
import '../../../../data/db/app_database.dart';
import '../../../../data/repositories/task_repository.dart';
import '../../application/task_actions.dart';
import '../../application/task_list.dart';

/// Tasks due on one local day (open and finished, not archived), in the
/// current environment, by time.
/// Disposed when no longer shown, so clicking through the calendar doesn't
/// leave a live query behind for every day visited.
final dayTasksProvider = StreamProvider.autoDispose
    .family<List<Task>, DateTime>((ref, day) {
      final env = ref.watch(environmentFilterProvider).environment;
      final start = day.startOfDay;
      return ref
          .watch(taskRepositoryProvider)
          .watch(
            TaskQuery(
              environment: env,
              dueFrom: start,
              dueBefore: start.endOfDay,
              sort: TaskSort.deadline,
            ),
          );
    });

/// Right-panel card under the mini calendar: what's due on the selected
/// day, split into Work and Personal when the view shows both.
class DayTasksCard extends ConsumerWidget {
  const DayTasksCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final day = ref.watch(selectedDayProvider);
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final both = ref.watch(environmentFilterProvider).environment == null;
    final tasks = ref.watch(dayTasksProvider(day.startOfDay));
    final open = tasks.value?.where((t) => t.status.isOpen).length ?? 0;

    return Column(
      key: const Key('day-tasks'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                formats.relativeDay(day, now: today),
                style: context.text.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (tasks.hasValue)
              Tooltip(
                message: 'Tasks still to do that day',
                child: Text(
                  '$open open',
                  style: context.text.labelMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: open > 0 ? g.textPrimary : g.textSecondary,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: Insets.sm),
        tasks.when(
          skipLoadingOnReload: true,
          loading: () => const Padding(
            padding: EdgeInsets.all(Insets.md),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
          error: (e, _) => Text(
            "This day's tasks couldn't be loaded ($e). Pick the day again.",
            style: context.text.bodySmall?.copyWith(color: AppPalette.danger),
          ),
          data: (list) {
            if (list.isEmpty) {
              return Text(
                'Nothing due.',
                style: context.text.bodySmall?.copyWith(color: g.textSecondary),
              );
            }
            if (!both) return _TaskLines(tasks: list);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final env in LifeEnvironment.values)
                  if (list.where((t) => t.environment == env).toList()
                      case final group when group.isNotEmpty) ...[
                    _EnvHeader(env: env, count: group.length),
                    _TaskLines(tasks: group),
                    const SizedBox(height: Insets.sm),
                  ],
              ],
            );
          },
        ),
      ],
    );
  }
}

class _EnvHeader extends StatelessWidget {
  const _EnvHeader({required this.env, required this.count});
  final LifeEnvironment env;
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: AppPalette.environment(env),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          env.label.toUpperCase(),
          style: context.text.labelSmall?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
            color: AppPalette.environment(env),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$count',
          style: context.text.labelSmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: context.glass.textPrimary,
          ),
        ),
      ],
    ),
  );
}

class _TaskLines extends ConsumerWidget {
  const _TaskLines({required this.tasks});
  final List<Task> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    return Column(
      children: [
        for (final t in tasks)
          InkWell(
            key: ValueKey('day-${t.id}'),
            borderRadius: BorderRadius.circular(Radii.sm),
            // Opens the task, from any page.
            onTap: () {
              ref.read(selectedTaskProvider.notifier).select(t.id);
              if (GoRouterState.of(context).uri.path != '/tasks') {
                context.go('/tasks');
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  AnimatedCheck(
                    size: 18,
                    // (Enter on the row opens the task; this ticks it)
                    focusable: true,
                    checked: !t.status.isOpen,
                    semanticLabel: t.status.isOpen
                        ? 'Complete ${t.title}'
                        : 'Reopen ${t.title}',
                    onChanged: (_) =>
                        TaskActions.of(context).toggleComplete(context, t),
                  ),
                  const SizedBox(width: Insets.sm),
                  PriorityDot(priority: t.priority, size: 7),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: t.status.isOpen
                            ? g.textPrimary
                            : g.textSecondary,
                        decoration: t.status.isOpen
                            ? null
                            : TextDecoration.lineThrough,
                      ),
                    ),
                  ),
                  if (t.hasDueTime && t.dueAt != null)
                    Text(
                      formats.time(t.dueAt!),
                      style: context.text.labelSmall?.copyWith(
                        color: g.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
