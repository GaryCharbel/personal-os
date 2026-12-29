import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/services/logger.dart';

void main() {
  test('rotates past 2 MB while running without losing lines', () async {
    final dir = await Directory.systemTemp.createTemp('pos_logger');
    addTearDown(() async {
      log.close();
      await dir.delete(recursive: true);
    });
    await log.init(dir);

    // ~3 MB of log lines: crosses the 2 MB limit once. (Values are
    // identifier-sized: longer text is replaced by its length.)
    const lines = 13000;
    final payload = 'x' * 60;
    for (var i = 0; i < lines; i++) {
      log.info('line', {'n': i, 'a': payload, 'b': payload, 'c': payload});
    }
    await log.flush();

    final current = File(p.join(dir.path, 'personal_os.log'));
    final rotated = File(p.join(dir.path, 'personal_os.1.log'));
    expect(rotated.existsSync(), isTrue, reason: 'rotated while running');
    expect(current.lengthSync(), lessThan(2 * 1024 * 1024));

    final written = [
      ...rotated.readAsLinesSync(),
      ...current.readAsLinesSync(),
    ].where((l) => l.contains('"msg":"line"')).length;
    expect(written, lines, reason: 'no line dropped across the rotation');
    for (final f in [current, rotated]) {
      expect(
        f.readAsLinesSync().first,
        AppLogger.formatMarker,
        reason:
            'a file begun after rotation is marked too, so the next '
            'start keeps it',
      );
    }
  });

  test('an old log that could not be cleared at start is deleted, not '
      'kept, when it rotates', () async {
    final dir = await Directory.systemTemp.createTemp('pos_logger_rotate_old');
    addTearDown(() async {
      log.close();
      await dir.delete(recursive: true);
    });
    final current = File(p.join(dir.path, 'personal_os.log'))
      ..writeAsStringSync('{"msg":"old","error":"parameters: Alex Doe"}\n');
    // The older file can't be deleted at start, so the clear is skipped...
    final rotated = File(p.join(dir.path, 'personal_os.1.log'));
    Directory(rotated.path).createSync();
    await log.init(dir);
    // ...then it is released while the app runs, and the log rotates.
    Directory(rotated.path).deleteSync();
    final payload = 'x' * 60;
    for (var i = 0; i < 13000; i++) {
      log.info('line', {'n': i, 'a': payload, 'b': payload, 'c': payload});
    }
    await log.flush();

    for (final f in [current, rotated]) {
      if (!f.existsSync()) continue;
      expect(f.readAsStringSync(), isNot(contains('Alex Doe')));
      expect(f.readAsLinesSync().first, AppLogger.formatMarker);
    }
  });

  group('logs from before the current format', () {
    late Directory dir;
    late File current;
    late File rotated;
    const typed = 'Call Alex Doe about the Website relaunch';
    const oldLine =
        '{"level":"error","msg":"saving capture failed","error":"... '
        'parameters: $typed"}';

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('pos_logger_format');
      current = File(p.join(dir.path, 'personal_os.log'));
      rotated = File(p.join(dir.path, 'personal_os.1.log'));
    });

    tearDown(() async {
      log.close();
      await dir.delete(recursive: true);
    });

    String all() => [
      for (final f in [current, rotated])
        if (f.existsSync()) f.readAsStringSync(),
    ].join();

    test('are cleared once, on the first start that writes the new '
        'format; nothing else in the folder is touched', () async {
      current.writeAsStringSync('$oldLine\n');
      rotated.writeAsStringSync('$oldLine\n');
      final other = File(p.join(dir.path, 'bootstrap.json'))
        ..writeAsStringSync('{}');

      await log.init(dir);
      log.info('after');
      await log.flush();

      expect(all(), isNot(contains('Alex Doe')));
      expect(rotated.existsSync(), isFalse);
      expect(current.readAsLinesSync().first, AppLogger.formatMarker);
      expect(current.readAsStringSync(), contains('"msg":"after"'));
      expect(other.existsSync(), isTrue);
    });

    test(
      'a log already in the current format is kept and appended to',
      () async {
        current.writeAsStringSync(
          '${AppLogger.formatMarker}\n{"msg":"from last start"}\n',
        );
        rotated.writeAsStringSync(
          '${AppLogger.formatMarker}\n{"msg":"older"}\n',
        );

        await log.init(dir);
        log.info('this start');
        await log.flush();

        final lines = current.readAsLinesSync();
        expect(lines.where((l) => l == AppLogger.formatMarker), hasLength(1));
        expect(lines[1], '{"msg":"from last start"}');
        expect(lines.last, contains('"msg":"this start"'));
        expect(rotated.readAsStringSync(), contains('older'));
      },
    );

    test("a file that can't be deleted doesn't stop the start, and the "
        'clear is tried again next start', () async {
      current.writeAsStringSync('$oldLine\n');
      // A folder where the old file was: deleting it as a file fails.
      Directory(rotated.path).createSync();
      File(p.join(rotated.path, 'kept.txt')).writeAsStringSync('x');

      await log.init(dir);
      log.info('still logging');
      await log.flush();
      expect(current.readAsStringSync(), contains('"msg":"still logging"'));
      expect(Directory(rotated.path).existsSync(), isTrue);

      log.close();
      Directory(rotated.path).deleteSync(recursive: true);
      await log.init(dir);
      await log.flush();
      expect(all(), isNot(contains('Alex Doe')), reason: 'cleared on retry');
      expect(current.readAsLinesSync().first, AppLogger.formatMarker);
    });
  });
}
