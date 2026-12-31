import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/features/planner/application/time_block_plan.dart';

/// The time blocks sheet's plan for today: what the scheduler places,
/// laid out as a day with the events, and what is left out and why.
void main() {
  final day = DateTime(2026, 3, 31);
  DateTime at(int h, [int m = 0]) => DateTime(2026, 3, 31, h, m);
  var n = 0;

  Task task(
    String title, {
    int? estimate,
    TaskStatus status = TaskStatus.todo,
    Priority priority = Priority.none,
  }) {
    n++;
    return Task(
      id: 't$n',
      title: title,
      description: '',
      notes: '',
      environment: LifeEnvironment.work,
      status: status,
      priority: priority,
      hasDueTime: false,
      myDayDate: '2026-03-31',
      estimatedMinutes: estimate,
      sortOrder: n.toDouble(),
      createdAt: DateTime(2026, 3, 1),
      updatedAt: DateTime(2026, 3, 1),
    );
  }

  EventOccurrence event(
    String title,
    DateTime start,
    DateTime end, {
    bool allDay = false,
    String? taskId,
    LifeEnvironment environment = LifeEnvironment.work,
  }) {
    n++;
    final e = Event(
      id: 'e$n',
      title: title,
      description: '',
      environment: environment,
      location: '',
      startAt: start,
      endAt: end,
      allDay: allDay,
      taskId: taskId,
      createdAt: DateTime(2026, 3, 1),
      updatedAt: DateTime(2026, 3, 1),
    );
    return EventOccurrence(event: e, start: start, end: end);
  }

  TimeBlockPlan plan(
    List<Task> planned, {
    List<EventOccurrence> events = const [],
    DateTime? now,
    int start = 9 * 60,
    int end = 18 * 60,
    LifeEnvironment? side,
  }) => planTimeBlocks(
    planned: planned,
    events: events,
    day: day,
    now: now ?? at(8),
    workStart: start,
    workEnd: end,
    side: side,
  );

  String describe(DayPlanEntry e) => switch (e) {
    BlockEntry(:final block) =>
      'block ${block.task.title} ${block.start.hour}:${block.start.minute}',
    EventEntry(:final occurrence) =>
      'event ${occurrence.event.title} ${occurrence.start.hour}',
  };

  test('blocks in time order around an event, tasks in plan order', () {
    final long = task('Draft the timeline', estimate: 90);
    final short = task('Reply to Alex Doe', estimate: 20);
    final p = plan([long, short], events: [event('Standup', at(10), at(11))]);
    expect(p.day.map(describe), [
      'block Reply to Alex Doe 9:0',
      'event Standup 10',
      'block Draft the timeline 11:0',
    ]);
    expect(p.blocks.map((b) => b.minutes), [20, 90]);
    expect(p.leftOut, isEmpty);
    expect(p.planned, 2);
  });

  test('a task with no estimate gets 30 minutes, marked as the default', () {
    final p = plan([task('Water the plants')]);
    final b = p.blocks.single;
    expect(b.minutes, 30);
    expect(b.fromEstimate, isFalse);
  });

  test('completed tasks are not planned', () {
    final p = plan([task('Done', status: TaskStatus.completed)]);
    expect(p.planned, 0);
    expect(p.day, isEmpty);
  });

  test('a task already on the calendar today gets no second block; its '
      'event is busy', () {
    final t = task('Draft the timeline', estimate: 60);
    final other = task('Reply to Alex Doe', estimate: 30);
    final p = plan(
      [t, other],
      events: [event('Draft the timeline', at(9), at(10), taskId: t.id)],
    );
    expect(p.blocks.map((b) => b.task.id), [other.id]);
    expect(p.blocks.single.start, at(10));
    expect(p.leftOut.single.task.id, t.id);
    expect(p.leftOut.single.reason, LeftOutReason.alreadyOnCalendar);
    expect(p.leftOut.single.reason.label, 'Already on the calendar');
  });

  test('a linked event outside the working hours still counts', () {
    final t = task('Draft the timeline', estimate: 60);
    final p = plan(
      [t],
      events: [event('Evening', at(20), at(21), taskId: t.id)],
    );
    expect(p.blocks, isEmpty);
    expect(p.leftOut.single.reason, LeftOutReason.alreadyOnCalendar);
    // Outside the hours: not in the day list.
    expect(p.day, isEmpty);
  });

  test('unplaced reasons in words', () {
    final huge = task('Rewrite everything', estimate: 10 * 60);
    final fill = task('Fill the day', estimate: 9 * 60 - 60);
    final extra = task('One more', estimate: 90);
    final p = plan([huge, fill, extra]);
    final reasons = {for (final l in p.leftOut) l.task.title: l.reason};
    expect(reasons['Rewrite everything'], LeftOutReason.longerThanAnyGap);
    expect(reasons['One more'], LeftOutReason.noRoomLeft);
    expect(
      LeftOutReason.longerThanAnyGap.label,
      'Longer than any free gap today',
    );
    expect(LeftOutReason.noRoomLeft.label, 'No room left today');
  });

  test('after the working hours, the workday is over', () {
    final p = plan([task('Late idea', estimate: 15)], now: at(18, 30));
    expect(p.blocks, isEmpty);
    expect(p.leftOut.single.reason, LeftOutReason.workdayOver);
    expect(LeftOutReason.workdayOver.label, 'Your workday is over');
  });

  test('all-day events are listed apart and take no time', () {
    final p = plan(
      [task('Draft', estimate: 60)],
      events: [event('Holiday', day, DateTime(2026, 4, 1), allDay: true)],
    );
    expect(p.allDay.single.event.title, 'Holiday');
    expect(p.blocks.single.start, at(9));
    expect(p.day.whereType<EventEntry>(), isEmpty);
  });

  test('overlapping events are kept only inside the working hours from now '
      'on', () {
    final p = plan(
      [],
      now: at(12),
      events: [
        // Before now: not noted.
        event('Early A', at(9), at(10)),
        event('Early B', at(9, 30), at(10, 30)),
        // Runs over now: from now.
        event('Lunch', at(11), at(13)),
        event('Call', at(11, 30), at(12, 30)),
        // After the hours: not noted.
        event('Dinner', at(19), at(21)),
        event('Show', at(20), at(22)),
      ],
    );
    expect(p.conflicts, hasLength(1));
    final c = p.conflicts.single;
    expect({c.first.title, c.second.title}, {'Lunch', 'Call'});
    expect(c.start, at(12));
    expect(c.end, at(12, 30));
  });

  test('working hours that are invalid in storage give 09:00 to 18:00', () {
    final p = plan([task('Draft', estimate: 30)], start: 20 * 60, end: 60);
    expect(p.hours, (start: 9 * 60, end: 18 * 60));
    expect(p.blocks.single.start, at(9));
  });

  test('events outside the working hours are not in the day list', () {
    final p = plan(
      [],
      events: [event('Gym', at(7), at(8)), event('Standup', at(9), at(9, 15))],
    );
    expect(p.day.map(describe), ['event Standup 9']);
  });

  test('blocks follow now, rounded up to the next five minutes', () {
    final p = plan([task('Draft', estimate: 30)], now: at(10, 2));
    expect(p.blocks.single.start, at(10, 5));
  });
  test('a Waiting task gets no block and takes no time', () {
    final waiting = task(
      'Hear back from Alex Doe',
      estimate: 60,
      status: TaskStatus.waiting,
    );
    final draft = task('Draft the timeline', estimate: 30);
    final p = plan([waiting, draft]);
    expect(p.blocks.map((b) => b.task.id), [draft.id]);
    expect(p.blocks.single.start, at(9));
    expect(p.leftOut.single.task.id, waiting.id);
    expect(p.leftOut.single.reason, LeftOutReason.waiting);
    expect(LeftOutReason.waiting.label, 'Waiting on someone');
    expect(p.onlyWaiting, isFalse);
  });

  test('only Waiting tasks planned: the plan says so', () {
    final p = plan([task('Hear back', status: TaskStatus.waiting)]);
    expect(p.onlyWaiting, isTrue);
    expect(p.blocks, isEmpty);
  });

  test('everything on the list done: counted apart from nothing planned', () {
    final p = plan([
      task('Done one', status: TaskStatus.completed),
      task('Done two', status: TaskStatus.completed),
    ]);
    expect(p.planned, 0);
    expect(p.done, 2);
    expect(plan([]).done, 0);
  });

  test('an all-day event linked to a task counts as already on the '
      'calendar', () {
    final t = task('Prepare the offsite', estimate: 60);
    final p = plan(
      [t],
      events: [
        event(
          'Offsite prep',
          day,
          DateTime(2026, 4, 1),
          allDay: true,
          taskId: t.id,
        ),
      ],
    );
    expect(p.blocks, isEmpty);
    expect(p.leftOut.single.reason, LeftOutReason.alreadyOnCalendar);
  });

  group('the other side’s events', () {
    const personal = LifeEnvironment.personal;

    test('in the Work view a Personal event is just busy: no title', () {
      final p = plan(
        [task('Draft', estimate: 30)],
        side: LifeEnvironment.work,
        events: [
          event('Doctor', at(9), at(10), environment: personal),
          event('Standup', at(10), at(10, 30)),
          event('Dentist', at(10, 15), at(11), environment: personal),
          event(
            'Birthday',
            day,
            DateTime(2026, 4, 1),
            allDay: true,
            environment: personal,
          ),
        ],
      );
      final shown = [
        for (final e in p.day.whereType<EventEntry>())
          p.titleOf(e.occurrence.event),
      ];
      expect(shown, ['Busy', 'Standup', 'Busy']);
      expect(p.titleOf(p.allDay.single.event), 'Busy');
      expect(p.hides(p.allDay.single.event), isTrue);
      // The overlap note doesn't name it either.
      final c = p.conflicts.single;
      expect({c.first.title, c.second.title}, {'Standup', 'Busy'});
      // Still busy time: the block goes after them.
      expect(p.blocks.single.start, at(11));
    });

    test('the All view shows every title', () {
      final p = plan(
        [],
        events: [event('Doctor', at(9), at(10), environment: personal)],
      );
      final e = p.day.whereType<EventEntry>().single.occurrence.event;
      expect(p.hides(e), isFalse);
      expect(p.titleOf(e), 'Doctor');
    });
  });

  test('a clock-change day: blocks are real minutes, in wall-clock time', () {
    // A fake zone at UTC+1 whose clocks go forward to UTC+2 at 12:00 on
    // 29 March 2026, whatever the machine's zone.
    DateTime zone(int y, int mo, int d, [int h = 0, int mi = 0, int s = 0]) {
      final wall = DateTime.utc(y, mo, d, h, mi, s);
      final change = DateTime.utc(2026, 3, 29, 11);
      final before = wall.subtract(const Duration(hours: 1));
      if (before.isBefore(change)) return before;
      final after = wall.subtract(const Duration(hours: 2));
      return after.isBefore(change) ? before : after;
    }

    String wall(DateTime t) {
      final w = t.add(
        Duration(hours: t.isBefore(DateTime.utc(2026, 3, 29, 11)) ? 1 : 2),
      );
      return '${w.hour}:${w.minute.toString().padLeft(2, '0')}';
    }

    final a = task('Morning', estimate: 240);
    final b = task('Afternoon', estimate: 240);
    final c = task('One more', estimate: 5);
    final p = planTimeBlocks(
      planned: [a, b, c],
      events: const [],
      day: DateTime(2026, 3, 29),
      now: zone(2026, 3, 29, 8),
      workStart: 9 * 60,
      workEnd: 18 * 60,
      local: zone,
    );
    // 09:00 to 18:00 on the wall holds 8 real hours that day.
    expect(
      [for (final x in p.blocks) '${wall(x.start)}-${wall(x.end)}'],
      ['9:00-14:00', '14:00-18:00'],
    );
    expect(p.leftOut.single.task.id, c.id);
    expect(p.leftOut.single.reason, LeftOutReason.noRoomLeft);
  });

  group('what adding says', () {
    test('all added', () {
      expect(
        blocksAddedMessage(added: 3),
        'Added 3 time blocks to the calendar.',
      );
      expect(
        blocksAddedMessage(added: 1),
        'Added 1 time block to the calendar.',
      );
    });

    test('some left out: how many and why', () {
      expect(
        blocksAddedMessage(added: 2, alreadyOnCalendar: 1),
        'Added 2. 1 was left out: its task is already on the calendar today.',
      );
      expect(
        blocksAddedMessage(added: 1, gone: 2),
        'Added 1. 2 were left out: their tasks were deleted meanwhile.',
      );
      expect(
        blocksAddedMessage(added: 1, alreadyOnCalendar: 1, gone: 1),
        'Added 1. 2 were left out: 1 is already on the calendar today, 1 '
        'was deleted meanwhile.',
      );
    });

    test('none added', () {
      expect(
        blocksAddedMessage(added: 0, alreadyOnCalendar: 2),
        'Nothing added. 2 were left out: their tasks are already on the '
        'calendar today.',
      );
    });
  });
}
