import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/widgets/common.dart';
import '../../../../data/db/app_database.dart';
import '../../application/task_actions.dart';
import '../../application/task_list.dart';
import 'task_row.dart' show showTaskMenu;

/// Month calendar of tasks by due date. Drag a task to another day to
/// reschedule it (its time of day is kept). Clicking a day number selects
/// that day in the side panel, which lists everything due then.
class TaskCalendar extends ConsumerWidget {
  const TaskCalendar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final month = ref.watch(taskCalendarMonthProvider);
    final ctrl = ref.read(taskCalendarMonthProvider.notifier);
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final start = calendarGridStart(month, weekStart);
    final today = ref.watch(todayProvider);
    final days = ref.watch(calendarTasksProvider);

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
                  DateFormat('MMMM yyyy').format(month),
                  style: context.text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => ctrl.set(today),
                child: const Text('Today'),
              ),
              IconButton(
                tooltip: 'Previous month',
                onPressed: () => ctrl.shift(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: () => ctrl.shift(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: Insets.sm),
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6, bottom: 4),
                    child: Text(
                      DateFormat('EEE').format(start.addDays(i)).toUpperCase(),
                      style: context.text.labelSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: g.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Expanded(
            child: days.when(
              skipLoadingOnReload: true,
              loading: () => const LoadingState(),
              error: (e, _) => ErrorState(
                error: e,
                what: "The calendar couldn't be loaded.",
                onRetry: () => ref.invalidate(calendarTasksProvider),
              ),
              data: (byDay) => Column(
                children: [
                  for (var week = 0; week < 6; week++)
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var d = 0; d < 7; d++)
                            Expanded(
                              child: _DayCell(
                                day: start.addDays(week * 7 + d),
                                inMonth:
                                    start.addDays(week * 7 + d).month ==
                                    month.month,
                                isToday: start
                                    .addDays(week * 7 + d)
                                    .isSameDay(today),
                                tasks:
                                    byDay[dayKey(
                                      start.addDays(week * 7 + d),
                                    )] ??
                                    const [],
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DayCell extends ConsumerWidget {
  const _DayCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.tasks,
  });

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final List<Task> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final selected = ref.watch(selectedDayProvider).isSameDay(day);
    // Selecting a day shows its tasks in the side panel: close any open
    // task details (they'd cover the day list) and make sure the panel is
    // showing (it floats, closed, on narrow windows).
    void selectDay() {
      ref.read(selectedDayProvider.notifier).set(day);
      ref.read(selectedTaskProvider.notifier).select(null);
      final width = MediaQuery.sizeOf(context).width;
      if (width >= panelDockMinWidth) {
        if (!ref.read(settingsProvider).rightPanelOpen) {
          ref
              .read(settingsProvider.notifier)
              .update((s) => s.copyWith(rightPanelOpen: true));
        }
      } else if (!ref.read(panelOverlayProvider)) {
        ref.read(panelOverlayProvider.notifier).toggle();
      }
    }

    return DragTarget<Task>(
      onWillAcceptWithDetails: (d) => d.data.dueAt != null,
      onAcceptWithDetails: (d) =>
          TaskActions.of(context).reschedule(d.data, day),
      builder: (context, candidates, _) {
        final hovering = candidates.isNotEmpty;
        return Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: hovering
                ? g.accent.withValues(alpha: 0.14)
                : inMonth
                ? g.surface
                : g.surface.withValues(alpha: g.surface.a * 0.4),
            borderRadius: BorderRadius.circular(Radii.sm),
            border: Border.all(
              color: hovering || selected
                  ? g.accent.withValues(alpha: 0.6)
                  : g.border,
            ),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              // As many chips as fit under the day number; the rest are
              // counted in "+N more" (which selects the day).
              const header = 24.0;
              const chip = 21.0;
              final fit = ((box.maxHeight - header - 4) / chip).floor().clamp(
                0,
                99,
              );
              // Too short for even the "+N more" line (small windows): the
              // count goes next to the day number instead.
              final compact =
                  tasks.isNotEmpty && box.maxHeight - header - 4 < chip - 2;
              final overflow = !compact && tasks.length > fit;
              final shown = compact
                  ? 0
                  : overflow
                  ? (fit - 1).clamp(0, 99)
                  : tasks.length;
              return Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: header,
                      child: Row(
                        children: [
                          Semantics(
                            button: true,
                            label:
                                '${DateFormat.yMMMMd().format(day)}, '
                                '${tasks.length} tasks',
                            child: InkWell(
                              onTap: selectDay,
                              customBorder: const CircleBorder(),
                              child: Container(
                                width: 22,
                                height: 22,
                                alignment: Alignment.center,
                                decoration: isToday
                                    ? BoxDecoration(
                                        color: g.accent,
                                        shape: BoxShape.circle,
                                      )
                                    : null,
                                child: Text(
                                  '${day.day}',
                                  style: context.text.labelMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: isToday
                                        ? Colors.white
                                        : inMonth
                                        ? g.textPrimary
                                        : g.textSecondary.withValues(
                                            alpha: 0.6,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (compact)
                            Expanded(
                              child: InkWell(
                                onTap: selectDay,
                                child: Text(
                                  '  ${tasks.length}',
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: g.accent,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    for (final t in tasks.take(shown)) _TaskChip(task: t),
                    if (overflow)
                      InkWell(
                        onTap: selectDay,
                        child: SizedBox(
                          height: chip - 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '+${tasks.length - shown} more',
                              style: context.text.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: g.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// Opens a chip's menu from the keyboard (Shift+F10 / Menu key).
class _ChipMenuIntent extends Intent {
  const _ChipMenuIntent();
}

class _TaskChip extends ConsumerWidget {
  const _TaskChip({required this.task});
  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final done = !task.status.isOpen;
    final selected = ref.watch(selectedTaskProvider) == task.id;
    final color = task.priority == Priority.none
        ? AppPalette.environment(task.environment)
        : AppPalette.priority(task.priority);
    final time = task.hasDueTime && task.dueAt != null
        ? formats.time(task.dueAt!)
        : null;

    // The time goes before the title only when there's room for both; the
    // tooltip always has it.
    Widget chip({double? width, bool withTime = true}) => Container(
      width: width,
      height: 19,
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.only(right: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: selected ? 0.32 : 0.16),
        borderRadius: BorderRadius.circular(4),
        border: selected ? Border.all(color: g.accent) : null,
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            decoration: BoxDecoration(
              color: color,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(4),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              time == null || !withTime ? task.title : '$time ${task.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: done ? g.textSecondary : g.textPrimary,
                decoration: done ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, box) => Tooltip(
        message: [
          task.title,
          ?time,
          if (task.priority != Priority.none) task.priority.label,
          'drag to another day to move it',
        ].join(' · '),
        waitDuration: const Duration(milliseconds: 500),
        child: Semantics(
          label: task.title,
          button: true,
          onTap: () => ref.read(selectedTaskProvider.notifier).select(task.id),
          child: Draggable<Task>(
            data: task,
            feedback: Material(
              type: MaterialType.transparency,
              child: Opacity(opacity: 0.9, child: chip(width: box.maxWidth)),
            ),
            childWhenDragging: Opacity(
              opacity: 0.35,
              child: chip(withTime: box.maxWidth >= 150),
            ),
            // Reachable with Tab: Enter opens the task, Shift+F10 / Menu key
            // shows its menu (the details move its date without dragging).
            child: _FocusableChip(
              onOpen: () =>
                  ref.read(selectedTaskProvider.notifier).select(task.id),
              onMenu: (position) => showTaskMenu(context, task, position),
              builder: (focused) => GestureDetector(
                onTap: () =>
                    ref.read(selectedTaskProvider.notifier).select(task.id),
                onSecondaryTapDown: (d) =>
                    showTaskMenu(context, task, d.globalPosition),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      border: focused
                          ? Border.all(color: g.accent, width: 1.5)
                          : null,
                    ),
                    child: chip(withTime: box.maxWidth >= 150),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FocusableChip extends StatefulWidget {
  const _FocusableChip({
    required this.onOpen,
    required this.onMenu,
    required this.builder,
  });
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;
  final Widget Function(bool focused) builder;

  @override
  State<_FocusableChip> createState() => _FocusableChipState();
}

class _FocusableChipState extends State<_FocusableChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    onShowFocusHighlight: (v) => setState(() => _focused = v),
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.f10, shift: true): _ChipMenuIntent(),
      SingleActivator(LogicalKeyboardKey.contextMenu): _ChipMenuIntent(),
    },
    actions: {
      ActivateIntent: CallbackAction<ActivateIntent>(
        onInvoke: (_) => widget.onOpen(),
      ),
      _ChipMenuIntent: CallbackAction<_ChipMenuIntent>(
        onInvoke: (_) {
          final box = context.findRenderObject() as RenderBox?;
          if (box != null) {
            widget.onMenu(box.localToGlobal(box.size.center(Offset.zero)));
          }
          return null;
        },
      ),
    },
    child: widget.builder(_focused),
  );
}
