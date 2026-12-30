import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/features/overview/application/briefing.dart';
import 'package:personal_os/features/overview/application/overview.dart';

void main() {
  // A fixed afternoon; every case passes its own clock.
  final now = DateTime(2026, 12, 12, 13, 30);
  String time(DateTime d) => '${d.hour}:${d.minute.toString().padLeft(2, '0')}';

  TodayStats stats({int completed = 0, int remaining = 0, int overdue = 0}) => (
    completed: completed,
    remaining: remaining,
    overdue: overdue,
    percent: 0,
  );

  var n = 0;
  EventOccurrence event(
    String title,
    DateTime start,
    DateTime end, {
    bool allDay = false,
  }) {
    n++;
    return EventOccurrence(
      event: Event(
        id: 'e$n',
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
        title: title,
        description: '',
        environment: LifeEnvironment.work,
        location: '',
        startAt: start,
        endAt: end,
        allDay: allDay,
      ),
      start: start,
      end: end,
    );
  }

  Task task(String title, Priority priority) {
    n++;
    return Task(
      id: 't$n',
      title: title,
      description: '',
      notes: '',
      environment: LifeEnvironment.work,
      status: TaskStatus.todo,
      priority: priority,
      hasDueTime: false,
      sortOrder: n.toDouble(),
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );
  }

  DailyBriefing brief({
    DateTime? at,
    String userName = 'Alex',
    TodayStats? today,
    List<EventOccurrence> events = const [],
    ({String title, DateTime at})? nextReminder,
    Task? topTask,
  }) => briefingFor(
    now: at ?? now,
    userName: userName,
    stats: today ?? stats(),
    events: events,
    nextReminder: nextReminder,
    topTask: topTask,
    timeOf: time,
  );

  group('greeting', () {
    test('morning, afternoon, evening and night at their boundaries', () {
      String g(int h, [int m = 0]) =>
          brief(at: DateTime(2026, 12, 12, h, m)).greeting;
      expect(g(4, 59), 'Good night, Alex.');
      expect(g(5), 'Good morning, Alex.');
      expect(g(11, 59), 'Good morning, Alex.');
      expect(g(12), 'Good afternoon, Alex.');
      expect(g(16, 59), 'Good afternoon, Alex.');
      expect(g(17), 'Good evening, Alex.');
      expect(g(21, 59), 'Good evening, Alex.');
      expect(g(22), 'Good night, Alex.');
      // Past midnight by the app clock: still the night.
      expect(g(0, 30), 'Good night, Alex.');
    });

    test('first name only, and no name for the default or a blank one', () {
      expect(greetingWithName(now, '  Alex   Doe '), 'Good afternoon, Alex.');
      expect(greetingWithName(now, 'You'), 'Good afternoon.');
      expect(greetingWithName(now, '   '), 'Good afternoon.');
    });

    test('a long name is kept whole (the screen shortens it)', () {
      const long = 'Maximilianalexanderjonathanchristopher';
      expect(greetingWithName(now, long), 'Good afternoon, $long.');
    });
  });

  group('briefing lines', () {
    test('nothing at all: one sensible line', () {
      expect(brief().lines, [
        'Nothing is due today and your calendar is clear.',
      ]);
    });

    test('one task vs many', () {
      expect(brief(today: stats(remaining: 1)).lines, [
        'You have 1 task left today.',
      ]);
      expect(brief(today: stats(remaining: 4)).lines, [
        'You have 4 tasks left today.',
      ]);
    });

    test('overdue alone and with tasks left', () {
      expect(brief(today: stats(overdue: 1)).lines, [
        'You have 1 overdue task.',
      ]);
      expect(brief(today: stats(overdue: 3)).lines, [
        'You have 3 overdue tasks.',
      ]);
      expect(brief(today: stats(remaining: 2, overdue: 1)).lines, [
        'You have 2 tasks left today and 1 overdue.',
      ]);
    });

    test('everything done today', () {
      expect(brief(today: stats(completed: 3)).lines, [
        'Everything due today is done.',
      ]);
    });

    test('the next event today, one and many', () {
      final standUp = event(
        'Team stand-up',
        DateTime(2026, 12, 12, 15),
        DateTime(2026, 12, 12, 15, 30),
      );
      final review = event(
        'Design review',
        DateTime(2026, 12, 12, 16),
        DateTime(2026, 12, 12, 17),
      );
      expect(brief(events: [standUp]).lines, [
        'Nothing is due today.',
        '1 event left today: “Team stand-up” at 15:00.',
      ]);
      // Given in any order: the soonest is named.
      expect(
        brief(events: [review, standUp]).lines.last,
        '2 events left today, starting with “Team stand-up” at 15:00.',
      );
    });

    test('an event on now says until when; finished ones are left out', () {
      final past = event(
        'Breakfast',
        DateTime(2026, 12, 12, 8),
        DateTime(2026, 12, 12, 9),
      );
      final onNow = event(
        'Workshop',
        DateTime(2026, 12, 12, 13),
        DateTime(2026, 12, 12, 14),
      );
      expect(
        brief(events: [past, onNow]).lines.last,
        'On now: “Workshop”, until 14:00.',
      );
      final later = event(
        'Call',
        DateTime(2026, 12, 12, 18),
        DateTime(2026, 12, 12, 18, 30),
      );
      expect(
        brief(events: [past, later, onNow]).lines.last,
        '2 events left today, starting with “Workshop”, on now until 14:00.',
      );
    });

    test('an event running past midnight leaves out the end time', () {
      final late = event(
        'Night shift',
        DateTime(2026, 12, 12, 13),
        DateTime(2026, 12, 13, 2),
      );
      expect(brief(events: [late]).lines.last, 'On now: “Night shift”.');
    });

    test('all-day events', () {
      final day = DateTime(2026, 12, 12), next = DateTime(2026, 12, 13);
      expect(
        brief(
          events: [event('Conference', day, next, allDay: true)],
        ).lines.last,
        'All day: “Conference”.',
      );
      expect(
        brief(
          events: [
            event('Conference', day, next, allDay: true),
            event('Holiday', day, next, allDay: true),
          ],
        ).lines.last,
        '2 all-day events today.',
      );
    });

    test('the next reminder today, not a later day or a missed one', () {
      expect(
        brief(
          nextReminder: (
            title: 'Call the bank',
            at: DateTime(2026, 12, 12, 16),
          ),
        ).lines,
        ['Nothing is due today.', 'Next reminder: “Call the bank” at 16:00.'],
      );
      expect(
        brief(
          nextReminder: (title: 'Later', at: DateTime(2026, 12, 13, 9)),
        ).lines,
        ['Nothing is due today and your calendar is clear.'],
      );
      expect(
        brief(
          nextReminder: (title: 'Missed', at: DateTime(2026, 12, 12, 9)),
        ).lines,
        ['Nothing is due today and your calendar is clear.'],
      );
    });

    test('the top priority, only when it has one', () {
      expect(
        brief(
          today: stats(remaining: 2),
          topTask: task('Website relaunch', Priority.high),
        ).lines,
        [
          'You have 2 tasks left today.',
          'Your top priority is “Website relaunch”.',
        ],
      );
      expect(
        brief(
          today: stats(remaining: 2),
          topTask: task('Tidy the desk', Priority.none),
        ).lines,
        ['You have 2 tasks left today.'],
      );
    });

    test('a long title is cut at a word; a short one is kept whole', () {
      const long =
          'Antidisestablishmentarianism pneumonoultramicroscopic '
          'silicovolcanoconiosis report for the quarterly planning review';
      final line = brief(
        today: stats(remaining: 1),
        topTask: task(long, Priority.high),
      ).lines.last;
      expect(
        line,
        'Your top priority is “Antidisestablishmentarianism '
        'pneumonoultramicroscopic…”.',
      );
      expect(
        brief(
          today: stats(remaining: 1),
          topTask: task('  Website   relaunch ', Priority.high),
        ).lines.last,
        'Your top priority is “Website relaunch”.',
      );
    });

    test('a title with typographic quotes in it is one title part, whole', () {
      final b = brief(
        today: stats(remaining: 1),
        nextReminder: (
          title: 'Ask about the ”final” “draft',
          at: DateTime(2026, 12, 12, 16),
        ),
        topTask: task('The “big” launch”', Priority.high),
      );
      expect(b.lines.sublist(1), [
        'Next reminder: “Ask about the ”final” “draft” at 16:00.',
        'Your top priority is “The “big” launch””.',
      ]);
      List<String> titles(BriefingLine line) => [
        for (final p in line)
          if (p.title) p.text,
      ];
      expect(titles(b.parts[1]), ['“Ask about the ”final” “draft”']);
      expect(titles(b.parts[2]), ['“The “big” launch””']);
      // Figures and plain words are never title parts.
      expect(titles(b.parts[0]), isEmpty);
    });

    test('everything together, in order', () {
      final b = brief(
        today: stats(remaining: 3, overdue: 1, completed: 2),
        events: [
          event(
            'Team stand-up',
            DateTime(2026, 12, 12, 15),
            DateTime(2026, 12, 12, 15, 30),
          ),
        ],
        nextReminder: (title: 'Call the bank', at: DateTime(2026, 12, 12, 16)),
        topTask: task('Website relaunch', Priority.critical),
      );
      expect(b.lines, [
        'You have 3 tasks left today and 1 overdue.',
        '1 event left today: “Team stand-up” at 15:00.',
        'Next reminder: “Call the bank” at 16:00.',
        'Your top priority is “Website relaunch”.',
      ]);
      expect(b.spoken, startsWith('Good afternoon, Alex. You have 3 tasks'));
    });
  });
}
