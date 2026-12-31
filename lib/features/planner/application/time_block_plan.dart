import '../../../data/db/app_database.dart';
import '../../../data/repositories/event_repository.dart';
import '../../../domain/services/day_arithmetic.dart';
import '../../../domain/services/time_blocks.dart';
import '../../../domain/services/working_hours.dart';

/// Why a planned task is not in today's suggested blocks.
enum LeftOutReason {
  /// It already has an event today (an earlier approved block, or one
  /// made by hand): no second block is suggested.
  alreadyOnCalendar,

  /// Earlier tasks took the free time, or none is left.
  noRoomLeft,

  /// It is longer than every free gap of the day.
  longerThanAnyGap,

  /// The working hours are over for today.
  workdayOver,

  /// The task is Waiting: it is on someone else, so it gets no time.
  waiting;

  /// The reason in words, for the sheet.
  String get label => switch (this) {
    alreadyOnCalendar => 'Already on the calendar',
    noRoomLeft => 'No room left today',
    longerThanAnyGap => 'Longer than any free gap today',
    workdayOver => 'Your workday is over',
    waiting => 'Waiting on someone',
  };
}

/// One line of the day list: a suggested block or an event already there.
sealed class DayPlanEntry {
  const DayPlanEntry();
  DateTime get start;
  DateTime get end;
}

/// A suggested block for [task].
class BlockEntry extends DayPlanEntry {
  const BlockEntry(this.block, this.task);
  final SuggestedBlock block;
  final Task task;

  @override
  DateTime get start => block.start;

  @override
  DateTime get end => block.end;
}

/// An event already on the calendar: fixed, the blocks go around it.
class EventEntry extends DayPlanEntry {
  const EventEntry(this.occurrence);
  final EventOccurrence occurrence;

  @override
  DateTime get start => occurrence.start;

  @override
  DateTime get end => occurrence.end;
}

/// A planned task that got no block, with the length it needed (null when
/// it is already on the calendar) and why.
class LeftOut {
  const LeftOut(this.task, this.reason, {this.minutes});
  final Task task;
  final LeftOutReason reason;
  final int? minutes;
}

/// What an event of the other side is called in the sheet.
const busyTitle = 'Busy';

/// What the time blocks sheet shows for one day.
class TimeBlockPlan {
  const TimeBlockPlan({
    required this.day,
    required this.allDay,
    required this.leftOut,
    required this.conflicts,
    required this.planned,
    required this.done,
    required this.hours,
    this.side,
  });

  /// The suggested blocks and the timed events inside the working hours,
  /// in time order (an event before a block that starts with it).
  final List<DayPlanEntry> day;

  /// The day's all-day events: listed, but they take no time.
  final List<EventOccurrence> allDay;

  /// The planned tasks without a block, in plan order.
  final List<LeftOut> leftOut;

  /// Events that overlap each other inside the working hours, from now on.
  final List<BusyConflict> conflicts;

  /// How many open tasks are planned for the day (Waiting ones too).
  final int planned;

  /// How many tasks on the day's list are done already.
  final int done;

  /// The Work/Personal view the plan is for (null: both).
  final LifeEnvironment? side;

  /// The working hours used (minutes from midnight).
  final ({int start, int end}) hours;

  /// Whether every planned task is Waiting, so none gets a block.
  bool get onlyWaiting =>
      planned > 0 &&
      leftOut.length == planned &&
      leftOut.every((l) => l.reason == LeftOutReason.waiting);

  /// Whether [e] is on the other side than the one viewed: it shows only
  /// as busy time, never its title (the two sides are kept apart).
  bool hides(Event e) => side != null && e.environment != side;

  /// [e]'s title as the sheet may show it: "Busy" for [hides].
  String titleOf(Event e) => hides(e) ? busyTitle : e.title;

  /// The suggested blocks, in time order.
  List<SuggestedBlock> get blocks => [
    for (final e in day)
      if (e is BlockEntry) e.block,
  ];
}

