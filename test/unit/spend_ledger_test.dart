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

  /// The highest figure kept per month in [f].
  Map<String, int> stored(_FakeSpendFile f) => {
    for (final e in readSpendFile(f.text).months.entries) e.key: e.value.high,
  };

  /// A file holding [highs] per month, with no carry.
  String fileOf(Map<String, int> highs) => writeSpendFile({
    for (final e in highs.entries) e.key: MonthHighWater(high: e.value),
  });

  test('the figure never goes down within a month, and spend after the '
      'database lost rows counts on top', () async {
    final f = _FakeSpendFile(fileOf({january: 30000000}));
    final ledger = await SpendLedger.load(f);
    // The database holds $1 of the $30: $29 is carried.
    expect(ledger.raise(january, 1000000), 30000000);
    expect(ledger.raise(january, 2000000), 31000000);
    expect(ledger.raise(january, 0), 31000000);
    await ledger.flush();
    expect(stored(f), {january: 31000000});
    expect(
      readSpendFile(f.text).months[january],
      const MonthHighWater(high: 31000000, carry: 31000000),
    );
  });

  test('two restores in different months, then the clock set back and '
      'forth: each month\'s loss counts once, and only its own part is '
      'stored', () async {
    final f = _FakeSpendFile();
    final ledger = await SpendLedger.load(f);
    ledger.raise('2026-12', 20000000);
    ledger.restored('2026-12', figureBefore: 20000000, settledAfter: 8000000);
    ledger.raise(january, 25000000);
    ledger.restored(january, figureBefore: 25000000, settledAfter: 5000000);
    for (var i = 0; i < 3; i++) {
      expect(ledger.raise('2026-12', 13000000), 45000000);
      expect(ledger.raise(january, 5000000), 25000000);
    }
    await ledger.flush();
    final months = readSpendFile(f.text).months;
    expect(months['2026-12']!.carry, 12000000);
    expect(months[january]!.carry, 20000000);
  });

  test('a version-1 file is upgraded: its figure kept, no carry, written '
      'in the new format at the first count', () async {
    final f = _FakeSpendFile(
      jsonEncode({
        'version': 1,
        'months': {january: 45000000},
      }),
    );
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 10000000), 45000000);
    expect(ledger.raise(january, 13000000), 48000000);
    await ledger.flush();
    expect(jsonDecode(f.text!), {
      'version': spendFileVersion,
      'months': {
        january: {'high': 48000000, 'carry': 35000000},
      },
    });
  });

  test('a version-1 file is rewritten even when the figure stays the '
      'same', () async {
    final f = _FakeSpendFile(
      jsonEncode({
        'version': 1,
        'months': {january: 5},
      }),
    );
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 5), 5);
    await ledger.flush();
    expect(readSpendFile(f.text).outdated, isFalse);
  });

  test('after a restore the figure is the one from just before it, and is '
      'written', () async {
    final f = _FakeSpendFile();
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 45000000), 45000000);
    // An older backup ($10) restored, then counted on top of the carry.
    ledger.restored(january, figureBefore: 45000000, settledAfter: 10000000);
    expect(ledger.raise(january, 10000000), 45000000);
    // A stray count saw the newer backup's rows on top of the carry.
    expect(ledger.raise(january, 45000000), 80000000);
    // The restore of the newer backup puts it back to the figure before.
    ledger.restored(january, figureBefore: 45000000, settledAfter: 45000000);
    expect(ledger.raise(january, 45000000), 45000000);
    await ledger.flush();
    expect(
      readSpendFile(f.text).months[january],
      const MonthHighWater(high: 45000000),
    );
  });

  test('a clock two months ahead and back again keeps this month', () async {
    final f = _FakeSpendFile();
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 45000000), 45000000);
    expect(ledger.raise('2027-03', 1000000), 1000000);
    expect(ledger.raise(january, 0), 45000000);
    await ledger.flush();
    expect(stored(f), {january: 45000000, '2027-03': 1000000});
  });

  test('a new month starts from the database alone', () async {
    final f = _FakeSpendFile(fileOf({january: 45000000}));
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(february, 2000000), 2000000);
    await ledger.flush();
    expect(stored(f), {january: 45000000, february: 2000000});
  });

  test('the clock moved back: a later month\'s figure still counts, since '
      'the month it shows includes the later rows', () async {
    final f = _FakeSpendFile(fileOf({january: 3000000, february: 40000000}));
    final ledger = await SpendLedger.load(f);
    expect(ledger.raise(january, 1000000), 40000000);
    await ledger.flush();
    expect(stored(f)[february], 40000000);
  });

  test('the clock moved back after a restore: the later month\'s carry '
      'counts on top of this month\'s rows', () async {
    final ledger = SpendLedger.memory();
    expect(ledger.raise('2026-12', 20000000), 20000000);
    expect(ledger.raise(january, 45000000), 45000000);
    // A 31 December backup restored in January: January's rows are gone.
    ledger.restored(january, figureBefore: 45000000, settledAfter: 0);
    // The clock shows 15 December: December's rows plus January's carry.
    expect(ledger.raise('2026-12', 20000000), 65000000);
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
    final f = _FakeSpendFile(fileOf({january: 9}))..failReads = true;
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
      ..raise(january, 700);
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
        'months': {
          january: {'high': 4200000, 'carry': 0},
        },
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
      expect(readSpendFile(await file.readAsString()).months, {
        january: const MonthHighWater(high: 3),
      });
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
