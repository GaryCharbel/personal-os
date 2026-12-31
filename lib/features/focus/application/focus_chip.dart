/// What the focus chip in the top bar says about the open session. Pure:
/// it takes "now" as an argument, so it is tested with fixed instants.
library;

import '../../../data/repositories/focus_repository.dart';
import '../../../domain/services/focus_clock.dart';

/// Which of its states an open session is in, as the chip shows it.
enum FocusChipPhase {
  /// A Pomodoro or custom block with time left: it counts down.
  countdown,

  /// A block that has run its length: done, and it keeps counting past the
  /// end.
  overtime,

  /// A stopwatch: it counts up.
  stopwatch,

  /// Paused: the focused time, standing still.
  paused,
}

/// The chip's words for one moment: the [time] it shows, the [task] it
/// names when there is room, and what a screen reader hears ([spoken]).
class FocusChipText {
  const FocusChipText({
    required this.phase,
    required this.time,
    required this.task,
    required this.spoken,
  });

  final FocusChipPhase phase;

  /// "12:34" (left, or focused for a stopwatch or while paused), "+03:10"
  /// past the end of a block, "1:02:03" over an hour.
  final String time;

  /// The session's task title; null without a task or when it was deleted.
  final String? task;

  /// In whole minutes ("Focus session, 12 minutes left, on Website
  /// relaunch"), so it changes once a minute, not with every second.
  final String spoken;
}

/// The chip's words for [entry] at [now]: time left in a block, the time
/// past its end once it has run its length (the session keeps counting),
/// the time so far for a stopwatch, and the focused time while paused.
FocusChipText focusChipText(FocusEntry entry, DateTime now) {
  final s = entry.session;
  final focused = entry.focusedAt(now);
  final left = remaining(
    mode: s.mode,
    plannedMinutes: s.plannedMinutes,
    focused: focused,
  );
  final task = entry.taskDeleted ? null : entry.taskTitle;
  final on = task == null ? '' : ', on $task';

  if (entry.paused) {
    return FocusChipText(
      phase: FocusChipPhase.paused,
      time: clockFace(focused),
      task: task,
      spoken: 'Focus session paused, ${spokenSpan(focused)} focused$on',
    );
  }
  if (left == null) {
    return FocusChipText(
      phase: FocusChipPhase.stopwatch,
      time: clockFace(focused),
      task: task,
      spoken: 'Focus session, ${spokenSpan(focused)} focused$on',
    );
  }
  if (left == Duration.zero) {
    final over = focused - Duration(minutes: s.plannedMinutes!);
    return FocusChipText(
      phase: FocusChipPhase.overtime,
      time: '+${clockFace(over)}',
      task: task,
      spoken: 'Focus block done, ${spokenSpan(over)} over$on',
    );
  }
  return FocusChipText(
    phase: FocusChipPhase.countdown,
    time: clockFace(left),
    task: task,
    spoken: 'Focus session, ${spokenSpan(left)} left$on',
  );
}

/// A block's length as a word before a noun: minutes under 2 hours
/// ("25-minute", "90-minute"), then hours ("2-hour", "2-hour 30-minute").
String blockLengthWords(int minutes) {
  if (minutes < 120) return '$minutes-minute';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h-hour' : '$h-hour $m-minute';
}

/// [d] in whole minutes as said aloud: "under a minute", "1 minute",
/// "12 minutes", "1 hour", "2 hours 5 minutes".
String spokenSpan(Duration d) {
  final minutes = d.inMinutes;
  if (minutes < 1) return 'under a minute';
  String unit(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return unit(m, 'minute');
  return m == 0 ? unit(h, 'hour') : '${unit(h, 'hour')} ${unit(m, 'minute')}';
}
