/// The rules for suggesting time blocks: today's tasks laid into the free
/// time of a working day, around the events already on the calendar.
/// Pure: "now" and the day are arguments, and nothing here reads the clock.
///
/// The working hours are wall-clock times of the day, built with
/// `DateTime(y, m, d, h, min)` (or the [WallClock] passed in), so on a
/// daylight-saving change day they mean what the clock on the wall says.
/// Everything after that works on instants: a block is its length in real
/// elapsed minutes from its start, a gap is the real time between two
/// instants. So on the day the clocks go forward, 09:00 to 18:00 holds 8
/// hours of blocks; on the day they go back, 10. No block can start in a
/// skipped hour (no instant reads as one), and a working-hours edge that
/// falls in it moves past it, as `DateTime(...)` does.
library;

import '../models/enums.dart';
import 'day_arithmetic.dart';

/// The length of a block for a task without an estimate, until the caller
/// chooses another.
const defaultBlockMinutes = 30;

/// Block lengths are whole multiples of this many minutes.
const blockStepMinutes = 5;

/// A task to place: what the scheduler needs to know about it.
///
/// [priority] and [due] aren't used to place it (the caller passes the
/// tasks in the order it wants them placed); they ride along for the view.
class BlockTask {
  const BlockTask({
    required this.id,
    required this.title,
    this.estimateMinutes,
    this.priority = Priority.none,
    this.due,
  });

  final String id;
  final String title;

  /// The task's estimate in minutes, or null when it has none.
  final int? estimateMinutes;
  final Priority priority;
  final DateTime? due;

  @override
  bool operator ==(Object other) =>
      other is BlockTask &&
      other.id == id &&
      other.title == title &&
      other.estimateMinutes == estimateMinutes &&
      other.priority == priority &&
      other.due == due;

  @override
  int get hashCode => Object.hash(id, title, estimateMinutes, priority, due);

  @override
  String toString() => 'BlockTask($id, $estimateMinutes min)';
}

/// Time that is already taken: an event on the calendar.
///
/// An [allDay] event doesn't take any time of the day.
class BusyInterval {
  const BusyInterval({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    this.allDay = false,
  });

  final String id;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;

  @override
  bool operator ==(Object other) =>
      other is BusyInterval &&
      other.id == id &&
      other.title == title &&
      other.start == start &&
      other.end == end &&
      other.allDay == allDay;

  @override
  int get hashCode => Object.hash(id, title, start, end, allDay);

  @override
  String toString() => 'BusyInterval($id, $start - $end)';
}

/// A suggested block: [task] from [start] to [end], [minutes] long.
class SuggestedBlock {
  const SuggestedBlock({
    required this.task,
    required this.start,
    required this.end,
    required this.minutes,
    required this.fromEstimate,
  });

  final BlockTask task;
  final DateTime start;
  final DateTime end;

  /// The block's length in real minutes (the end is this long after the
  /// start, also across a daylight-saving change).
  final int minutes;

  /// Whether the length came from the task's estimate (false: the default
  /// for a task without one).
  final bool fromEstimate;

  @override
  bool operator ==(Object other) =>
      other is SuggestedBlock &&
      other.task == task &&
      other.start == start &&
      other.end == end &&
      other.minutes == minutes &&
      other.fromEstimate == fromEstimate;

  @override
  int get hashCode => Object.hash(task, start, end, minutes, fromEstimate);

  @override
  String toString() => 'SuggestedBlock(${task.id}, $start - $end)';
}

/// Why a task got no block.
enum UnplacedReason {
  /// There was a free gap long enough, but earlier tasks took it, or the
  /// day has no free time left at all (fully booked, or its working hours
  /// are over).
  noRoomLeft,

  /// The task is longer than every free gap of the day, so it can't be
  /// placed in one piece even on its own.
  longerThanAnyGap,
}

/// A task that got no block, with the length it needed and why.
class UnplacedTask {
  const UnplacedTask({
    required this.task,
    required this.minutes,
    required this.reason,
  });

