import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';

/// The time focused on a task so far: its finished focus sessions added up
/// (a running one counts once it stops). Kept only while a details panel
/// shows it.
final taskFocusProvider = StreamProvider.autoDispose.family<Duration, String>(
  (ref, taskId) => ref.watch(focusRepositoryProvider).watchTaskFocus(taskId),
);

/// What the task details show about the time focused on a task, beside its
/// estimate.
class TaskFocusLine {
  const TaskFocusLine({
    required this.figure,
    this.over,
    this.fraction,
    this.focusingNow = false,
  });

  /// The bold figure: "1h 10m of 2h", or "1h 10m" without an estimate.
  final String figure;

  /// By how much it went past the estimate ("30m over"); null when it
  /// didn't.
  final String? over;

  /// How full the meter is, 0 to 1; null without an estimate (no meter).
  final double? fraction;

  /// A session on this task is open now (its time isn't in [figure] yet).
  final bool focusingNow;

  /// All of it as one sentence, for screen readers.
  String get sentence =>
      ['Focused $figure', ?over, if (focusingNow) 'focusing now'].join(', ');
}

/// The line for [focused] time on a task with [estimateMinutes] (none, or
/// zero, means no estimate). Whole minutes, seconds cut, as Focus history
/// shows them. Null when not a minute has been focused: the details show
/// nothing then.
TaskFocusLine? taskFocusLine({
  required Duration focused,
  int? estimateMinutes,
  bool focusingNow = false,
}) {
  final minutes = focused.inMinutes;
  if (minutes <= 0) return null;
  final estimate = estimateMinutes ?? 0;
  if (estimate <= 0) {
    return TaskFocusLine(
      figure: formatMinutes(minutes),
      focusingNow: focusingNow,
    );
  }
  return TaskFocusLine(
    figure: '${formatMinutes(minutes)} of ${formatMinutes(estimate)}',
    over: minutes > estimate
        ? '${formatMinutes(minutes - estimate)} over'
        : null,
    fraction: minutes >= estimate ? 1 : minutes / estimate,
    focusingNow: focusingNow,
  );
}
