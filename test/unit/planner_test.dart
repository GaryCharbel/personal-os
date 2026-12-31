import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/my_day/application/suggestions.dart';
import 'package:personal_os/features/planner/application/planner.dart';

import '../helpers/gap_zone.dart';

void main() {
  final today = DateTime(2026, 3, 31);
  const todayKey = '2026-03-31';
  var n = 0;

  Task task(
    String title, {
    TaskStatus status = TaskStatus.todo,
    String? myDayDate = todayKey,
    DateTime? dueAt,
    DateTime? deletedAt,
    int? estimatedMinutes,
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
      dueAt: dueAt,
      hasDueTime: false,
      myDayDate: myDayDate,
      estimatedMinutes: estimatedMinutes,
      deletedAt: deletedAt,
      sortOrder: n.toDouble(),
      createdAt: DateTime(2026, 3, 1, 0, n),
      updatedAt: DateTime(2026, 3, 1),
    );
  }

  List<String> titles(Iterable<Task> list) => [for (final t in list) t.title];

  group('planOffer', () {
    test('today’s open picks, and the suggestions not already picked', () {
      final picked = task('Write the brief', estimatedMinutes: 30);
      final finished = task('Inbox zero', status: TaskStatus.completed);
      final overdue = task(
        'Send the invoice',
        myDayDate: null,
        dueAt: DateTime(2026, 3, 29),
      );
      // The suggestions come from My Day's own rule, not a second list.
      final suggestions = suggestForMyDay([overdue], today);
      final offer = planOffer(
        myDay: [picked, finished],
        suggestions: suggestions,
      );
      expect(titles(offer.picked), ['Write the brief']);
      expect(titles([for (final s in offer.suggestions) s.task]), [
        'Send the invoice',
      ]);
      expect(offer.suggestions.single.reason, SuggestionReason.overdue);
      expect(offer.minutesPlanned, 30);
    });

    test('a task just added is not also offered (streams catching up)', () {
      final t = task('Call the bank', dueAt: DateTime(2026, 3, 31, 9));
      final stale = suggestForMyDay([
        t.copyWith(myDayDate: const Value(null)),
      ], today);
      final offer = planOffer(myDay: [t], suggestions: stale);
      expect(titles(offer.picked), ['Call the bank']);
      expect(offer.suggestions, isEmpty);
    });

    test('no estimates: no planned time', () {
      final offer = planOffer(myDay: [task('A')], suggestions: const []);
      expect(offer.minutesPlanned, isNull);
    });
  });

  group('reviewSplit', () {
    test('done and not done, in the list’s order', () {
      final split = reviewSplit([
        task('Open one'),
        task('Done one', status: TaskStatus.completed),
        task('Waiting one', status: TaskStatus.waiting),
        task('Started', status: TaskStatus.inProgress),
      ]);
      expect(titles(split.done), ['Done one']);
      expect(titles(split.notDone), ['Open one', 'Waiting one', 'Started']);
    });

    test('archived and deleted tasks are left out', () {
      final split = reviewSplit([
        task('Archived', status: TaskStatus.archived),
        task('Deleted', deletedAt: DateTime(2026, 3, 31, 10)),
        task('Kept'),
      ]);
      expect(titles(split.notDone), ['Kept']);
      expect(split.done, isEmpty);
    });
  });

  group('carryOver', () {
    test('the unfinished ones move to tomorrow: the 31st into the 1st', () {
      final c = carryOver([
        task('Unfinished'),
        task('Waiting', status: TaskStatus.waiting),
        task('Done', status: TaskStatus.completed),
      ], today);
      expect(c.day, '2026-04-01');
      expect(titles(c.tasks), ['Unfinished', 'Waiting']);
    });

    test('the last day of the year goes into the next one', () {
      final c = carryOver([
        task('Late', myDayDate: '2026-12-31'),
      ], DateTime(2026, 12, 31));
      expect(c.day, '2027-01-01');
      expect(titles(c.tasks), ['Late']);
    });

    test('completed, deleted, archived or other days’ tasks never carry', () {
      final c = carryOver([
        task('Completed', status: TaskStatus.completed),
        task('Deleted', deletedAt: DateTime(2026, 3, 31, 12)),
        task('Archived', status: TaskStatus.archived),
        task('Yesterday’s', myDayDate: '2026-03-30'),
        task('Not on My Day', myDayDate: null),
      ], today);
      expect(c.tasks, isEmpty);
    });

    test('a time of day in today does not change the result', () {
      final c = carryOver([task('A')], DateTime(2026, 3, 31, 23, 59));
      expect(c.day, '2026-04-01');
      expect(c.tasks, hasLength(1));
    });
  });

  group('canPutBack', () {
    test('only a task that still exists and is open goes back', () {
      expect(canPutBack(task('Open', myDayDate: null)), isTrue);
      expect(canPutBack(task('Waiting', status: TaskStatus.waiting)), isTrue);
      expect(canPutBack(null), isFalse);
      expect(canPutBack(task('Done', status: TaskStatus.completed)), isFalse);
      expect(
        canPutBack(task('Archived', status: TaskStatus.archived)),
        isFalse,
      );
      expect(
        canPutBack(task('Deleted', deletedAt: DateTime(2026, 3, 31, 9))),
        isFalse,
      );
    });
  });

  group('neglectedCutoff', () {
    test('the start of the day thirteen days before, whatever the time', () {
      // Touched on 17 Mar is 14 days before the 31st: neglected. Touched on
      // 18 Mar is 13 days before: not yet.
      expect(neglectedCutoff(DateTime(2026, 3, 31)), DateTime(2026, 3, 18));
      expect(
        neglectedCutoff(DateTime(2026, 3, 31, 23, 59, 59)),
        DateTime(2026, 3, 18),
      );
    });

    test('across a month end and a year end', () {
      expect(neglectedCutoff(DateTime(2026, 3, 5)), DateTime(2026, 2, 20));
      expect(neglectedCutoff(DateTime(2026, 1, 3)), DateTime(2025, 12, 21));
      // A leap year's February.
      expect(neglectedCutoff(DateTime(2028, 3, 10)), DateTime(2028, 2, 26));
    });

    test('across a daylight-saving change: still a start of day', () {
      // Clocks go forward at 02:00 on 29 Mar: the cutoff after the change
      // is midnight, not an hour off.
      final spring = clocksForwardAt(2026, 3, 29, 2);
      expect(
        neglectedCutoff(DateTime.utc(2026, 4, 5, 15), local: spring),
        DateTime.utc(2026, 3, 23),
      );
      expect(
        neglectedCutoff(DateTime.utc(2026, 4, 11, 8), local: spring),
        DateTime.utc(2026, 3, 29),
      );
      // Where midnight itself is skipped, that day starts at 01:00.
      expect(
        neglectedCutoff(DateTime.utc(2026, 4, 11, 8), local: gapAtMidnight),
        DateTime.utc(2026, 3, 29, 1),
      );
    });
  });

  group('notYetDueFrom', () {
    test('the start of the next day, whatever the time', () {
      expect(notYetDueFrom(DateTime(2026, 3, 31)), DateTime(2026, 4, 1));
      expect(
        notYetDueFrom(DateTime(2026, 3, 31, 23, 59, 59)),
        DateTime(2026, 4, 1),
      );
      expect(notYetDueFrom(DateTime(2026, 12, 31)), DateTime(2027, 1, 1));
    });

    test('across a daylight-saving change: still a start of day', () {
      final spring = clocksForwardAt(2026, 3, 29, 2);
      expect(
        notYetDueFrom(DateTime.utc(2026, 3, 28, 15), local: spring),
        DateTime.utc(2026, 3, 29),
      );
      expect(
        notYetDueFrom(DateTime.utc(2026, 3, 28, 15), local: gapAtMidnight),
        DateTime.utc(2026, 3, 29, 1),
      );
    });
  });

  group('neglectedOffer', () {
    PlanOffer offer({List<Task> myDay = const [], List<Task> due = const []}) =>
        planOffer(myDay: myDay, suggestions: suggestForMyDay(due, today));

    test('leaves out what is already picked or suggested; counts the rest', () {
      final picked = task('On the list');
      final overdue = task(
        'Overdue and old',
        myDayDate: null,
        dueAt: DateTime(2026, 3, 2),
      );
      final quiet = task('Quiet one', myDayDate: null);
      final n = neglectedOffer((
        tasks: [picked, overdue, quiet],
        ids: [picked.id, overdue.id, quiet.id, 'a', 'b', 'c', 'd'],
      ), offer(myDay: [picked], due: [overdue]));
      expect(titles(n.tasks), ['Quiet one']);
      // 7 in all, 2 of them shown elsewhere: 5, of which 4 aren't listed.
      expect(n.count, 5);
      expect(n.more, 4);
    });

    test('a picked or suggested task past the cap is not counted', () {
      // Only the first two are listed; the picked and the suggested tasks
      // are among the ones past the cap and must not be counted as "more".
      final a = task('First old one', myDayDate: null);
      final b = task('Second old one', myDayDate: null);
      final picked = task('On the list');
      final overdue = task(
        'Overdue and old',
        myDayDate: null,
        dueAt: DateTime(2026, 3, 2),
      );
      final n = neglectedOffer((
        tasks: [a, b],
        ids: [a.id, b.id, picked.id, overdue.id, 'e'],
      ), offer(myDay: [picked], due: [overdue]));
      expect(titles(n.tasks), ['First old one', 'Second old one']);
      expect(n.count, 3);
      expect(n.more, 1);
    });

    test('nothing neglected', () {
      final n = neglectedOffer((tasks: const [], ids: const []), offer());
      expect(n.tasks, isEmpty);
      expect(n.count, 0);
      expect(n.more, 0);
    });
  });

  group('ratingLabel', () {
    test('every rating has words, not only a number', () {
      for (var r = 1; r <= 5; r++) {
        expect(ratingLabel(r), isNotEmpty);
      }
    });
  });
}
