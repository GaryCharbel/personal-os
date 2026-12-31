import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/features/tasks/application/task_focus.dart';

void main() {
  const m = Duration(minutes: 1);

  test('no focus time: no line at all', () {
    expect(taskFocusLine(focused: Duration.zero, estimateMinutes: 120), isNull);
    expect(taskFocusLine(focused: const Duration(seconds: 59)), isNull);
  });

  test('under the estimate: the figure of the estimate, a part-full meter', () {
    final l = taskFocusLine(focused: m * 70, estimateMinutes: 120)!;
    expect(l.figure, '1h 10m of 2h');
    expect(l.over, isNull);
    expect(l.fraction, closeTo(70 / 120, 1e-9));
    expect(l.sentence, 'Focused 1h 10m of 2h');
  });

  test('exactly the estimate is not over', () {
    final l = taskFocusLine(focused: m * 120, estimateMinutes: 120)!;
    expect(l.over, isNull);
    expect(l.fraction, 1);
  });

  test('over the estimate: says by how much, the meter full', () {
    final l = taskFocusLine(focused: m * 150, estimateMinutes: 120)!;
    expect(l.figure, '2h 30m of 2h');
    expect(l.over, '30m over');
    expect(l.fraction, 1);
    expect(l.sentence, 'Focused 2h 30m of 2h, 30m over');
  });

  test('no estimate (or a zero one): the figure alone, no meter', () {
    for (final e in [null, 0]) {
      final l = taskFocusLine(focused: m * 70, estimateMinutes: e)!;
      expect(l.figure, '1h 10m');
      expect(l.fraction, isNull);
      expect(l.over, isNull);
      expect(l.sentence, 'Focused 1h 10m');
    }
  });

  test('seconds are cut, as in Focus history', () {
    final l = taskFocusLine(focused: m * 25 + const Duration(seconds: 59))!;
    expect(l.figure, '25m');
  });

  test('focusing now is added to the sentence', () {
    final l = taskFocusLine(
      focused: m * 150,
      estimateMinutes: 120,
      focusingNow: true,
    )!;
    expect(l.focusingNow, isTrue);
    expect(l.sentence, 'Focused 2h 30m of 2h, 30m over, focusing now');
  });
}
