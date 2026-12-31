import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../domain/services/spend_high_water.dart';
import '../logger.dart';

/// The file this month's AI spend is kept in, outside the database. It
/// lives beside `bootstrap.json`, in the app's own folder, which never
/// moves: moving the data folder, restoring a backup or recovering a
/// damaged database leaves it where it is. It is not part of backups or
/// exports, so a restore can't bring an old one back.
const spendFileName = 'ai_spend.json';

/// Reads and writes the spend file's text.
abstract interface class SpendFileAccess {
  /// The file's text, or null when there is no file.
  Future<String?> read();

  /// Replaces the file with [text], whole or not at all.
  Future<void> write(String text);
}

/// The spend file on disk, written to a temporary file and renamed, so a
/// crash never leaves half a file.
class SpendFileOnDisk implements SpendFileAccess {
  SpendFileOnDisk(this.file);

  /// [spendFileName] in [folder] (the folder that holds `bootstrap.json`).
  SpendFileOnDisk.inFolder(Directory folder)
    : file = File(p.join(folder.path, spendFileName));

  final File file;

  @override
  Future<String?> read() async =>
      await file.exists() ? file.readAsString() : null;

  @override
  Future<void> write(String text) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(file.path);
  }
}

/// The month's highest settled AI spend, kept in memory for the session
/// and in the spend file across sessions, so it only ever goes up within
/// a month. The usage repository raises it whenever it adds up the month,
/// and uses the higher figure.
///
/// Loaded once before the app starts. A missing, unreadable or damaged
/// file counts as zero and is rewritten from the database at the first
/// count. A write that fails is logged (its status only) and the higher
/// figure still holds for this session; the next change writes again.
class SpendLedger implements SpendHighWater {
  SpendLedger._(this._file, this._months, {required bool rewrite})
    : _dirty = rewrite;

  /// A ledger with no file (tests): the figure lasts for the session.
  SpendLedger.memory() : this._(null, {}, rewrite: false);

  /// Reads [file]; never throws.
  static Future<SpendLedger> load(SpendFileAccess file) async {
    String? text;
    var unreadable = false;
    try {
      text = await file.read();
    } on Object catch (e) {
      log.warn('ai spend file unreadable; counting from the database', e);
      unreadable = true;
    }
    final months = readSpendFile(text);
    // A file that gave nothing usable is written again from the database.
    final rewrite = unreadable || months.isEmpty;
    return SpendLedger._(file, months, rewrite: rewrite);
  }

  final SpendFileAccess? _file;
  Map<String, int> _months;
  bool _dirty;
  Future<void> _writing = Future.value();

  @override
  int raise(String month, int settledMicros) {
    final next = raiseSpend(_months, month, settledMicros);
    if (_dirty || !_same(next, _months)) {
      _months = next;
      _dirty = false;
      _save();
    }
    final kept = highWaterFor(_months, month);
    return settledMicros > kept ? settledMicros : kept;
  }

  /// Waits until every write asked for so far is done (or has failed).
  Future<void> flush() => _writing;

  void _save() {
    final file = _file;
    if (file == null) return;
    _writing = _writing.then((_) async {
      try {
        await file.write(writeSpendFile(_months));
      } on Object catch (e) {
        log.warn(
          'ai spend file not saved; the figure holds for this '
          'session',
          e,
        );
        _dirty = true;
      }
    });
  }

  static bool _same(Map<String, int> a, Map<String, int> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}