/// The time blocks for [day]: the open tasks of [planned] (today's plan,
/// in its order) laid by [suggestBlocks] into the working hours
/// ([workStart] to [workEnd] as stored, read through [workdayHours]) from
/// [now] on, around the day's [events] (both sides: time is time).
///
/// A planned task that already has an event that day is not placed again:
/// it is left out as [LeftOutReason.alreadyOnCalendar] (its event is busy
/// like any other), so approving twice never doubles a block. A task the
/// scheduler finds no room for once [now] is past the end of the working
/// hours is left out as [LeftOutReason.workdayOver]. A Waiting task is on
/// someone else: it gets no block and takes no time
/// ([LeftOutReason.waiting]). With a [side] (the Work/Personal view), the
/// other side's events stay busy time but lose their titles ("Busy"), in
/// the overlaps too. The scheduler's
/// conflicts are cut to the working hours from [now] on; the ones outside
/// are dropped. Takes [day] and [now], never the clock; [local] builds
/// wall-clock times (tests pass a fake time zone). Pure.
TimeBlockPlan planTimeBlocks({
  required List<Task> planned,
  required List<EventOccurrence> events,
  required DateTime day,
  required DateTime now,
  required int workStart,
  required int workEnd,
  LifeEnvironment? side,
  WallClock local = DateTime.new,
}) {
  final hours = workdayHours(workStart, workEnd);
  DateTime wall(int minutes) =>
      local(day.year, day.month, day.day, minutes ~/ 60, minutes % 60);
  final dayStart = wall(hours.start), dayEnd = wall(hours.end);

  final open = [
    for (final t in planned)
      if (t.deletedAt == null &&
          t.status != TaskStatus.completed &&
          t.status != TaskStatus.archived)
        t,
  ];
  final linked = {for (final o in events) ?o.event.taskId};
  bool waiting(Task t) => t.status == TaskStatus.waiting;
  final toPlace = [
    for (final t in open)
      if (!linked.contains(t.id) && !waiting(t)) t,
  ];

  final result = suggestBlocks(
    tasks: [
      for (final t in toPlace)
        BlockTask(
          id: t.id,
          title: t.title,
          estimateMinutes: t.estimatedMinutes,
          priority: t.priority,
          due: t.dueAt,
        ),
    ],
    busy: [
      for (final o in events)
        BusyInterval(
          id: '${o.event.id}@${o.start.toIso8601String()}',
          title: side != null && o.event.environment != side
              ? busyTitle
              : o.event.title,
          start: o.start,
          end: o.end,
          allDay: o.event.allDay,
        ),
    ],
    day: day,
    workStart: hours.start,
    workEnd: hours.end,
    now: now,
    local: local,
  );

  final byId = {for (final t in toPlace) t.id: t};
  final workdayOver = !now.isBefore(dayEnd);
  final unplaced = {
    for (final u in result.unplaced)
      u.task.id: LeftOut(
        byId[u.task.id]!,
        workdayOver && u.reason == UnplacedReason.noRoomLeft
            ? LeftOutReason.workdayOver
            : u.reason == UnplacedReason.longerThanAnyGap
            ? LeftOutReason.longerThanAnyGap
            : LeftOutReason.noRoomLeft,
        minutes: u.minutes,
      ),
  };
  final leftOut = [
    for (final t in open)
      if (linked.contains(t.id))
        LeftOut(t, LeftOutReason.alreadyOnCalendar)
      else if (waiting(t))
        LeftOut(t, LeftOutReason.waiting)
      else
        ?unplaced[t.id],
  ];

  final entries =
      <DayPlanEntry>[
        for (final o in events)
          if (!o.event.allDay &&
              o.end.isAfter(dayStart) &&
              o.start.isBefore(dayEnd))
            EventEntry(o),
        for (final b in result.blocks) BlockEntry(b, byId[b.task.id]!),
      ]..sort((a, b) {
        final c = a.start.compareTo(b.start);
        if (c != 0) return c;
        return (a is EventEntry ? 0 : 1) - (b is EventEntry ? 0 : 1);
      });

  final from = now.isAfter(dayStart) ? now : dayStart;
  final conflicts = <BusyConflict>[
    for (final c in result.conflicts)
      if ((c.end.isBefore(dayEnd) ? c.end : dayEnd).isAfter(
        c.start.isAfter(from) ? c.start : from,
      ))
        BusyConflict(
          first: c.first,
          second: c.second,
          start: c.start.isAfter(from) ? c.start : from,
          end: c.end.isBefore(dayEnd) ? c.end : dayEnd,
        ),
  ];

  return TimeBlockPlan(
    day: entries,
    allDay: [
      for (final o in events)
        if (o.event.allDay) o,
    ],
    leftOut: leftOut,
    conflicts: conflicts,
    planned: open.length,
    done: [
      for (final t in planned)
        if (t.deletedAt == null && t.status == TaskStatus.completed) t,
    ].length,
    hours: hours,
    side: side,
  );
}

/// What adding time blocks says: how many were [added], and when some
/// ticked ones were left out, how many and why ([alreadyOnCalendar]: their
/// task has an event today already; [gone]: their task was deleted
/// meanwhile). Never a bare smaller number. Pure.
String blocksAddedMessage({
  required int added,
  int alreadyOnCalendar = 0,
  int gone = 0,
}) {
  final left = alreadyOnCalendar + gone;
  if (left == 0) {
    return 'Added $added time ${added == 1 ? 'block' : 'blocks'} to the '
        'calendar.';
  }
  final one = left == 1;
  final why = gone == 0
      ? (one
            ? 'its task is already on the calendar today'
            : 'their tasks are already on the calendar today')
      : alreadyOnCalendar == 0
      ? (one
            ? 'its task was deleted meanwhile'
            : 'their tasks were deleted meanwhile')
      : '$alreadyOnCalendar ${alreadyOnCalendar == 1 ? 'is' : 'are'} already '
            'on the calendar today, $gone ${gone == 1 ? 'was' : 'were'} '
            'deleted meanwhile';
  final start = added == 0 ? 'Nothing added.' : 'Added $added.';
  return '$start $left ${one ? 'was' : 'were'} left out: $why.';
}
