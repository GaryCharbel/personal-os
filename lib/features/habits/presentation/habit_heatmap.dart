import 'dart:math' as math;

import 'package:flutter/services.dart';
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
import '../application/habits.dart';

/// How many weeks the calendar shows when there's room for them all.
const heatmapWeekCount = 26;

const _labelWidth = 34.0;
const _gap = 3.0;
const _minCell = 11.0;
const _maxCell = 32.0;

/// A day's square when the calendar stands next to the weekly statistics.
const _sideCell = 24.0;
const _monthsHeight = 16.0;

/// The calendar's width when it stands next to the weekly statistics.
const heatmapSideWidth =
    _labelWidth + heatmapWeekCount * (_sideCell + _gap) - _gap;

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
/// come can be ticked and unticked here, with the mouse or the keyboard.
class HabitHeatmap extends ConsumerWidget {
  const HabitHeatmap({super.key, required this.habit, required this.done});

  final Habit habit;
  final Set<String> done;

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
      info: isArchived(habit)
          ? 'The last 26 weeks, a square a day; today is ringed. It’s '
                'archived: unarchive it to tick its days again.'
          : 'The last 26 weeks, a square a day; today is ringed. Click a '
                'day that has come to tick it or take the tick back. With '
                'the keyboard: Tab to the calendar, move with the arrow keys '
                '(Home and End for the first and last day), then Enter or '
                'Space.',
      child: LayoutBuilder(
        builder: (context, c) {
          final fit = heatLayout(c.maxWidth);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Grid(
                habit: habit,
                weeks: all.sublist(all.length - fit.weeks),
                cell: fit.cell,
                today: today,
                formats: formats,
              ),
              const SizedBox(height: Insets.md),
              _Legend(habit: habit),
            ],
          );
        },
      ),
    );
  }
}

/// Moves the calendar's cursor by [weeks] columns and [days] rows.
class _MoveIntent extends Intent {
  const _MoveIntent({this.weeks = 0, this.days = 0});

  final int weeks;
  final int days;
}

/// Moves the calendar's cursor to the first or the [last] day that can be
/// ticked.
class _EdgeIntent extends Intent {
  const _EdgeIntent({required this.last});

  final bool last;
}

/// The squares, with the months above and the days of the week beside.
///
/// The squares are one tab stop: Tab enters and leaves the calendar once,
/// and inside it a cursor (starting on today) moves with the arrow keys.
class _Grid extends StatefulWidget {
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
  State<_Grid> createState() => _GridState();
}

class _GridState extends State<_Grid> {
  final _focus = FocusNode(debugLabel: 'habit calendar');

  /// The day the cursor was last put on (null: where it starts).
  DateTime? _cursor;

  /// Whether the cursor's ring shows: the calendar has the focus, from
  /// the keyboard.
  bool _ring = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Where the cursor is, as (week, day of the week): the day it was put
  /// on while that's shown; otherwise today, or the last day that can be
  /// ticked.
  (int, int) _position() {
    final weeks = widget.weeks;
    (int, int)? lastTickable;
    (int, int)? today;
    for (final (w, week) in weeks.indexed) {
      for (final (d, c) in week.indexed) {
        if (_cursor != null && c.day.isSameDay(_cursor!)) return (w, d);
        if (c.day.isSameDay(widget.today)) today = (w, d);
        if (c.canTick) lastTickable = (w, d);
      }
    }
    return today ?? lastTickable ?? (weeks.length - 1, 0);
  }

  void _putOn(int week, int day) =>
      setState(() => _cursor = widget.weeks[week][day].day);

  void _move(_MoveIntent by) {
    final (w, d) = _position();
    _putOn(
      (w + by.weeks).clamp(0, widget.weeks.length - 1),
      (d + by.days).clamp(0, 6),
    );
  }

  void _edge(_EdgeIntent to) {
    final cells = [for (final week in widget.weeks) ...week];
    final i = to.last
        ? cells.lastIndexWhere((c) => c.canTick)
        : cells.indexWhere((c) => c.canTick);
    if (i >= 0) _putOn(i ~/ 7, i % 7);
  }