  final BlockTask task;
  final int minutes;
  final UnplacedReason reason;

  @override
  bool operator ==(Object other) =>
      other is UnplacedTask &&
      other.task == task &&
      other.minutes == minutes &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(task, minutes, reason);

  @override
  String toString() => 'UnplacedTask(${task.id}, ${reason.name})';
}

/// Two events that overlap each other, from [start] to [end] of the
/// overlap. [first] starts no later than [second].
class BusyConflict {
  const BusyConflict({
    required this.first,
    required this.second,
    required this.start,
    required this.end,
  });

  final BusyInterval first;
  final BusyInterval second;
  final DateTime start;
  final DateTime end;

  @override
  bool operator ==(Object other) =>
      other is BusyConflict &&
      other.first == first &&
      other.second == second &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(first, second, start, end);

  @override
  String toString() => 'BusyConflict(${first.id}, ${second.id})';
}

/// What [suggestBlocks] proposes: the [blocks] in time order, the
/// [conflicts] between events (for the view to flag), and the tasks left
/// [unplaced] in the order given.
typedef TimeBlockSuggestion = ({
  List<SuggestedBlock> blocks,
  List<BusyConflict> conflicts,
  List<UnplacedTask> unplaced,
});

/// The length of the block for a task with [estimate] minutes: the
/// estimate rounded UP to a whole multiple of [blockStepMinutes] (22
/// becomes 25, 1 becomes 5), so a block never runs short of its estimate.
/// No estimate, or one of zero or less, gives [defaultMinutes], rounded
/// the same way (and never less than one step).
int blockMinutes(int? estimate, {int defaultMinutes = defaultBlockMinutes}) {
  final raw = estimate != null && estimate > 0 ? estimate : defaultMinutes;
  if (raw <= 0) return blockStepMinutes;
  return (raw + blockStepMinutes - 1) ~/ blockStepMinutes * blockStepMinutes;
}

/// Suggests blocks for [tasks] on [day], between [workStart] and [workEnd]
/// (minutes from midnight, as wall-clock times of [day]), around [busy].
///
/// - The tasks are placed one after another in the order given (the
///   caller passes today's plan order). Each takes the earliest free gap
///   that holds it in one piece, so a later short task can fill a gap
///   that an earlier long one couldn't use.
/// - A task's block is [blockMinutes] of its estimate (or of
///   [defaultMinutes] when it has none).
/// - Nothing is placed before [now] rounded up to the next 5 minutes:
///   on today that is where the day starts once the working hours have
///   begun; on a later day the working hours start first; on a past day
///   nothing is placed.
/// - Blocks never overlap each other or a busy interval and never split
///   across one. Busy intervals that start before the working hours or
///   end after them only take the part inside; all-day ones take nothing.
/// - Working hours that don't end after they start leave no room.
///
/// Deterministic: the same input (in any order of [busy]) gives the same
/// answer. [local] builds wall-clock times; tests pass a fake time zone.
TimeBlockSuggestion suggestBlocks({
  required List<BlockTask> tasks,
  required List<BusyInterval> busy,
  required DateTime day,
  required int workStart,
  required int workEnd,
  required DateTime now,
  int defaultMinutes = defaultBlockMinutes,
  WallClock local = DateTime.new,
}) {
  DateTime wall(int minutes) =>
      local(day.year, day.month, day.day, minutes ~/ 60, minutes % 60);

  final timed = _sorted([
    for (final b in busy)
      if (!b.allDay && b.end.isAfter(b.start)) b,
  ]);

  final conflicts = _conflicts(
    timed,
    local(day.year, day.month, day.day),
    local(day.year, day.month, day.day + 1),
  );

  final dayEnd = wall(workEnd);
  final roundedNow = _roundUpToStep(now);
  final workBegins = wall(workStart);
  final from = roundedNow.isAfter(workBegins) ? roundedNow : workBegins;

  final gaps = <_Gap>[];
  if (workEnd > workStart && dayEnd.isAfter(from)) {
    var cursor = from;
    for (final b in timed) {
      if (!b.end.isAfter(cursor)) continue;
      if (!b.start.isBefore(dayEnd)) break;
      if (b.start.isAfter(cursor)) gaps.add(_Gap(cursor, b.start));
      cursor = b.end;
    }
    if (dayEnd.isAfter(cursor)) gaps.add(_Gap(cursor, dayEnd));
  }

  final longest = gaps.fold(
    Duration.zero,
    (Duration m, g) => g.length > m ? g.length : m,
  );

  final blocks = <SuggestedBlock>[];
  final unplaced = <UnplacedTask>[];
  for (final t in tasks) {
    final minutes = blockMinutes(
      t.estimateMinutes,
      defaultMinutes: defaultMinutes,
    );
    final length = Duration(minutes: minutes);
    final i = gaps.indexWhere((g) => g.length >= length);
    if (i < 0) {
      unplaced.add(
        UnplacedTask(
          task: t,
          minutes: minutes,
          reason: longest > Duration.zero && length > longest
              ? UnplacedReason.longerThanAnyGap
              : UnplacedReason.noRoomLeft,
        ),
      );
      continue;
    }
    final gap = gaps[i];
    final end = gap.start.add(length);
    blocks.add(
      SuggestedBlock(
        task: t,
        start: gap.start,
        end: end,
        minutes: minutes,
        fromEstimate: t.estimateMinutes != null && t.estimateMinutes! > 0,
      ),
    );
    if (end.isBefore(gap.end)) {
      gaps[i] = _Gap(end, gap.end);
    } else {
      gaps.removeAt(i);
    }
  }
  blocks.sort((a, b) => a.start.compareTo(b.start));

  return (blocks: blocks, conflicts: conflicts, unplaced: unplaced);
}

