import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/enums.dart';
import 'package:personal_os/domain/services/day_arithmetic.dart';
import 'package:personal_os/domain/services/time_blocks.dart';

// Zone assumptions: the ordinary tests run in the machine's own zone on
// Wednesday 10 June 2026, a day on which no zone changes its clocks, so
// they give the same answer in UTC on CI and in any local zone. The
// daylight-saving tests use the fake zones below (instants as UTC values,
// passed through `local:`), so they too run the same everywhere.

final day = DateTime(2026, 6, 10);
DateTime at(int h, [int m = 0]) => DateTime(2026, 6, 10, h, m);

/// The evening before [day]: plans for [day] start at the working hours.
final eveningBefore = DateTime(2026, 6, 9, 21);

const nine = 9 * 60;
const six = 18 * 60;

BlockTask task(String id, {int? minutes, Priority priority = Priority.none}) =>
    BlockTask(
      id: id,
      title: 'Task $id',
      estimateMinutes: minutes,
      priority: priority,
    );

BusyInterval busy(
  String id,
  DateTime start,
  DateTime end, {
  bool allDay = false,
}) => BusyInterval(
  id: id,
  title: 'Event $id',
  start: start,
  end: end,
  allDay: allDay,
);

TimeBlockSuggestion plan(
  List<BlockTask> tasks, {
  List<BusyInterval> events = const [],
  DateTime? now,
  int workStart = nine,
  int workEnd = six,
}) => suggestBlocks(
  tasks: tasks,
  busy: events,
  day: day,
  workStart: workStart,
  workEnd: workEnd,
  now: now ?? eveningBefore,
);

/// Each block as "id start-end" in wall-clock time, for short asserts.
List<String> slots(TimeBlockSuggestion s) => [
  for (final b in s.blocks) '${b.task.id} ${_hm(b.start)}-${_hm(b.end)}',
];

String _hm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// A fake zone at UTC+1 whose clocks go forward to UTC+2 at 12:00 on
/// Sunday 29 March 2026: 12:00-12:59 that day doesn't exist, and a time
/// inside it lands an hour later, as `DateTime(...)` does.
DateTime springZone(int y, int mo, int d, [int h = 0, int mi = 0, int s = 0]) {
  final wall = DateTime.utc(y, mo, d, h, mi, s);
  final change = DateTime.utc(2026, 3, 29, 11); // 12:00 at UTC+1
  final before = wall.subtract(const Duration(hours: 1));
  if (before.isBefore(change)) return before;
  final after = wall.subtract(const Duration(hours: 2));
  return after.isBefore(change) ? before : after;
}

/// A fake zone at UTC+2 whose clocks go back to UTC+1 at 12:00 on Sunday
/// 25 October 2026: 11:00-11:59 happens twice; a wall time in it means the
/// first time round.
DateTime fallZone(int y, int mo, int d, [int h = 0, int mi = 0, int s = 0]) {
  final wall = DateTime.utc(y, mo, d, h, mi, s);
  final change = DateTime.utc(2026, 10, 25, 10); // 12:00 at UTC+2
  final first = wall.subtract(const Duration(hours: 2));
  return first.isBefore(change)
      ? first
      : wall.subtract(const Duration(hours: 1));
}