  /// Ticks or unticks [c], when it's a day that can be.
  void _toggle(HeatCell c) {
    if (!c.canTick) return;
    HabitActions.of(
      context,
    ).setDone(widget.habit, c.day, done: c.state != HeatState.done);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final habit = widget.habit;
    final weeks = widget.weeks;
    final cell = widget.cell;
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
    final cursor = _position();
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
                            textScaler: TextScaler.noScaling,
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
                            textScaler: TextScaler.noScaling,
                            style: label,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Insets.xs),
              Semantics(
                container: true,
                explicitChildNodes: true,
                label: isArchived(habit)
                    ? '${habit.name}, calendar, archived. Arrow keys move by '
                          'day.'
                    : '${habit.name}, calendar. Arrow keys move by day, Enter '
                          'ticks the day.',
                child: FocusableActionDetector(
                  key: const Key('habit-heat-grid'),
                  focusNode: _focus,
                  onShowFocusHighlight: (v) => setState(() => _ring = v),
                  shortcuts: const {
                    SingleActivator(LogicalKeyboardKey.arrowUp): _MoveIntent(
                      days: -1,
                    ),
                    SingleActivator(LogicalKeyboardKey.arrowDown): _MoveIntent(
                      days: 1,
                    ),
                    SingleActivator(LogicalKeyboardKey.arrowLeft): _MoveIntent(
                      weeks: -1,
                    ),
                    SingleActivator(LogicalKeyboardKey.arrowRight): _MoveIntent(
                      weeks: 1,
                    ),
                    SingleActivator(LogicalKeyboardKey.home): _EdgeIntent(
                      last: false,
                    ),
                    SingleActivator(LogicalKeyboardKey.end): _EdgeIntent(
                      last: true,
                    ),
                  },
                  actions: {
                    _MoveIntent: CallbackAction<_MoveIntent>(
                      onInvoke: (i) {
                        _move(i);
                        return null;
                      },
                    ),
                    _EdgeIntent: CallbackAction<_EdgeIntent>(
                      onInvoke: (i) {
                        _edge(i);
                        return null;
                      },
                    ),
                    ActivateIntent: CallbackAction<ActivateIntent>(
                      onInvoke: (_) {
                        final (w, d) = _position();
                        _toggle(weeks[w][d]);
                        return null;
                      },
                    ),
                  },
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (i, week) in weeks.indexed)
                        Padding(
                          padding: EdgeInsets.only(left: i > 0 ? _gap : 0),
                          child: Column(
                            children: [
                              for (final (r, c) in week.indexed)
                                Padding(
                                  padding: EdgeInsets.only(
                                    top: r > 0 ? _gap : 0,
                                  ),
                                  child: _Cell(
                                    key: ValueKey(
                                      'habit-heat-${habit.id}-${dayKey(c.day)}',
                                    ),
                                    cell: c,
                                    color: Color(habit.color | 0xFF000000),
                                    size: cell,
                                    date:
                                        '${widget.formats.longDate(c.day)} '
                                        '${c.day.year}',
                                    isToday: c.day.isSameDay(widget.today),
                                    // (an archived habit's today is after
                                    // it was put away: no ring)
                                    ringToday:
                                        !isArchived(habit) &&
                                        c.day.isSameDay(widget.today),
                                    cursor: _ring && cursor == (i, r),
                                    // A click puts the cursor there too:
                                    // the keyboard carries on from it.
                                    onTap: () {
                                      _putOn(i, r);
                                      _focus.requestFocus();
                                      _toggle(c);
                                    },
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
        ),
      ],
    );
  }
}

/// One day's square: coloured by what the day was, with its date and
/// state in a tooltip (spoken once: the label is the tooltip's words).
class _Cell extends StatelessWidget {
  const _Cell({
    super.key,
    required this.cell,
    required this.color,
    required this.size,
    required this.date,
    required this.isToday,
    required this.ringToday,
    required this.cursor,
    required this.onTap,
  });

  final HeatCell cell;
  final Color color;
  final double size;
  final String date;
  final bool isToday;

  /// Whether it wears today's ring.
  final bool ringToday;

  /// Whether the calendar's keyboard cursor is on it, and showing.
  final bool cursor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final message = '${isToday ? 'Today, ' : ''}$date: ${cell.label}';
    return Tooltip(
      message: message,
      excludeFromSemantics: true,
      child: Semantics(
        label: message,
        button: cell.canTick,
        checked: cell.canTick ? cell.state == HeatState.done : null,
        focused: cursor,
        child: MouseRegion(
          cursor: cell.canTick ? SystemMouseCursors.click : MouseCursor.defer,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: _Square(
              state: cell.state,
              isToday: ringToday,
              cursor: cursor,
              color: color,
              size: size,
            ),
          ),
        ),
      ),
    );
  }
}

