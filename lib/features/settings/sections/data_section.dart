import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../application/data_actions.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';

class DataSection extends ConsumerStatefulWidget {
  const DataSection({super.key});

  @override
  ConsumerState<DataSection> createState() => _DataSectionState();
}

class _DataSectionState extends ConsumerState<DataSection> {
  late Future<List<File>> _backups = ref
      .read(dataActionsProvider)
      .listBackups();
  bool _busy = false;

  void _refresh() =>
      setState(() => _backups = ref.read(dataActionsProvider).listBackups());

  Future<void> _run(Future<ActionResult> Function() action) async {
    setState(() => _busy = true);
    final result = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    _refresh();
    final message = result.message;
    if (message == null) return;
    result.ok ? Toast.success(context, message) : Toast.error(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    final actions = ref.read(dataActionsProvider);
    final bootstrap = ref.watch(bootstrapConfigProvider);
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);

    return Column(
      children: [
        SettingsGroup(
          title: 'Database',
          info:
              'A single SQLite file. Moving it copies the file at the next start and keeps the old copy.',
          children: [
            SettingRow(
              label: 'Location',
              control: SelectableText(
                bootstrap.databasePathIn(bootstrap.databaseDirectory),
                style: context.text.bodySmall,
                maxLines: 2,
              ),
            ),
            if (bootstrap.pendingDirectory != null)
              SettingRow(
                label: 'Pending move',
                help: 'Applied the next time Personal OS starts.',
                control: TextButton(
                  onPressed: () async {
                    await bootstrap.cancelMove();
                    setState(() {});
                  },
                  child: Text('Cancel move to ${bootstrap.pendingDirectory}'),
                ),
              ),
            SettingRow(
              label: 'Change location',
              control: OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _run(actions.chooseDatabaseFolder),
                child: const Text('Choose folder…'),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Backups',
          children: [
            SettingSwitch(
              label: 'Automatic backups',
              value: s.autoBackup,
              onChanged: (v) => ctrl.update((x) => x.copyWith(autoBackup: v)),
            ),
            SettingChoice<int>(
              label: 'Frequency',
              value: s.backupEveryDays,
              options: const {1: 'Daily', 3: 'Every 3 days', 7: 'Weekly'},
              onChanged: (v) =>
                  ctrl.update((x) => x.copyWith(backupEveryDays: v)),
            ),
            SettingChoice<int>(
              label: 'Keep',
              help: 'Older backups are deleted automatically.',
              value: s.backupsToKeep,
              options: const {5: '5', 10: '10', 30: '30'},
              onChanged: (v) =>
                  ctrl.update((x) => x.copyWith(backupsToKeep: v)),
            ),
            SettingRow(
              label: s.lastBackupAt == null
                  ? 'No backup yet'
                  : 'Last backup ${formats.relativeDay(s.lastBackupAt!, now: today)} ${formats.time(s.lastBackupAt!)}',
              control: FilledButton.icon(
                onPressed: _busy ? null : () => _run(actions.backupNow),
                icon: const Icon(Icons.backup_rounded, size: 18),
                label: const Text('Back up now'),
              ),
            ),
            const SizedBox(height: Insets.sm),
            FutureBuilder<List<File>>(
              future: _backups,
              builder: (context, snap) {
                if (snap.hasError) {
                  return EmptyState(
                    compact: true,
                    icon: Icons.folder_off_rounded,
                    title: 'Could not read the backups folder',
                    message:
                        '${snap.error}. Check that the data folder still exists and that you can write to it, then try again.',
                    action: OutlinedButton(
                      onPressed: _refresh,
                      child: const Text('Try again'),
                    ),
                  );
                }
                if (!snap.hasData) {
                  return const SizedBox(height: 40, child: LoadingState());
                }
                final files = snap.data!;
                if (files.isEmpty) {
                  return const EmptyState(
                    compact: true,
                    icon: Icons.inventory_2_rounded,
                    title: 'No backups yet',
                    message: 'Use “Back up now”, or keep automatic backups on.',
                  );
                }
                return Column(
                  children: [
                    for (final f in files)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.description_rounded,
                          size: 18,
                        ),
                        title: Text(
                          p.basename(f.path),
                          style: context.text.bodySmall,
                        ),
                        trailing: TextButton(
                          onPressed: _busy
                              ? null
                              : () async {
                                  final ok = await confirmAction(
                                    context,
                                    title: 'Restore this backup?',
                                    message:
                                        'All current data is replaced by ${p.basename(f.path)}. A backup of your current data is saved first, so you can undo this.',
                                    confirmLabel: 'Restore',
                                    destructive: false,
                                  );
                                  if (ok) {
                                    await _run(() => actions.restoreFrom(f));
                                  }
                                },
                          child: const Text('Restore'),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
        SettingsGroup(
          title: 'Export & import',
          info:
              'JSON contains all your data: tasks, projects, events, reminders, notes, habits and settings. Attached files themselves are not included (only links to them), and API keys are never exported.',
          children: [
            SettingRow(
              label: 'Export all data',
              control: OutlinedButton.icon(
                onPressed: _busy ? null : () => _run(actions.exportJson),
                icon: const Icon(Icons.upload_file_rounded, size: 18),
                label: const Text('Export JSON…'),
              ),
            ),
            SettingRow(
              label: 'Import',
              help:
                  'Replaces all current data. Your current data is backed up first.',
              control: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final ok = await confirmAction(
                          context,
                          title: 'Replace all data?',
                          message:
                              'Importing replaces everything currently in Personal OS. A backup is saved first.',
                          confirmLabel: 'Choose file',
                          destructive: false,
                        );
                        if (ok) await _run(actions.importJson);
                      },
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Import JSON…'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
