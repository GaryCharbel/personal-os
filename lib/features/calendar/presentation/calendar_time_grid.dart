part of 'calendar_screen.dart';

/// Week and Day views: the days side by side, all-day items on top and
/// timed ones placed at their hours, with a line at the current time.
class _TimeGrid extends ConsumerStatefulWidget {
  const _TimeGrid({required this.days, required this.window});

  final List<DateTime> days;

  /// Where the loaded data starts ([dataWindowStart]).
  final DateTime window;

  @override
  ConsumerState<_TimeGrid> createState() => _TimeGridState();
}

class _TimeGridState extends ConsumerState<_TimeGrid> {
  static const hourHeight = 48.0;
  static const gutter = 56.0;

  /// The last items shown, kept while another week or day loads.
  Map<String, List<CalendarItem>>? _last;

  late final _scroll = ScrollController(initialScrollOffset: 7 * hourHeight);

  /// Whether these days were scrolled to their first item yet (once their
  /// items are in; again when moving to other days).
  bool _placed = false;

  @override
  void didUpdateWidget(_TimeGrid old) {
    super.didUpdateWidget(old);
    if (old.days.first != widget.days.first ||
        old.days.length != widget.days.length) {
      _placed = false;
    }
  }

  /// Where the hours open: the first timed item of these days, an hour
  /// before now when today is shown and that's earlier, or 7 AM when
  /// there's nothing (half an hour of room above).
  double _openingOffset(Map<String, List<CalendarItem>> byDay, DateTime now) {
    var first = 24 * 60;
    for (final d in widget.days) {
      for (final i in byDay[dayKey(d)] ?? const <CalendarItem>[]) {
        // An overnight event's next day (it started the day before) isn't
        // where that day begins.
        if (i.allDay || !i.start.isSameDay(d)) continue;
        final m = i.start.hour * 60 + i.start.minute;
        if (m < first) first = m;
      }
      if (d.isSameDay(now)) {
        final soon = (now.hour - 1) * 60;
        if (soon < first) first = soon;
      }
    }
    if (first == 24 * 60) first = 7 * 60;
    return ((first - 30).clamp(0, 24 * 60) / 60) * hourHeight;
  }

  @override
  void dispose() {
    _autoScroll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // Dragging near the top or bottom of the hours scrolls them, so any hour
  // can be reached in one drag.
  final _hoursKey = GlobalKey();
  Timer? _autoScroll;
  int _autoDirection = 0;

  /// A drag is over the hours at [global] (the dragged item's top-left).
  void _dragAt(Offset global) {
    final box = _hoursKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_scroll.hasClients) return;
    final y = box.globalToLocal(global).dy;
    const edge = 48.0;
    final direction = y < edge
        ? -1
        : y > box.size.height - edge
        ? 1
        : 0;
    if (direction == _autoDirection) return;
    _autoDirection = direction;
    _autoScroll?.cancel();
    _autoScroll = direction == 0
        ? null
        : Timer.periodic(const Duration(milliseconds: 30), (_) {
            final p = _scroll.position;
            final to = (p.pixels + 14 * _autoDirection).clamp(
              0.0,
              p.maxScrollExtent,
            );
            if (to == p.pixels) return;
            _scroll.jumpTo(to);
          });
  }

