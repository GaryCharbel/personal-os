import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/event_repository.dart';
import '../../../data/repositories/task_repository.dart';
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
      color: e.color,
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
  final stillPending = {
    for (final r in reminders)
      if (!r.delivered) r.reminderId,
  };
  for (final r in reminders) {
    final at = r.at.toLocal();
    final key = dayKey(at);
    if (r.delivered && stillPending.contains(r.reminderId)) continue;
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

/// The month the calendar shows (its first day).
class CalendarMonthController extends Notifier<DateTime> {
  @override
  DateTime build() => ref.read(todayProvider).startOfMonth;

  void show(DateTime month) => state = DateTime(month.year, month.month);
  void previous() => state = DateTime(state.year, state.month - 1);
  void next() => state = DateTime(state.year, state.month + 1);
  void today() => state = ref.read(todayProvider).startOfMonth;
}

/// Back to this month whenever the Calendar is opened again.
final calendarMonthProvider =
    NotifierProvider.autoDispose<CalendarMonthController, DateTime>(
      CalendarMonthController.new,
    );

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

final _remindersProvider = StreamProvider.autoDispose
    .family<List<DayReminder>, DateTime>((ref, start) {
      final env = ref.watch(environmentFilterProvider).environment;
      return ref
          .watch(reminderRepositoryProvider)
          .watchDayReminders(start, start.addDays(42))
          .map(
            (list) => env == null
                ? list
                : list.where((r) => r.environment == env).toList(),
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
        ),
      );
    });

/// Retries the calendar's sources (after an error).
void retryCalendar(WidgetRef ref, DateTime gridStart) {
  ref.invalidate(_eventsProvider(gridStart));
  ref.invalidate(_tasksProvider(gridStart));
  ref.invalidate(_remindersProvider(gridStart));
}
