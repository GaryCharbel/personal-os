import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'app/startup/recovery_app.dart';
import 'app/startup/startup_failed_app.dart';
import 'app/startup/startup_tasks.dart';
import 'app/tray_focus.dart';
import 'data/db/app_database.dart';
import 'data/repositories/settings_repository.dart';
import 'features/capture/application/capture.dart';
import 'features/settings/application/licences.dart';
import 'services/ai/spend_ledger.dart';
import 'services/bootstrap_config.dart';
import 'services/desktop/autostart_service.dart';
import 'services/desktop/hotkey_service.dart';
import 'services/desktop/tray_service.dart';
import 'services/desktop/window_service.dart';
import 'services/logger.dart';
import 'services/notification_service.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  registerBundledLicences();
  final appDir = await getApplicationSupportDirectory();
  await log.init(Directory(p.join(appDir.path, 'logs')));
  _installCrashHandlers();
  log.info('starting', {'args': args.length});
  try {
    await _start(args, appDir);
  } on Object catch (e, st) {
    // Anything that stops startup must end on a visible window, never a
    // hidden process (a sign-in launch keeps the window hidden until Dart
    // shows it).
    log.error('startup failed', e, st);
    runApp(StartupFailedApp(error: e));
    await _revealWindow();
  }
}

Future<void> _start(List<String> args, Directory appDir) async {
  final bootstrap = await BootstrapConfig.load(appDir);
  final moveError = await bootstrap.applyPendingMove();
  // Beside bootstrap.json, so it stays put when the data folder moves.
  final spendLedger = await SpendLedger.load(SpendFileOnDisk.inFolder(appDir));

  // Open and sanity-check the database before showing anything. A corrupt or
  // unreadable file leads to the recovery screen instead of a crash.
  final db = AppDatabase(
    AppDatabase.openConnection(directory: bootstrap.databaseDirectory),
  );
  try {
    await db.verifyReadable();
  } on Object catch (e, st) {
    log.error('database failed to open', e, st);
    // Release the file handles so recovery can rename the damaged files
    // (Windows refuses to rename files that are still open).
    try {
      await db.close();
    } on Object catch (closeError) {
      log.warn('closing the failed database', closeError);
    }
    runApp(RecoveryApp(error: e, appDataDir: appDir, bootstrap: bootstrap));
    // The runner leaves the window hidden for --autostart launches; the
    // recovery screen must always be visible.
    await _revealWindow();
    return;
  }

  final settings = await SettingsRepository(db).load();
  final launchedAtLogin = args.contains(AutostartService.startupFlag);
  final startHidden = launchedAtLogin && settings.startMinimized;

  final window = await WindowService.create(appDir);
  await window.initialize(startHidden: startHidden);

  final notifications = LocalNotificationService();
  await notifications.initialize();

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      initialSettingsProvider.overrideWithValue(settings),
      bootstrapConfigProvider.overrideWithValue(bootstrap),
      spendLedgerProvider.overrideWithValue(spendLedger),
      notificationServiceProvider.overrideWithValue(notifications),
      windowServiceProvider.overrideWithValue(window),
      globalHotkeysProvider.overrideWithValue(SystemGlobalHotkeys()),
    ],
  );

  // AI requests a crash left pending (nothing can be running yet, so every
  // pending row, whatever its age) are settled at their reserved worst
  // case, and the month is counted into the spend file, before anything
  // can send a new one. A failure is logged: the guard still counts them.
  try {
    await container
        .read(aiUsageRepositoryProvider)
        .noteMonthSpend(container.read(nowProvider), atStart: true);
  } on Object catch (e, st) {
    log.error('ai spend not counted at start', e, st);
  }

  final tray = TrayService();
  // Keeps the tray menu's focus items in step with the open session.
  final trayFocus = TrayFocusLink(
    container: container,
    tray: tray,
    messenger: () => appMessengerKey.currentState,
  );
  // A focus session still running is left open: the next launch offers
  // it for recovery. (Closing the window to the tray keeps it running.)
  Future<void> quit() async {
    log.info('quitting');
    container.read(reminderSchedulerProvider).stop();
    // Bounded: on Wayland a pending permission prompt could hold it.
    try {
      await container
          .read(globalHotkeysProvider)
          ?.disable()
          .timeout(const Duration(seconds: 2));
    } on Object catch (e) {
      log.warn('releasing the global shortcut on quit', e);
    }
    // Text still typed in quick capture goes to the Inbox, not away.
    await keepUnsavedCapture(container);
    await window.save();
    trayFocus.dispose();
    await tray.dispose();
    // The month's AI spend reaches its file before the app goes.
    try {
      await spendLedger.flush().timeout(const Duration(seconds: 2));
    } on Object catch (e) {
      log.warn('saving the ai spend file on quit', e);
    }
    await db.close();
    await log.flush();
    log.close();
    await window.destroy();
  }

  window
    ..minimizeToTray = (() =>
        tray.isAvailable && container.read(settingsProvider).minimizeToTray)
    ..onQuitRequested = quit;
  await tray.initialize(
    onOpen: window.showAndFocus,
    onQuit: quit,
    onQuickCapture: () => container
        .read(quickCaptureRequestsProvider.notifier)
        .requestFromOutside(),
  );
  // Starting hidden only makes sense with a tray icon to open the app from.
  if (startHidden && !tray.isAvailable) {
    log.warn('no tray icon; showing the window despite start minimised');
    await window.showAndFocus();
  }

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const PersonalOsApp(),
    ),
  );

  if (tray.isAvailable) trayFocus.start();

  // Everything below is non-blocking: the first frame is already on screen.
  unawaited(runStartupTasks(container, moveError: moveError));
}

Future<void> _revealWindow() async {
  try {
    await windowManager.ensureInitialized();
    await windowManager.show();
    await windowManager.focus();
  } on Object catch (e) {
    log.warn('showing the window', e);
  }
}

void _installCrashHandlers() {
  FlutterError.onError = (details) {
    // Type and stack only: the diagnostic text describes widgets, and a
    // Text widget's description is what it shows.
    log.error('flutter error', details.exception, details.stack);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log.error('uncaught error', error, stack);
    return true; // handled: keep the app alive
  };
}