  /// The drag left the hours, or was dropped.
  void _dragDone() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _autoDirection = 0;
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.days;
    var items = ref.watch(calendarItemsProvider(widget.window));
    // These days' own data is in (not the previous days' kept below).
    final ready = items.hasValue && !items.isLoading;
    if (items.value case final byDay?) {
      _last = byDay;
    } else if (items.isLoading && _last != null) {
      items = AsyncData(_last!);
    }
    final today = ref.watch(todayProvider);
    return GlassCard(
      key: const Key('calendar-time-grid'),
      padding: const EdgeInsets.all(Insets.sm),
      child: items.when(
        skipLoadingOnReload: true,
        loading: () => const LoadingState(),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load the calendar.",
          onRetry: () => retryCalendar(ref, widget.window),
        ),
        data: (byDay) {
          // Only on real data for these days (not the previous days' kept
          // while loading).
          if (!_placed && ready) {
            _placed = true;
            final to = _openingOffset(byDay, ref.read(nowProvider));
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_scroll.hasClients) {
                _scroll.jumpTo(
                  to.clamp(0, _scroll.position.maxScrollExtent).toDouble(),
                );
              }
            });
          }
          List<CalendarItem> on(DateTime d) => byDay[dayKey(d)] ?? const [];
          final allDay = {
            for (final d in days) d: on(d).where((i) => i.allDay).toList(),
          };
          // Room for up to three all-day lines; more show as "+N".
          final allDayLines = allDay.values
              .fold(0, (m, l) => l.length > m ? l.length : m)
              .clamp(0, 3);
          // Only once these days' data is in (not while the previous
          // days' are shown).
          final empty = ready && days.every((d) => on(d).isEmpty);
          return Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: gutter),
                  for (final d in days)
                    Expanded(
                      child: _DayHeader(
                        day: d,
                        isToday: d.isSameDay(today),
                        single: days.length == 1,
                      ),
                    ),
                ],
              ),
              if (allDayLines > 0)
                Padding(
                  padding: const EdgeInsets.only(top: Insets.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: gutter,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            'All day',
                            style: context.text.labelSmall?.copyWith(
                              color: context.glass.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      for (final d in days)
                        Expanded(
                          child: _AllDayCell(
                            day: d,
                            items: allDay[d]!,
                            lines: allDayLines,
                            whole: on(d),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: Insets.xs),
              Divider(height: 1, color: context.glass.border),
              Expanded(
                child: Stack(
                  children: [
                    KeyedSubtree(
                      key: _hoursKey,
                      child: SingleChildScrollView(
                        key: const Key('calendar-hours'),
                        controller: _scroll,
                        child: SizedBox(
                          height: 24 * hourHeight,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const _HourLabels(),
                              for (final d in days)
                                Expanded(
                                  child: _DayColumn(
                                    day: d,
                                    items: on(d),
                                    isToday: d.isSameDay(today),
                                    onDragAt: _dragAt,
                                    onDragDone: _dragDone,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (empty)
                      // Doesn't block double-clicks on the hours beneath.
                      IgnorePointer(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.all(Insets.md),
                            child: Pill(
                              key: const Key('calendar-empty'),
                              icon: Icons.event_available_rounded,
                              label: days.length == 1
                                  ? 'Nothing on this day yet'
                                  : 'Nothing this week yet',
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// "Mon 14" over a day's column; opens the day (in the Week view).
class _DayHeader extends ConsumerWidget {
  const _DayHeader({
    required this.day,
    required this.isToday,
    required this.single,
  });

  final DateTime day;
  final bool isToday;

  /// The Day view's only column: nothing to open.
  final bool single;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final label = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          DateFormat('EEE').format(day),
          style: context.text.labelMedium?.copyWith(
            color: g.textSecondary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 6),
        _DayNumber(day: day, isToday: isToday),
      ],
    );
    if (single) return Padding(padding: const EdgeInsets.all(4), child: label);
    return Tooltip(
      message: 'Open ${DateFormat('EEEE d MMMM').format(day)}',
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        key: ValueKey('calendar-open-${dayKey(day)}'),
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: () => ref.read(calendarProvider.notifier).openDay(day),
        child: Padding(padding: const EdgeInsets.all(4), child: label),
      ),
    );
  }
}

/// A day's all-day items, up to [lines]; the rest as "+N" (the whole day).
class _AllDayCell extends StatelessWidget {
  const _AllDayCell({
    required this.day,
    required this.items,
    required this.lines,
    required this.whole,
  });

  final DateTime day;
  final List<CalendarItem> items;
  final int lines;

  /// Everything on the day, for the "+N" list.
  final List<CalendarItem> whole;

  @override
  Widget build(BuildContext context) {
    final shown = items.length <= lines ? items.length : lines - 1;
    final more = items.length - shown;
    // A drop here moves the item to this day, keeping its time.
    return DragTarget<_DragData>(
      onWillAcceptWithDetails: (d) => !d.data.from.isSameDay(day),
      onAcceptWithDetails: (d) => _drop(context, d.data, day),
      builder: (context, candidates, _) => Container(
        key: ValueKey('calendar-allday-${dayKey(day)}'),
        constraints: const BoxConstraints(minHeight: _DayCell._chipHeight),
        decoration: BoxDecoration(
          color: candidates.isEmpty
              ? null
              : context.glass.accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        child: _strip(context, shown, more),
      ),
    );
  }

  Widget _strip(BuildContext context, int shown, int more) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final i in items.take(shown))
            Padding(
              padding: const EdgeInsets.only(bottom: _DayCell._gap),
              child: _ItemChip(item: i, day: day),
            ),
          if (more > 0)
            SizedBox(
              height: _DayCell._chipHeight,
              child: TextButton(
                key: ValueKey('calendar-allday-more-${dayKey(day)}'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: Size.zero,
                  alignment: Alignment.centerLeft,
                ),
                onPressed: () => _showDay(context, day, whole),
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
  }
}

class _HourLabels extends ConsumerWidget {
  const _HourLabels();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final formats = ref.watch(dateFormatsProvider);
    final g = context.glass;
    return SizedBox(
      width: _TimeGridState.gutter,
      child: Stack(
        children: [
          for (var h = 1; h < 24; h++)
            Positioned(
              top: h * _TimeGridState.hourHeight - 7,
              right: Insets.sm,
              child: Text(
                formats.compactTime(DateTime(2000, 1, 1, h)),
                style: context.text.labelSmall?.copyWith(
                  color: g.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One day's hours: hour lines, its timed items placed by [layoutDay], the
/// current time (today), and a double-click on free time adds an event at
/// that half hour.
class _DayColumn extends ConsumerWidget {
  const _DayColumn({
    required this.day,
    required this.items,
    required this.isToday,
    required this.onDragAt,
    required this.onDragDone,
  });

  final DateTime day;
  final List<CalendarItem> items;
  final bool isToday;

  /// Something is being dragged over this day (for auto-scrolling).
  final ValueChanged<Offset> onDragAt;
  final VoidCallback onDragDone;

  static const _h = _TimeGridState.hourHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final slots = layoutDay(items, day);
    final now = isToday ? ref.watch(nowProvider) : null;
    // A drop here moves the item to the time under its top edge, snapped
    // to 15 minutes.
    return DragTarget<_DragData>(
      onMove: (d) => onDragAt(d.offset),
      onLeave: (_) => onDragDone(),
      onAcceptWithDetails: (d) {
        onDragDone();
        final box = context.findRenderObject()! as RenderBox;
        final y = box.globalToLocal(d.offset).dy;
        final minute = ((y / _h * 60) / 15).round() * 15;
        _drop(context, d.data, day, minute: minute.clamp(0, 1440 - 15));
      },
      builder: (context, candidates, _) => _column(
        context,
        g: g,
        slots: slots,
        now: now,
        hovering: candidates.isNotEmpty,
      ),
    );
  }

  Widget _column(
    BuildContext context, {
    required GlassTokens g,
    required List<TimedSlot> slots,
    required DateTime? now,
    required bool hovering,
  }) {
    return Container(
      key: ValueKey('calendar-column-${dayKey(day)}'),
      decoration: BoxDecoration(
        color: hovering
            ? g.accent.withValues(alpha: 0.10)
            : isToday
            ? g.accent.withValues(alpha: 0.05)
            : null,
        border: Border(
          left: BorderSide(color: g.border.withValues(alpha: 0.6)),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          return Stack(
            children: [
              for (var h = 1; h < 24; h++)
                Positioned(
                  top: h * _h,
                  left: 0,
                  right: 0,
                  child: Divider(
                    height: 1,
                    color: g.border.withValues(alpha: 0.45),
                  ),
                ),
              // Behind the items: free time takes the double-click.
              Positioned.fill(
                child: GestureDetector(
                  key: ValueKey('calendar-slots-${dayKey(day)}'),
                  behavior: HitTestBehavior.opaque,
                  onDoubleTapDown: (d) {
                    // To the half hour under the pointer.
                    final half = (d.localPosition.dy / (_h / 2)).floor().clamp(
                      0,
                      47,
                    );
                    showEventEditor(
                      context,
                      at: DateTime(
                        day.year,
                        day.month,
                        day.day,
                        half ~/ 2,
                        half.isOdd ? 30 : 0,
                      ),
                    );
                  },
                  onDoubleTap: () {},
                ),
              ),
              for (final s in slots)
                Positioned(
                  top: s.top / 60 * _h + 1,
                  height: (s.bottom - s.top) / 60 * _h - 2,
                  left: width * s.lane / s.lanes + 2,
                  // Never negative, however many overlap.
                  width: (width / s.lanes - 4).clamp(4, width).toDouble(),
                  child: _TimedBlock(slot: s, day: day),
                ),
              if (now != null)
                Positioned(
                  key: const Key('calendar-now-line'),
                  top: (now.hour * 60 + now.minute) / 60 * _h - 1,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: AppPalette.danger,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Container(height: 2, color: AppPalette.danger),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// A timed item in the grid. Events fill their time as a block (title, and
/// the time when there's room); deadlines and reminders are chips at their
/// time.
class _TimedBlock extends ConsumerWidget {
  const _TimedBlock({required this.slot, required this.day});

  final TimedSlot slot;
  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = slot.item;
    if (item.kind != CalendarItemKind.event) {
      return Align(
        alignment: Alignment.topCenter,
        child: _ItemChip(item: item, day: day),
      );
    }
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final color = item.color != null
        ? Color(item.color! | 0xFF000000)
        : AppPalette.environment(item.environment);
    final height = (slot.bottom - slot.top) / 60 * _TimeGridState.hourHeight;
    final range = item.end == null
        ? formats.compactTime(item.start)
        : '${formats.compactTime(item.start)} – '
              '${formats.compactTime(item.end!)}';
    final VoidCallback? onTap = item.event == null
        ? null
        : () => showEventEditor(
            context,
            event: item.event,
            occurrence: item.start,
          );
    final block = Tooltip(
      message: [
        item.title,
        range,
        if (item.event?.location.isNotEmpty ?? false) item.event!.location,
        // Rebuilds only when this event's project name changes.
        if (ref.watch(
              projectNamesProvider.select(
                (m) => m.value?[item.event?.projectId],
              ),
            )
            case final project?)
          'Project: $project',
        'Click to edit; drag to move it',
      ].join('\n'),
      waitDuration: const Duration(milliseconds: 400),
      child: Semantics(
        button: true,
        label: 'Event: ${item.title}, $range',
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          key: ValueKey('calendar-block-${item.id}-${dayKey(day)}'),
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(6, 3, 4, 2),
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                color.withValues(alpha: 0.30),
                g.surfaceStrong,
              ),
              borderRadius: BorderRadius.circular(6),
              border: Border(left: BorderSide(color: color, width: 3)),
            ),
            // Whatever doesn't fit is clipped, never an overflow.
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                maxHeight: double.infinity,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: height >= 56 ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: g.textPrimary,
                        height: 1.2,
                      ),
                    ),
                    // Two lines need ~40 px (real fonts are taller).
                    if (height >= 40)
                      Text(
                        range,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelSmall?.copyWith(
                          color: g.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Drag to another time or day (the drop snaps to 15 minutes).
    return LayoutBuilder(
      builder: (context, box) => Draggable<_DragData>(
        data: (item: item, from: day),
        feedback: _DragFeedback(size: box.biggest, child: block),
        childWhenDragging: Opacity(opacity: 0.35, child: block),
        child: block,
      ),
    );
  }
}
