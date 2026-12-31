import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/domain/services/focus_clock.dart';
import 'package:personal_os/features/focus/application/focus_chip.dart';

void main() {
  final start = DateTime.utc(2026, 5, 4, 9);

  FocusEntry entry({
    FocusMode mode = FocusMode.pomodoro,
    int? planned = 25,
    int pausedSeconds = 0,
    DateTime? pausedAt,
    String? task = 'Website relaunch',
    bool taskDeleted = false,
  }) => FocusEntry(
    session: FocusSession(
      id: 's1',
      createdAt: start,
      updatedAt: start,
      environment: LifeEnvironment.work,
      taskId: task == null ? null : 't1',
      mode: mode,
      plannedMinutes: mode == FocusMode.stopwatch ? null : planned,
      startedAt: start,
      pausedSeconds: pausedSeconds,
      interruptions: 0,
      notes: '',
    ),
    taskTitle: task,
    taskDeleted: taskDeleted,
    pausedAt: pausedAt,
  );

  DateTime after(int minutes, [int seconds = 0]) =>
      start.add(Duration(minutes: minutes, seconds: seconds));

  test('a running block shows the time left', () {
    final t = focusChipText(entry(), after(12, 26));
    expect(t.phase, FocusChipPhase.countdown);
    expect(t.time, '12:34');
    expect(t.task, 'Website relaunch');
    expect(t.spoken, 'Focus session, 12 minutes left, on Website relaunch');
  });

  test('a custom block counts down from its own length', () {
    final t = focusChipText(
      entry(mode: FocusMode.custom, planned: 50, task: null),
      after(10),
    );
    expect(t.phase, FocusChipPhase.countdown);
    expect(t.time, '40:00');
    expect(t.task, isNull);
    expect(t.spoken, 'Focus session, 40 minutes left');
  });

  test('the last second of a block is still time left', () {
    final t = focusChipText(entry(), after(24, 59));
    expect(t.phase, FocusChipPhase.countdown);
    expect(t.time, '00:01');
    expect(t.spoken, startsWith('Focus session, under a minute left'));
  });

  test('at the very end and past it, the overtime counts up with a plus', () {
    final atEnd = focusChipText(entry(), after(25));
    expect(atEnd.phase, FocusChipPhase.overtime);
    expect(atEnd.time, '+00:00');

    final over = focusChipText(entry(), after(28, 10));
    expect(over.phase, FocusChipPhase.overtime);
    expect(over.time, '+03:10');
    expect(
      over.spoken,
      'Focus block done, 3 minutes over, on Website relaunch',
    );
  });

  test('paused: the focused time, standing still', () {
    final e = entry(pausedSeconds: 60, pausedAt: after(11));
    for (final later in [11, 30, 300]) {
      final t = focusChipText(e, after(later));
      expect(t.phase, FocusChipPhase.paused);
      expect(t.time, '10:00');
      expect(
        t.spoken,
        'Focus session paused, 10 minutes focused, on Website relaunch',
      );
    }
  });

  test('paused past the end of the block is still paused', () {
    final t = focusChipText(entry(pausedAt: after(40)), after(45));
    expect(t.phase, FocusChipPhase.paused);
    expect(t.time, '40:00');
  });

  test('a stopwatch shows the time so far', () {
    final t = focusChipText(entry(mode: FocusMode.stopwatch), after(7, 5));
    expect(t.phase, FocusChipPhase.stopwatch);
    expect(t.time, '07:05');
    expect(t.spoken, 'Focus session, 7 minutes focused, on Website relaunch');
    expect(
      focusChipText(entry(mode: FocusMode.stopwatch, task: null), start).spoken,
      'Focus session, under a minute focused',
    );
  });

  test('over an hour: hours, minutes and seconds', () {
    expect(
      focusChipText(entry(mode: FocusMode.stopwatch), after(62, 3)).time,
      '1:02:03',
    );
    expect(
      focusChipText(entry(mode: FocusMode.stopwatch), after(62, 3)).spoken,
      startsWith('Focus session, 1 hour 2 minutes focused'),
    );
    final long = focusChipText(
      entry(mode: FocusMode.custom, planned: 180),
      after(1),
    );
    expect(long.time, '2:59:00');
    expect(long.spoken, startsWith('Focus session, 2 hours 59 minutes left'));
    expect(focusChipText(entry(planned: 25), after(145)).time, '+2:00:00');
    expect(
      focusChipText(entry(planned: 25), after(145)).spoken,
      startsWith('Focus block done, 2 hours over'),
    );
    expect(
      focusChipText(entry(mode: FocusMode.stopwatch), after(60)).spoken,
      startsWith('Focus session, 1 hour focused'),
    );
  });

  test('one minute is said in the singular', () {
    expect(
      focusChipText(entry(), after(23, 30)).spoken,
      startsWith('Focus session, 1 minute left'),
    );
  });

  test('the spoken words change once a minute, not every second', () {
    final a = focusChipText(entry(), after(12, 1)).spoken;
    final b = focusChipText(entry(), after(12, 59)).spoken;
    expect(a, b);
  });

  test('a deleted task is not named', () {
    final t = focusChipText(entry(taskDeleted: true), after(1));
    expect(t.task, isNull);
    expect(t.spoken, 'Focus session, 24 minutes left');
  });

  test('a clock set back before the start shows the whole block', () {
    final t = focusChipText(entry(), start.subtract(const Duration(hours: 1)));
    expect(t.phase, FocusChipPhase.countdown);
    expect(t.time, '25:00');
  });

  test('the next tick is due at the next whole second of the clock', () {
    expect(
      untilNextSecond(DateTime(2026, 5, 4, 9, 0, 0, 400)),
      const Duration(milliseconds: 600),
    );
    expect(
      untilNextSecond(DateTime(2026, 5, 4, 9, 0, 0, 999, 500)),
      const Duration(microseconds: 500),
    );
    // On the boundary itself: a whole second on, not at once.
    expect(
      untilNextSecond(DateTime(2026, 5, 4, 9)),
      const Duration(seconds: 1),
    );
  });

  test('a block length before a noun: minutes under 2 hours, then hours', () {
    expect(blockLengthWords(1), '1-minute');
    expect(blockLengthWords(25), '25-minute');
    expect(blockLengthWords(90), '90-minute');
    expect(blockLengthWords(119), '119-minute');
    expect(blockLengthWords(120), '2-hour');
    expect(blockLengthWords(150), '2-hour 30-minute');
    expect(blockLengthWords(600), '10-hour');
  });
}
