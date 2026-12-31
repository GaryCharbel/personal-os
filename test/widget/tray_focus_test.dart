import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/app.dart';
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

/// A repository whose stop, pause and resume always fail, as a locked
/// database would.
class FailingStopRepository extends FocusRepository {
  FailingStopRepository(super.db, {super.clock});

  @override
  Future<FocusStopResult?> stop(String id, {DateTime? at, String? notes}) =>
      Future.error(StateError('database is locked'));

  @override
  Future<FocusChange> pause(String id) =>
      Future.error(StateError('database is locked'));

  @override
  Future<FocusChange> resume(String id) =>
      Future.error(StateError('database is locked'));
}

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FocusRepository focus;
  late TaskRepository tasks;
  late RecordingNotifications notifications;
  late FakeTrayHost host;
  late TrayFocusLink link;
  late TrayService trayService;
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
    bool noMessenger = false,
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
    final tray = trayService = TrayService(host: host);
    await tester.runAsync(
      () => tray.initialize(onOpen: () {}, onQuit: () async {}),
    );
    // The app-wide messenger, as main.dart passes it.
    link = TrayFocusLink(
      container: ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ),
      tray: tray,
      messenger: () => noMessenger ? null : appMessengerKey.currentState,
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

  TrayService tray() => trayService;

  /// Stamps the open session alive at [clock], as the app's heartbeat does
  /// each minute: moving the clock on without it looks like a sleep.
  Future<void> alive(WidgetTester tester) async {
    await tester.runAsync(() async {
      final e = await focus.running();
      if (e != null) await focus.heartbeat(e.session.id);
    });
    await settleApp(tester);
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
    await alive(tester);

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
    await alive(tester);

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
    await alive(tester);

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

  testWidgets('a failed Pause or Resume is told by notification', (
    tester,
  ) async {
    await open(tester, failingStop: true);
    await tester.runAsync(() => startOn(null));
    await until(tester, () => host.menus.last.length > 3);

    await tester.runAsync(link.pause);
    await settleApp(tester);
    expect(notifications.infos.single, (
      'Couldn’t pause focus',
      'The focus session is still running. Open Personal OS and pause it '
          'on the Focus page.',
    ));
    expect((await tester.runAsync(focus.running))!.paused, isFalse);

    // Paused for real (straight in the database), then a failed Resume.
    final id = (await tester.runAsync(focus.running))!.session.id;
    await tester.runAsync(
      () => FocusRepository(db, clock: () => clock).pause(id),
    );
    await settleApp(tester);
    notifications.infos.clear();
    await tester.runAsync(link.resume);
    await settleApp(tester);
    expect(notifications.infos.single, (
      'Couldn’t resume focus',
      'The focus session is still paused. Open Personal OS and resume it '
          'on the Focus page.',
    ));
    // The app's error toasts too; gone before the test ends.
    appMessengerKey.currentState!.clearSnackBars();
    await settleApp(tester);
  });

  testWidgets('before the app can show messages, the tray says so and does '
      'nothing', (tester) async {
    await open(tester, noMessenger: true);
    await tester.runAsync(() => startOn(null));
    await until(tester, () => host.menus.last.length > 3);
    clock = clock.add(const Duration(minutes: 5));
    await alive(tester);

    for (final action in [link.stop, link.pause]) {
      notifications.infos.clear();
      await tester.runAsync(action);
      await settleApp(tester);
      expect(notifications.infos.single, (
        'Personal OS is still starting',
        'Try again in a moment.',
      ));
    }
    final e = (await tester.runAsync(focus.running))!;
    expect(e.paused, isFalse);
  });

  testWidgets('the line follows the clock once a minute, and the timer stops '
      'with the session and on dispose', (tester) async {
    await open(tester);
    expect(link.ticking, isFalse, reason: 'no session');
    await tester.runAsync(() => startOn(null));
    await until(tester, () => host.menus.last.length > 3);
    expect(link.ticking, isTrue);
    expect(host.menus.last[2].label, 'Focusing · 25 min left');

    // Nothing about the session changes: only the minute tick updates it.
    clock = clock.add(const Duration(minutes: 3));
    await alive(tester);
    await tester.pump(const Duration(minutes: 1));
    expect(host.menus.last[2].label, 'Focusing · 22 min left');

    click(tray(), TrayMenuKeys.stopFocus);
    await until(tester, () => host.menus.last.length == 3);
    expect(link.ticking, isFalse);

    await tester.runAsync(() => startOn(null));
    await until(tester, () => link.ticking);
    link.dispose();
    expect(link.ticking, isFalse);
  });

  testWidgets('the app-wide messenger is the one toasts use', (tester) async {
    await open(tester);
    expect(
      appMessengerKey.currentState,
      same(
        tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)),
      ),
    );
  });

  group('while the app asks about a session left open', () {
    /// A session left open by a quit: last sign of life at 9:02, the app
    /// opens again at 11:30 and asks about it.
    Future<String> leftOpen() async {
      final id = await startOn(null);
      clock = clock.add(const Duration(minutes: 2));
      await focus.heartbeat(id);
      clock = DateTime(2026, 5, 4, 11, 30);
      return id;
    }

    Future<FocusSession> row(WidgetTester tester) async =>
        (await tester.runAsync(() => db.select(db.focusSessions).getSingle()))!;

    testWidgets('the menu has no actions, and each action changes nothing', (
      tester,
    ) async {
      await leftOpen();
      await open(tester);
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
      expect(host.menus.last, const [
        TrayMenuEntry(TrayMenuKeys.open, 'Open Personal OS'),
        TrayMenuEntry.separator(),
        TrayMenuEntry(
          TrayMenuKeys.focusStatus,
          'Focus session waiting: open Personal OS',
          enabled: false,
        ),
        TrayMenuEntry.separator(),
        TrayMenuEntry(TrayMenuKeys.quit, 'Quit'),
      ]);
      final before = await row(tester);
      final heldAt = (await tester.runAsync(focus.running))!.pausedAt;

      for (final action in [link.stop, link.pause, link.resume]) {
        notifications.infos.clear();
        await tester.runAsync(action);
        await settleApp(tester);
        expect(notifications.infos.single, (
          'Focus session waiting',
          'Open Personal OS to answer the question about your focus session.',
        ));
      }
      expect(await row(tester), before);
      expect((await tester.runAsync(focus.running))!.pausedAt, heldAt);
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
    });

    testWidgets('tray Resume, then End at last activity: saved at 9:02', (
      tester,
    ) async {
      final id = await leftOpen();
      await open(tester);
      click(tray(), TrayMenuKeys.resumeFocus);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('focus-recovery-end')));
      await settleApp(tester);
      final s = await row(tester);
      expect(s.id, id);
      expect(s.endedAt, DateTime(2026, 5, 4, 9, 2));
      expect(s.pausedSeconds, 0);
    });

    testWidgets('tray Resume, then Keep running: the time since counts', (
      tester,
    ) async {
      await leftOpen();
      await open(tester);
      click(tray(), TrayMenuKeys.resumeFocus);
      await settleApp(tester);
      await tester.tap(find.byKey(const Key('focus-recovery-keep')));
      await settleApp(tester);
      final e = (await tester.runAsync(focus.running))!;
      expect(e.paused, isFalse);
      expect(e.session.pausedSeconds, 0);
      expect(e.focusedAt(clock), const Duration(hours: 2, minutes: 30));
    });

    testWidgets('tray Stop, then Discard: the session is discarded, not a '
        'saved one deleted', (tester) async {
      await leftOpen();
      await open(tester);
      click(tray(), TrayMenuKeys.stopFocus);
      await settleApp(tester);
      expect(await tester.runAsync(focus.running), isNotNull);
      await tester.tap(find.byKey(const Key('focus-recovery-discard')));
      await settleApp(tester);
      expect(
        await tester.runAsync(() => db.select(db.focusSessions).get()),
        isEmpty,
      );
      expect(
        find.text('Discarded the unfinished focus session.'),
        findsOneWidget,
      );
    });

    testWidgets('after a sleep the tray first asks the app: nothing is saved '
        'as focus, and the menu says to open the app', (tester) async {
      await open(tester);
      final id = await tester.runAsync(() => startOn(null));
      await until(tester, () => host.menus.last.length > 3);
      // The PC slept 8 hours; no heartbeat has noticed yet.
      clock = clock.add(const Duration(hours: 8));
      final before = await row(tester);

      // Clicked (not run in real time): the check holds the session and
      // re-reads it, which needs frames in between, as in the app.
      for (final key in [
        TrayMenuKeys.stopFocus,
        TrayMenuKeys.pauseFocus,
        TrayMenuKeys.resumeFocus,
      ]) {
        notifications.infos.clear();
        click(tray(), key);
        await until(tester, () => notifications.infos.isNotEmpty);
        expect(notifications.infos.single, (
          'Focus session waiting',
          'Open Personal OS to answer the question about your focus session.',
        ));
      }
      final now = (await row(tester));
      expect(now.id, id);
      expect(now.endedAt, isNull, reason: 'not stopped');
      expect(now.pausedSeconds, before.pausedSeconds);
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
      expect(
        host.menus.last[2].label,
        'Focus session waiting: open Personal OS',
      );
      expect(host.menus.last.map((i) => i.key), [
        TrayMenuKeys.open,
        null,
        TrayMenuKeys.focusStatus,
        null,
        TrayMenuKeys.quit,
      ]);
    });

    testWidgets('once answered, the actions come back', (tester) async {
      await leftOpen();
      await open(tester);
      await tester.tap(find.byKey(const Key('focus-recovery-keep')));
      await until(tester, () => host.menus.last.length > 5);
      expect(host.menus.last[3].key, TrayMenuKeys.pauseFocus);
    });
  });
}
