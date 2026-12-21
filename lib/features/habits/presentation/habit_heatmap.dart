import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../application/habit_actions.dart';
import '../application/habit_stats.dart';

/// How many weeks the calendar shows when there's room for them all.
const heatmapWeekCount = 26;

const _labelWidth = 34.0;
const _gap = 3.0;
const _minCell = 11.0;
const _maxCell = 32.0;

/// A day's square when the calendar stands next to the weekly statistics.
const _sideCell = 24.0;
const _monthsHeight = 16.0;
const _legendHeight = 20.0;

/// The calendar's width when it stands next to the weekly statistics.
const heatmapSideWidth =
    _labelWidth + heatmapWeekCount * (_sideCell + _gap) - _gap;

/// Its height there, legend included.
const heatmapSideHeight =
    _monthsHeight +
    Insets.xs +
    7 * (_sideCell + _gap) -
    _gap +
    Insets.md +
    _legendHeight;

/// How the calendar fits [width]: the side of a day's square, and how many
/// weeks are shown. Squares shrink to fit; under the smallest, the oldest
/// weeks are left out instead (it never scrolls sideways).
({int weeks, double cell}) heatLayout(
  double width, {
  int weeks = heatmapWeekCount,
}) {
  final room = width - _labelWidth + _gap;
  // (half pixels, rounded down: the row never comes out wider than it has)
  final cell = ((room / weeks - _gap) * 2).floorToDouble() / 2;
  if (cell >= _minCell) {
    return (weeks: weeks, cell: cell > _maxCell ? _maxCell : cell);
  }
  final fit = (room / (_minCell + _gap)).floor().clamp(1, weeks);
  return (weeks: fit, cell: _minCell);
}

/// A habit's calendar: the last 26 weeks, a square a day. Days that have
/// come can be ticked and unticked here.
class HabitHeatmap extends ConsumerWidget {
  const HabitHeatmap({
    super.key,
    required this.habit,
    required this.done,
    this.height,
  });

  final Habit habit;
  final Set<String> done;

