import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/event_repository.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/models/recurrence_rule.dart';
import '../../overview/application/schedule.dart';

/// What the calendar shows on a day.
enum CalendarItemKind { event, task, reminder }

/// One thing on one calendar day: an event occurrence (a multi-day one
/// appears on each of its days), a task deadline or a reminder.
class CalendarItem {
  const CalendarItem({
    required this.kind,
    required this.id,
    required this.title,
    required this.environment,
    required this.start,
    this.end,
    this.allDay = false,
    this.done = false,
    this.color,
    this.taskId,
    this.event,
  });

  final CalendarItemKind kind;

  /// The event, task or reminder id.
  final String id;
  final String title;
  final LifeEnvironment environment;

  /// Local start (events), due time (tasks) or when it goes off
  /// (reminders).
  final DateTime start;
  final DateTime? end;

  /// No time of day: an all-day event or a task due on a date.
  final bool allDay;

  /// A completed task or a reminder that already went off.
  final bool done;

  /// The event's own colour (ARGB), if it has one.
  final int? color;

  /// The task to open (a task, or a reminder attached to one).
  final String? taskId;

  final Event? event;
}

/// The coming occurrences in [from, to) of [repeating] reminders (their
/// own, not an event's or task's), as calendar reminders: those after the
/// one already armed ([Reminder.remindAt], or a snooze, which the queue
/// shows) and after [now]. Only what will really go off: past days come
/// from the queue's deliveries (occurrences missed while the app was
/// closed are skipped by the scheduler, so they aren't shown as sent).
/// Pure.
List<DayReminder> repeatingOccurrences(
  List<Reminder> repeating,
  DateTime from,
  DateTime to,
  DateTime now,
) => [
  for (final r in repeating)
    if (RecurrenceRule.decode(r.recurrence) case final rule?)
      for (final at in rule.between(
        (r.seriesStart ?? r.remindAt).toLocal(),
        from,
        to,
      ))
        if (at.isAfter(now) &&
            at.isAfter(r.remindAt.toLocal()) &&
            (r.snoozedUntil == null || at.isAfter(r.snoozedUntil!.toLocal())))
          (
            reminderId: r.id,
            title: r.title,
            at: at,
            taskId: null,
            eventId: null,
            environment: r.environment,
            delivered: false,
          ),
];

/// The key a category's colour is kept under: trimmed, case-insensitive.
String? categoryKey(String? category) {
  final k = category?.trim().toLowerCase();
  return k == null || k.isEmpty ? null : k;
}

/// An event's colour (ARGB): its own, else its category's, else null (its
/// Work/Personal colour). Pure.
int? eventColor(Event e, Map<String, int> categoryColors) =>
    e.color ?? categoryColors[categoryKey(e.category)];

/// Project names by id (archived ones too: an event keeps its project),
/// for showing which project an event belongs to.
final projectNamesProvider = StreamProvider.autoDispose<Map<String, String>>(
  (ref) => ref
      .watch(projectRepositoryProvider)
      .watchAll(includeArchived: true)
      .map((list) => {for (final p in list) p.id: p.name}),
);

/// The 42 days (six weeks) shown for [month], starting on [weekStart].
List<DateTime> monthGrid(DateTime month, int weekStart) {
  final first = DateTime(month.year, month.month).startOfWeek(weekStart);
  return [for (var i = 0; i < 42; i++) first.addDays(i)];
}

