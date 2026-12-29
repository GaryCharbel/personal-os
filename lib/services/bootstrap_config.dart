import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/db/app_database.dart' show databaseFileName;
import 'logger.dart';

/// Settings needed *before* the database opens (so they can't live in it):
/// the database folder, and a pending move to a new folder.
class BootstrapConfig {
  BootstrapConfig._(this._file, this.defaultDirectory, this._data);

  final File _file;
  final String defaultDirectory;
  Map<String, Object?> _data;

  static Future<BootstrapConfig> load(Directory appDataDir) async {
    final file = File(p.join(appDataDir.path, 'bootstrap.json'));
    var data = <String, Object?>{};
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, Object?>) data = decoded;
      }
    } on Object catch (e) {
      log.warn('bootstrap.json unreadable, using defaults', e);
    }
    return BootstrapConfig._(file, appDataDir.path, data);
  }

  String get databaseDirectory =>
      (_data['databaseDirectory'] as String?) ?? defaultDirectory;
  String? get pendingDirectory => _data['pendingDatabaseDirectory'] as String?;

  String databasePathIn(String dir) => p.join(dir, '$databaseFileName.sqlite');

  /// Schedules a move; applied by [applyPendingMove] at next launch, when the
  /// database is not open.
  Future<void> requestMove(String newDirectory) async {
    _data = {..._data, 'pendingDatabaseDirectory': newDirectory};
    await _save();
  }

  Future<void> cancelMove() async {
    _data = {..._data}..remove('pendingDatabaseDirectory');
    await _save();
  }

  /// Copies the database (and its WAL/SHM side files) to the pending folder.
  /// The old copy is kept as a safety net. If the target already holds a
  /// database, it is used as-is (never overwritten). Returns an error message
  /// for the user, or null on success / nothing to do.
  Future<String?> applyPendingMove() async {
    final target = pendingDirectory;
    if (target == null) return null;
    try {
      final dir = Directory(target);
      await dir.create(recursive: true);
      final from = databasePathIn(databaseDirectory);
      final to = databasePathIn(target);
      if (!await File(to).exists() && await File(from).exists()) {
        for (final suffix in ['', '-wal', '-shm']) {
          final src = File('$from$suffix');
          if (await src.exists()) await src.copy('$to$suffix');
        }
      }
      _data = {..._data, 'databaseDirectory': target}
        ..remove('pendingDatabaseDirectory');
      await _save();
      log.info('database moved', {'moved': true});
      return null;
    } on Object catch (e, st) {
      log.error('database move failed', e, st);
      await cancelMove();
      return 'Could not move the database to "$target" ($e). It stays in its current folder; pick a folder you can write to and try again.';
    }
  }

  Future<void> _save() async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(_data),
      flush: true,
    );
    await tmp.rename(_file.path);
  }
}
