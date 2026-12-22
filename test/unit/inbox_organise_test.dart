import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/parsed_capture.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/domain/services/capture_parser.dart';
import 'package:personal_os/features/inbox/application/inbox_organise.dart';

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
    ],
    defaultEnvironment: LifeEnvironment.work,
  );
  ParsedCapture read(String text, OrganiseKind kind, {LifeEnvironment? side}) =>
      organiseParse(parser, text, kind, side: side, now: now);

  group('the text is read as the kind picked', () {
    test('a kind word at the start is swapped for the one picked', () {
      expect(
        organiseInput('note: buy milk', OrganiseKind.task),
        'task: buy milk',
      );
      expect(
        organiseInput('Remind me to call Alex Doe', OrganiseKind.event),
        'event: call Alex Doe',
      );
      expect(
        organiseInput('  Plan the offsite', OrganiseKind.note),
        'note: Plan the offsite',
      );
      expect(
        organiseInput('event: Demo friday', OrganiseKind.reminder),
        'reminder: Demo friday',
      );
    });

    test('every kind reads as itself, whatever the text starts with', () {
      for (final kind in OrganiseKind.values) {
        for (final text in [
          'Plan the offsite',
          'note: Plan the offsite',
          'remind me to plan the offsite',
          'event: plan the offsite',
        ]) {
          expect(read(text, kind).kind, kind.capture, reason: '$kind $text');
        }
      }
    });

    test('as a task: its dates, tags and priority, as quick capture '
        'reads them', () {
      final c = read(
        'Send the Acme quote tomorrow at 3 PM #sales !!',
        OrganiseKind.task,
      );
      expect(c.title, 'Send the Acme quote');
      expect(c.dateTime(now), DateTime(2026, 12, 11, 15));
      expect(c.tags, ['sales']);
      expect(c.priority, isNotNull);
      expect(c.projectId, 'p-acme');
    });

    test('as a note: the first line its title, the rest its text, the '
        'tags taken out', () {
      final d = organiseNoteDraft(
        read(
          'Ideas for the launch #marketing\nA short video',
          OrganiseKind.note,
        ),
      );
      expect(d.title, 'Ideas for the launch');
      expect(d.body, 'A short video');
      expect(d.tags, ['marketing']);
      expect(d.environment, LifeEnvironment.work);
    });

    test('a long item is read whole as a note (nothing cut)', () {
      final long = 'Notes from the call\n${'word ' * 400}end';
      final d = organiseNoteDraft(read(long, OrganiseKind.note));
      expect(d.title, 'Notes from the call');
      expect(d.body, endsWith('end'));
    });
  });

  group('its side', () {
    test('the item’s own side, over a side guessed from its words', () {
      expect(
        read(
          'Send the Acme quote',
          OrganiseKind.task,
          side: LifeEnvironment.personal,
        ).environment,
        LifeEnvironment.personal,
      );
    });

    test('a side tag in the text wins over the item’s side', () {
      expect(
        read(
          'Gym #personal',
          OrganiseKind.task,
          side: LifeEnvironment.work,
        ).environment,
        LifeEnvironment.personal,
      );
    });

    test('an item without a side: what the text says, else the view’s', () {
      expect(
        read('Send the Acme quote', OrganiseKind.note).environment,
        LifeEnvironment.work,
      );
      expect(
        read('Something', OrganiseKind.event).environment,
        LifeEnvironment.work,
      );
    });

    test('a project on the other side is not kept', () {
      final c = read(
        'Send the Acme quote',
        OrganiseKind.note,
        side: LifeEnvironment.personal,
      );
      final sides = {'p-acme': LifeEnvironment.work};
      expect(organiseNoteDraft(c, projectSides: sides).projectId, isNull);
      expect(organiseEventDraft(c, now, projectSides: sides).projectId, isNull);
      final work = read('Send the Acme quote', OrganiseKind.event);
      expect(
        organiseEventDraft(work, now, projectSides: sides).projectId,
        'p-acme',
      );
    });
  });

  group('as a reminder', () {
    test('at the time it names', () {
      final d = organiseReminderDraft(
        read('call Alex Doe tomorrow at 10 AM', OrganiseKind.reminder),
        now,
      );
      expect(d.title, 'Call Alex Doe');
      expect(d.at, DateTime(2026, 12, 11, 10));
      expect(d.recurrence, isNull);
    });

    test('a day without a time: 9:00 that day', () {
      final d = organiseReminderDraft(
        read('renew the passport monday', OrganiseKind.reminder),
        now,
      );
      expect(d.at, DateTime(2026, 12, 14, 9));
    });

    test('no time at all: the next full hour', () {
      final d = organiseReminderDraft(
        read('water the plants', OrganiseKind.reminder),
        now,
      );
      expect(d.title, 'Water the plants');
      expect(d.at, DateTime(2026, 12, 10, 15));
    });

    test('a time that has passed is kept as written (the editor says so)', () {
      final d = organiseReminderDraft(
        read('stand up today at 9 AM', OrganiseKind.reminder),
        now,
      );
      expect(d.at, DateTime(2026, 12, 10, 9));
      expect(d.resolve(now).problem, isNotNull);
    });

    test('a repeat is kept, from its next time', () {
      final d = organiseReminderDraft(
        read('take the bins out every monday at 8 AM', OrganiseKind.reminder),
        now,
      );
      expect(d.recurrence, isA<RecurrenceRule>());
      expect(d.at, DateTime(2026, 12, 14, 8));
    });

    test('a title over the limit is cut to fit', () {
      final d = organiseReminderDraft(
        read('x' * 400, OrganiseKind.reminder),
        now,
      );
      expect(d.title.length, 300);
    });
  });

  group('as an event', () {
    test('at the time it names, for as long as it says', () {
      final d = organiseEventDraft(
        read(
          'Lunch with Alex Doe tomorrow at 1 PM for 90 min',
          OrganiseKind.event,
        ),
        now,
        defaultReminder: 15,
      );
      expect(d.title, 'Lunch with Alex Doe');
      expect(d.allDay, isFalse);
      expect(d.start, DateTime(2026, 12, 11, 13));
      expect(d.end, DateTime(2026, 12, 11, 14, 30));
      expect(d.reminderMinutes, 15);
      expect(d.validate(), isNull);
    });

    test('a time without a length: an hour', () {
      final d = organiseEventDraft(
        read('Demo friday at 4 PM', OrganiseKind.event),
        now,
      );
      expect(d.start, DateTime(2026, 12, 11, 16));
      expect(d.end, DateTime(2026, 12, 11, 17));
    });

    test('a day without a time: all day, without a reminder', () {
      final d = organiseEventDraft(
        read('Team offsite monday', OrganiseKind.event),
        now,
        defaultReminder: 15,
      );
      expect(d.allDay, isTrue);
      expect(d.startDay, DateTime(2026, 12, 14));
      expect(d.endDay, DateTime(2026, 12, 14));
      expect(d.reminderMinutes, isNull);
    });

    test('no day at all: today, from the next whole hour', () {
      final d = organiseEventDraft(
        read('Catch up with Alex Doe', OrganiseKind.event),
        now,
        defaultReminder: 10,
      );
      expect(d.start, DateTime(2026, 12, 10, 15));
      expect(d.end, DateTime(2026, 12, 10, 16));
      expect(d.reminderMinutes, 10);
    });

    test('a repeat is kept', () {
      final d = organiseEventDraft(
        read('Standup every monday at 9 AM', OrganiseKind.event),
        now,
      );
      expect(d.recurrence, isA<RecurrenceRule>());
      expect(d.start, DateTime(2026, 12, 14, 9));
    });
  });

  test('each kind says what it is and what it links to', () {
    expect(OrganiseKind.task.what, 'a task');
    expect(OrganiseKind.event.what, 'an event');
    expect(OrganiseKind.note.entity, EntityType.note);
    expect(OrganiseKind.reminder.entity, EntityType.reminder);
  });

  group('a long item loses nothing', () {
    final long =
        'Call Alex Doe about the venue tomorrow at 10 AM. ${'Bring up the '
                'chairs, the projector and the guest list at the door. ' * 22}'
        'Last line.';

    test('(the test item is 1,500 characters or more)', () {
      expect(long.length, greaterThanOrEqualTo(1500));
    });

    test('as a reminder: the whole text goes in its notes', () {
      final d = organiseReminderDraft(
        read(long, OrganiseKind.reminder),
        now,
        whole: long,
      );
      expect(d.notes, long);
      expect(d.title.length, lessThanOrEqualTo(300));
    });

    test('as an event: the whole text goes in its description', () {
      final d = organiseEventDraft(
        read(long, OrganiseKind.event),
        now,
        whole: long,
      );
      expect(d.description, long);
      expect(d.validate(), isNull);
    });

    test('a title over the limit: the whole text goes in too', () {
      final title = 'x' * 400;
      expect(
        organiseReminderDraft(
          read(title, OrganiseKind.reminder),
          now,
          whole: title,
        ).notes,
        title,
      );
    });

    test('a short item that the title carries adds nothing', () {
      const text = 'Call Alex Doe tomorrow at 10 AM';
      expect(
        organiseReminderDraft(
          read(text, OrganiseKind.reminder),
          now,
          whole: text,
        ).notes,
        '',
      );
      expect(
        organiseEventDraft(
          read(text, OrganiseKind.event),
          now,
          whole: text,
        ).description,
        '',
      );
    });
  });
}