/// Everything on each local day (`yyyy-MM-dd` key): all-day items first,
/// then by time, events before tasks before reminders at the same time.
/// A reminder isn't shown on a day that already shows its task or event,
/// nor at the time it went off when it was snoozed to later. Pure.
Map<String, List<CalendarItem>> itemsByDay({
  required List<EventOccurrence> events,
  required List<Task> tasks,
  required List<DayReminder> reminders,

  /// Colours of event categories (see [eventColor]).
  Map<String, int> categoryColors = const {},
}) {
  final days = <String, List<CalendarItem>>{};
  // What's already on each day ('day|id'), so a reminder isn't shown again
  // next to the event or task it belongs to.
  final onDay = <String>{};
  void add(DateTime day, CalendarItem item) {
    days.putIfAbsent(dayKey(day), () => []).add(item);
    onDay.add('${dayKey(day)}|${item.id}');
  }

  for (final o in events) {
    final e = o.event;
    final item = CalendarItem(
      kind: CalendarItemKind.event,
      id: e.id,
      title: e.title,
      environment: e.environment,
      start: o.start,
      end: o.end,
      allDay: e.allDay,
      color: eventColor(e, categoryColors),
      taskId: e.taskId,
      event: e,
    );
    // On every day it covers; the end is exclusive (an event ending at
    // midnight doesn't spill into the next day).
    var day = o.start.startOfDay;
    final last = o.end.isAfter(o.start)
        ? o.end.subtract(const Duration(microseconds: 1)).startOfDay
        : day;
    while (!day.isAfter(last)) {
      add(day, item);
      day = day.addDays(1);
    }
  }
  for (final t in tasks) {
    final due = t.dueAt?.toLocal();
    if (due == null) continue;
    add(
      due,
      CalendarItem(
        kind: CalendarItemKind.task,
        id: t.id,
        title: t.title,
        environment: t.environment,
        start: due,
        allDay: !t.hasDueTime,
        done: t.status == TaskStatus.completed,
        taskId: t.id,
      ),
    );
  }
  // A snoozed reminder has a row for when it went off and one ahead: show
  // only the one ahead (as the Overview does).
  // (on the same day: a repeating reminder is pending on other days too)
  final stillPending = {
    for (final r in reminders)
      if (!r.delivered) '${r.reminderId}|${dayKey(r.at.toLocal())}',
  };
  for (final r in reminders) {
    final at = r.at.toLocal();
    final key = dayKey(at);
    if (r.delivered && stillPending.contains('${r.reminderId}|$key')) continue;
    if (r.taskId != null && onDay.contains('$key|${r.taskId}')) continue;
    if (r.eventId != null && onDay.contains('$key|${r.eventId}')) continue;
    add(
      at,
      CalendarItem(
        kind: CalendarItemKind.reminder,
        id: r.reminderId,
        title: r.title,
        environment: r.environment,
        start: at,
        done: r.delivered,
        taskId: r.taskId,
      ),
    );
  }
  for (final list in days.values) {
    list.sort((a, b) {
      if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
      final t = a.allDay ? 0 : a.start.compareTo(b.start);
      if (t != 0) return t;
      final k = a.kind.index.compareTo(b.kind.index);
      return k != 0 ? k : a.title.compareTo(b.title);
    });
  }
  return days;
}

/// How the calendar shows time.
enum CalendarView {
  month('Month', 'M'),
  week('Week', 'W'),
  day('Day', 'D'),
  agenda('Agenda', 'A');

  const CalendarView(this.label, this.key);
  final String label;

  /// Its keyboard shortcut.
  final String key;
}

/// What the calendar shows: a [view] around a [focus] day (the month, week
/// or day containing it).
typedef CalendarState = ({CalendarView view, DateTime focus});

/// A focus on today moves to the new day at midnight (keeping the view); a
/// day, week or month the user moved to stays.
class CalendarController extends Notifier<CalendarState> {
  @override
  CalendarState build() {
    // Listened, not watched: a rebuild would drop where the user went.
    ref.listen(todayProvider, (was, today) {
      if (was != null && state.focus.isSameDay(was)) show(today);
    });
    return (view: CalendarView.month, focus: ref.read(todayProvider));
  }

  void setView(CalendarView view) => state = (view: view, focus: state.focus);

  /// Shows [day] (keeping the view).
  void show(DateTime day) => state = (view: state.view, focus: day.startOfDay);

  /// Opens [day] in the Day view.
  void openDay(DateTime day) =>
      state = (view: CalendarView.day, focus: day.startOfDay);

  void previous() => _step(-1);
  void next() => _step(1);
  void today() => show(ref.read(todayProvider));

  /// One month, week or day back or forward (calendar units, so a clock
  /// change never shifts the day).
  void _step(int n) {
    final f = state.focus;
    show(switch (state.view) {
      CalendarView.month => _monthStep(f, n),
      CalendarView.week => f.addDays(7 * n),
      CalendarView.day => f.addDays(n),
      CalendarView.agenda => f.addDays(agendaDays * n),
    });
  }

  /// The same day [n] months on (the 31st becomes the last day of a
  /// shorter month); today when that month is this month, so switching to
  /// Week or Day afterwards lands on today.
  DateTime _monthStep(DateTime f, int n) {
    final first = DateTime(f.year, f.month + n);
    final today = ref.read(todayProvider);
    if (first.year == today.year && first.month == today.month) return today;
    final last = DateTime(first.year, first.month + 1, 0).day;
    return DateTime(first.year, first.month, f.day > last ? last : f.day);
  }
}

