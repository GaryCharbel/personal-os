import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/models/enums.dart';
import 'package:personal_os/domain/models/parsed_capture.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/domain/services/capture_parser.dart';

void main() {
  // Thursday 10 Dec 2026, 14:00.
  final now = DateTime(2026, 12, 10, 14);
  final parser = CaptureParser(
    projects: const [
      ProjectHint(
        id: 'p-acme',
        name: 'Acme',
        environment: LifeEnvironment.work,
      ),
      ProjectHint(
        id: 'p-house',
        name: 'House move',
        environment: LifeEnvironment.personal,
      ),
    ],
  );
  ParsedCapture p(String s) => parser.parse(s, now: now);

  test('the spec example: "Finish Acme landing page tomorrow at 3 PM"', () {
    final r = p('Finish Acme landing page tomorrow at 3 PM');
    expect(r.title, 'Finish Acme landing page');
    expect(r.kind, CaptureKind.task);
    expect(r.date, DateTime(2026, 12, 11));
    expect(r.minuteOfDay, 15 * 60);
    expect(r.environment, LifeEnvironment.work);
    expect(r.projectId, 'p-acme');
    expect(r.dateTime(now), DateTime(2026, 12, 11, 15));
  });

  test('"Remind me to call the client tomorrow at 10 AM" is a reminder', () {
    final r = p('Remind me to call the client tomorrow at 10 AM');
    expect(r.kind, CaptureKind.reminder);
    expect(r.title, 'Call the client');
    expect(r.dateTime(now), DateTime(2026, 12, 11, 10));
    expect(r.environment, LifeEnvironment.work);
  });

  group('dates', () {
    test('today / tonight', () {
      expect(p('pay rent today').date, DateTime(2026, 12, 10));
      final tonight = p('call mom tonight');
      expect(tonight.dateTime(now), DateTime(2026, 12, 10, 20));
      expect(tonight.environment, LifeEnvironment.personal);
    });

    test('weekday names resolve to the upcoming day, never today', () {
      expect(p('gym monday').date, DateTime(2026, 12, 14));
      expect(p('gym thursday').date, DateTime(2026, 12, 17));
      expect(p('gym this thursday').date, DateTime(2026, 12, 10));
    });

    test('"next friday" when friday is still this week jumps a week', () {
      expect(p('demo friday').date, DateTime(2026, 12, 11));
      expect(p('demo next friday').date, DateTime(2026, 12, 18));
      // Monday is already next week, so "next monday" == "monday".
      expect(p('demo next monday').date, DateTime(2026, 12, 14));
    });

    test('month names, numeric (day-first) and ISO dates', () {
      expect(p('renew passport dec 15').date, DateTime(2026, 12, 15));
      expect(p('renew passport 3 jan').date, DateTime(2027, 1, 3));
      expect(p('renew passport on 20/12').date, DateTime(2026, 12, 20));
      expect(p('renew passport 2027-02-01').date, DateTime(2027, 2, 1));
      expect(p('x 31/02').date, isNull, reason: 'invalid dates are ignored');
    });

    test('month-first parsing is configurable', () {
      final us = CaptureParser(monthFirst: true);
      expect(us.parse('pay 12/20', now: now).date, DateTime(2026, 12, 20));
    });

    test('relative offsets', () {
      final r = p('check build in 2 hours');
      expect(r.dateTime(now), DateTime(2026, 12, 10, 16));
      expect(r.title, 'Check build');
      expect(p('follow up in 3 days').date, DateTime(2026, 12, 13));
      expect(
        p('stretch in 30 min').dateTime(now),
        DateTime(2026, 12, 10, 14, 30),
      );
    });

    test('next week / weekend / end of month', () {
      expect(p('plan sprint next week').date, DateTime(2026, 12, 14));
      expect(p('hike this weekend').date, DateTime(2026, 12, 12));
      expect(p('invoices end of month').date, DateTime(2026, 12, 31));
    });
  });

  group('times', () {
    test('formats', () {
      expect(p('a at 3pm').minuteOfDay, 15 * 60);
      expect(p('a at 3:30 pm').minuteOfDay, 15 * 60 + 30);
      expect(p('a 09:15').minuteOfDay, 9 * 60 + 15);
      expect(p('a at noon').minuteOfDay, 12 * 60);
      expect(p('a 12am').minuteOfDay, 0);
      expect(p('a 12pm').minuteOfDay, 12 * 60);
      expect(p('a at 4').minuteOfDay, 16 * 60, reason: 'bare 1-7 is PM');
      expect(p('a at 9').minuteOfDay, 9 * 60);
    });

    test('a time that already passed today rolls to tomorrow', () {
      expect(p('standup at 9am').date, DateTime(2026, 12, 11));
      expect(p('standup at 6pm').date, DateTime(2026, 12, 10));
    });
  });

  group('priority, tags, environment', () {
    test('priority markers are stripped from the title', () {
      final r = p('fix login bug !! tomorrow');
      expect(r.priority, Priority.high);
      expect(r.title, 'Fix login bug');
      expect(p('server down urgent').priority, Priority.critical);
      expect(p('tidy desk p4').priority, Priority.low);
      expect(p('nothing special').priority, isNull);
    });

    test('tags keep their casing; #work/#personal set the environment', () {
      final r = p('Draft proposal #Sales #personal');
      expect(r.tags, ['Sales']);
      expect(r.environment, LifeEnvironment.personal);
      expect(r.title, 'Draft proposal');
    });

    test('project match beats keyword inference', () {
      final r = p('buy boxes for House move');
      expect(r.projectId, 'p-house');
      expect(r.environment, LifeEnvironment.personal);
    });

    test('no signal falls back to the default environment', () {
      final withDefault = CaptureParser(
        defaultEnvironment: LifeEnvironment.work,
      );
      expect(
        withDefault.parse('something vague', now: now).environment,
        LifeEnvironment.work,
      );
      expect(p('something vague').environment, isNull);
    });
  });

  group('recurrence & duration', () {
    test('every weekday', () {
      final r = p('daily planning every weekday at 8am');
      expect(r.recurrence, RecurrenceRule.weekdaysOnly);
      expect(r.minuteOfDay, 8 * 60);
      expect(r.title, 'Daily planning');
    });

    test('every mon and thu', () {
      final r = p('boxing every mon and thu at 7pm');
      expect(r.recurrence!.frequency, RecurrenceFrequency.weekly);
      expect(r.recurrence!.weekdays, [1, 4]);
      expect(r.date, DateTime(2026, 12, 10));
      expect(r.environment, LifeEnvironment.personal);
    });

    test('every 2 weeks / monthly', () {
      expect(p('water plants every 2 weeks').recurrence!.interval, 2);
      expect(
        p('pay rent monthly').recurrence!.frequency,
        RecurrenceFrequency.monthly,
      );
    });

    test('duration and event detection', () {
      final r = p('Meeting with Northwind team tomorrow at 11 for 1 hour');
      expect(r.kind, CaptureKind.event);
      expect(r.durationMinutes, 60);
      expect(r.minuteOfDay, 11 * 60);
      expect(r.title, 'Meeting with Northwind team');
    });
  });

  test('note prefix keeps text verbatim', () {
    final r = p('note: ideas for tomorrow at 3pm #brainstorm');
    expect(r.kind, CaptureKind.note);
    expect(r.title, 'ideas for tomorrow at 3pm');
    expect(r.date, isNull);
    expect(r.tags, ['brainstorm']);
  });

  test('empty title falls back to the raw text', () {
    expect(p('tomorrow').title, 'tomorrow');
  });

  test('multi-line notes keep their line breaks', () {
    final r = p('note: groceries\n- eggs\n- milk #home-list');
    expect(r.title, 'groceries\n- eggs\n- milk');
    expect(r.tags, ['home-list']);
  });

  group('untitled', () {
    test('only details leaves no title', () {
      for (final text in ['tomorrow', 'tomorrow at 3pm', '!!', '#x']) {
        expect(CaptureParser().parse(text).untitled, isTrue, reason: text);
      }
    });
    test('a project name or a single word is still a title', () {
      final parser = CaptureParser(
        projects: const [
          ProjectHint(id: 'p', name: 'Acme', environment: LifeEnvironment.work),
        ],
      );
      for (final text in ['Finish Acme landing page', 'Acme', 'Groceries']) {
        expect(parser.parse(text).untitled, isFalse, reason: text);
      }
    });
  });
}
