import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../db/app_database.dart';

/// Thrown with a user-facing explanation when an import can't proceed.
class BackupException implements Exception {
  BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// JSON export/import of the whole database plus rotating file backups.
///
/// The export format is table → list of raw rows (SQL column names, dates as
/// UTC epoch seconds), so it round-trips losslessly and stays readable.
class BackupService {
  BackupService(
    this._db, {
    required this.backupDir,
    this.beforeReplace,
    this.afterReplace,
  });

  final AppDatabase _db;
  final Future<Directory> Function() backupDir;

  /// Runs once a backup has passed its checks, just before it replaces the
  /// data, while the current rows are still there (the app records this
  /// month's AI spend outside the database, so the restore can't lower it).
  /// It runs inside the restore's transaction, with [afterReplace], so no
  /// other write (an AI request settling) can land between the two. If it
  /// throws, nothing is restored.
  final Future<void> Function()? beforeReplace;

  /// Runs once a backup has replaced the data, inside the restore's
  /// transaction and before open lists and views re-read it (the app sets
  /// this month's AI spend back to the figure from just before the
  /// restore). Never for a refused import. If it throws, the restore still
  /// goes ahead: the error is the hook's to report.
  final Future<void> Function()? afterReplace;

  static const format = 'personal-os-backup';
  static const backupPrefix = 'personal_os_backup_';

  /// Serialises every table.
  Future<Map<String, Object?>> exportData() async {
    final tables = <String, Object?>{};
    for (final table in _db.allTables) {
      final rows = await _db
          .customSelect('SELECT * FROM "${table.actualTableName}"')
          .get();
      tables[table.actualTableName] = rows.map((r) => r.data).toList();
    }
    return {
      'format': format,
      'schemaVersion': _db.schemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'tables': tables,
    };
  }

  Future<File> exportToFile(String path) async {
    final data = await exportData();
    final file = File(path);
    await file.parent.create(recursive: true);
    // Write to a temp file then rename, so a crash never leaves half a file.
    final tmp = File('$path.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );
    // rename replaces an existing file in one step on every platform, so the
    // old export stays intact until the new one is complete.
    return tmp.rename(path);
  }

  /// Replaces all data with the content of a JSON export. Validates first and
  /// runs inside one transaction: on any error nothing changes.
  Future<int> importData(Map<String, Object?> data) async {
    if (data['format'] != format) {
      throw BackupException(
        'This file is not a Personal OS backup. Choose a .json file created with Export.',
      );
    }
    final version = data['schemaVersion'];
    if (version is! int || version > _db.schemaVersion) {
      throw BackupException(
        'This backup was made by a newer version of Personal OS (schema $version). Update the app, then import again.',
      );
    }
    final tables = data['tables'];
    if (tables is! Map<String, Object?>) {
      throw BackupException(
        'The backup file is damaged (missing tables). Try another backup.',
      );
    }
    final known = {for (final t in _db.allTables) t.actualTableName: t};
    var count = 0;

    await _db.customStatement('PRAGMA foreign_keys = OFF');
    try {
      await _db.transaction(() async {
        await beforeReplace?.call();
        for (final t in _db.allTables) {
          await _db.customStatement('DELETE FROM "${t.actualTableName}"');
        }
        for (final entry in tables.entries) {
          final table = known[entry.key];
          if (table == null) continue; // ignore tables from other versions
          final columns = table.$columns.map((c) => c.name).toSet();
          final rows = entry.value;
          if (rows is! List) continue;
          for (final raw in rows) {
            if (raw is! Map) continue;
            final row = {
              for (final e in raw.entries)
                if (columns.contains(e.key)) e.key as String: e.value,
            };
            if (row.isEmpty) continue;
            final names = row.keys.map((k) => '"$k"').join(', ');
            final marks = List.filled(row.length, '?').join(', ');
            await _db.customInsert(
              'INSERT INTO "${table.actualTableName}" ($names) VALUES ($marks)',
              variables: row.values.map(_variable).toList(),
            );
            count++;
          }
        }
        final violations = await _db
            .customSelect('PRAGMA foreign_key_check')
            .get();
        if (violations.isNotEmpty) {
          throw BackupException(
            'The backup has ${violations.length} broken links between items, so it was not imported. Your current data is unchanged.',
          );
        }
        // Older backups get the same data steps as a database migration.
        if (version < 2) {
          await _db.customStatement(AppDatabase.backfillSeriesStartSql);
        }
        if (version < 3) {
          await _db.customStatement(AppDatabase.backfillArchivedFromSql);
        }
        try {
          await afterReplace?.call();
        } on Object {
          // The data is replaced either way; see [afterReplace].
        }
      });
    } finally {
      await _db.customStatement('PRAGMA foreign_keys = ON');
    }
    // The raw statements above don't tell drift what changed: tell every
    // open list and view to re-read, so nothing keeps showing old rows.
    _db.notifyUpdates({for (final t in _db.allTables) TableUpdate.onTable(t)});
    return count;
  }

  Future<int> importFromFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw BackupException('The file was moved or deleted. Pick it again.');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } on FormatException {
      throw BackupException(
        'The file is not valid JSON. Choose a backup created with Export.',
      );
    }
    if (decoded is! Map<String, Object?>) {
      throw BackupException('This file is not a Personal OS backup.');
    }
    return importData(decoded);
  }

  static Variable<Object> _variable(Object? v) => switch (v) {
    null => const Variable(null),
    final int i => Variable<int>(i),
    final double d => Variable<double>(d),
    final bool b => Variable<bool>(b),
    final String s => Variable<String>(s),
    _ => Variable<String>(jsonEncode(v)),
  };

  // ---------------------------------------------------------- auto backup

  /// Writes a timestamped JSON backup and prunes old ones beyond [keep].
  Future<File> createBackup({int keep = 10, DateTime? now}) async {
    final dir = await backupDir();
    await dir.create(recursive: true);
    final stamp = (now ?? DateTime.now())
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final file = await exportToFile(
      p.join(dir.path, '$backupPrefix$stamp.json'),
    );
    await prune(keep: keep);
    return file;
  }

  Future<List<File>> listBackups() async {
    final dir = await backupDir();
    if (!await dir.exists()) return [];
    final files = await dir
        .list()
        .where(
          (e) =>
              e is File &&
              p.basename(e.path).startsWith(backupPrefix) &&
              e.path.endsWith('.json'),
        )
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path)); // newest first (ISO stamps)
    return files;
  }

  Future<void> prune({required int keep}) async {
    final files = await listBackups();
    for (final f in files.skip(keep < 1 ? 1 : keep)) {
      await f.delete();
    }
  }

  /// True when an automatic backup is due.
  static bool isDue(DateTime? last, int everyDays, DateTime now) =>
      last == null ||
      now.difference(last) >= Duration(days: everyDays < 1 ? 1 : everyDays);
}
