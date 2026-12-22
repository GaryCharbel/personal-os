import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/domain/models/enums.dart';
import 'package:personal_os/domain/models/parsed_capture.dart';
import 'package:personal_os/domain/services/capture_parser.dart';
import 'package:personal_os/features/capture/application/capture.dart';
import 'package:personal_os/features/inbox/application/inbox.dart';
import 'package:personal_os/features/inbox/application/inbox_actions.dart';

void main() {
  test('a capture is kept as the kind it was read as', () {
    expect(inboxKindFor(CaptureKind.task), InboxKind.task);
    expect(inboxKindFor(CaptureKind.reminder), InboxKind.reminder);
    expect(inboxKindFor(CaptureKind.event), InboxKind.event);
    expect(inboxKindFor(CaptureKind.note), InboxKind.note);
  });

  test('only a side tag in the text counts as naming a side', () {
    final parser = CaptureParser(defaultEnvironment: LifeEnvironment.work);
    expect(
      taggedSide(parser.parse('Call Sam #personal')),
      LifeEnvironment.personal,
    );
    expect(
      taggedSide(parser.parse('Fix the leak #home')),
      LifeEnvironment.personal,
    );
    expect(taggedSide(parser.parse('Send report #work')), LifeEnvironment.work);
    expect(taggedSide(parser.parse('Call Sam')), isNull, reason: 'default');
    expect(
      taggedSide(parser.parse('Prepare the client meeting agenda')),
      isNull,
      reason: 'guessed from its words',
    );
  });

  group('timeAgo', () {
    final now = DateTime(2026, 3, 18, 15, 30);
    String ago(Duration d) => timeAgo(now.subtract(d), now);

    test('under a minute, or ahead of the clock, is just now', () {
      expect(ago(const Duration(seconds: 59)), 'just now');
      expect(timeAgo(now.add(const Duration(hours: 2)), now), 'just now');
    });

    test('minutes, then hours, in the singular and plural', () {
      expect(ago(const Duration(minutes: 1)), '1 minute ago');
      expect(ago(const Duration(minutes: 59)), '59 minutes ago');
      expect(ago(const Duration(hours: 1)), '1 hour ago');
      expect(ago(const Duration(hours: 3, minutes: 50)), '3 hours ago');
      expect(ago(const Duration(hours: 23, minutes: 59)), '23 hours ago');
    });

    test('past a day, by calendar days', () {
      expect(timeAgo(DateTime(2026, 3, 17, 9), now), 'yesterday');
      // 24h+ but only the day before by the calendar.
      expect(timeAgo(DateTime(2026, 3, 17, 15), now), 'yesterday');
      expect(timeAgo(DateTime(2026, 3, 16, 23), now), '2 days ago');
      expect(timeAgo(DateTime(2026, 3, 12, 9), now), '6 days ago');
    });

    test('weeks, months, years', () {
      expect(timeAgo(DateTime(2026, 3, 11, 9), now), '1 week ago');
      expect(timeAgo(DateTime(2026, 2, 20, 9), now), '3 weeks ago');
      expect(timeAgo(DateTime(2026, 2, 16, 9), now), '1 month ago');
      expect(timeAgo(DateTime(2025, 9, 18, 9), now), '6 months ago');
      expect(timeAgo(DateTime(2025, 3, 18, 9), now), '1 year ago');
      expect(timeAgo(DateTime(2023, 1, 1), now), '3 years ago');
    });

    test('never 12 months: up to 364 days is at most 11 months', () {
      String days(int n) =>
          timeAgo(DateTime(now.year, now.month, now.day - n, 9), now);
      expect(days(329), '10 months ago');
      expect(days(330), '11 months ago');
      expect(days(360), '11 months ago');
      expect(days(364), '11 months ago');
      expect(days(365), '1 year ago');
    });
  });

  test('a toast quotes an item by its first line, shortened', () {
    expect(inboxQuote('  Call the plumber  '), 'Call the plumber');
    expect(inboxQuote('Groceries\nmilk\neggs'), 'Groceries');
    final long = inboxQuote('word ' * 20);
    expect(long.length, lessThanOrEqualTo(40));
    expect(long, endsWith('…'));
  });

  group('long captures', () {
    final parser = CaptureParser(defaultEnvironment: LifeEnvironment.work);

    test('the preview reads at most the first 600 characters', () {
      final text = 'Plan the relaunch tomorrow ${'x' * 4000}';
      final input = captureParseInput(text);
      expect(input.length, capturePreviewMax);
      expect(text.startsWith(input), isTrue);
      expect(captureParseInput('Call mum'), 'Call mum');
      // What it reads is enough to say it's too long for a task.
      expect(tooLongForTask(text, parser.parse(input)), isTrue);
    });

    test('a title over 500 is too long; text up to 600 whose title fits is '
        'not', () {
      final fits = 'Send ${'a' * 480} tomorrow at 3pm';
      expect(fits.length, greaterThan(captureTitleMax));
      expect(
        tooLongForTask(fits, parser.parse(captureParseInput(fits))),
        isFalse,
      );
      final long = 'Send ${'a' * 520}';
      expect(
        tooLongForTask(long, parser.parse(captureParseInput(long))),
        isTrue,
      );
    });
  });
}
