import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/domain/models/enums.dart';
import 'package:personal_os/domain/services/focus_totals.dart';
import 'package:personal_os/features/focus/application/focus_history.dart';

import '../helpers/gap_zone.dart';

void main() {
  FocusSlice slice(
    Duration focused, {
    DateTime? at,
    LifeEnvironment env = LifeEnvironment.work,
    (String, String)? task,
    bool taskDeleted = false,
    (String, String)? project,
    bool projectDeleted = false,
  }) => FocusSlice(
    startedAt: at ?? DateTime(2026, 5, 4, 9),
    focused: focused,
    environment: env,
    taskId: task?.$1,
    taskTitle: task?.$2,
    taskDeleted: taskDeleted,
    projectId: project?.$1,
    projectName: project?.$2,
    projectDeleted: projectDeleted,
  );
  const m = Duration(minutes: 1);

  group('focusTotals', () {
    test('nothing adds up to nothing', () {
      final t = focusTotals(const []);
      expect(t.isEmpty, isTrue);
      expect(t.total, Duration.zero);
      expect(t.byTask, isEmpty);
      expect(t.byProject, isEmpty);
      expect(t.byDay, isEmpty);
    });

    test('seconds are summed before any rounding', () {
      const each = Duration(minutes: 1, seconds: 40);
      final t = focusTotals([
        for (var i = 0; i < 3; i++) slice(each, task: ('a', 'Plan')),
      ]);
      expect(t.total, m * 5);
      expect(t.byTask.single.focused, m * 5);
      expect(formatMinutes(t.total.inMinutes), '5m');
    });

    test('Work and Personal split the total', () {
      final t = focusTotals([
        slice(m * 25),
        slice(m * 10, env: LifeEnvironment.personal),
        slice(m * 5),
      ]);
      expect((t.total, t.work, t.personal), (m * 40, m * 30, m * 10));
    });

    test('by task and by project, most first; two tasks of one name stay '
        'apart', () {
      const site = ('p', 'Website relaunch');
      final t = focusTotals([
        slice(m * 10, task: ('a', 'Write'), project: site),
        slice(m * 30, task: ('b', 'Review'), project: site),
        slice(m * 25, task: ('c', 'Write')),
        slice(m * 10, task: ('a', 'Write'), project: site),
      ]);
      expect(
        [for (final s in t.byTask) (s.name, s.focused.inMinutes)],
        [('Review', 30), ('Write', 25), ('Write', 20)],
      );
      expect(
        [for (final s in t.byProject) (s.name, s.kind, s.focused.inMinutes)],
        [
          ('Website relaunch', FocusShareKind.named, 50),
          (null, FocusShareKind.none, 25),
        ],
      );
    });

    test('no task (or one deleted for good) is one row; tasks in the '
        'archive are another', () {
      final t = focusTotals([
        slice(m * 5),
        slice(m * 6),
        slice(m * 2, task: ('a', 'Old'), taskDeleted: true),
        slice(m * 3, task: ('b', 'Older'), taskDeleted: true),
        slice(m * 5, task: ('c', 'Kept')),
      ]);
      expect(
        [for (final s in t.byTask) (s.kind, s.name, s.focused.inMinutes)],
        [
          (FocusShareKind.none, null, 11),
          (FocusShareKind.named, 'Kept', 5),
          (FocusShareKind.deleted, null, 5),
        ],
      );
    });

    test('by the local day a session started, also across a clock change', () {
      // (The clocks go forward on 29 March 2026 in many zones; on a UTC
      // machine this is a plain week.)
      final t = focusTotals([
        for (var d = 23; d <= 29; d++) ...[
          slice(m * d, at: DateTime(2026, 3, d, 12)),
          slice(m, at: DateTime(2026, 3, d, 23, 50)),
        ],
      ]);
      expect(t.byDay, {
        for (var d = 23; d <= 29; d++) DateTime(2026, 3, d): m * (d + 1),
      });
    });
  });

  group('historyRange', () {
    test('a day is its two midnights', () {
      expect(historyRange(FocusHistorySpan.day, DateTime(2026, 5, 4, 15), 1), (
        from: DateTime(2026, 5, 4),
        to: DateTime(2026, 5, 5),
      ));
    });

    test('a week starts on the chosen day', () {
      final monday = DateTime(2026, 5, 4);
      expect(historyRange(FocusHistorySpan.week, monday, DateTime.monday), (
        from: DateTime(2026, 5, 4),
        to: DateTime(2026, 5, 11),
      ));
      expect(historyRange(FocusHistorySpan.week, monday, DateTime.sunday), (
        from: DateTime(2026, 5, 3),
        to: DateTime(2026, 5, 10),
      ));
      expect(historyRange(FocusHistorySpan.week, monday, DateTime.saturday), (
        from: DateTime(2026, 5, 2),
        to: DateTime(2026, 5, 9),
      ));
    });

    test('a week with a clock change keeps seven days, start to start', () {
      // The day this machine's clocks skip midnight, else a common one.
      final change = hostMidnightGap() ?? DateTime(2026, 3, 29);
      for (var start = 1; start <= 7; start++) {
        final r = historyRange(FocusHistorySpan.week, change, start);
        expect(r.from.weekday, start);
        expect(r.from, r.from.startOfDay);
        expect(r.to, r.to.startOfDay);
        expect(
          DateTime.utc(r.to.year, r.to.month, r.to.day)
              .difference(DateTime.utc(r.from.year, r.from.month, r.from.day))
              .inDays,
          7,
        );
        expect(r.from.isAfter(change), isFalse);
        expect(r.to.isAfter(change), isTrue);
      }
    });
  });

  group('historyLabel', () {
    String label(FocusHistorySpan span, DateTime day, {bool dayFirst = true}) =>
        historyLabel(span, historyRange(span, day, 1), dayFirst: dayFirst);

    test('day and week, within and across a month and a year', () {
      const day = FocusHistorySpan.day, week = FocusHistorySpan.week;
      expect(label(day, DateTime(2026, 5, 4)), 'Mon 4 May 2026');
      expect(label(week, DateTime(2026, 5, 4)), '4 – 10 May 2026');
      expect(label(week, DateTime(2026, 4, 30)), '27 Apr – 3 May 2026');
      expect(label(week, DateTime(2026, 12, 31)), '28 Dec – 3 Jan 2027');
    });

    test('month first', () {
      expect(
        label(FocusHistorySpan.day, DateTime(2026, 5, 4), dayFirst: false),
        'Mon, May 4, 2026',
      );
      expect(
        label(FocusHistorySpan.week, DateTime(2026, 5, 4), dayFirst: false),
        'May 4 – May 10, 2026',
      );
    });
  });
}
