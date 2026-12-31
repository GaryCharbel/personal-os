/// The rules of a focus session's clock. Pure: every function takes "now"
/// (or the instant in question) as an argument.
///
/// Everything here compares instants (DateTime.difference works on the
/// moment in time, whatever its time zone), never wall-clock fields, so 25
/// minutes stay 25 minutes across a daylight-saving change, and a session
/// crossing midnight counts both sides.
library;

import '../models/enums.dart';

/// The length of a Pomodoro block until another is chosen in Settings.
const defaultPomodoroMinutes = 25;

/// The Pomodoro lengths Settings accepts, in whole minutes.
const pomodoroMinutesRange = (min: 5, max: 120);

/// [text] as a Pomodoro length: whole minutes within
/// [pomodoroMinutesRange] (spaces around it are ignored), or null when it
/// isn't one.
int? parsePomodoroMinutes(String text) {
  final t = text.trim();
  if (!RegExp(r'^[0-9]{1,4}$').hasMatch(t)) return null;
  final minutes = int.parse(t);
  return minutes >= pomodoroMinutesRange.min &&
          minutes <= pomodoroMinutesRange.max
      ? minutes
      : null;
}

/// The Pomodoro length to use for a [stored] setting: itself when it's
/// within [pomodoroMinutesRange], else [defaultPomodoroMinutes] (a
/// settings file edited by hand can hold anything).
int pomodoroLength(int stored) =>
    stored >= pomodoroMinutesRange.min && stored <= pomodoroMinutesRange.max
    ? stored
    : defaultPomodoroMinutes;

/// Custom sessions run from 1 minute to 10 hours.
const customMinutesRange = (min: 1, max: 600);

/// Whether [plannedMinutes] is a length a [mode] session can start with:
/// any for a stopwatch (it has none), and within [customMinutesRange] for
/// a Pomodoro (whose length Settings keeps within
/// [pomodoroMinutesRange]) or a custom block.
bool plannedLengthOk(FocusMode mode, int? plannedMinutes) => switch (mode) {
  FocusMode.stopwatch => true,
  FocusMode.pomodoro || FocusMode.custom =>
    plannedMinutes != null &&
        plannedMinutes >= customMinutesRange.min &&
        plannedMinutes <= customMinutesRange.max,
};

/// Sessions shorter than this (focused time) are thrown away on stop.
const minimumFocus = Duration(minutes: 1);

/// What to do with a session still open at launch (the app was quit, or
/// crashed, or the computer slept and was turned off while it ran).
enum FocusRecoveryChoice {
  /// End it when it was last seen running (or when it was paused).
  endAtLastActivity,

  /// Carry on: the time the app was closed counts as focused.
  keepRunning,

  /// Throw it away.
  discard,
}

/// How long a session has been (or was) focused: from [startedAt] to its
/// end, less [pausedSeconds]. The end is [endedAt] once stopped; while
/// paused it's [pausedAt] (the clock stands still); otherwise [now]. Never
/// negative: a system clock set back before the start gives zero.
Duration focusedTime({
  required DateTime startedAt,
  DateTime? endedAt,
  required int pausedSeconds,
  DateTime? pausedAt,
  required DateTime now,
}) {
  final end = endedAt ?? pausedAt ?? now;
  final span = end.difference(startedAt) - Duration(seconds: pausedSeconds);
  return span.isNegative ? Duration.zero : span;
}

/// What's left of a Pomodoro or custom block after [focused], down to zero;
/// null for a stopwatch (or a block with no planned length).
Duration? remaining({
  required FocusMode mode,
  required int? plannedMinutes,
  required Duration focused,
}) {
  if (mode == FocusMode.stopwatch || plannedMinutes == null) return null;
  final left = Duration(minutes: plannedMinutes) - focused;
  return left.isNegative ? Duration.zero : left;
}

/// The instant a running Pomodoro or custom block reaches its length: its
/// start plus [pausedSeconds] plus [plannedMinutes], the moment [remaining]
/// reaches zero. Null for a stopwatch (or no planned length), while paused
/// ([pausedAt] set: the end isn't known until it resumes, and each resume
/// moves it later by the paused span), and once stopped ([endedAt] set).
/// May be in the past: the block is done and the session keeps counting.
DateTime? blockEndsAt({
  required FocusMode mode,
  required int? plannedMinutes,
  required DateTime startedAt,
  required int pausedSeconds,
  DateTime? pausedAt,
  DateTime? endedAt,
}) {
  if (mode == FocusMode.stopwatch || plannedMinutes == null) return null;
  if (pausedAt != null || endedAt != null) return null;
  return startedAt.add(
    Duration(minutes: plannedMinutes, seconds: pausedSeconds),
  );
}

/// Whole seconds paused from [pausedAt] to [until] (a resume or a stop);
/// zero when the clock went backwards meanwhile.
int pausedSpanSeconds({required DateTime pausedAt, required DateTime until}) {
  final s = until.difference(pausedAt).inSeconds;
  return s < 0 ? 0 : s;
}

/// When an open session was last known to be running: the moment it was
/// paused, else its last sign of life ([updatedAt], stamped about once a
/// minute while it runs). Never before [startedAt].
DateTime lastActivity({
  required DateTime startedAt,
  required DateTime updatedAt,
  DateTime? pausedAt,
}) {
  final last = pausedAt ?? updatedAt;
  return last.isBefore(startedAt) ? startedAt : last;
}

/// How long a running session may go without a sign of life (the
/// heartbeat comes about once a minute) before the silence counts as a gap
/// (the PC slept, or the app was frozen) rather than focus.
const sleepGapThreshold = Duration(minutes: 3);

/// The silence since [lastAlive] when it's longer than [sleepGapThreshold]
/// at [now]; null otherwise (a clock set back is no gap either). A gap is
/// never counted as focus by itself: the user is asked, as at launch.
Duration? sleepGap({required DateTime lastAlive, required DateTime now}) {
  final silence = now.difference(lastAlive);
  return silence > sleepGapThreshold ? silence : null;
}

/// Whether a session with [focused] time is kept when it stops.
bool isWorthKeeping(Duration focused) => focused >= minimumFocus;

/// [d] as a timer shows it: "04:07", "25:00", "1:02:03" (whole seconds).
String clockFace(Duration d) {
  final total = d.isNegative ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// How long from [now] to the next whole second of the clock: when a ticking
/// clock should next redraw, so every clock on screen turns over together.
/// On a boundary itself, a whole second (the face already shows it). Read
/// from the sub-second part only, which no time zone offset changes.
Duration untilNextSecond(DateTime now) {
  final into = now.millisecond * 1000 + now.microsecond;
  return Duration(microseconds: into == 0 ? 1000000 : 1000000 - into);
}
