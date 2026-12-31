import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/services/day_arithmetic.dart';
import '../../my_day/application/suggestions.dart';

/// What "Plan today" offers: the open tasks already on today's list (each
/// can be taken off), My Day's suggestions that aren't on it (each can be
/// added), and the estimated minutes of the picked ones (null when none has
/// an estimate).
typedef PlanOffer = ({
  List<Task> picked,
  List<MyDaySuggestion> suggestions,
  int? minutesPlanned,
});

/// Builds the plan sheet's offer from today's [myDay] list and My Day's
/// [suggestions] (from `suggestForMyDay`: there is one suggestion rule).
/// Completed tasks are done, not planned; a task that is already picked is
/// not suggested again (the two lists update a moment apart). Pure.
PlanOffer planOffer({
  required List<Task> myDay,
  required List<MyDaySuggestion> suggestions,
}) {
  final picked = [
    for (final t in myDay)
      if (t.status != TaskStatus.completed && t.deletedAt == null) t,
  ];
  final ids = {for (final t in myDay) t.id};
  int? minutes;
  for (final t in picked) {
    if (t.estimatedMinutes case final m?) minutes = (minutes ?? 0) + m;
  }
  return (
    picked: picked,
    suggestions: [
      for (final s in suggestions)
        if (!ids.contains(s.task.id)) s,
    ],
    minutesPlanned: minutes,
  );
}

/// How long a task goes without any change before the plan sheet calls it
/// neglected ("not touched in two weeks").
const neglectedDays = 14;

/// The instant before which a task's last change makes it neglected on
/// [today] (any time in it): the start of the day [neglectedDays] - 1
/// calendar days earlier, so a task last changed [neglectedDays] days ago
/// or longer is neglected (on the 31st, one changed on the 17th is; one
/// changed on the 18th is not yet). Takes [today], never the clock;
/// [local] builds local times (tests pass a fake time zone). Pure.
DateTime neglectedCutoff(DateTime today, {WallClock local = DateTime.new}) =>
    addCalendarDays(
      local(today.year, today.month, today.day),
      -(neglectedDays - 1),
      local: local,
    );

/// The start of the day after [today]: a task that starts or is due then
/// or later is not due yet, so it is not neglected however long it sits.
/// Takes [today], never the clock; [local] builds local times. Pure.
DateTime notYetDueFrom(DateTime today, {WallClock local = DateTime.new}) =>
    addCalendarDays(local(today.year, today.month, today.day), 1, local: local);

/// What the plan sheet's "Not touched in two weeks" section lists: the
/// neglected [tasks] not already on the list or suggested, how many there
/// are in all ([count]) and how many of those aren't listed ([more]).
typedef NeglectedOffer = ({List<Task> tasks, int count, int more});

/// The neglected tasks the plan sheet offers: [neglected] without the ones
/// already picked or suggested in [offer] (a task is offered once, with
/// its more pressing reason). Pure.
NeglectedOffer neglectedOffer(NeglectedTasks neglected, PlanOffer offer) {
  final shown = {
    for (final t in offer.picked) t.id,
    for (final s in offer.suggestions) s.task.id,
  };
  final tasks = [
    for (final t in neglected.tasks)
      if (!shown.contains(t.id)) t,
  ];
  // Counted over every neglected id, not only the listed ones: a task
  // picked or suggested past the cap must not count as "more".
  final count = neglected.ids.where((id) => !shown.contains(id)).length;
  return (tasks: tasks, count: count, more: count - tasks.length);
}

/// The day's My Day tasks split for the review: [done] (completed) and
/// [notDone] (still open, Waiting included), each in the list's order.
/// Archived and deleted tasks are in neither.
typedef ReviewSplit = ({List<Task> done, List<Task> notDone});

ReviewSplit reviewSplit(List<Task> myDay) {
  final done = <Task>[];
  final notDone = <Task>[];
  for (final t in myDay) {
    if (t.deletedAt != null || t.status == TaskStatus.archived) continue;
    (t.status == TaskStatus.completed ? done : notDone).add(t);
  }
  return (done: done, notDone: notDone);
}

/// What "carry unfinished to tomorrow" moves: [tasks] are the ones on
/// [today]'s My Day list that are still open (not completed, archived or
/// deleted), and [day] is tomorrow's `yyyy-MM-dd` key.
typedef CarryOver = ({String day, List<Task> tasks});

/// The unfinished tasks on [today]'s My Day list, to put on tomorrow's.
/// Takes [today] (any time in it), never the clock: the 31st carries into
/// the 1st, the 31st of December into the next year. Pure.
CarryOver carryOver(List<Task> tasks, DateTime today) {
  final key = dayKey(today);
  final tomorrow = DateTime(today.year, today.month, today.day + 1);
  return (
    day: dayKey(tomorrow),
    tasks: [
      for (final t in tasks)
        if (t.myDayDate == key &&
            t.deletedAt == null &&
            t.status != TaskStatus.completed &&
            t.status != TaskStatus.archived)
          t,
    ],
  );
}

/// Whether a task taken off the list from the plan sheet can go back on:
/// it still exists and is still open. A task completed, archived or
/// deleted since is never given a day again.
bool canPutBack(Task? t) =>
    t != null &&
    t.deletedAt == null &&
    t.status != TaskStatus.completed &&
    t.status != TaskStatus.archived;

/// Words for a 1 to 5 day rating, so the rating is never a number or a
/// colour alone.
String ratingLabel(int rating) => switch (rating) {
  1 => 'Rough',
  2 => 'Meh',
  3 => 'Okay',
  4 => 'Good',
  _ => 'Great',
};