  /// The height of what's in the card, when it stands next to another card
  /// and the two are to be as tall.
  final double? height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final formats = ref.watch(dateFormatsProvider);
    final all = heatmapWeeks(
      habit,
      done,
      today,
      weeks: heatmapWeekCount,
      weekStart: weekStart,
    );
    return SectionCard(
      key: const Key('habit-heatmap'),
      title: 'Calendar',
      info:
          'The last 26 weeks, a square a day. Click a day that has come (or '
          'press Enter on it) to tick it or take the tick back.',
      child: LayoutBuilder(
        builder: (context, c) {
          final fit = heatLayout(c.maxWidth);
          final weeks = all.sublist(all.length - fit.weeks);
          final grid = _Grid(
            habit: habit,
            weeks: weeks,
            cell: fit.cell,
            today: today,
            formats: formats,
          );
          final legend = _Legend(habit: habit);
          if (height == null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                grid,
                const SizedBox(height: Insets.md),
                legend,
              ],
            );
          }
          return SizedBox(
            height: height,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [grid, legend],
            ),
          );
        },
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({
    required this.habit,
    required this.weeks,
    required this.cell,
    required this.today,
    required this.formats,
  });

  final Habit habit;
  final List<List<HeatCell>> weeks;
  final double cell;
  final DateTime today;
  final DateFormats formats;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final label = context.text.labelSmall?.copyWith(
      color: g.textSecondary,
      fontWeight: FontWeight.w700,
      height: 1,
    );
    final step = cell + _gap;
    final width = weeks.length * step - _gap;
    final marks = monthMarks([for (final w in weeks) w.first.day]);
    // (small squares: every other day is named, or the names would touch)
    final everyRow = cell >= 14;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _labelWidth,
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: _monthsHeight + Insets.xs),
                for (var r = 0; r < 7; r++)
                  Container(
                    height: cell,
                    margin: EdgeInsets.only(bottom: r < 6 ? _gap : 0),
                    alignment: Alignment.centerLeft,
                    child: everyRow || r.isEven
                        ? Text(
                            DateFormat('EEE').format(weeks.last[r].day),
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.visible,
                            style: label,
                          )
                        : null,
                  ),
              ],
            ),
          ),
        ),
        SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: _monthsHeight,
                child: ExcludeSemantics(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (final m in marks)
                        Positioned(
                          // (the last week's name ends with the calendar)
                          left: m.column == weeks.length - 1
                              ? null
                              : m.column * step,
                          right: m.column == weeks.length - 1 ? 0 : null,
                          top: 0,
                          child: Text(
                            DateFormat('MMM').format(m.month),
                            maxLines: 1,
                            softWrap: false,
                            style: label,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Insets.xs),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, week) in weeks.indexed)
                    Padding(
                      padding: EdgeInsets.only(left: i > 0 ? _gap : 0),
                      child: Column(
                        children: [
                          for (final (r, c) in week.indexed)
                            Padding(
                              padding: EdgeInsets.only(top: r > 0 ? _gap : 0),
                              child: _Cell(
                                habit: habit,
                                cell: c,
                                size: cell,
                                date:
                                    '${formats.longDate(c.day)} ${c.day.year}',
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One day's square: coloured by what the day was, with its date and
/// state in a tooltip; a button when it can be ticked.
class _Cell extends StatelessWidget {
  const _Cell({
    required this.habit,
    required this.cell,
    required this.size,
    required this.date,
  });

  final Habit habit;
  final HeatCell cell;
  final double size;
  final String date;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final color = Color(habit.color | 0xFF000000);
    final isDone = cell.state == HeatState.done;
    final key = ValueKey('habit-heat-${habit.id}-${dayKey(cell.day)}');
    final message = '$date: ${cell.label}';

    Widget square({bool focused = false}) => Container(
      width: size,
      height: size,
      decoration: _decoration(cell.state, color, g.textSecondary, size)
          .copyWith(
            border: focused ? Border.all(color: g.textPrimary, width: 2) : null,
          ),
    );

    if (!cell.canTick) {
      return Tooltip(
        message: message,
        child: Semantics(
          label: message,
          child: KeyedSubtree(key: key, child: square()),
        ),
      );
    }
    void toggle() =>
        HabitActions.of(context).setDone(habit, cell.day, done: !isDone);
    return Tooltip(
      message: message,
      child: Semantics(
        button: true,
        checked: isDone,
        label: '${habit.name}, $message',
        child: FocusableActionDetector(
          key: key,
          mouseCursor: SystemMouseCursors.click,
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                toggle();
                return null;
              },
            ),
          },
          child: Builder(
            builder: (context) => GestureDetector(
              onTap: toggle,
              child: square(focused: Focus.of(context).hasPrimaryFocus),
            ),
          ),
        ),
      ),
    );
  }
}

BoxDecoration _decoration(
  HeatState state,
  Color color,
  Color muted,
  double size,
) {
  final radius = BorderRadius.circular(size * 0.24);
  return switch (state) {
    HeatState.done => BoxDecoration(color: color, borderRadius: radius),
    HeatState.missed => BoxDecoration(
      color: muted.withValues(alpha: 0.22),
      borderRadius: radius,
      border: Border.all(color: muted.withValues(alpha: 0.6), width: 1.2),
    ),
    HeatState.open => BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: radius,
      border: Border.all(color: color, width: 1.6),
    ),
    HeatState.off => BoxDecoration(
      color: muted.withValues(alpha: 0.1),
      borderRadius: radius,
    ),
    HeatState.upcoming => BoxDecoration(
      color: muted.withValues(alpha: 0.04),
      borderRadius: radius,
    ),
  };
}

/// What the squares' colours mean, for this habit's kind of schedule.
class _Legend extends StatelessWidget {
  const _Legend({required this.habit});

  final Habit habit;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final color = Color(habit.color | 0xFF000000);
    Widget item(HeatState state, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: _decoration(state, color, g.textSecondary, 12),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: context.text.labelSmall?.copyWith(
            color: g.textSecondary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
    return ExcludeSemantics(
      child: Wrap(
        key: const Key('habit-heat-legend'),
        spacing: Insets.lg,
        runSpacing: Insets.xs,
        children: switch (habit.schedule) {
          // (any day will do: a day without it isn't a miss)
          HabitSchedule.weekly => [
            item(HeatState.done, 'Done'),
            item(HeatState.off, 'Not done'),
            item(HeatState.upcoming, 'To come'),
          ],
          HabitSchedule.daily => [
            item(HeatState.done, 'Done'),
            item(HeatState.missed, 'Missed'),
            item(HeatState.open, 'Today'),
            item(HeatState.upcoming, 'To come'),
          ],
          HabitSchedule.custom => [
            item(HeatState.done, 'Done'),
            item(HeatState.missed, 'Missed'),
            item(HeatState.open, 'Today'),
            item(HeatState.off, 'Not its day'),
            item(HeatState.upcoming, 'To come'),
          ],
        },
      ),
    );
  }
}
