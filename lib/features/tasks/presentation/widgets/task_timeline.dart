import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/widgets/common.dart';
import '../../../../data/db/app_database.dart';
import '../../application/task_list.dart';
import 'task_row.dart' show showTaskMenu;

/// Two weeks of tasks as bars from their start date to their due date (a
/// task with only one of them is a one-day bar). The days share the width,
/// so there's no sideways scrolling.
class TaskTimeline extends ConsumerWidget {
  const TaskTimeline({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final start = ref.watch(timelineStartProvider);
    final ctrl = ref.read(timelineStartProvider.notifier);
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final tasks = ref.watch(timelineTasksProvider);
    final end = start.addDays(timelineDays - 1);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Insets.xxl,
        Insets.sm,
        Insets.xxl,
        Insets.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${formats.shortDate(start)} – ${formats.shortDate(end)}',
                  style: context.text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(onPressed: ctrl.toToday, child: const Text('Today')),
              IconButton(
                tooltip: 'Previous week',
                onPressed: () => ctrl.shiftWeeks(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              IconButton(
                tooltip: 'Next week',
                onPressed: () => ctrl.shiftWeeks(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: Insets.sm),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final labelWidth = (box.maxWidth * 0.28).clamp(140.0, 260.0);
                final col = (box.maxWidth - labelWidth) / timelineDays;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _DayHeader(
                      start: start,
                      today: today,
                      labelWidth: labelWidth,
                      col: col,
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: tasks.when(
                        skipLoadingOnReload: true,
                        loading: () => const LoadingState(),
                        error: (e, _) => ErrorState(
                          error: e,
                          what: "The timeline couldn't be loaded.",
                          onRetry: () => ref.invalidate(timelineTasksProvider),
                        ),
                        data: (list) => list.isEmpty
                            ? const EmptyState(
                                compact: true,
                                icon: Icons.view_timeline_rounded,
                                title: 'No dated tasks in these two weeks',
                                message:
                                    'Give a task a due date (and a start date '
                                    'for a longer bar) to see it here.',
                              )
                            : ListView(
                                children: [
                                  for (final t in list)
                                    _TimelineRow(
                                      task: t,
                                      start: start,
                                      today: today,
                                      labelWidth: labelWidth,
                                      col: col,
                                    ),
                                ],
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

bool _weekend(DateTime d) =>
    d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.start,
    required this.today,
    required this.labelWidth,
    required this.col,
  });
  final DateTime start;
  final DateTime today;
  final double labelWidth;
  final double col;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Row(
      children: [
        SizedBox(width: labelWidth),
        for (var i = 0; i < timelineDays; i++)
          SizedBox(
            width: col,
            child: Builder(
              builder: (context) {
                final d = start.addDays(i);
                final isToday = d.isSameDay(today);
                return Column(
                  children: [
                    Text(
                      DateFormat('E').format(d).substring(0, 1),
                      style: context.text.labelSmall?.copyWith(
                        color: g.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Container(
                      // Stays a circle even in very narrow columns.
                      width: col.clamp(14.0, 22.0),
                      height: col.clamp(14.0, 22.0),
                      alignment: Alignment.center,
                      decoration: isToday
                          ? BoxDecoration(
                              color: g.accent,
                              shape: BoxShape.circle,
                            )
                          : null,
                      child: Text(
                        '${d.day}',
                        style: context.text.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: isToday
                              ? Colors.white
                              : _weekend(d)
                              ? g.textSecondary
                              : g.textPrimary,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }
}

class _TimelineRow extends ConsumerWidget {
  const _TimelineRow({
    required this.task,
    required this.start,
    required this.today,
    required this.labelWidth,
    required this.col,
  });

  final Task task;
  final DateTime start;
  final DateTime today;
  final double labelWidth;
  final double col;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final now = ref.watch(nowProvider);
    final selected = ref.watch(selectedTaskProvider) == task.id;
    final span = timelineSpan(task, start, timelineDays)!;
    final done = !task.status.isOpen;
    final overdue = groupFor(task, now) == TaskGroup.overdue;
    final color = task.priority == Priority.none
        ? AppPalette.environment(task.environment)
        : AppPalette.priority(task.priority);
    void open() => ref.read(selectedTaskProvider.notifier).select(task.id);
    final todayIndex = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
    final barLeft = span.first * col + 2;
    final barWidth = (span.last - span.first + 1) * col - 4;

    final dates = [
      if (task.startDate != null)
        'starts ${formats.relativeDay(task.startDate!, now: now)}',
      if (task.dueAt != null)
        'due ${formats.due(task.dueAt!, hasTime: task.hasDueTime, now: now)}',
    ].join(', ');

    return SizedBox(
      height: 34,
      child: Row(
        children: [
          SizedBox(
            width: labelWidth,
            child: InkWell(
              onTap: open,
              onSecondaryTapDown: (d) =>
                  showTaskMenu(context, task, d.globalPosition),
              borderRadius: BorderRadius.circular(Radii.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  children: [
                    PriorityDot(priority: task.priority, size: 7),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodySmall?.copyWith(
                          fontWeight: selected
                              ? FontWeight.w800
                              : FontWeight.w600,
                          color: done ? g.textSecondary : g.textPrimary,
                          decoration: done ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                // Weekends shaded, today highlighted.
                for (var i = 0; i < timelineDays; i++)
                  if (_weekend(start.addDays(i)) || i == todayIndex)
                    Positioned(
                      left: i * col,
                      width: col,
                      top: 0,
                      bottom: 0,
                      child: ColoredBox(
                        color: i == todayIndex
                            ? g.accent.withValues(alpha: 0.10)
                            : g.surface,
                      ),
                    ),
                Positioned(
                  left: barLeft,
                  width: barWidth,
                  top: 6,
                  bottom: 6,
                  child: Tooltip(
                    message: '${task.title}: $dates',
                    child: Semantics(
                      label: '${task.title}, $dates',
                      button: true,
                      onTap: open,
                      child: GestureDetector(
                        onTap: open,
                        onSecondaryTapDown: (d) =>
                            showTaskMenu(context, task, d.globalPosition),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            alignment: Alignment.centerLeft,
                            decoration: BoxDecoration(
                              color: color.withValues(
                                alpha: done ? 0.18 : 0.42,
                              ),
                              // A square edge means the task continues past
                              // the window.
                              borderRadius: BorderRadius.horizontal(
                                left: Radius.circular(
                                  span.clippedStart ? 0 : 6,
                                ),
                                right: Radius.circular(span.clippedEnd ? 0 : 6),
                              ),
                              border: Border.all(
                                color: selected
                                    ? g.accent
                                    : overdue
                                    ? AppPalette.danger
                                    : color.withValues(alpha: 0.8),
                                width: selected || overdue ? 1.6 : 1,
                              ),
                            ),
                            child: barWidth > 56
                                ? Text(
                                    task.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: g.textPrimary,
                                      decoration: done
                                          ? TextDecoration.lineThrough
                                          : null,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