/// Back to this month whenever the Calendar is opened again.
final calendarProvider =
    NotifierProvider.autoDispose<CalendarController, CalendarState>(
      CalendarController.new,
    );

/// The first day of the data loaded for a view showing [days]: the month
/// grid's own start, or two weeks before a week or day, so stepping back
/// (and forward) for a while is already loaded and nothing flickers.
DateTime dataWindowStart(CalendarView view, List<DateTime> days) =>
    view == CalendarView.month ? days.first : days.first.addDays(-14);

/// The days a view shows around [focus]: the month's six-week grid, the
/// week from [weekStart], or the day itself.
List<DateTime> daysShown(CalendarView view, DateTime focus, int weekStart) =>
    switch (view) {
      CalendarView.month => monthGrid(focus, weekStart),
      CalendarView.week => [
        for (var i = 0; i < 7; i++) focus.startOfWeek(weekStart).addDays(i),
      ],
      CalendarView.day => [focus.startOfDay],
      CalendarView.agenda => [
        for (var i = 0; i < agendaDays; i++) focus.startOfDay.addDays(i),
      ],
    };

/// How many days the agenda lists from its first day.
const agendaDays = 28;

/// The agenda: [days] that have something on them, in order, each with its
/// items (all-day first, then by time, as [itemsByDay] sorts them), plus
/// [always] (today) even when empty, so the list has its bearings. Pure.
List<({DateTime day, List<CalendarItem> items})> agendaOf(
  Map<String, List<CalendarItem>> byDay,
  List<DateTime> days, {
  DateTime? always,
}) => [
  for (final d in days)
    if (byDay[dayKey(d)] case final items? when items.isNotEmpty)
      (day: d, items: items)
    else if (always != null && d.isSameDay(always))
      (day: d, items: const <CalendarItem>[]),
];

/// Where a timed item sits in a day's time grid: minutes from midnight to
/// its top and bottom (clamped to this day for items that cross midnight),
/// and its lane among the items it overlaps ([lane] of [lanes]).
typedef TimedSlot = ({
  CalendarItem item,
  int top,
  int bottom,
  int lane,
  int lanes,
});

/// Lays out [day]'s timed items (all-day ones excluded) for a time grid.
/// Items shorter than [minMinutes] (deadlines, reminders, quick events) get
/// that height so they stay readable and clickable (past midnight if need
/// be: [TimedSlot.bottom] can exceed 1440); overlapping items share
/// the width side by side, each group as wide as it needs. Pure.
List<TimedSlot> layoutDay(
  List<CalendarItem> items,
  DateTime day, {
  int minMinutes = 30,
}) {
  final start = day.startOfDay;
  final end = start.addDays(1);
  final placed = <({CalendarItem item, int top, int bottom})>[];
  for (final i in items) {
    if (i.allDay) continue;
    final s = i.start.isBefore(start) ? start : i.start;
    final e0 = i.end ?? i.start;
    final e = e0.isAfter(end) ? end : e0;
    // Wall-clock minutes (a clock change doesn't shift the grid).
    final top = s.isSameDay(start) ? s.hour * 60 + s.minute : 0;
    var bottom = e.isSameDay(start) ? e.hour * 60 + e.minute : 1440;
    // Short items get a readable height; near midnight that may hang past
    // the day's end (the grid clips it) rather than moving it earlier.
    if (bottom - top < minMinutes) bottom = top + minMinutes;
    placed.add((item: i, top: top, bottom: bottom));
  }
  placed.sort((a, b) {
    final t = a.top.compareTo(b.top);
    return t != 0 ? t : b.bottom.compareTo(a.bottom);
  });
  // Greedy lanes within each cluster of overlapping items.
  final result = <TimedSlot>[];
  var cluster = <({CalendarItem item, int top, int bottom, int lane})>[];
  var clusterEnd = -1;
  void flush() {
    final lanes = cluster.fold(0, (m, c) => c.lane + 1 > m ? c.lane + 1 : m);
    for (final c in cluster) {
      result.add((
        item: c.item,
        top: c.top,
        bottom: c.bottom,
        lane: c.lane,
        lanes: lanes,
      ));
    }
    cluster = [];
  }

  for (final p in placed) {
    // Nothing still running when this starts: a new cluster.
    if (cluster.isNotEmpty && p.top >= clusterEnd) {
      flush();
      clusterEnd = -1;
    }
    // The first lane whose items have all ended by this one's start.
    final busy = <int, int>{};
    for (final c in cluster) {
      if (c.bottom > (busy[c.lane] ?? -1)) busy[c.lane] = c.bottom;
    }
    var lane = 0;
    while ((busy[lane] ?? -1) > p.top) {
      lane++;
    }
    cluster.add((item: p.item, top: p.top, bottom: p.bottom, lane: lane));
    if (p.bottom > clusterEnd) clusterEnd = p.bottom;
  }
  if (cluster.isNotEmpty) flush();
  return result;
}

