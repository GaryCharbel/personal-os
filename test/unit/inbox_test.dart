import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/domain/models/parsed_capture.dart';
import 'package:personal_os/domain/services/capture_parser.dart';
import 'package:personal_os/features/capture/application/capture.dart';
import 'package:personal_os/features/inbox/application/inbox.dart';
import 'package:personal_os/features/inbox/application/inbox_actions.dart';
import 'package:personal_os/services/logger.dart';

import '../helpers/test_db.dart';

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
      expect(tooLongToAdd(text, parser.parse(input)), isTrue);
    });

    test('a title over 500 is too long; text up to 600 whose title fits is '
        'not', () {
      final fits = 'Send ${'a' * 480} tomorrow at 3pm';
      expect(fits.length, greaterThan(captureTitleMax));
      expect(
        tooLongToAdd(fits, parser.parse(captureParseInput(fits))),
        isFalse,
      );
      final long = 'Send ${'a' * 520}';
      expect(tooLongToAdd(long, parser.parse(captureParseInput(long))), isTrue);
    });

    test('leading blank lines don\'t cut the end off what is added', () {
      // 4 newlines + "note: " + 592 characters: 602 typed, 598 trimmed.
      final note = '\n\n\n\nnote: ${'a' * 592}';
      expect(note.length, 602);
      final read = parser.parse(captureParseInput(note));
      expect(tooLongToAdd(note, read), isFalse);
      expect(captureNote(read).body, 'a' * 592, reason: 'saved whole');

      final task = '${'\n' * 590}Call Sam tomorrow at 3pm';
      final c = parser.parse(captureParseInput(task));
      expect(tooLongToAdd(task, c), isFalse);
      expect(c.minuteOfDay, 15 * 60, reason: '"at 3pm", not "at 3"');
    });

    test('a note may run past a task title, up to what the preview reads', () {
      final note = 'note: ${'word ' * 110}'.trim();
      expect(note.length, inInclusiveRange(captureTitleMax + 1, 600));
      expect(
        tooLongToAdd(note, parser.parse(captureParseInput(note))),
        isFalse,
      );
      final past = 'note: ${'word ' * 130}'.trim();
      expect(past.length, greaterThan(capturePreviewMax));
      expect(
        tooLongToAdd(past, parser.parse(captureParseInput(past))),
        isTrue,
        reason: 'only its start was read: adding it would cut the end',
      );
    });
  });

  group('quitting with text typed', () {
    late AppDatabase db;
    late ProviderContainer container;

    void start(List<Override> overrides) {
      db = newTestDatabase();
      container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db), ...overrides],
      );
    }

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<List<InboxItem>> kept() => InboxRepository(db).watchOpen().first;

    test('two overlapping quits keep it once', () async {
      start([]);
      container.read(unsavedCaptureProvider.notifier).set('Half a thought');
      final both = await Future.wait([
        keepUnsavedCapture(container),
        keepUnsavedCapture(container),
      ]);
      expect(both.where((k) => k), hasLength(1));
      expect((await kept()).map((i) => i.content), ['Half a thought']);
      expect(container.read(unsavedCaptureProvider), isNull);
    });

    test('text over the Inbox limit is kept shortened, with a note, never '
        'dropped', () async {
      start([]);
      final long = 'word ' * 1000; // 5000
      container.read(unsavedCaptureProvider.notifier).set(long);
      expect(await keepUnsavedCapture(container), isTrue);
      final item = (await kept()).single;
      expect(
        InboxRepository.lengthOf(item.content),
        lessThanOrEqualTo(InboxRepository.maxLength),
      );
      expect(item.content, startsWith('word word'));
      expect(item.content, endsWith(shortenedNote));
    });

    test('shortening never splits an emoji', () {
      final text = 'a${'👍' * 2100}';
      final kept = textForInbox(text);
      expect(InboxRepository.lengthOf(kept), lessThanOrEqualTo(4000));
      final body = kept.substring(0, kept.length - shortenedNote.length);
      expect(body.runes.every((r) => r == 0x61 || r == 0x1F44D), isTrue);
      expect(textForInbox('short'), 'short');
    });

    test('a failed save puts the text back, and the log line holds only '
        'the error type, never the text', () async {
      final dir = await Directory.systemTemp.createTemp('pos_quit_log');
      addTearDown(() async {
        log.close();
        await dir.delete(recursive: true);
      });
      await log.init(dir);
      start([inboxRepositoryProvider.overrideWithValue(_LeakyInbox())]);
      const secret = 'Private words typed at quit';
      container.read(unsavedCaptureProvider.notifier).set(secret);
      expect(await keepUnsavedCapture(container), isFalse);
      expect(container.read(unsavedCaptureProvider), secret);
      await log.flush();
      final written = File(
        p.join(dir.path, 'personal_os.log'),
      ).readAsStringSync();
      expect(written, contains('keeping unsaved capture text on quit failed'));
      expect(written, contains('StateError'));
      expect(written, isNot(contains('Private words')));
    });
  });
}

/// Fails the way a database error does: its message repeats the values.
class _LeakyInbox implements InboxRepository {
  @override
  Future<String> add(
    String content, {
    InboxKind kind = InboxKind.task,
    LifeEnvironment? env,
  }) async => throw StateError('insert failed with parameters [$content]');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
