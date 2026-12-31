import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/inbox_repository.dart';
import 'package:personal_os/domain/services/chat_request.dart';
import 'package:personal_os/services/ai/anthropic_client.dart';
import 'package:personal_os/services/log_redaction.dart';
import 'package:personal_os/services/logger.dart';

import '../helpers/fake_ai_http.dart';
import '../helpers/test_db.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos_log_redaction');
    await log.init(dir);
  });

  tearDown(() async {
    log.close();
    await dir.delete(recursive: true);
  });

  Future<String> written() async {
    await log.flush();
    return File(p.join(dir.path, 'personal_os.log')).readAsStringSync();
  }

  /// Saves typed text into [db] with every Inbox write refused, the way a
  /// full disk or a damaged file would refuse it, logs the failure as the
  /// app does, and checks the line: SQLite's error carries the statement's
  /// values, the log must not.
  Future<void> failedSaveIsLoggedWithoutText(AppDatabase db) async {
    await db.customStatement(
      'CREATE TRIGGER refuse_inbox BEFORE INSERT ON inbox_items '
      "BEGIN SELECT RAISE(ABORT, 'refused by test'); END",
    );
    const typed = 'Call Alex Doe about the Website relaunch';

    Object? caught;
    try {
      await InboxRepository(db).add(typed);
    } on Object catch (e, st) {
      caught = e;
      log.error('saving capture failed', e, st);
    }
    expect(caught, isNotNull, reason: 'the save must fail');
    expect(caught.toString(), contains(typed), reason: 'the leak exists');

    final line = await written();
    expect(line, isNot(contains('Alex Doe')));
    expect(line, isNot(contains('Website relaunch')));
    expect(line, contains('saving capture failed'));
    expect(line, contains('SqliteException(1811)'), reason: 'type and code');
    expect(line, contains('refused by test'), reason: "SQLite's own message");
    expect(line, contains('"stack"'));
  }

  test('a failed save logs the error type and code, never what was '
      'typed', () async {
    final db = newTestDatabase();
    addTearDown(db.close);
    await failedSaveIsLoggedWithoutText(db);
  });

  test('so does one from a database on a background isolate, as the app '
      'runs it (the error arrives wrapped)', () async {
    final file = File(p.join(dir.path, 'isolate.sqlite'));
    final db = AppDatabase(NativeDatabase.createInBackground(file));
    addTearDown(db.close);
    await failedSaveIsLoggedWithoutText(db);
    expect(await written(), contains('DriftRemoteException: SqliteException'));
  });

  group('describeError', () {
    const typed = 'Buy "flowers" for Alex Doe\nthen call {"x": 1}';
    SqliteException sqlite() => SqliteException(
      extendedResultCode: 2067,
      message: 'UNIQUE constraint failed: tags.name',
      explanation: 'constraint failed (code 2067)',
      operation: 'executing statement',
      causingStatement: 'INSERT INTO tags (id, name) VALUES (?, ?)',
      parametersToStatement: ['t1', typed],
    );

    test('a SQLite error keeps its code, operation and message, not the '
        'statement or its values', () {
      expect(sqlite().toString(), contains('Alex Doe'), reason: 'the leak');
      expect(
        describeError(sqlite()),
        'SqliteException(2067): while executing statement, UNIQUE constraint '
        'failed: tags.name, constraint failed (code 2067)',
      );
    });

    test('drift wrappers are described by what they wrap', () {
      final rollback = CouldNotRollBackException(
        DriftWrappedException(message: 'hint: $typed', cause: sqlite()),
        StackTrace.current,
        StateError('rollback failed: $typed'),
      );
      final d = describeError(rollback);
      expect(d, startsWith('CouldNotRollBackException: StateError; '));
      expect(d, contains('DriftWrappedException: SqliteException(2067)'));
      expect(d, isNot(contains('Alex')));
      expect(d, isNot(contains('hint')));
    });

    test('a drift validation error keeps the field and rule, not the row', () {
      const meta = VerificationMeta('title');
      final e = InvalidDataException('Sorry, TasksCompanion(title: $typed)', {
        meta: const VerificationResult.failure('Must be at most 500 chars'),
      });
      expect(
        describeError(e),
        'InvalidDataException: title: Must be at most 500 chars',
      );
    });

    test('any other error is its type alone', () {
      expect(describeError(StateError('saving $typed')), 'StateError');
      expect(describeError(Exception(typed)), '_Exception');
      expect(describeError(typed), 'String');
      expect(
        describeError(
          const FileSystemException(
            'Cannot open file',
            'C:/Users/Alex Doe/notes.txt',
            OSError('Access is denied.', 5),
          ),
        ),
        'FileSystemException: Cannot open file (OS error 5: Access is '
        'denied.)',
      );
    });

    test('a file error keeps no path, even one inside its message', () {
      expect(
        describeError(
          const FileSystemException(
            "Cannot copy file to 'C:/Users/Alex Doe/x.pdf'",
            'C:/Users/Alex Doe/Downloads/x.pdf',
            OSError('There is not enough space on the disk.', 112),
          ),
        ),
        'FileSystemException: Cannot copy file to (OS error 112: There is '
        'not enough space on the disk.)',
      );
      // An OS message that names a path keeps only its code.
      expect(
        describeError(
          const FileSystemException(
            'Cannot rename file to "C:\\Users\\Alex Doe\\new.log"',
            'old.log',
            OSError(r'C:\Users\Alex Doe\new.log is locked', 32),
          ),
        ),
        'FileSystemException: Cannot rename file to (OS error 32)',
      );
    });

    test('real copy and rename failures log no path', () async {
      final source = File(p.join(dir.path, 'Alex Doe notes.pdf'))
        ..writeAsStringSync('x');
      final missing = p.join(dir.path, 'no such folder', 'Website relaunch');
      final errors = <Object>[];
      for (final op in [
        () => source.copy('$missing.pdf'),
        () => source.rename('$missing.txt'),
      ]) {
        try {
          await op();
        } on FileSystemException catch (e) {
          errors.add(e);
        }
      }
      expect(errors, hasLength(2));
      for (final e in errors) {
        expect(e.toString(), contains('Website relaunch'), reason: 'leak');
        final d = describeError(e);
        // PathNotFoundException and the like are FileSystemExceptions.
        expect(d, matches(RegExp(r'^\w+Exception: Cannot ')));
        expect(d, contains('(OS error '));
        expect(d, isNot(contains('Website')));
        expect(d, isNot(contains('Alex')));
        expect(d, isNot(contains(dir.path)));
      }
    });

    test('a platform error keeps its code when it is an identifier', () {
      expect(
        describeError(
          PlatformException(code: 'not_found', message: 'Alex Doe'),
        ),
        'PlatformException(not_found)',
      );
      expect(
        describeError(PlatformException(code: 'Alex Doe said no')),
        'PlatformException',
      );
    });

    test('a very long description is capped on one line', () {
      final long = SqliteException(
        extendedResultCode: 1,
        message: 'near "x":\n${'y' * 1000}',
      );
      final d = describeError(long);
      expect(d.length, maxLoggedErrorLength);
      expect(d, isNot(contains('\n')));
    });
  });

  test('a log line holds no free text, quotes or newlines from the call '
      'site, and stays one parseable line', () async {
    const typed = 'Line one "quoted" {"k": "v"}\nLine two for Alex Doe';
    log.error(
      'save failed\nsecond line ${'z' * 400}',
      StateError(typed),
      StackTrace.current,
      {
        'id': '01a29dd3-2217-7d0b-bc75-e1ab4b41fa7a',
        'kind': InboxKind.note,
        'count': 3,
        'details': typed,
      },
    );
    final lines = (await written()).trim().split('\n');
    expect(lines.first, AppLogger.formatMarker);
    lines.removeAt(0);
    expect(lines, hasLength(1));
    final entry = jsonDecode(lines.single) as Map<String, Object?>;
    expect((entry['msg']! as String).length, maxLoggedMessageLength);
    expect(entry['msg'], startsWith('save failed second line'));
    expect(entry['error'], 'StateError');
    expect(entry['id'], '01a29dd3-2217-7d0b-bc75-e1ab4b41fa7a');
    expect(entry['kind'], 'note');
    expect(entry['count'], 3);
    expect(entry['details'], '<text omitted, ${typed.length} chars>');
    expect(lines.single, isNot(contains('Alex')));
    expect(lines.single, isNot(contains('quoted')));
  });

  group('a streamed message to JARVIS', () {
    /// Made up: it looks nothing like a real key.
    const key = 'sample-key-not-real-0001';
    const asked = 'Plan the Website relaunch with Alex Doe';
    const answered = 'Start with the sample homepage';
    const request = ChatRequest(
      model: 'sample-model',
      system: 'Address the user as Alex Doe.',
      turns: [ChatTurn(ChatRole.user, asked)],
      maxTokens: 500,
    );

    Future<void> stream(FakeAiHttp api) =>
        AnthropicClient(api.client).streamMessage(key, request).drain<void>();

    test('logs the status, the model and token counts, never the text or '
        'the key', () async {
      final api = FakeAiHttp();
      final sse = api.stream();
      final done = stream(api);
      await Future<void>.delayed(Duration.zero);
      sse
        ..start(input: 40, cacheRead: 5, cacheWrite: 6)
        ..text(answered)
        ..finish(output: 33);
      await done;
      final text = await written();
      final line = text
          .split('\n')
          .firstWhere((l) => l.contains('"ai message"'));
      final entry = jsonDecode(line) as Map<String, Object?>;
      expect(entry['status'], 200);
      expect(entry['result'], 'end_turn');
      expect(entry['model'], 'sample-model');
      expect(entry['inputTokens'], 40);
      expect(entry['outputTokens'], 33);
      expect(entry['cacheReadTokens'], 5);
      expect(entry['cacheWriteTokens'], 6);
      for (final secret in [key, 'Alex', 'Website relaunch', 'homepage']) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
    });

    test('a failure logs its kind only', () async {
      final api = FakeAiHttp()..error(402, 'billing_error');
      await stream(api);
      final text = await written();
      expect(text, contains('"result":"billing"'));
      expect(text, contains('"status":402'));
      expect(text, isNot(contains('Sample error message')));
      expect(text, isNot(contains(key)));
      expect(text, isNot(contains('Alex')));
    });
  });
}
