import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/domain/services/spend_high_water.dart';
import 'package:personal_os/services/ai/spend_ledger.dart';

/// The spend file in memory, failing its reads or writes on request.
class _FakeSpendFile implements SpendFileAccess {
  _FakeSpendFile([this.text]);

  String? text;
  bool failReads = false;
  bool failWrites = false;
  int writes = 0;

  @override
  Future<String?> read() async {
    if (failReads) throw const FileSystemException('locked (made up)');
    return text;
  }

  @override
  Future<void> write(String contents) async {
    writes++;
    if (failWrites) throw const FileSystemException('disk full (made up)');
    text = contents;
  }
}

void main() {
  const january = '2027-01';
  const february = '2027-02';

  Map<String, int> stored(_FakeSpendFile f) => readSpendFile(f.text);

  test('the figure in force is the higher of the database and the file, and '
      'never goes down within a month', () async {
    final f = _FakeSpendFile(writeSpendFile({january: 30000000}));
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 1000000), 30000000);
    expect(ledger.raise(january, 31000000), 31000000);
    expect(ledger.raise(january, 0), 31000000);
    await ledger.flush();
    expect(stored(f), {january: 31000000});
  });

  test('a new month starts from the database alone', () async {
    final f = _FakeSpendFile(writeSpendFile({january: 45000000}));
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(february, 2000000), 2000000);
    await ledger.flush();
    expect(stored(f), {january: 45000000, february: 2000000});
  });

  test('the clock moved back: the month it shows applies, a later one is '
      'kept but not used', () async {
    final f = _FakeSpendFile(
      writeSpendFile({january: 3000000, february: 40000000}),
    );
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 1000000), 3000000);
    await ledger.flush();
    expect(stored(f)[february], 40000000);
  });

  test('a missing file is zero and written from the database', () async {
    final f = _FakeSpendFile();
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 0), 0);
    await ledger.flush();
    expect(stored(f), {january: 0});
  });

  test('a damaged file is zero and rewritten from the database', () async {
    final f = _FakeSpendFile('{"version": 1, "months": ');
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 1200000), 1200000);
    await ledger.flush();
    expect(stored(f), {january: 1200000});
  });

  test('an unreadable file is zero, never an error', () async {
    final f = _FakeSpendFile(writeSpendFile({january: 9}))..failReads = true;
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 500), 500);
    await ledger.flush();
    expect(f.writes, 1);
  });

  test('nothing is written while the figure stays the same', () async {
    final f = _FakeSpendFile();
    final ledger = await SpendLedger.load(f);
    ledger.raise(january, 700);
    await ledger.flush();
    ledger
      ..raise(january, 700)
      ..raise(january, 600);
    await ledger.flush();
    expect(f.writes, 1);
  });

  test('a failed write never reaches the caller; the higher figure holds '
      'for the session and the next change writes again', () async {
    final f = _FakeSpendFile()..failWrites = true;
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 20000000), 20000000);
    await ledger.flush();
    expect(f.text, isNull);
    // The database lost the rows; the session still knows.
    expect(ledger.raise(january, 0), 20000000);
    await ledger.flush();
    f.failWrites = false;
    expect(ledger.raise(january, 0), 20000000);
    await ledger.flush();
    expect(stored(f), {january: 20000000});
  });

  test('in memory only (tests), it still keeps the higher figure', () {
    final ledger = SpendLedger.memory();
    expect(ledger.raise(january, 5), 5);
    expect(ledger.raise(january, 1), 5);
  });

  group('on disk', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('pos_spend_ledger_test');
    });
    tearDown(() => tmp.delete(recursive: true));

    test('writes ai_spend.json in the folder, whole, and reads it back in the '
        'next session', () async {
      final ledger = await SpendLedger.load(SpendFileOnDisk.inFolder(tmp));
      ledger.raise(january, 4200000);
      await ledger.flush();
      final file = File(p.join(tmp.path, spendFileName));
      expect(jsonDecode(await file.readAsString()), {
        'version': spendFileVersion,
        'months': {january: 4200000},
      });
      expect(File('${file.path}.tmp').existsSync(), isFalse);

      final next = await SpendLedger.load(SpendFileOnDisk.inFolder(tmp));
      expect(next.raise(january, 0), 4200000);
    });

    test('a damaged file on disk is replaced, not a crash', () async {
      final file = File(p.join(tmp.path, spendFileName));
      await file.writeAsString('\u0000garbage');
      final ledger = await SpendLedger.load(SpendFileOnDisk.inFolder(tmp));
      expect(ledger.raise(january, 3), 3);
      await ledger.flush();
      expect(readSpendFile(await file.readAsString()), {january: 3});
    });

    test('a folder it cannot write to leaves the figure in memory', () async {
      // A file where the folder should be: every write fails.
      final blocker = File(p.join(tmp.path, 'blocked'));
      await blocker.writeAsString('');
      final ledger = await SpendLedger.load(
        SpendFileOnDisk(File(p.join(blocker.path, spendFileName))),
      );
      expect(ledger.raise(january, 900), 900);
      await ledger.flush();
      expect(ledger.raise(january, 0), 900);
    });
  });
}
