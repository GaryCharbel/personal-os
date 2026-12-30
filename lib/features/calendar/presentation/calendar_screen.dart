import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../tasks/application/task_actions.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/task_details_host.dart';
import '../application/calendar.dart';
import '../application/event_actions.dart';
import 'event_editor.dart';

part 'calendar_agenda.dart';
part 'calendar_time_grid.dart';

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
    final state = ref.watch(calendarProvider);
    final cal = ref.read(calendarProvider.notifier);
    final today = ref.watch(todayProvider);
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final view = state.view;
    final focus = state.focus;
    final days = daysShown(view, focus, weekStart);
    final showingToday = switch (view) {
      CalendarView.month =>
        focus.year == today.year && focus.month == today.month,
      _ => days.any((d) => d.isSameDay(today)),
    };
    final unit = view.label.toLowerCase();
    // A new event goes on today when it's shown, else on the shown day or
    // the week's first day (not off-screen today); in Month, today.
    final newEventDay = view == CalendarView.month || showingToday
        ? null
        : days.first;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.pageUp): cal.previous,
        const SingleActivator(LogicalKeyboardKey.pageDown): cal.next,
        const SingleActivator(LogicalKeyboardKey.home): cal.today,
        const SingleActivator(LogicalKeyboardKey.keyM): () =>
            cal.setView(CalendarView.month),
        const SingleActivator(LogicalKeyboardKey.keyW): () =>
            cal.setView(CalendarView.week),
        const SingleActivator(LogicalKeyboardKey.keyD): () =>
            cal.setView(CalendarView.day),
        const SingleActivator(LogicalKeyboardKey.keyA): () =>
            cal.setView(CalendarView.agenda),
        const SingleActivator(LogicalKeyboardKey.keyN): () =>
            showEventEditor(context, day: newEventDay),
        // Ctrl+N adds elsewhere in the app; here too.
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            showEventEditor(context, day: newEventDay),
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
                  'the Work/Personal view. M, W, D, A switch between month, '
                  'week, day and agenda; Page Up / Page Down move, Home comes back '
                  'to today. N, or a double-click on a day or a time, adds '
                  'an event; click an event to edit it, a task to open it, '
                  'a date to see that day.',
              actions: [
                Tooltip(
                  message: 'Back to today (Home)',
                  child: OutlinedButton(
                    key: const Key('calendar-today'),
                    onPressed: showingToday ? null : cal.today,
                    child: const Text('Today'),
                  ),
                ),
                Tooltip(
                  message: 'New event (N or Ctrl+N)',
                  child: FilledButton.icon(
                    key: const Key('calendar-new-event'),
                    onPressed: () => showEventEditor(context, day: newEventDay),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New event'),
                  ),
                ),
              ],
              // Where you are and how you look at it.
              bottom: Row(
                children: [
                  IconButton(
                    key: const Key('calendar-previous'),
                    tooltip: 'Previous $unit (Page Up)',
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: cal.previous,
                  ),
                  IconButton(
                    key: const Key('calendar-next'),
                    tooltip: 'Next $unit (Page Down)',
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: cal.next,
                  ),
                  const SizedBox(width: Insets.sm),
                  // Always the whole period: in a narrow window it gets a
                  // little smaller rather than cut off.
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        periodLabel(view, focus, days),
                        key: const Key('calendar-month'),
                        maxLines: 1,
                        style: context.text.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: Insets.md),
                  SegmentToggle<CalendarView>(
                    key: const Key('calendar-view'),
                    value: view,
                    options: [
                      for (final v in CalendarView.values)
                        SegmentOption(
                          v,
                          v.label.toUpperCase(),
                          tooltip: '${v.label} (${v.key})',
                        ),
                    ],
                    onChanged: cal.setView,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Insets.xxl,
                  0,
                  Insets.xxl,
                  Insets.xxl,
                ),
                child: view == CalendarView.month
                    ? _MonthView(month: focus)
                    : view == CalendarView.agenda
                    ? _Agenda(days: days, window: dataWindowStart(view, days))
                    : _TimeGrid(
                        days: days,
                        window: dataWindowStart(view, days),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The header's date: "December 2026", "14 – 20 Dec 2026" (or across a
/// month or year end, "28 Dec – 3 Jan 2027") or "Wed 16 Dec 2026".
String periodLabel(CalendarView view, DateTime focus, List<DateTime> days) {
  switch (view) {
    case CalendarView.month:
      return DateFormat('MMMM yyyy').format(focus);
    case CalendarView.day:
      return DateFormat('EEE d MMM yyyy').format(focus);
    case CalendarView.week:
    case CalendarView.agenda:
      final a = days.first, b = days.last;
      // The year once, at the end ("22 Dec – 18 Jan 2027"): short enough
      // for the smallest window, and the start's year is clear from it.
      if (a.month != b.month || a.year != b.year) {
        return '${DateFormat('d MMM').format(a)} – '
            '${DateFormat('d MMM yyyy').format(b)}';
      }
      return '${a.day} – ${DateFormat('d MMM yyyy').format(b)}';
  }
}

class _MonthView extends ConsumerStatefulWidget {
  const _MonthView({required this.month});

  final DateTime month;

  @override
  ConsumerState<_MonthView> createState() => _MonthViewState();
}

class _MonthViewState extends ConsumerState<_MonthView> {
  /// The last month's items, kept on screen while a new month loads (each
  /// month is a fresh source, so it would otherwise flash a spinner).
  Map<String, List<CalendarItem>>? _last;

  @override
  Widget build(BuildContext context) {
    final month = widget.month;
    final weekStart = ref.watch(settingsProvider.select((s) => s.weekStart));
    final days = monthGrid(month, weekStart);
    var items = ref.watch(calendarItemsProvider(days.first));
    if (items.value case final byDay?) {
      _last = byDay;
    } else if (items.isLoading && _last != null) {
      items = AsyncData(_last!);
    }
    final today = ref.watch(todayProvider);
    final headerStyle = context.text.labelMedium?.copyWith(
      fontWeight: FontWeight.w700,
    );
    return GlassCard(
      key: const Key('calendar-month-grid'),
      padding: const EdgeInsets.all(Insets.sm),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, box) {
              // "Mon", or "Mo" when a name doesn't fit its column (very
              // large text), as the side panel's month shows them: never
              // broken over two lines.
              final week = days.take(7).toList();
              final column = box.maxWidth / 7;
              final short = week.any(
                (d) =>
                    _textWidth(
                      context,
                      DateFormat('EEE').format(d),
                      headerStyle,
                    ) >
                    column,
              );
              Widget header(DateTime d) {
                final text = Text(
                  short
                      ? DateFormat('E').format(d).substring(0, 2)
                      : DateFormat('EEE').format(d),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  softWrap: false,
                  style: headerStyle,
                );
                if (!short) return text;
                // The whole name on hover.
                return Tooltip(
                  message: DateFormat('EEEE').format(d),
                  waitDuration: const Duration(milliseconds: 500),
                  child: text,
                );
              }

              return Row(
                children: [
                  for (final d in week)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: Insets.xs,
                        ),
                        child: header(d),
                      ),
                    ),
                ],
              );
            },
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
              data: (byDay) => Stack(
                children: [
                  Column(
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
                  if (!days.any(
                    (d) =>
                        d.month == month.month &&
                        (byDay[dayKey(d)]?.isNotEmpty ?? false),
                  ))
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.all(Insets.md),
                        child: Pill(
                          key: const Key('calendar-empty'),
                          icon: Icons.event_available_rounded,
                          label:
                              'Nothing in ${DateFormat('MMMM').format(month)}'
                              ' yet',
                        ),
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

/// One day of the month: its number and as many items as fit; how many
/// more there are sits next to the number ("+2") and lists the whole day.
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

  /// A chip's height at normal text size (and the least it ever is).
  static const _chipHeight = 20.0;
  static const _gap = 2.0;

  /// The number row's height at normal text size (and the least it is).
  static const _numberHeight = 22.0;

  /// The day number's text style (before colour), drawn and measured with
  /// it.
  static TextStyle? _numberStyle(BuildContext context) => _tight(
    context,
    context.text.labelMedium?.copyWith(fontWeight: FontWeight.w800),
  );

  static TextStyle? _moreStyle(BuildContext context) => _tight(
    context,
    context.text.labelSmall?.copyWith(fontWeight: FontWeight.w800),
  );

  /// The room above and below a line of text in a chip or the number row:
  /// less with larger text, so a chip still fits under the number.
  static double _linePad(BuildContext context) => _largerText(context) ? 2 : 4;

  /// A chip's height at the current text size: its line of text with a
  /// little room, never less than [_chipHeight].
  static double chipHeightOf(BuildContext context) => math.max(
    _chipHeight,
    _lineHeight(context, _ItemChip._titleStyle(context)) + _linePad(context),
  );

  /// The "+N" button's height: its line with a little room.
  static double _moreHeight(BuildContext context) =>
      _lineHeight(context, _moreStyle(context)) + 2;

  /// The "+N" button's width with [label] in it.
  static double _moreWidth(BuildContext context, String label) =>
      _textWidth(context, label, _moreStyle(context)) + 12;

  /// What the button for the items not shown can say, best first: with no
  /// chip shown, "3 items" ("+3" alone reads oddly) or, where that doesn't
  /// fit, "+3"; under shown chips, "+3".
  List<String> _moreLabels(int shown) {
    final more = items.length - shown;
    return [if (shown == 0) more == 1 ? '1 item' : '$more items', '+$more'];
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final cell = Container(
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
      child: Stack(
        children: [
          // Behind the chips: a double-click on a day's free space adds an
          // event on it (chips keep instant single clicks).
          Positioned.fill(
            child: GestureDetector(
              key: ValueKey('calendar-add-${dayKey(day)}'),
              behavior: HitTestBehavior.opaque,
              onDoubleTap: () => showEventEditor(context, day: day),
            ),
          ),
          LayoutBuilder(
            builder: (context, box) {
              final layout = _layout(context, box);
              final shown = layout.shown;
              final label = layout.more;
              final moreButton = label == null
                  ? null
                  : _moreButton(context, label, shown: shown);
              Widget number = _DayNumber(day: day, isToday: isToday);
              if (layout.shrinkNumber) {
                // Taller than the whole cell (huge text in a small window):
                // made to fit rather than cut.
                number = FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.topStart,
                  child: number,
                );
              }
              return Opacity(
                key: ValueKey('calendar-day-${dayKey(day)}'),
                opacity: inMonth ? 1 : 0.5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: layout.numberRow,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Tooltip(
                            message:
                                'Open ${DateFormat('EEEE d MMMM').format(day)}',
                            waitDuration: const Duration(milliseconds: 500),
                            child: InkWell(
                              key: ValueKey('calendar-open-${dayKey(day)}'),
                              borderRadius: BorderRadius.circular(Radii.sm),
                              onTap: () => ProviderScope.containerOf(
                                context,
                                listen: false,
                              ).read(calendarProvider.notifier).openDay(day),
                              child: number,
                            ),
                          ),
                          if (layout.shrinkMore && moreButton != null)
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.topEnd,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: moreButton,
                                ),
                              ),
                            )
                          else ...[
                            const Spacer(),
                            if (!layout.moreOnOwnLine) ?moreButton,
                          ],
                        ],
                      ),
                    ),
                    for (final item in items.take(shown))
                      Padding(
                        padding: const EdgeInsets.only(bottom: _gap),
                        child: _ItemChip(
                          item: item,
                          day: day,
                          height: layout.chipHeight,
                        ),
                      ),
                    if (layout.moreOnOwnLine && moreButton != null)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: moreButton,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
    return Semantics(
      container: true,
      onTapHint: 'double-click to add an event',
      label:
          '${DateFormat('EEEE d MMMM').format(day)}'
          '${isToday ? ', today' : ''}: '
          '${items.isEmpty ? 'nothing' : '${items.length} '
                    '${items.length == 1 ? 'item' : 'items'}'}',
      // Drop an event or deadline here to move it to this day.
      child: DragTarget<_DragData>(
        onWillAcceptWithDetails: (d) => !d.data.from.isSameDay(day),
        onAcceptWithDetails: (d) => _drop(context, d.data, day),
        builder: (context, candidates, _) => candidates.isEmpty
            ? cell
            : DecoratedBox(
                key: ValueKey('calendar-drop-${dayKey(day)}'),
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  color: g.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(Radii.sm),
                  border: Border.all(color: g.accent, width: 1.5),
                ),
                child: cell,
              ),
      ),
    );
  }

  /// How the day fills [box]: the number row and chip heights for the
  /// current text size (as at normal size, or taller), how many chips fit,
  /// and what the button for the rest says and where it goes. Every line
  /// goes to items; what doesn't fit is counted beside the number, or, when
  /// the two don't fit side by side (very large text), on a line of its own
  /// under the chips. The number row is never taller than the cell.
  ({
    double numberRow,
    double chipHeight,
    int shown,
    String? more,
    bool moreOnOwnLine,
    bool shrinkMore,
    bool shrinkNumber,
  })
  _layout(BuildContext context, BoxConstraints box) {
    final chipHeight = chipHeightOf(context);
    final moreHeight = _moreHeight(context);
    final numberHeight = math.max(
      _numberHeight,
      math.max(
        _lineHeight(context, _numberStyle(context)) + _linePad(context),
        moreHeight,
      ),
    );
    final shrinkNumber = numberHeight > box.maxHeight;
    int fit(double room) =>
        (room / (chipHeight + _gap)).floor().clamp(0, items.length);
    ({
      double numberRow,
      double chipHeight,
      int shown,
      String? more,
      bool moreOnOwnLine,
      bool shrinkMore,
      bool shrinkNumber,
    })
    result(
      int shown,
      String? more, {
      bool ownLine = false,
      bool shrink = false,
    }) => (
      numberRow: math.min(numberHeight, box.maxHeight),
      chipHeight: chipHeight,
      shown: shown,
      more: more,
      moreOnOwnLine: ownLine,
      shrinkMore: shrink,
      shrinkNumber: shrinkNumber,
    );

    final lines = fit(box.maxHeight - numberHeight);
    if (lines >= items.length) return result(lines, null);
    if (shrinkNumber) {
      // Not even the number fits: the count beside it, made to fit too.
      return result(0, _moreLabels(0).last, shrink: true);
    }
    final numberWidth =
        _textWidth(context, '${day.day}', _numberStyle(context)) +
        (isToday ? 12 : 4);
    for (final label in _moreLabels(lines)) {
      if (numberWidth + _moreWidth(context, label) <= box.maxWidth) {
        return result(lines, label);
      }
    }
    final belowRoom = box.maxHeight - numberHeight - moreHeight;
    if (belowRoom >= 0) {
      final below = fit(belowRoom);
      final labels = _moreLabels(below);
      return result(
        below,
        labels.firstWhere(
          (l) => _moreWidth(context, l) <= box.maxWidth,
          orElse: () => labels.last,
        ),
        ownLine: true,
      );
    }
    // No room for it anywhere at its size (huge text in the smallest
    // window): beside the number, made to fit.
    return result(lines, _moreLabels(lines).last, shrink: true);
  }

  /// "+N" (or "N items" when no chip is shown): how many more items the
  /// day has; opens the whole day.
  Widget _moreButton(BuildContext context, String label, {required int shown}) {
    final g = context.glass;
    final more = items.length - shown;
    final on = DateFormat('d MMMM').format(day);
    return Tooltip(
      message: shown == 0
          ? 'Show all ${items.length} on $on'
          : '$more more – show all ${items.length} on $on',
      child: InkWell(
        key: ValueKey('calendar-more-${dayKey(day)}'),
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: () => _showDay(context, day, items),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: g.accent.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: _moreStyle(context)?.copyWith(color: g.textPrimary),
          ),
        ),
      ),
    );
  }
}

