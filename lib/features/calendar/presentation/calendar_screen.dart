import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/task_details_host.dart';
import '../application/calendar.dart';

/// The calendar: a month of events, task deadlines and reminders together,
/// in the current Work/Personal view.
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen>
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

  @override
  Widget build(BuildContext context) {
    listenTaskDetails();
    final month = ref.watch(calendarMonthProvider);
    final months = ref.read(calendarMonthProvider.notifier);
    final today = ref.watch(todayProvider);
    final showingToday = month.year == today.year && month.month == today.month;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.pageUp): months.previous,
        const SingleActivator(LogicalKeyboardKey.pageDown): months.next,
        const SingleActivator(LogicalKeyboardKey.home): months.today,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Calendar',
              info:
                  'Events, task deadlines and reminders together. Follows '
                  'the Work/Personal view. Page Up / Page Down change the '
                  'month, Home comes back to this month. Click a task to '
                  'open it.',
              actions: [
                Text(
                  DateFormat('MMMM yyyy').format(month),
                  key: const Key('calendar-month'),
                  style: context.text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: Insets.sm),
                IconButton(
                  key: const Key('calendar-previous'),
                  tooltip: 'Previous month (Page Up)',
                  icon: const Icon(Icons.chevron_left_rounded),
                  onPressed: months.previous,
                ),
                IconButton(
                  key: const Key('calendar-next'),
                  tooltip: 'Next month (Page Down)',
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: months.next,
                ),
                const SizedBox(width: Insets.xs),
                OutlinedButton(
                  key: const Key('calendar-today'),
                  onPressed: showingToday ? null : months.today,
                  child: const Text('Today'),
                ),
              ],
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Insets.xxl,
                  0,
                  Insets.xxl,
                  Insets.xxl,
                ),
                child: _MonthView(month: month),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MonthView extends ConsumerWidget {
  const _MonthView({required this.month});

  final DateTime month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final days = monthGrid(month, weekStart);
    final items = ref.watch(calendarItemsProvider(days.first));
    final today = ref.watch(todayProvider);
    return GlassCard(
      key: const Key('calendar-month-grid'),
      padding: const EdgeInsets.all(Insets.sm),
      child: Column(
        children: [
          Row(
            children: [
              for (final d in days.take(7))
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Insets.xs),
                    child: Text(
                      DateFormat('EEE').format(d),
                      textAlign: TextAlign.center,
                      style: context.text.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Expanded(
            child: items.when(
              skipLoadingOnReload: true,
              loading: () => const LoadingState(),
              error: (e, _) => ErrorState(
                error: e,
                what: "Couldn't load the calendar.",
                onRetry: () => retryCalendar(ref, days.first),
              ),
              data: (byDay) => Column(
                children: [
                  for (var w = 0; w < 6; w++)
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final d in days.skip(w * 7).take(7))
                            Expanded(
                              child: _DayCell(
                                day: d,
                                inMonth: d.month == month.month,
                                isToday: d.isSameDay(today),
                                items: byDay[dayKey(d)] ?? const [],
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

/// One day of the month: its number and as many items as fit, then
/// "+N more" (which lists the whole day).
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.items,
  });

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final List<CalendarItem> items;

  static const _chipHeight = 20.0;
  static const _gap = 2.0;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Container(
      key: ValueKey('calendar-day-${dayKey(day)}'),
      margin: const EdgeInsets.all(1.5),
      padding: const EdgeInsets.all(Insets.xs),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.sm),
        color: isToday
            ? g.accent.withValues(alpha: 0.10)
            : g.textPrimary.withValues(alpha: inMonth ? 0.03 : 0.0),
        border: Border.all(
          color: isToday
              ? g.accent.withValues(alpha: 0.6)
              : g.border.withValues(alpha: inMonth ? 0.6 : 0.25),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          const numberHeight = 22.0;
          final room = ((box.maxHeight - numberHeight) / (_chipHeight + _gap))
              .floor()
              .clamp(0, 99);
          // Everything fits, or keep the last line for "+N more".
          final shown = items.length <= room
              ? items.length
              : (room - 1).clamp(0, items.length);
          final more = items.length - shown;
          return Opacity(
            opacity: inMonth ? 1 : 0.5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: numberHeight,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: _DayNumber(day: day, isToday: isToday),
                  ),
                ),
                for (final item in items.take(shown))
                  Padding(
                    padding: const EdgeInsets.only(bottom: _gap),
                    child: _ItemChip(item: item, day: day),
                  ),
                if (more > 0)
                  SizedBox(
                    height: _chipHeight,
                    child: TextButton(
                      key: ValueKey('calendar-more-${dayKey(day)}'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        minimumSize: Size.zero,
                        alignment: Alignment.centerLeft,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => _showDay(context, day, items),
                      child: Text(
                        '+$more more',
                        style: context.text.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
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
  }
}

class _DayNumber extends StatelessWidget {
  const _DayNumber({required this.day, required this.isToday});

  final DateTime day;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final text = Text(
      '${day.day}',
      style: context.text.labelMedium?.copyWith(
        fontWeight: FontWeight.w800,
        color: isToday ? Colors.white : g.textPrimary,
      ),
    );
    if (!isToday) return Padding(padding: const EdgeInsets.all(2), child: text);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: g.accent,
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: text,
    );
  }
}

/// An event, deadline or reminder on a day: coloured by its own colour or
/// its environment; tasks and reminders carry an icon. Opens its task.
class _ItemChip extends ConsumerWidget {
  const _ItemChip({required this.item, required this.day});

  final CalendarItem item;

  /// The day this chip is drawn on (a multi-day event shows on several).
  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final color = item.color != null
        ? Color(item.color!)
        : AppPalette.environment(item.environment);
    final isEvent = item.kind == CalendarItemKind.event;
    // A timed item shows its time on the day it starts.
    final showTime = !item.allDay && item.start.isSameDay(day);
    final icon = switch (item.kind) {
      CalendarItemKind.event => null,
      CalendarItemKind.task =>
        item.done ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
      CalendarItemKind.reminder => Icons.notifications_rounded,
    };
    final when = item.allDay
        ? (isEvent ? 'All day' : 'Due ${formats.shortDate(item.start)}')
        : item.end != null && item.end!.isAfter(item.start)
        ? '${formats.shortDate(item.start)} ${formats.time(item.start)} – '
              '${item.end!.isSameDay(item.start) ? formats.time(item.end!) : '${formats.shortDate(item.end!)} ${formats.time(item.end!)}'}'
        : '${formats.shortDate(item.start)} ${formats.time(item.start)}';
    final kind = switch (item.kind) {
      CalendarItemKind.event => 'Event',
      CalendarItemKind.task => item.done ? 'Task (done)' : 'Task deadline',
      CalendarItemKind.reminder => item.done ? 'Reminder (sent)' : 'Reminder',
    };
    final opens = item.taskId != null;
    final chip = Container(
      height: _DayCell._chipHeight,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isEvent ? 0.28 : 0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 3),
          ],
          if (showTime) ...[
            Text(
              formats.compactTime(item.start),
              style: context.text.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: g.textSecondary,
              ),
            ),
            const SizedBox(width: 3),
          ],
          Expanded(
            child: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: g.textPrimary.withValues(alpha: item.done ? 0.55 : 1),
                decoration: item.kind == CalendarItemKind.task && item.done
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
    return Tooltip(
      message: [
        item.title,
        '$kind · $when',
        if (item.event?.location.isNotEmpty ?? false) item.event!.location,
        if (opens) 'Click to open the task',
      ].join('\n'),
      waitDuration: const Duration(milliseconds: 400),
      child: Semantics(
        button: opens,
        label: '$kind: ${item.title}, $when',
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('calendar-item-${item.kind.name}-${item.id}'),
          borderRadius: BorderRadius.circular(5),
          onTap: opens
              ? () =>
                    ref.read(selectedTaskProvider.notifier).select(item.taskId)
              : null,
          child: chip,
        ),
      ),
    );
  }
}

/// The whole of [day] in a dialog (when it doesn't fit its cell).
Future<void> _showDay(
  BuildContext context,
  DateTime day,
  List<CalendarItem> items,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(DateFormat('EEEE d MMMM').format(day)),
    content: SizedBox(
      width: 360,
      child: SingleChildScrollView(
        child: Column(
          key: const Key('calendar-day-list'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: _DayCell._gap + 2),
                child: _ItemChip(item: item, day: day),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
    ],
  ),
);
