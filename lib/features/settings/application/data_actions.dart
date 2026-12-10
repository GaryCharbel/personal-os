import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers.dart';
import '../../../data/backup/backup_service.dart';
import '../../../services/logger.dart';

/// Outcome of a user-triggered action: a message to show, success or not.
class ActionResult {
  const ActionResult.ok(this.message) : ok = true;
  const ActionResult.fail(this.message) : ok = false;
  const ActionResult.cancelled() : ok = false, message = null;

  final bool ok;
  final String? message;
}

/// Data-management use cases behind Settings → Data (kept out of widgets).
class DataActions {
  DataActions(this._ref);
  final Ref _ref;

  BackupService get _backup => _ref.read(backupServiceProvider);

  Future<ActionResult> backupNow() async {
    try {
      final keep = _ref.read(settingsProvider).backupsToKeep;
      final file = await _backup.createBackup(keep: keep);
      await _ref
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(lastBackupAt: DateTime.now()));
      return ActionResult.ok('Backup saved: ${p.basename(file.path)}');
    } on Object catch (e, st) {
      log.error('manual backup failed', e, st);
      return ActionResult.fail(
        'Backup failed: $e. Check free disk space and that the backups folder is writable.',
      );
    }
  }

  Future<ActionResult> exportJson() async {
    try {
      final data = await _backup.exportData();
      final bytes = Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(data)),
      );
      final stamp = DateTime.now().toIso8601String().split('T').first;
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Export Personal OS data',
        fileName: 'personal-os-export-$stamp.json',
        bytes: bytes,
        mimeType: 'application/json',
      );
      if (uri == null) return const ActionResult.cancelled();
      return ActionResult.ok('Exported to ${uri.toFilePath()}');
    } on Object catch (e, st) {
      log.error('export failed', e, st);
      return ActionResult.fail(
        'Export failed: $e. Choose a folder you can write to and try again.',
      );
    }
  }

  /// Picks a JSON export and replaces all data with it. A safety backup of
  /// the current data is written first, so an import can always be undone.
  Future<ActionResult> importJson() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Import a Personal OS export',
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    final path = picked?.path;
    if (path == null) return const ActionResult.cancelled();
    return restoreFrom(File(path));
  }

  Future<ActionResult> restoreFrom(File file) async {
    try {
      final safety = await _backup.createBackup(
        keep: _ref.read(settingsProvider).backupsToKeep + 1,
      );
      final count = await _backup.importFromFile(file.path);
      await _afterDataReplaced();
      return ActionResult.ok(
        'Restored $count items from ${p.basename(file.path)}. Your previous data was saved as ${p.basename(safety.path)}.',
      );
    } on BackupException catch (e) {
      return ActionResult.fail(e.message);
    } on Object catch (e, st) {
      log.error('restore failed', e, st);
      return ActionResult.fail('Restore failed: $e. Nothing was changed.');
    }
  }

  Future<void> _afterDataReplaced() async {
    // Settings came from the backup too: reload them, and re-arm reminders.
    final settings = await _ref.read(settingsRepositoryProvider).load();
    await _ref.read(settingsProvider.notifier).update((_) => settings);
    await _ref.read(reminderRepositoryProvider).resyncAll();
    _ref.read(reminderSchedulerProvider).poke();
  }

  Future<ActionResult> chooseDatabaseFolder() async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Choose where to keep the database',
    );
    if (uri == null) return const ActionResult.cancelled();
    final dir = uri.toFilePath();
    try {
      // Verify we can write there before scheduling the move.
      final probe = File(p.join(dir, '.personal_os_write_test'));
      await probe.writeAsString('ok');
      await probe.delete();
      await _ref.read(bootstrapConfigProvider).requestMove(dir);
      return ActionResult.ok(
        'The database will move to $dir the next time Personal OS starts.',
      );
    } on Object catch (e) {
      return ActionResult.fail(
        'Personal OS cannot write to "$dir" ($e). Choose another folder.',
      );
    }
  }

  Future<List<File>> listBackups() => _backup.listBackups();
}

final dataActionsProvider = Provider(DataActions.new);
