import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/app/tray_focus.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/services/desktop/tray_service.dart';
import 'package:personal_os/services/notification_service.dart';
import 'package:tray_manager/tray_manager.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';
import '../unit/tray_menu_test.dart' show FakeTrayHost;

/// Keeps each info notification's title and body.
class RecordingNotifications extends NullNotificationService {
  final infos = <(String, String?)>[];

  @override
  Future<void> showInfo({
    required int osId,
    required String title,
    String? body,
    String? payload,
  }) async => infos.add((title, body));
}

/// A repository whose stop always fails, as a locked database would.
class FailingStopRepository extends FocusRepository {
  FailingStopRepository(super.db, {super.clock});

  @override
  Future<FocusStopResult?> stop(String id, {DateTime? at, String? notes}) =>
      Future.error(StateError('database is locked'));
}

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FocusRepository focus;
  late TaskRepository tasks;
  late RecordingNotifications notifications;
  late FakeTrayHost host;
  // The injected clock: the tests move it; real time never matters.
  late DateTime clock;

  setUp(() async {
    db = newTestDatabase();
    clock = DateTime(2026, 5, 4, 9);
    focus = FocusRepository(db, clock: () => clock);
    tasks = TaskRepository(db, ActivityRepository(db));
    notifications = RecordingNotifications();
    host = FakeTrayHost();
    tmp = await Directory.systemTemp.createTemp('pos_tray_focus_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// Pumps the app, with a tray on [host] linked to the focus session.
  Future<TrayService> open(
    WidgetTester tester, {
    AppSettings settings = const AppSettings(),
    bool failingStop = false,
  }) async {
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      settings: settings,
      size: const Size(1100, 700),
      overrides: [
        focusClockProvider.overrideWithValue(() => clock),
        todayProvider.overrideWithValue(DateTime(2026, 5, 4)),
        notificationServiceProvider.overrideWithValue(notifications),
        if (failingStop)
          focusRepositoryProvider.overrideWithValue(
            FailingStopRepository(db, clock: () => clock),
          ),
      ],
    );
    final tray = TrayService(host: host);
    await tester.runAsync(
      () => tray.initialize(onOpen: () {}, onQuit: () async {}),
    );
    final link = TrayFocusLink(
      container: ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ),
      tray: tray,
      messenger: () =>
          tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)),
    )..start();
    addTearDown(link.dispose);
    await settleApp(tester);
    return tray;
  }

  /// Waits (in short real-time steps, bounded) until [done] holds.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 50 && !done(); i++) {
      await settleApp(tester);
    }
    expect(done(), isTrue);
  }

  /// The task "Website relaunch", made before the app is pumped (a write
  /// while its live queries run would need a frame between writes).
  Future<String> makeTask() => tasks.create(
    title: 'Website relaunch',
    environment: LifeEnvironment.work,
  );

  /// Starts a 25-minute Pomodoro on [taskId] (or none).
  Future<String> startOn(String? taskId) {
    return focus.start(
      mode: FocusMode.pomodoro,
      plannedMinutes: 25,
      taskId: taskId,
      env: LifeEnvironment.work,
    );
  }

  void click(TrayService tray, String key) =>
      tray.onTrayMenuItemClick(MenuItem(key: key));

  testWidgets('the menu follows the session: shown, then gone after a stop', (
    tester,
  ) async {
    final task = await makeTask();
    final tray = await open(tester);
    expect(host.menus.last.map((i) => i.key), [
      TrayMenuKeys.open,
      null,
      TrayMenuKeys.quit,
    ]);
    await tester.runAsync(() => startOn(task));
    await until(tester, () => host.menus.last.length > 3);
    expect(
      host.menus.last[2].label,
      'Focusing: Website relaunch · 25 min left',
    );
    expect(host.menus.last[3].key, TrayMenuKeys.pauseFocus);
    expect(host.menus.last[4].key, TrayMenuKeys.stopFocus);

    click(tray, TrayMenuKeys.stopFocus);
    await until(tester, () => host.menus.last.length == 3);
  });

  testWidgets('Stop focus saves it, says so in a notification, and the app '
      'still offers Undo', (tester) async {
    final task = await makeTask();
    final tray = await open(tester);
    await tester.runAsync(() => startOn(task));
    await settleApp(tester);
    clock = clock.add(const Duration(minutes: 24, seconds: 30));

    click(tray, TrayMenuKeys.stopFocus);
    await until(tester, () => notifications.infos.isNotEmpty);

    expect(await tester.runAsync(focus.running), isNull);
    expect(notifications.infos, [
      (
        'Focus session saved',
        'Focus session saved: 24 minutes on Website relaunch.',
      ),
    ]);
    expect(find.textContaining('Focus saved: 24m'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    // Undo in the app brings it back, from the same start.
    await tester.tap(find.text('Undo'));
    await until(tester, () => host.menus.last.length > 3);
    expect(await tester.runAsync(focus.running), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('under a minute: thrown away, and the notification says so', (
    tester,
  ) async {
    final tray = await open(tester);
    await tester.runAsync(() => startOn(null));
    await settleApp(tester);
    clock = clock.add(const Duration(seconds: 40));

    click(tray, TrayMenuKeys.stopFocus);
    await until(tester, () => notifications.infos.isNotEmpty);
    expect(await tester.runAsync(focus.running), isNull);
    expect(notifications.infos, [
      (
        'Focus session not saved',
        'Focus stopped after under a minute, so it was not saved.',
      ),
    ]);
    expect(find.textContaining('Under a minute: not saved.'), findsOneWidget);
  });

  testWidgets('with notifications off, it stops without one', (tester) async {
    final task = await makeTask();
    final tray = await open(
      tester,
      settings: const AppSettings(notificationsEnabled: false),
    );
    await tester.runAsync(() => startOn(task));
    await settleApp(tester);
    clock = clock.add(const Duration(minutes: 5));

    click(tray, TrayMenuKeys.stopFocus);
    await until(tester, () => host.menus.last.length == 3);
    await settleApp(tester);
    expect(await tester.runAsync(focus.running), isNull);
    expect(notifications.infos, isEmpty);
    expect(find.textContaining('Focus saved: 5m'), findsOneWidget);
  });

  testWidgets('a failed stop: the notification says what happened and to '
      'open the app', (tester) async {
    final task = await makeTask();
    final tray = await open(tester, failingStop: true);
    await tester.runAsync(() => startOn(task));
    await settleApp(tester);
    clock = clock.add(const Duration(minutes: 5));

    click(tray, TrayMenuKeys.stopFocus);
    await until(tester, () => notifications.infos.isNotEmpty);
    expect(await tester.runAsync(focus.running), isNotNull);
    final (title, body) = notifications.infos.single;
    expect(title, 'Couldn’t stop focus');
    expect(
      body,
      'The focus session is still running. Open Personal OS and stop it on '
      'the Focus page.',
    );
  });

  testWidgets('Pause and Resume from the tray', (tester) async {
    final tray = await open(tester);
    await tester.runAsync(() => startOn(null));
    await until(tester, () => host.menus.last.length > 3);

    click(tray, TrayMenuKeys.pauseFocus);
    await until(
      tester,
      () => host.menus.last[3].key == TrayMenuKeys.resumeFocus,
    );
    expect((await tester.runAsync(focus.running))!.paused, isTrue);

    click(tray, TrayMenuKeys.resumeFocus);
    await until(
      tester,
      () => host.menus.last[3].key == TrayMenuKeys.pauseFocus,
    );
    expect((await tester.runAsync(focus.running))!.paused, isFalse);
  });
}
