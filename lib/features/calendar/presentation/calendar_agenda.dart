part of 'calendar_screen.dart';

/// The agenda: the next four weeks from the shown day as a list, by day,
/// only the days that have something.
class _Agenda extends ConsumerStatefulWidget {
  const _Agenda({required this.days, required this.window});

  final List<DateTime> days;

  /// Where the loaded data starts ([dataWindowStart]).
  final DateTime window;

  @override
  ConsumerState<_Agenda> createState() => _AgendaState();
}

class _AgendaState extends ConsumerState<_Agenda> {
  /// The last list shown, kept on screen while the next weeks load (their
  /// days aren't in the previous data, so it would be blank otherwise).
  List<({DateTime day, List<CalendarItem> items})>? _last;

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(calendarItemsProvider(widget.window));
    final ready = items.hasValue && !items.isLoading;
    final today = ref.watch(todayProvider);
    return GlassCard(
      key: const Key('calendar-agenda'),
      padding: const EdgeInsets.symmetric(vertical: Insets.sm),
      child: items.when(
        skipLoadingOnReload: true,
        loading: () =>
            _last == null ? const LoadingState() : _list(_last!, today),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load the calendar.",
          onRetry: () => retryCalendar(ref, widget.window),
        ),
        data: (byDay) {
          if (!ready) {
            // Still the previous weeks' data: keep the previous list.
            return _last == null ? const LoadingState() : _list(_last!, today);
          }
          final agenda = agendaOf(byDay, widget.days, always: today);
          _last = agenda;
          if (agenda.isEmpty) {
            return const EmptyState(
              key: Key('calendar-agenda-empty'),
              icon: Icons.event_available_rounded,
              title: 'Nothing in these four weeks',
              message: 'Add an event with N, or move on with Page Down.',
            );
          }
          return _list(agenda, today);
        },
      ),
    );
  }

  Widget _list(
    List<({DateTime day, List<CalendarItem> items})> agenda,
    DateTime today,
  ) => KeyedSubtree(
    // A new page starts at its top (not where the last one was scrolled).
    key: ValueKey(agenda.isEmpty ? null : agenda.first.day),
    child: ListView.builder(
      key: const Key('calendar-agenda-list'),
      padding: const EdgeInsets.symmetric(horizontal: Insets.md),
      itemCount: agenda.length,
      itemBuilder: (context, i) =>
          _AgendaDay(day: agenda[i].day, items: agenda[i].items, today: today),
    ),
  );
}

/// One day of the agenda: "Today · Sat 12 Dec", then its items.
class _AgendaDay extends ConsumerWidget {
  const _AgendaDay({
    required this.day,
    required this.items,
    required this.today,
  });

  final DateTime day;
  final List<CalendarItem> items;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final isToday = day.isSameDay(today);
    final relative = formats.relativeDay(day, now: today);
    // "Today · Sat 12 Dec"; other days by their full date.
    final title = const {'Today', 'Tomorrow', 'Yesterday'}.contains(relative)
        ? '$relative · ${formats.shortDate(day)}'
        : formats.longDate(day);
    return Padding(
      key: ValueKey('calendar-agenda-day-${dayKey(day)}'),
      padding: const EdgeInsets.only(top: Insets.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Tooltip(
              message: 'Open this day',
              waitDuration: const Duration(milliseconds: 500),
              child: InkWell(
                borderRadius: BorderRadius.circular(Radii.sm),
                onTap: () => ref.read(calendarProvider.notifier).openDay(day),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Insets.xs,
                    vertical: 2,
                  ),
                  child: Text(
                    title,
                    style: context.text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: isToday ? g.accent : g.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Insets.xs),
          for (final item in items) _AgendaRow(item: item, day: day),
          if (items.isEmpty)
            Padding(
              key: const Key('calendar-agenda-nothing-today'),
              padding: const EdgeInsets.fromLTRB(Insets.xs, 4, 0, 4),
              child: Text(
                'Nothing today',
                style: context.text.bodyMedium?.copyWith(
                  color: g.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// An item in the agenda: its time, a colour bar, the title and what it
/// is. Events open their editor; deadlines (and reminders on a task) their
/// task.
class _AgendaRow extends ConsumerWidget {
  const _AgendaRow({required this.item, required this.day});

  final CalendarItem item;
  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final isEvent = item.kind == CalendarItemKind.event;
    final color = item.color != null
        ? Color(item.color! | 0xFF000000)
        : AppPalette.environment(item.environment);
    final end = item.end;
    // Ends today, midnight included (the end is exclusive).
    bool endsOn(DateTime d) =>
        end != null && !end.isAfter(d.addDays(1)) && end.isAfter(d);
    // An event running on from an earlier day says until when; one that
    // runs on past today shows its end on a second line.
    String? endsLater;
    final String when;
    if (item.allDay) {
      when = 'All day';
    } else if (!item.start.isSameDay(day)) {
      when = endsOn(day) ? 'Until ${formats.compactTime(end!)}' : 'All day';
    } else if (isEvent && end != null && end.isAfter(item.start)) {
      if (endsOn(day)) {
        when =
            '${formats.compactTime(item.start)} – '
            '${formats.compactTime(end)}';
      } else {
        when = '${formats.compactTime(item.start)} →';
        endsLater = '${formats.shortDate(end)} ${formats.compactTime(end)}';
      }
    } else {
      when = formats.compactTime(item.start);
    }
    final (kind, icon) = switch (item.kind) {
      CalendarItemKind.event => (
        (item.event?.category?.trim().isNotEmpty ?? false)
            ? item.event!.category!.trim()
            : item.environment.label,
        Icons.event_rounded,
      ),
      CalendarItemKind.task => (
        item.done ? 'Task done' : 'Deadline',
        item.done
            ? Icons.check_circle_rounded
            : Icons.radio_button_unchecked_rounded,
      ),
      CalendarItemKind.reminder => (
        item.done ? 'Reminder sent' : 'Reminder',
        Icons.notifications_rounded,
      ),
    };
    final project = ref.watch(
      projectNamesProvider.select((m) => m.value?[item.event?.projectId]),
    );
    final details = [
      kind,
      ?project,
      if (item.event?.location.isNotEmpty ?? false) item.event!.location,
    ].join(' · ');
    final onTap = isEvent && item.event != null
        ? () => showEventEditor(
            context,
            event: item.event,
            occurrence: item.start,
          )
        : item.taskId != null
        ? () => ref.read(selectedTaskProvider.notifier).select(item.taskId)
        : null;
    return Semantics(
      button: onTap != null,
      label:
          '$when${endsLater == null ? '' : ' $endsLater'}, '
          '${item.title}, $details',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: ValueKey(
          'calendar-agenda-item-${item.kind.name}-${item.id}-${dayKey(day)}',
        ),
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Insets.xs,
            vertical: 6,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 156,
                child: Tooltip(
                  message: [when, ?endsLater].join(' '),
                  waitDuration: const Duration(milliseconds: 500),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final line in [when, ?endsLater])
                        Text(
                          line,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: g.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Container(
                width: 4,
                height: 32,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: Insets.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: g.textPrimary.withValues(
                          alpha: item.done ? 0.55 : 1,
                        ),
                        decoration:
                            item.kind == CalendarItemKind.task && item.done
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    Row(
                      children: [
                        Icon(icon, size: 13, color: color),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            details,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.labelSmall?.copyWith(
                              color: g.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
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
