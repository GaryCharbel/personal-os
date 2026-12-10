import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/backup/backup_service.dart';
import '../../services/logger.dart';
import '../providers.dart';

/// Work done after the first frame so startup stays fast.
Future<void> runStartupTasks(
  ProviderContainer container, {
  String? moveError,
}) async {
  if (moveError != null) {
    container
        .read(appStatusProvider.notifier)
        .set(
          AppStatus(
            healthy: false,
            label: 'Database move failed',
            detail: moveError,
          ),
        );
  }

  // Reminders: deliver anything missed while closed, then keep running.
  try {
    final settings = container.read(settingsProvider);
    container.read(reminderSchedulerProvider).enabled =
        settings.notificationsEnabled;
    await container.read(reminderSchedulerProvider).start();
  } on Object catch (e, st) {
    log.error('reminder scheduler failed to start', e, st);
  }

  await runAutoBackupIfDue(container);
}

/// Creates a rotating JSON backup when one is due. Failures are surfaced in
/// the sidebar status instead of interrupting the user.
Future<void> runAutoBackupIfDue(ProviderContainer container) async {
  final settings = container.read(settingsProvider);
  final now = DateTime.now();
  if (!settings.autoBackup ||
      !BackupService.isDue(
        settings.lastBackupAt,
        settings.backupEveryDays,
        now,
      )) {
    return;
  }
  try {
    await log.timed(
      'auto backup',
      () => container
          .read(backupServiceProvider)
          .createBackup(keep: settings.backupsToKeep),
    );
    await container
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(lastBackupAt: now));
  } on Object catch (e, st) {
    log.error('auto backup failed', e, st);
    container
        .read(appStatusProvider.notifier)
        .set(
          AppStatus(
            healthy: false,
            label: 'Backup failed',
            detail:
                'The automatic backup could not be written ($e). Check free disk space, then run "Back up now" in Settings → Data.',
          ),
        );
  }
}