/// [text]'s height on one line in [style] at the current text size.
double _lineHeight(BuildContext context, TextStyle? style) =>
    _measure(context, '0', style).height;

/// [text]'s width on one line in [style] at the current text size.
double _textWidth(BuildContext context, String text, TextStyle? style) =>
    _measure(context, text, style).width;

/// Sizes already measured, by text and style, for one text size: the
/// month's 42 cells ask the same few questions on every build, so each is
/// measured once (a new text size starts afresh).
(TextScaler, Map<(String, TextStyle?), Size>)? _measureMemo;

/// The most sizes [_measureMemo] keeps before it starts afresh (titles
/// come and go).
const _measureMemoMax = 2000;

Size _measure(BuildContext context, String text, TextStyle? style) {
  final scaler = MediaQuery.textScalerOf(context);
  var memo = _measureMemo;
  if (memo == null || memo.$1 != scaler || memo.$2.length >= _measureMemoMax) {
    memo = (scaler, <(String, TextStyle?), Size>{});
    _measureMemo = memo;
  }
  return memo.$2.putIfAbsent((text, style), () {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      // One line of text is as wide either way round.
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  });
}

/// Whether the text is set larger than normal (an accessibility setting).
bool _largerText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1;

/// [style] with a tighter line (1.2 times the letter size) when the text is
/// larger than normal, so a month cell still has room for a chip under the
/// number; at normal size it is left exactly as it is.
TextStyle? _tight(BuildContext context, TextStyle? style) =>
    _largerText(context) ? style?.copyWith(height: 1.2) : style;