// The three sources for the six weeks starting at a grid's first day.

final _eventsProvider = StreamProvider.autoDispose
    .family<List<EventOccurrence>, DateTime>(
      (ref, start) => ref
          .watch(eventRepositoryProvider)
          .watchRange(
            start,
            start.addDays(42),
            environment: ref.watch(environmentFilterProvider).environment,
          ),
    );

final _tasksProvider = StreamProvider.autoDispose.family<List<Task>, DateTime>(
  (ref, start) => ref
      .watch(taskRepositoryProvider)
      .watch(
        TaskQuery(
          environment: ref.watch(environmentFilterProvider).environment,
          dueFrom: start,
          dueBefore: start.addDays(42),
        ),
      ),
);

final _queuedRemindersProvider = StreamProvider.autoDispose
    .family<List<DayReminder>, DateTime>(
      (ref, start) => ref
          .watch(reminderRepositoryProvider)
          .watchDayReminders(start, start.addDays(42)),
    );

final _repeatingRemindersProvider = StreamProvider.autoDispose<List<Reminder>>(
  (ref) => ref.watch(reminderRepositoryProvider).watchStandaloneRepeating(),
);

/// The reminders on the calendar: what's queued or went off in the window
/// (the queue), plus the coming occurrences of repeating reminders of
/// their own.
final _remindersProvider = Provider.autoDispose
    .family<AsyncValue<List<DayReminder>>, DateTime>((ref, start) {
      final env = ref.watch(environmentFilterProvider).environment;
      final queued = ref.watch(_queuedRemindersProvider(start));
      final repeating = ref.watch(_repeatingRemindersProvider);
      if (queued.hasError) return AsyncError(queued.error!, queued.stackTrace!);
      if (repeating.hasError) {
        return AsyncError(repeating.error!, repeating.stackTrace!);
      }
      final q = queued.value, rep = repeating.value;
      if (q == null || rep == null) return const AsyncLoading();
      // Whole minutes are enough to tell what's still ahead.
      final now = ref.watch(nowProvider);
      final all = [
        ...q,
        ...repeatingOccurrences(rep, start, start.addDays(42), now),
      ];
      return AsyncData(
        env == null ? all : all.where((r) => r.environment == env).toList(),
      );
    });

/// What's on each day of the six weeks starting [gridStart], in the
/// current Work/Personal view. Live: a change to any source updates it.
final calendarItemsProvider = Provider.autoDispose
    .family<AsyncValue<Map<String, List<CalendarItem>>>, DateTime>((
      ref,
      gridStart,
    ) {
      final sources = [
        ref.watch(_eventsProvider(gridStart)),
        ref.watch(_tasksProvider(gridStart)),
        ref.watch(_remindersProvider(gridStart)),
      ];
      for (final s in sources) {
        if (s.hasError) return AsyncError(s.error!, s.stackTrace!);
      }
      final [e, t, r] = sources;
      if (!e.hasValue || !t.hasValue || !r.hasValue) {
        return const AsyncLoading();
      }
      return AsyncData(
        itemsByDay(
          events: e.value! as List<EventOccurrence>,
          tasks: t.value! as List<Task>,
          reminders: r.value! as List<DayReminder>,
          categoryColors: ref.watch(
            settingsProvider.select((s) => s.categoryColors),
          ),
        ),
      );
    });

/// Retries the calendar's sources (after an error).
void retryCalendar(WidgetRef ref, DateTime gridStart) {
  ref.invalidate(_eventsProvider(gridStart));
  ref.invalidate(_tasksProvider(gridStart));
  ref.invalidate(_queuedRemindersProvider(gridStart));
  ref.invalidate(_repeatingRemindersProvider);
}