/// [busy] in a fixed order: by start, then end, then id, then title.
List<BusyInterval> _sorted(List<BusyInterval> busy) => [...busy]
  ..sort((a, b) {
    var c = a.start.compareTo(b.start);
    if (c != 0) return c;
    c = a.end.compareTo(b.end);
    if (c != 0) return c;
    c = a.id.compareTo(b.id);
    return c != 0 ? c : a.title.compareTo(b.title);
  });

/// Every pair of [sorted] intervals that overlap each other inside
/// [dayStart]..[dayEnd] (touching ends don't count), in the order of the
/// first interval and then the second.
List<BusyConflict> _conflicts(
  List<BusyInterval> sorted,
  DateTime dayStart,
  DateTime dayEnd,
) {
  final found = <BusyConflict>[];
  for (var i = 0; i < sorted.length; i++) {
    final a = sorted[i];
    for (var j = i + 1; j < sorted.length; j++) {
      final b = sorted[j];
      if (!b.start.isBefore(a.end)) break;
      var start = b.start;
      var end = b.end.isBefore(a.end) ? b.end : a.end;
      if (start.isBefore(dayStart)) start = dayStart;
      if (end.isAfter(dayEnd)) end = dayEnd;
      if (!end.isAfter(start)) continue;
      found.add(BusyConflict(first: a, second: b, start: start, end: end));
    }
  }
  return found;
}

/// [t] rounded up to the next whole [blockStepMinutes] (kept when it's on
/// one). Works on the instant; every time zone in use today is offset from
/// UTC by a multiple of 5 minutes, so it's the same mark on the wall clock.
DateTime _roundUpToStep(DateTime t) {
  const step = blockStepMinutes * Duration.microsecondsPerMinute;
  final us = t.microsecondsSinceEpoch;
  final up = (us + step - 1) ~/ step * step;
  return DateTime.fromMicrosecondsSinceEpoch(up, isUtc: t.isUtc);
}

/// A free stretch of the day, from [start] up to [end].
class _Gap {
  _Gap(this.start, this.end);

  final DateTime start;
  final DateTime end;

  Duration get length => end.difference(start);
}