/// [title] as it fits [maxWidth] on one line in [style], with larger text:
/// whole, or as many whole words as fit followed by "…", so it is never
/// cut mid-word (a first word longer than the space is still cut, with
/// "…"). At normal size it is left as it is (the line end cuts it).
String _wholeWords(
  BuildContext context,
  String title,
  TextStyle? style,
  double maxWidth,
) {
  if (!_largerText(context) || !maxWidth.isFinite) return title;
  if (_textWidth(context, title, style) <= maxWidth) return title;
  final words = [
    for (final w in title.split(' '))
      if (w.isNotEmpty) w,
  ];
  for (var k = words.length - 1; k >= 1; k--) {
    final s = '${words.take(k).join(' ')}…';
    if (_textWidth(context, s, style) <= maxWidth) return s;
  }
  return title;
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
      style: _DayCell._numberStyle(context)?.copyWith(
        color: isToday
            ? Theme.of(context).colorScheme.onPrimary
            : g.textPrimary,
      ),
    );
    if (!isToday) {
      // [_DayCell._linePad] above and below, half on each side.
      final v = _DayCell._linePad(context) / 2;
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: 2, vertical: v),
        child: text,
      );
    }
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
  const _ItemChip({
    required this.item,
    required this.day,
    this.draggable = true,
    this.height = _DayCell._chipHeight,
  });

  /// False where there's nowhere to drop it (the day's list dialog).
  final bool draggable;

  /// Its height (taller with larger text where the space allows it, see
  /// [_DayCell.chipHeightOf]).
  final double height;

  /// Its title's text style (before colour).
  static TextStyle? _titleStyle(BuildContext context) => _tight(
    context,
    context.text.labelSmall?.copyWith(fontWeight: FontWeight.w700),
  );

  final CalendarItem item;

  /// The day this chip is drawn on (a multi-day event shows on several).
  final DateTime day;

  /// Narrower than this, a chip shows only its title.
  static const _timeMinWidth = 120.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    // Stored colours may lack alpha (0xRRGGBB): always opaque.
    final color = item.color != null
        ? Color(item.color! | 0xFF000000)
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
    final lastDay = item.end
        ?.subtract(const Duration(microseconds: 1))
        .startOfDay;
    final when = item.allDay
        ? (!isEvent
              ? 'Due ${formats.shortDate(item.start)}'
              : lastDay != null && lastDay.isAfter(item.start.startOfDay)
              ? 'All day, ${formats.shortDate(item.start)} – '
                    '${formats.shortDate(lastDay)}'
              : 'All day, ${formats.shortDate(item.start)}')
        : item.end != null && item.end!.isAfter(item.start)
        ? '${formats.shortDate(item.start)} ${formats.time(item.start)} – '
              '${item.end!.isSameDay(item.start) ? formats.time(item.end!) : '${formats.shortDate(item.end!)} ${formats.time(item.end!)}'}'
        : '${formats.shortDate(item.start)} ${formats.time(item.start)}';
    final kind = switch (item.kind) {
      CalendarItemKind.event => 'Event',
      CalendarItemKind.task => item.done ? 'Task (done)' : 'Task deadline',
      CalendarItemKind.reminder => item.done ? 'Reminder (sent)' : 'Reminder',
    };
    // An event opens its editor; a deadline (or a task's reminder) its
    // task.
    final opensTask = !isEvent && item.taskId != null;
    final opens = isEvent || opensTask;
    final titleStyle = _titleStyle(context)?.copyWith(
      color: g.textPrimary.withValues(alpha: item.done ? 0.55 : 1),
      decoration: item.kind == CalendarItemKind.task && item.done
          ? TextDecoration.lineThrough
          : null,
    );
    Widget chipFor(bool withTime) => Container(
      height: height,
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
          if (withTime) ...[
            Text(
              formats.compactTime(item.start),
              maxLines: 1,
              // The title's line, so it fits the chip at any text size.
              style: _titleStyle(context)?.copyWith(color: g.textSecondary),
            ),
            const SizedBox(width: 3),
          ],
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => Text(
                _wholeWords(context, item.title, titleStyle, box.maxWidth),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: titleStyle,
              ),
            ),
          ),
        ],
      ),
    );
    final VoidCallback? onTap = isEvent && item.event != null
        ? () => showEventEditor(
            context,
            event: item.event,
            occurrence: item.start,
          )
        : opensTask
        ? () => ref.read(selectedTaskProvider.notifier).select(item.taskId)
        : null;
    return Tooltip(
      message: [
        item.title,
        '$kind · $when',
        if (item.event?.location.isNotEmpty ?? false) item.event!.location,
        // Rebuilds only when this event's project name changes.
        if (ref.watch(
              projectNamesProvider.select(
                (m) => m.value?[item.event?.projectId],
              ),
            )
            case final project?)
          'Project: $project',
        if (isEvent) 'Click to edit',
        if (opensTask) 'Click to open the task',
        if (draggable && _canDrag(item)) 'Drag to another day to move it',
      ].join('\n'),
      waitDuration: const Duration(milliseconds: 400),
      child: Semantics(
        button: opens,
        label: '$kind: ${item.title}, $when',
        excludeSemantics: true,
        // The merged node keeps the action (a screen reader can open it).
        onTap: onTap,
        child: InkWell(
          key: ValueKey('calendar-item-${item.kind.name}-${item.id}'),
          borderRadius: BorderRadius.circular(5),
          onTap: onTap,
          // The time only when there's room for it and a readable title
          // (it's in the tooltip either way).
          child: LayoutBuilder(
            builder: (context, box) {
              final chip = chipFor(
                showTime &&
                    box.maxWidth >=
                        MediaQuery.textScalerOf(context).scale(_timeMinWidth),
              );
              if (!draggable || !_canDrag(item)) return chip;
              return Draggable<_DragData>(
                data: (item: item, from: day),
                feedback: _DragFeedback(
                  size: Size(box.maxWidth, height),
                  child: chip,
                ),
                childWhenDragging: Opacity(opacity: 0.35, child: chip),
                child: chip,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// What's dragged on the calendar: an item and the day it was picked up
/// from (a multi-day event can be picked up on any of its days).
typedef _DragData = ({CalendarItem item, DateTime from});

/// Events and open deadlines can be moved by dragging (reminders follow
/// their event or task; finished tasks stay where they were done).
bool _canDrag(CalendarItem i) => switch (i.kind) {
  CalendarItemKind.event => i.event != null,
  CalendarItemKind.task => i.taskId != null && !i.done,
  CalendarItemKind.reminder => false,
};

/// The dragged item, as it looks, slightly lifted.
class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.size, required this.child});

  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: Opacity(
      opacity: 0.9,
      child: SizedBox.fromSize(size: size, child: child),
    ),
  );
}

/// Moves what [d] carries to [day]: by the days between where it was
/// picked up and [day], keeping its time; or, given [minute] (of [day], a
/// drop on the time grid), to that time. A repeating task only moves by
/// days (a new time would restart its series).
Future<void> _drop(
  BuildContext context,
  _DragData d,
  DateTime day, {
  int? minute,
}) async {
  final item = d.item;
  final days = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(d.from.year, d.from.month, d.from.day)).inDays;
  if (item.kind == CalendarItemKind.event) {
    final from = item.start;
    // A time only for a drop of the event's own first day on the grid.
    final to = minute != null && !item.allDay && from.isSameDay(d.from)
        ? DateTime(day.year, day.month, day.day, 0, minute)
        : DateTime(
            from.year,
            from.month,
            from.day + days,
            from.hour,
            from.minute,
          );
    final actions = EventActions.of(context);
    final event = item.event!;
    if (event.recurrence != null) {
      // One occurrence of a repeating event: this one, or all of them?
      final scope = await askOccurrenceScope(context, verb: 'Move');
      if (scope == null) return;
      if (scope == OccurrenceScope.one) {
        await actions.moveOccurrence(event, from: from, to: to);
        return;
      }
    }
    await actions.move(event, from: from, to: to);
    return;
  }
  final actions = TaskActions.of(context);
  final repo = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(taskRepositoryProvider);
  final task = await repo.getTask(item.taskId!);
  final due = task?.dueAt?.toLocal();
  if (task == null || due == null) return;
  // A time only for a timed, one-off deadline (one without a time stays
  // date-only; a repeating one moves by days).
  if (minute != null && task.recurrence == null && task.hasDueTime) {
    final at = DateTime(day.year, day.month, day.day, 0, minute);
    if (task.hasDueTime && at.isAtSameMomentAs(due)) return;
    await actions.setDueMany([task], at, hasTime: true);
  } else if (days != 0) {
    await actions.reschedule(
      task,
      DateTime(due.year, due.month, due.day + days),
    );
  }
}

/// The whole of [day] in a dialog (when it doesn't fit its cell).
Future<void> _showDay(
  BuildContext context,
  DateTime day,
  List<CalendarItem> items,
) => showAppDialog<void>(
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
                child: _ItemChip(
                  item: item,
                  day: day,
                  draggable: false,
                  height: _DayCell.chipHeightOf(context),
                ),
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
