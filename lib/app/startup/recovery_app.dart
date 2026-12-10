import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/glass.dart';
import '../../data/backup/backup_service.dart';
import '../../data/db/app_database.dart';
import '../../services/bootstrap_config.dart';
import '../../services/logger.dart';

/// Shown instead of the app when the database cannot be opened. Nothing is
/// deleted: the damaged file is renamed and kept next to the new one.
class RecoveryApp extends StatelessWidget {
  const RecoveryApp({
    super.key,
    required this.error,
    required this.appDataDir,
    required this.bootstrap,
  });

  final Object error;
  final Directory appDataDir;
  final BootstrapConfig bootstrap;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.build(
      dark: true,
      accent: AppPalette.blue,
      glassIntensity: 0.6,
      blurIntensity: 0.6,
    ),
    home: _RecoveryScreen(
      error: error,
      appDataDir: appDataDir,
      bootstrap: bootstrap,
    ),
  );
}

class _RecoveryScreen extends StatefulWidget {
  const _RecoveryScreen({
    required this.error,
    required this.appDataDir,
    required this.bootstrap,
  });
  final Object error;
  final Directory appDataDir;
  final BootstrapConfig bootstrap;

  @override
  State<_RecoveryScreen> createState() => _RecoveryScreenState();
}

class _RecoveryScreenState extends State<_RecoveryScreen> {
  List<File> _backups = [];
  bool _busy = false;
  String? _result;
  String? _error;

  Directory get _backupDir =>
      Directory(p.join(widget.appDataDir.path, 'backups'));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!await _backupDir.exists()) return;
    final files = await _backupDir
        .list()
        .where(
          (e) =>
              e is File &&
              p.basename(e.path).startsWith(BackupService.backupPrefix),
        )
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    setState(() => _backups = files);
  }

  /// Moves the damaged database aside, then creates a fresh one and
  /// optionally imports [backup] into it.
  Future<void> _recover(File? backup) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    AppDatabase? db;
    try {
      final dbPath = widget.bootstrap.databasePathIn(
        widget.bootstrap.databaseDirectory,
      );
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      for (final suffix in ['', '-wal', '-shm']) {
        final f = File('$dbPath$suffix');
        if (await f.exists()) await f.rename('$dbPath.damaged-$stamp$suffix');
      }
      db = AppDatabase(
        AppDatabase.openConnection(
          directory: widget.bootstrap.databaseDirectory,
        ),
      );
      var restored = 0;
      if (backup != null) {
        restored = await BackupService(
          db,
          backupDir: () async => _backupDir,
        ).importFromFile(backup.path);
      } else {
        await db.verifyReadable();
      }
      setState(
        () => _result = backup == null
            ? 'A new empty database was created. The damaged file was kept as "${p.basename(dbPath)}.damaged-$stamp". Restart Personal OS.'
            : 'Restored $restored items from ${p.basename(backup.path)}. Restart Personal OS to continue.',
      );
    } on Object catch (e, st) {
      log.error('recovery failed', e, st);
      // Keep the choices on screen so another backup can be tried now.
      setState(
        () => _error =
            'Recovery failed: $e. Your files were not deleted. Try another backup, or start with an empty database.',
      );
    } finally {
      // Always release the file, so a second attempt can rename it
      // (Windows refuses to rename open files).
      try {
        await db?.close();
      } on Object catch (e) {
        log.warn('closing the recovery database', e);
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AmbientBackground(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: GlassPanel(
              strong: true,
              padding: const EdgeInsets.all(Insets.xxl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'The database could not be opened',
                    style: context.text.headlineSmall,
                  ),
                  const SizedBox(height: Insets.md),
                  Text(
                    '${widget.error}\n\nNothing has been deleted. Restore your most recent backup, or start with an '
                    'empty database (the damaged file is kept next to it so it can be inspected later).',
                    style: context.text.bodyMedium,
                  ),
                  const SizedBox(height: Insets.xl),
                  if (_result != null) ...[
                    Text(_result!, style: context.text.titleSmall),
                    const SizedBox(height: Insets.lg),
                  ] else if (_busy)
                    const LoadingState()
                  else ...[
                    if (_error != null) ...[
                      Text(
                        _error!,
                        style: context.text.titleSmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: Insets.lg),
                    ],
                    if (_backups.isEmpty)
                      Text(
                        'No backups found in ${_backupDir.path}.',
                        style: context.text.bodySmall,
                      )
                    else
                      ..._backups
                          .take(5)
                          .map(
                            (f) => ListTile(
                              leading: const Icon(Icons.restore_rounded),
                              title: Text(p.basename(f.path)),
                              trailing: FilledButton(
                                onPressed: () => _recover(f),
                                child: const Text('Restore'),
                              ),
                            ),
                          ),
                    const SizedBox(height: Insets.lg),
                    OutlinedButton(
                      onPressed: () => _recover(null),
                      child: const Text('Start with an empty database'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