/// A day's square. Today wears a ring in the habit's colour whatever its
/// state (filled inside it once done); the keyboard cursor is a ring in
/// the text colour, drawn over the square.
class _Square extends StatelessWidget {
  const _Square({
    required this.state,
    required this.color,
    required this.size,
    this.isToday = false,
    this.cursor = false,
  });

  final HeatState state;
  final Color color;
  final double size;
  final bool isToday;
  final bool cursor;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final muted = g.textSecondary;
    final radius = BorderRadius.circular(size * 0.24);
    final done = state == HeatState.done;
    final BoxDecoration decoration;
    Widget? inside;
    if (isToday || state == HeatState.open) {
      final inset = (size * 0.12).clamp(1.5, 3.0);
      decoration = BoxDecoration(
        color: done ? null : color.withValues(alpha: 0.14),
        borderRadius: radius,
        border: Border.all(color: color, width: 1.6),
      );
      if (done) {
        inside = Padding(
          padding: EdgeInsets.all(inset),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(
                (size * 0.24 - inset - 1.6).clamp(1.0, size),
              ),
            ),
            child: const SizedBox.expand(),
          ),
        );
      }
    } else {
      decoration = switch (state) {
        HeatState.done => BoxDecoration(color: color, borderRadius: radius),
        HeatState.missed => BoxDecoration(
          color: muted.withValues(alpha: 0.22),
          borderRadius: radius,
          border: Border.all(color: muted.withValues(alpha: 0.6), width: 1.2),
        ),
        // A day nothing was asked of is a quiet solid square; a day
        // still to come is only an outline.
        HeatState.off || HeatState.open => BoxDecoration(
          color: muted.withValues(alpha: 0.14),
          borderRadius: radius,
        ),
        HeatState.upcoming => BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: muted.withValues(alpha: 0.2)),
        ),
        // (an outline of dashes: drawn inside)
        HeatState.afterArchive => BoxDecoration(borderRadius: radius),
      };
      if (state == HeatState.afterArchive) {
        inside = DashedOutline(
          radius: size * 0.24,
          color: muted.withValues(alpha: 0.6),
        );
      }
    }
    return Container(
      width: size,
      height: size,
      decoration: decoration,
      foregroundDecoration: cursor
          ? BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: g.textPrimary, width: 2),
            )
          : null,
      child: inside,
    );
  }
}

/// What the squares mean, for this habit's kind of schedule.
class _Legend extends StatelessWidget {
  const _Legend({required this.habit});

  final Habit habit;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final color = Color(habit.color | 0xFF000000);
    // (an archived habit's calendar has no today ring)
    final archived = isArchived(habit);
    Widget item(HeatState state, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Square(state: state, color: color, size: 12),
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
        children: [
          ...switch (habit.schedule) {
            // (any day will do: a day without it isn't a miss)
            HabitSchedule.weekly => [
              item(HeatState.done, 'Done'),
              item(HeatState.off, 'Not done'),
              if (!archived) item(HeatState.open, 'Today'),
              item(HeatState.upcoming, 'To come'),
            ],
            HabitSchedule.daily => [
              item(HeatState.done, 'Done'),
              item(HeatState.missed, 'Missed'),
              if (!archived) item(HeatState.open, 'Today'),
              item(HeatState.upcoming, 'To come'),
            ],
            HabitSchedule.custom => [
              item(HeatState.done, 'Done'),
              item(HeatState.missed, 'Missed'),
              if (!archived) item(HeatState.open, 'Today'),
              item(HeatState.off, 'Not its day'),
              item(HeatState.upcoming, 'To come'),
            ],
          },
          // (the quiet squares after the day it was put away)
          if (archived) item(HeatState.afterArchive, 'After it was archived'),
        ],
      ),
    );
  }
}

/// A rounded outline of short dashes, [radius] at the corners: what a day
/// that asked nothing of a habit, because it was put away, looks like (on
/// its calendar and on its row). Fills what it's given.
class DashedOutline extends StatelessWidget {
  const DashedOutline({super.key, required this.radius, required this.color});

  final double radius;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DashedPainter(radius: radius, color: color),
    child: const SizedBox.expand(),
  );
}

class _DashedPainter extends CustomPainter {
  _DashedPainter({required this.radius, required this.color});

  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(0.5);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 4) {
        canvas.drawPath(m.extractPath(d, math.min(d + 2, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedPainter old) =>
      old.radius != radius || old.color != color;
}
