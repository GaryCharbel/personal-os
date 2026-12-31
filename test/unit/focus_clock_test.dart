import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/enums.dart';
import 'package:personal_os/domain/services/focus_clock.dart';

void main() {
  group('focusedTime', () {
    final start = DateTime.utc(2026, 5, 4, 9);

    test('running: the time since the start', () {
      expect(
        focusedTime(
          startedAt: start,
          pausedSeconds: 0,
          now: start.add(const Duration(minutes: 12, seconds: 5)),
        ),
        const Duration(minutes: 12, seconds: 5),
      );
    });

    test('earlier pauses are left out', () {
      expect(
        focusedTime(
          startedAt: start,
          pausedSeconds: 300,
          now: start.add(const Duration(minutes: 30)),
        ),
        const Duration(minutes: 25),
      );
    });

    test('while paused, the clock stands still at the pause', () {
      final pausedAt = start.add(const Duration(minutes: 10));
      for (final later in [0, 5, 600]) {
        expect(
          focusedTime(
            startedAt: start,
            pausedSeconds: 60,
            pausedAt: pausedAt,
            now: pausedAt.add(Duration(minutes: later)),
          ),
          const Duration(minutes: 9),
        );
      }
    });

    test('a pause across a restart: the stored instants give the same '
        'answer whenever they are read', () {
      // Paused at 9:10, the app quit, opened again at 13:00 and resumed:
      // the paused span (9:10 to 13:00) is added to the paused seconds.
      final pausedAt = start.add(const Duration(minutes: 10));
      final resumedAt = start.add(const Duration(hours: 4));
      final paused = pausedSpanSeconds(pausedAt: pausedAt, until: resumedAt);
      expect(paused, 3 * 3600 + 50 * 60);
      expect(
        focusedTime(
          startedAt: start,
          pausedSeconds: paused,
          now: resumedAt.add(const Duration(minutes: 5)),
        ),
        const Duration(minutes: 15),
      );
    });

    test('ended: the end counts, not now', () {
      expect(
        focusedTime(
          startedAt: start,
          endedAt: start.add(const Duration(minutes: 25)),
          pausedSeconds: 0,
          now: start.add(const Duration(days: 3)),
        ),
        const Duration(minutes: 25),
      );
    });

    test('a system clock jumping backwards never gives a negative', () {
      expect(
        focusedTime(
          startedAt: start,
          pausedSeconds: 0,
          now: start.subtract(const Duration(hours: 1)),
        ),
        Duration.zero,
      );
      expect(
        focusedTime(
          startedAt: start,
          pausedSeconds: 900,
          now: start.add(const Duration(minutes: 5)),
        ),
        Duration.zero,
      );
      expect(
        pausedSpanSeconds(
          pausedAt: start,
          until: start.subtract(const Duration(minutes: 3)),
        ),
        0,
      );
    });

    test('a session crossing midnight counts both sides', () {
      expect(
        focusedTime(
          startedAt: DateTime.utc(2026, 12, 31, 23, 50),
          endedAt: DateTime.utc(2027, 1, 1, 0, 20),
          pausedSeconds: 0,
          now: DateTime.utc(2027, 1, 1, 8),
        ),
        const Duration(minutes: 30),
      );
    });
  });

  group('remaining', () {
    test('Pomodoro and custom count down to zero, never below', () {
      expect(
        remaining(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          focused: const Duration(minutes: 10, seconds: 30),
        ),
        const Duration(minutes: 14, seconds: 30),
      );
      expect(
        remaining(
          mode: FocusMode.custom,
          plannedMinutes: 50,
          focused: const Duration(minutes: 70),
        ),
        Duration.zero,
      );
    });

    test('a stopwatch has nothing to count down', () {
      expect(
        remaining(
          mode: FocusMode.stopwatch,
          plannedMinutes: null,
          focused: const Duration(minutes: 3),
        ),
        isNull,
      );
      expect(
        remaining(
          mode: FocusMode.custom,
          plannedMinutes: null,
          focused: Duration.zero,
        ),
        isNull,
      );
    });
  });

  group('recovery', () {
    final start = DateTime.utc(2026, 5, 4, 22);

    test('last activity: the last sign of life, or the pause', () {
      final alive = start.add(const Duration(minutes: 41));
      expect(lastActivity(startedAt: start, updatedAt: alive), alive);
      final pausedAt = start.add(const Duration(minutes: 20));
      expect(
        lastActivity(startedAt: start, updatedAt: alive, pausedAt: pausedAt),
        pausedAt,
      );
    });

    test('last activity is never before the start (clock went back)', () {
      expect(
        lastActivity(
          startedAt: start,
          updatedAt: start.subtract(const Duration(minutes: 5)),
        ),
        start,
      );
    });
  });

  group('sleepGap', () {
    final alive = DateTime.utc(2026, 5, 4, 22);

    test('a few missed heartbeats are no gap', () {
      expect(
        sleepGap(lastAlive: alive, now: alive.add(const Duration(minutes: 3))),
        isNull,
      );
    });

    test('more than three minutes without a sign of life is a gap', () {
      expect(
        sleepGap(
          lastAlive: alive,
          now: alive.add(const Duration(minutes: 3, seconds: 1)),
        ),
        const Duration(minutes: 3, seconds: 1),
      );
      // The PC slept overnight.
      expect(
        sleepGap(lastAlive: alive, now: alive.add(const Duration(hours: 8))),
        const Duration(hours: 8),
      );
    });

    test('a clock set back is no gap', () {
      expect(
        sleepGap(
          lastAlive: alive,
          now: alive.subtract(const Duration(hours: 2)),
        ),
        isNull,
      );
    });
  });

  test('only a minute or more is worth keeping', () {
    expect(isWorthKeeping(const Duration(seconds: 59)), isFalse);
    expect(isWorthKeeping(const Duration(minutes: 1)), isTrue);
  });

  test('clock face: minutes and seconds, hours when there are some', () {
    expect(clockFace(Duration.zero), '00:00');
    expect(clockFace(const Duration(minutes: 25)), '25:00');
    expect(clockFace(const Duration(minutes: 4, seconds: 7)), '04:07');
    expect(
      clockFace(const Duration(hours: 1, minutes: 2, seconds: 3)),
      '1:02:03',
    );
    expect(clockFace(const Duration(milliseconds: 900)), '00:00');
  });

  group('blockEndsAt', () {
    final start = DateTime.utc(2026, 5, 4, 9);

    test('a Pomodoro ends its length after the start', () {
      expect(
        blockEndsAt(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          startedAt: start,
          pausedSeconds: 0,
        ),
        DateTime.utc(2026, 5, 4, 9, 25),
      );
    });

    test('a custom block too', () {
      expect(
        blockEndsAt(
          mode: FocusMode.custom,
          plannedMinutes: 90,
          startedAt: start,
          pausedSeconds: 0,
        ),
        DateTime.utc(2026, 5, 4, 10, 30),
      );
    });

    test('a stopwatch has no end', () {
      expect(
        blockEndsAt(
          mode: FocusMode.stopwatch,
          plannedMinutes: null,
          startedAt: start,
          pausedSeconds: 0,
        ),
        isNull,
      );
    });

    test('no end while paused (the clock stands still) or once stopped', () {
      expect(
        blockEndsAt(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          startedAt: start,
          pausedSeconds: 0,
          pausedAt: start.add(const Duration(minutes: 10)),
        ),
        isNull,
      );
      expect(
        blockEndsAt(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          startedAt: start,
          pausedSeconds: 0,
          endedAt: start.add(const Duration(minutes: 10)),
        ),
        isNull,
      );
    });

    test('a pause, once resumed, moves the end later by its length', () {
      expect(
        blockEndsAt(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          startedAt: start,
          pausedSeconds: 7 * 60 + 30,
        ),
        DateTime.utc(2026, 5, 4, 9, 32, 30),
      );
    });

    test('an end already past is given as it was, the moment remaining() '
        'reached zero', () {
      final end = blockEndsAt(
        mode: FocusMode.custom,
        plannedMinutes: 10,
        startedAt: start,
        pausedSeconds: 60,
      )!;
      final now = start.add(const Duration(hours: 2));
      expect(end, DateTime.utc(2026, 5, 4, 9, 11));
      expect(end.isBefore(now), isTrue);
      Duration? left(DateTime at) => remaining(
        mode: FocusMode.custom,
        plannedMinutes: 10,
        focused: focusedTime(startedAt: start, pausedSeconds: 60, now: at),
      );
      expect(left(end), Duration.zero);
      expect(
        left(end.subtract(const Duration(seconds: 1))),
        isNot(Duration.zero),
      );
    });
  });
}