void main() {
  group('blockMinutes', () {
    test('a task without an estimate gets the default 30 minutes', () {
      expect(blockMinutes(null), 30);
      expect(blockMinutes(null, defaultMinutes: 45), 45);
    });

    test('an estimate that is not a multiple of 5 rounds up to one', () {
      expect(blockMinutes(1), 5);
      expect(blockMinutes(22), 25);
      expect(blockMinutes(25), 25);
      expect(blockMinutes(26), 30);
      expect(blockMinutes(61), 65);
    });

    test('zero or a negative estimate counts as no estimate', () {
      expect(blockMinutes(0), 30);
      expect(blockMinutes(-10), 30);
    });

    test('the default is rounded the same way', () {
      expect(blockMinutes(null, defaultMinutes: 7), 10);
      expect(blockMinutes(null, defaultMinutes: 0), 5);
    });
  });

  group('suggestBlocks', () {
    test('an empty list of tasks gives nothing', () {
      final s = plan(const []);
      expect(s.blocks, isEmpty);
      expect(s.unplaced, isEmpty);
      expect(s.conflicts, isEmpty);
    });

    test('an empty day fills from the start of the working hours', () {
      final s = plan([task('a', minutes: 60), task('b', minutes: 45)]);
      expect(slots(s), ['a 09:00-10:00', 'b 10:00-10:45']);
      expect(s.blocks.first.minutes, 60);
      expect(s.unplaced, isEmpty);
    });

    test('the order given is kept', () {
      final s = plan([
        task('low', minutes: 30, priority: Priority.low),
        task('crit', minutes: 30, priority: Priority.critical),
        task('mid', minutes: 30, priority: Priority.medium),
      ]);
      expect(slots(s), [
        'low 09:00-09:30',
        'crit 09:30-10:00',
        'mid 10:00-10:30',
      ]);
    });

    test('a task without an estimate gets a 30-minute block', () {
      final s = plan([task('a'), task('b', minutes: 15)]);
      expect(slots(s), ['a 09:00-09:30', 'b 09:30-09:45']);
      expect(s.blocks.first.fromEstimate, isFalse);
      expect(s.blocks.last.fromEstimate, isTrue);
    });

    test('an odd estimate takes its rounded-up length', () {
      final s = plan([task('a', minutes: 22), task('b', minutes: 10)]);
      expect(slots(s), ['a 09:00-09:25', 'b 09:25-09:35']);
    });

    test('events split the day and blocks go around them', () {
      final s = plan(
        [task('a', minutes: 60), task('b', minutes: 60), task('c')],
        events: [
          busy('standup', at(9, 30), at(10)),
          busy('lunch', at(12), at(13)),
        ],
      );
      // a doesn't fit 09:00-09:30, so it takes 10:00; c fills the gap.
      // Blocks come back in time order.
      expect(slots(s), ['c 09:00-09:30', 'a 10:00-11:00', 'b 11:00-12:00']);
    });

    test('a block is never split across an event', () {
      final s = plan(
        [task('a', minutes: 90)],
        events: [busy('call', at(10), at(10, 30))],
      );
      expect(slots(s), ['a 10:30-12:00']);
    });

    test('overlapping events block their whole span and are reported', () {
      final s = plan(
        [task('a', minutes: 30), task('b', minutes: 30)],
        events: [
          busy('review', at(9), at(10)),
          busy('call', at(9, 30), at(10, 30)),
          busy('quiet', at(11), at(11, 15)),
        ],
      );
      expect(slots(s), ['a 10:30-11:00', 'b 11:15-11:45']);
      expect(s.conflicts, hasLength(1));
      final c = s.conflicts.single;
      expect([c.first.id, c.second.id], ['review', 'call']);
      expect(c.start, at(9, 30));
      expect(c.end, at(10));
    });

    test('events that only touch are not a conflict', () {
      final s = plan(
        const [],
        events: [busy('a', at(9), at(10)), busy('b', at(10), at(11))],
      );
      expect(s.conflicts, isEmpty);
    });

    test('an all-day event neither blocks time nor conflicts', () {
      final s = plan(
        [task('a', minutes: 60)],
        events: [
          busy('holiday', day, DateTime(2026, 6, 11), allDay: true),
          busy('call', at(9), at(9, 30)),
        ],
      );
      expect(slots(s), ['a 09:30-10:30']);
      expect(s.conflicts, isEmpty);
    });

    test('events before or after the working hours are clipped', () {
      final s = plan(
        [task('a', minutes: 60), task('b', minutes: 60)],
        events: [
          busy('night', DateTime(2026, 6, 9, 22), at(9, 30)),
          busy('evening', at(17, 30), DateTime(2026, 6, 11, 1)),
        ],
        workEnd: 11 * 60,
      );
      expect(slots(s), ['a 09:30-10:30']);
      expect(s.unplaced.single.task.id, 'b');
    });

    test('today starts from now, rounded up to the next 5 minutes', () {
      final s = plan([task('a', minutes: 30)], now: at(13, 2));
      expect(slots(s), ['a 13:05-13:35']);
    });

    test('a time already on a 5-minute mark is kept', () {
      final s = plan([task('a', minutes: 30)], now: at(13, 10));
      expect(slots(s), ['a 13:10-13:40']);
    });

    test('seconds past a 5-minute mark move to the next one', () {
      final s = plan([
        task('a', minutes: 30),
      ], now: DateTime(2026, 6, 10, 13, 10, 1));
      expect(slots(s), ['a 13:15-13:45']);
    });

    test('now before the working hours starts at the working hours', () {
      final s = plan([task('a')], now: at(7, 41));
      expect(slots(s), ['a 09:00-09:30']);
    });

    test('nothing is placed before now around a running event', () {
      final s = plan(
        [task('a', minutes: 30)],
        events: [busy('call', at(13), at(14))],
        now: at(13, 20),
      );
      expect(slots(s), ['a 14:00-14:30']);
    });

    test('a block can end exactly at the end of the working hours', () {
      final s = plan([task('a', minutes: 60)], now: at(17));
      expect(slots(s), ['a 17:00-18:00']);
    });

    test('a block that would run past the end is not placed', () {
      final s = plan([task('a', minutes: 60)], now: at(17, 5));
      expect(s.blocks, isEmpty);
      expect(s.unplaced.single.reason, UnplacedReason.longerThanAnyGap);
    });

    test('exact fits fill gaps to the minute', () {
      final s = plan(
        [task('a', minutes: 30), task('b', minutes: 60), task('c')],
        events: [busy('x', at(9, 30), at(10)), busy('y', at(11), at(17, 30))],
      );
      expect(slots(s), ['a 09:00-09:30', 'b 10:00-11:00', 'c 17:30-18:00']);
      expect(s.unplaced, isEmpty);
    });

    test('a day with no room leaves every task unplaced', () {
      final s = plan(
        [task('a'), task('b', minutes: 5)],
        events: [busy('offsite', at(8), at(19))],
      );
      expect(s.blocks, isEmpty);
      expect(s.unplaced.map((u) => u.task.id), ['a', 'b']);
      expect(
        s.unplaced.map((u) => u.reason),
        everyElement(UnplacedReason.noRoomLeft),
      );
    });

    test('after the working hours today there is no room left', () {
      final s = plan([task('a')], now: at(18, 30));
      expect(s.blocks, isEmpty);
      expect(s.unplaced.single.reason, UnplacedReason.noRoomLeft);
    });

    test('a task longer than any gap is unplaced with that reason', () {
      final s = plan(
        [task('long', minutes: 200), task('short', minutes: 30)],
        events: [busy('a', at(11), at(12)), busy('b', at(14), at(15))],
      );
      expect(slots(s), ['short 09:00-09:30']);
      final u = s.unplaced.single;
      expect(u.task.id, 'long');
      expect(u.minutes, 200);
      expect(u.reason, UnplacedReason.longerThanAnyGap);
    });

    test('a task that would have fitted before others took the room', () {
      final s = plan(
        [task('a', minutes: 60), task('b', minutes: 60)],
        events: [busy('rest', at(10), at(18))],
      );
      expect(slots(s), ['a 09:00-10:00']);
      expect(s.unplaced.single.reason, UnplacedReason.noRoomLeft);
    });

    test('blocks never overlap each other or an event', () {
      final events = [
        busy('a', at(9, 10), at(9, 50)),
        busy('b', at(9, 40), at(10, 20)),
        busy('c', at(12, 7), at(12, 33)),
        busy('d', at(15), at(16, 45)),
      ];
      final s = plan([
        for (var i = 0; i < 20; i++) task('t$i', minutes: 5 + (i * 13) % 70),
      ], events: events);
      final spans = [
        for (final b in s.blocks) (b.start, b.end),
        for (final e in events) (e.start, e.end),
      ];
      for (var i = 0; i < spans.length; i++) {
        for (var j = i + 1; j < spans.length; j++) {
          if (i >= s.blocks.length && j >= s.blocks.length) continue;
          final overlap =
              spans[i].$1.isBefore(spans[j].$2) &&
              spans[j].$1.isBefore(spans[i].$2);
          expect(overlap, isFalse, reason: 'spans $i and $j overlap');
        }
      }
      for (final b in s.blocks) {
        expect(b.start.isBefore(at(9)), isFalse);
        expect(b.end.isAfter(at(18)), isFalse);
      }
    });

    test('the same input gives the same answer', () {
      final tasks = [task('a', minutes: 40), task('b'), task('c', minutes: 95)];
      final events = [
        busy('y', at(13), at(14)),
        busy('x', at(10), at(11)),
        busy('z', at(10, 30), at(11, 30)),
      ];
      final first = plan(tasks, events: events);
      final second = plan(tasks, events: events.reversed.toList());
      expect(slots(second), slots(first));
      expect(second.conflicts, first.conflicts);
      expect(slots(first), ['a 09:00-09:40', 'b 11:30-12:00', 'c 14:00-15:35']);
    });

    test('working hours that end before they start leave no room', () {
      final s = plan([task('a')], workStart: six, workEnd: nine);
      expect(s.blocks, isEmpty);
      expect(s.unplaced.single.reason, UnplacedReason.noRoomLeft);
    });

    test('a past day has no room left', () {
      final s = plan([task('a')], now: DateTime(2026, 6, 11, 8));
      expect(s.blocks, isEmpty);
      expect(s.unplaced.single.reason, UnplacedReason.noRoomLeft);
    });
  });

  group('suggestBlocks on a daylight-saving change day', () {
    final spring = DateTime.utc(2026, 3, 29);
    final fall = DateTime.utc(2026, 10, 25);

    TimeBlockSuggestion inZone(
      DateTime d,
      WallClock zone,
      List<BlockTask> tasks, {
      List<BusyInterval> events = const [],
      DateTime? now,
      int workStart = nine,
    }) => suggestBlocks(
      tasks: tasks,
      busy: events,
      day: d,
      workStart: workStart,
      workEnd: six,
      now: now ?? d.subtract(const Duration(hours: 6)),
      local: zone,
    );

    test('clocks forward: the workday is 8 real hours, not 9', () {
      final s = inZone(spring, springZone, [
        for (var i = 0; i < 17; i++) task('t$i'),
      ]);
      expect(s.blocks, hasLength(16));
      expect(s.unplaced.single.task.id, 't16');
      expect(s.blocks.last.end, springZone(2026, 3, 29, 18));
    });

    test('clocks forward: a block over the change is real minutes long', () {
      final s = inZone(spring, springZone, [
        task('a', minutes: 120),
        task('b', minutes: 60),
      ], workStart: 11 * 60);
      final a = s.blocks.first;
      expect(a.start, springZone(2026, 3, 29, 11));
      // 11:00 plus 120 real minutes is 14:00 on the wall clock.
      expect(a.end, springZone(2026, 3, 29, 14));
      expect(a.end.difference(a.start), const Duration(minutes: 120));
      expect(s.blocks.last.start, springZone(2026, 3, 29, 14));
    });

    test('clocks forward: nothing starts in the skipped hour', () {
      // 11:58 rounds up to the change instant, which reads 13:00.
      final s = inZone(spring, springZone, [
        task('a'),
      ], now: springZone(2026, 3, 29, 11, 58));
      expect(s.blocks.single.start, springZone(2026, 3, 29, 13));
      expect(s.blocks.single.start, DateTime.utc(2026, 3, 29, 11));
    });

    test('clocks forward: working hours starting in the gap start after '
        'it', () {
      final s = inZone(spring, springZone, [
        task('a'),
      ], workStart: 12 * 60 + 30);
      expect(s.blocks.single.start, springZone(2026, 3, 29, 13, 30));
    });

    test('clocks back: the workday is 10 real hours, not 9', () {
      final s = inZone(fall, fallZone, [
        for (var i = 0; i < 21; i++) task('t$i'),
      ]);
      expect(s.blocks, hasLength(20));
      expect(s.unplaced.single.task.id, 't20');
      expect(s.blocks.last.end, fallZone(2026, 10, 25, 18));
    });

    test('clocks back: a block over the repeated hour is real minutes '
        'long', () {
      final s = inZone(fall, fallZone, [
        task('a', minutes: 60),
      ], workStart: 11 * 60 + 30);
      final a = s.blocks.single;
      // Starts at the first 11:30 and ends at the second one.
      expect(a.start, DateTime.utc(2026, 10, 25, 9, 30));
      expect(a.end, DateTime.utc(2026, 10, 25, 10, 30));
      expect(a.end.difference(a.start), const Duration(minutes: 60));
    });

    test('clocks back: events in the repeated hour are kept apart', () {
      // 11:15-11:45 first time round, then 11:15-11:45 second time round:
      // the first-time 11:45 to the second-time 11:15 is free.
      final s = inZone(
        fall,
        fallZone,
        [task('a')],
        events: [
          busy(
            'e1',
            DateTime.utc(2026, 10, 25, 9, 15),
            DateTime.utc(2026, 10, 25, 9, 45),
          ),
          busy(
            'e2',
            DateTime.utc(2026, 10, 25, 10, 15),
            DateTime.utc(2026, 10, 25, 10, 45),
          ),
        ],
        workStart: 11 * 60 + 15,
      );
      expect(s.blocks.single.start, DateTime.utc(2026, 10, 25, 9, 45));
      expect(s.blocks.single.end, DateTime.utc(2026, 10, 25, 10, 15));
      expect(s.conflicts, isEmpty);
    });
  });
}
