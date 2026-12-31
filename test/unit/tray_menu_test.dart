import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/app/tray_focus.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/services/desktop/tray_service.dart';
import 'package:tray_manager/tray_manager.dart';

/// Records what the service asks of the tray, instead of the plugin.
class FakeTrayHost implements TrayHost {
  final menus = <List<TrayMenuEntry>>[];
  final toolTips = <String>[];
  int popUps = 0;

  /// When set, the menu stays open until this completes.
  Completer<void>? holdOpen;

  @override
  Future<void> setIcon(String path) async {}
  @override
  Future<void> setToolTip(String text) async => toolTips.add(text);
  @override
  Future<void> setMenu(List<TrayMenuEntry> items) async => menus.add(items);
  @override
  Future<void> popUpMenu() async {
    popUps++;
    await holdOpen?.future;
  }

  @override
  void addListener(TrayListener listener) {}
  @override
  void removeListener(TrayListener listener) {}
  @override
  Future<void> destroy() async {}
}

void main() {
  group('trayMenuItems', () {
    List<String?> keys(List<TrayMenuEntry> items) => [
      for (final i in items) i.key,
    ];

    test('no session: Open, Quick capture and Quit, as before', () {
      final items = trayMenuItems(focusRunning: false, focusPaused: false);
      expect(items, const [
        TrayMenuEntry(TrayMenuKeys.open, 'Open Personal OS'),
        TrayMenuEntry(TrayMenuKeys.capture, 'Quick capture'),
        TrayMenuEntry.separator(),
        TrayMenuEntry(TrayMenuKeys.quit, 'Quit'),
      ]);
    });

    test('no quick capture: it is left out, as before', () {
      final items = trayMenuItems(
        focusRunning: false,
        focusPaused: false,
        quickCapture: false,
      );
      expect(keys(items), [TrayMenuKeys.open, null, TrayMenuKeys.quit]);
    });

    test('running: what runs (disabled), Pause and Stop above Quit', () {
      final items = trayMenuItems(
        focusRunning: true,
        focusPaused: false,
        focusLabel: 'Focusing: Website relaunch · 12 min left',
      );
      expect(items, const [
        TrayMenuEntry(TrayMenuKeys.open, 'Open Personal OS'),
        TrayMenuEntry(TrayMenuKeys.capture, 'Quick capture'),
        TrayMenuEntry.separator(),
        TrayMenuEntry(
          TrayMenuKeys.focusStatus,
          'Focusing: Website relaunch · 12 min left',
          enabled: false,
        ),
        TrayMenuEntry(TrayMenuKeys.pauseFocus, 'Pause focus'),
        TrayMenuEntry(TrayMenuKeys.stopFocus, 'Stop focus'),
        TrayMenuEntry.separator(),
        TrayMenuEntry(TrayMenuKeys.quit, 'Quit'),
      ]);
    });

    test('paused: Resume instead of Pause, and Stop', () {
      final items = trayMenuItems(
        focusRunning: false,
        focusPaused: true,
        focusLabel: 'Paused · 5 min focused',
      );
      expect(keys(items), [
        TrayMenuKeys.open,
        TrayMenuKeys.capture,
        null,
        TrayMenuKeys.focusStatus,
        TrayMenuKeys.resumeFocus,
        TrayMenuKeys.stopFocus,
        null,
        TrayMenuKeys.quit,
      ]);
      expect(items[4].label, 'Resume focus');
    });

    test('waiting for an answer in the app: only a disabled line', () {
      final items = trayMenuItems(
        focusRunning: false,
        focusPaused: true,
        focusWaiting: true,
        focusLabel: 'ignored',
      );
      expect(items, const [
        TrayMenuEntry(TrayMenuKeys.open, 'Open Personal OS'),
        TrayMenuEntry(TrayMenuKeys.capture, 'Quick capture'),
        TrayMenuEntry.separator(),
        TrayMenuEntry(
          TrayMenuKeys.focusStatus,
          'Focus session waiting: open Personal OS',
          enabled: false,
        ),
        TrayMenuEntry.separator(),
        TrayMenuEntry(TrayMenuKeys.quit, 'Quit'),
      ]);
    });

    test('open without a label: a plain line still says so', () {
      final running = trayMenuItems(focusRunning: true, focusPaused: false);
      expect(running[3].label, 'Focusing');
      final paused = trayMenuItems(focusRunning: true, focusPaused: true);
      expect(paused[3].label, 'Focus paused');
      expect(paused[4].key, TrayMenuKeys.resumeFocus);
    });
  });

  group('trayFocusLabel', () {
    final start = DateTime.utc(2026, 5, 4, 9);

    FocusEntry entry({
      FocusMode mode = FocusMode.pomodoro,
      int? planned = 25,
      DateTime? pausedAt,
      String? task = 'Website relaunch',
      bool taskDeleted = false,
    }) => FocusEntry(
      session: FocusSession(
        id: 's1',
        createdAt: start,
        updatedAt: start,
        environment: LifeEnvironment.work,
        taskId: task == null ? null : 't1',
        mode: mode,
        plannedMinutes: mode == FocusMode.stopwatch ? null : planned,
        startedAt: start,
        pausedSeconds: 0,
        interruptions: 0,
        notes: '',
      ),
      taskTitle: task,
      taskDeleted: taskDeleted,
      pausedAt: pausedAt,
    );

    DateTime after(int minutes, [int seconds = 0]) =>
        start.add(Duration(minutes: minutes, seconds: seconds));

    test('a block: whole minutes left, rounded up, no seconds', () {
      expect(
        trayFocusLabel(entry(), after(12, 26)),
        'Focusing: Website relaunch · 13 min left',
      );
      expect(
        trayFocusLabel(entry(), after(24, 59)),
        'Focusing: Website relaunch · 1 min left',
      );
    });

    test('past its end: the minutes over', () {
      expect(
        trayFocusLabel(entry(), after(28, 30)),
        'Focusing: Website relaunch · 3 min over',
      );
    });

    test('a stopwatch: the time so far, with hours', () {
      expect(
        trayFocusLabel(entry(mode: FocusMode.stopwatch), after(65, 10)),
        'Focusing: Website relaunch · 1 h 5 min so far',
      );
      expect(
        trayFocusLabel(entry(mode: FocusMode.stopwatch), after(0, 20)),
        'Focusing: Website relaunch · under 1 min so far',
      );
    });

    test('paused: the time focused, standing still', () {
      final e = entry(pausedAt: after(7, 40));
      expect(
        trayFocusLabel(e, after(30)),
        'Paused: Website relaunch · 7 min '
        'focused',
      );
    });

    test('no task, or a deleted one: no name', () {
      expect(
        trayFocusLabel(entry(task: null), after(5)),
        'Focusing · 20 min '
        'left',
      );
      expect(
        trayFocusLabel(entry(taskDeleted: true), after(5)),
        'Focusing · 20 min left',
      );
      expect(
        trayFocusLabel(entry(task: null, pausedAt: after(5)), after(9)),
        'Focus paused · 5 min focused',
      );
    });

    test('a long task title is cut short', () {
      final label = trayFocusLabel(
        entry(
          task: 'Prepare the quarterly website relaunch review for the team',
        ),
        after(5),
      );
      expect(label, 'Focusing: Prepare the quarterly websi… · 20 min left');
      expect(label.length, lessThanOrEqualTo(60));
    });

    test('the cut never splits an emoji or an accented letter', () {
      // 26 letters, then emoji: the cut falls inside the second one.
      final title = '${'a' * 26}🚀🚀🚀 and more';
      final label = trayFocusLabel(entry(task: title), after(5));
      expect(label, 'Focusing: ${'a' * 26}🚀… · 20 min left');
      final accented = '${'e' * 26}éé and more';
      expect(
        trayFocusLabel(entry(task: accented), after(5)),
        'Focusing: ${'e' * 26}é… · 20 min left',
      );
    });
  });

  group('trayStopNotice', () {
    final before = FocusSession(
      id: 's1',
      createdAt: DateTime.utc(2026, 5, 4, 9),
      updatedAt: DateTime.utc(2026, 5, 4, 9),
      environment: LifeEnvironment.work,
      mode: FocusMode.pomodoro,
      plannedMinutes: 25,
      startedAt: DateTime.utc(2026, 5, 4, 9),
      pausedSeconds: 0,
      interruptions: 0,
      notes: '',
    );
    FocusStopResult result(FocusStopOutcome outcome, Duration focused) =>
        FocusStopResult(outcome: outcome, focused: focused, before: before);

    test('saved: for how long, and on what', () {
      final r = result(
        FocusStopOutcome.kept,
        const Duration(minutes: 24, seconds: 50),
      );
      expect(trayStopNotice(r, taskTitle: 'Website relaunch'), (
        title: 'Focus session saved',
        body: 'Focus session saved: 24 minutes on Website relaunch.',
      ));
      expect(
        trayStopNotice(r).body,
        'Focus session saved: 24 minutes.',
        reason: 'no task',
      );
      expect(
        trayStopNotice(
          r,
          taskTitle: 'Website relaunch',
          taskDeleted: true,
        ).body,
        'Focus session saved: 24 minutes on a deleted task.',
      );
      expect(
        trayStopNotice(
          result(FocusStopOutcome.kept, const Duration(minutes: 1)),
        ).body,
        'Focus session saved: 1 minute.',
      );
      expect(
        trayStopNotice(
          result(FocusStopOutcome.kept, const Duration(minutes: 125)),
        ).body,
        'Focus session saved: 2 hours 5 minutes.',
      );
    });

    test('under a minute: says it was not saved', () {
      final r = result(
        FocusStopOutcome.thrownAway,
        const Duration(seconds: 40),
      );
      expect(trayStopNotice(r, taskTitle: 'Website relaunch'), (
        title: 'Focus session not saved',
        body: 'Focus stopped after under a minute, so it was not saved.',
      ));
    });
  });

  group('TrayService.setFocus', () {
    late FakeTrayHost host;
    late TrayService tray;

    setUp(() async {
      host = FakeTrayHost();
      tray = TrayService(host: host);
      await tray.initialize(
        onOpen: () {},
        onQuit: () async {},
        onQuickCapture: () {},
      );
    });

    test('the menu is built once at start, as before', () {
      expect(tray.isAvailable, isTrue);
      expect(host.menus, hasLength(1));
      expect(host.menus.single.map((i) => i.key), [
        TrayMenuKeys.open,
        TrayMenuKeys.capture,
        null,
        TrayMenuKeys.quit,
      ]);
    });

    test('rebuilt only when what it shows changes', () async {
      await tray.setFocus(running: false, paused: false);
      expect(host.menus, hasLength(1), reason: 'nothing changed');

      await tray.setFocus(
        running: true,
        paused: false,
        waiting: false,
        label: 'Focusing · 9',
      );
      expect(host.menus, hasLength(2));
      await tray.setFocus(
        running: true,
        paused: false,
        waiting: false,
        label: 'Focusing · 9',
      );
      expect(host.menus, hasLength(2), reason: 'same label');

      await tray.setFocus(running: true, paused: false, label: 'Focusing · 8');
      expect(host.menus, hasLength(3));
      await tray.setFocus(running: true, paused: true, label: 'Focusing · 8');
      expect(host.menus, hasLength(4));
      expect(host.menus.last[4].key, TrayMenuKeys.resumeFocus);

      await tray.setFocus(running: false, paused: false);
      expect(host.menus, hasLength(5));
      expect(host.menus.last.map((i) => i.key), [
        TrayMenuKeys.open,
        TrayMenuKeys.capture,
        null,
        TrayMenuKeys.quit,
      ]);
    });

    test(
      'the hover text says a session is open, set only on a change',
      () async {
        expect(host.toolTips, ['Personal OS']);
        await tray.setFocus(running: true, paused: false, label: 'a');
        await tray.setFocus(running: true, paused: false, label: 'b');
        expect(host.toolTips, ['Personal OS', 'Personal OS · focusing']);
        await tray.setFocus(running: true, paused: true, label: 'b');
        expect(host.toolTips.last, 'Personal OS · focus paused');
        await tray.setFocus(running: false, paused: false);
        expect(host.toolTips.last, 'Personal OS');
        expect(host.toolTips, hasLength(4));
      },
    );

    test('opening the menu first brings the line up to date', () async {
      var label = 'Focusing · 12 min left';
      tray.bindFocus(
        current: () =>
            (running: true, paused: false, waiting: false, label: label),
        onStop: () async {},
        onPause: () async {},
        onResume: () async {},
      );
      await tray.openMenu();
      expect(host.popUps, 1);
      expect(host.menus.last[3].label, 'Focusing · 12 min left');
      final built = host.menus.length;
      await tray.openMenu();
      expect(host.menus, hasLength(built), reason: 'nothing changed');
      label = 'Focusing · 11 min left';
      await tray.openMenu();
      expect(host.menus.last[3].label, 'Focusing · 11 min left');
      expect(host.popUps, 3);
    });

    test('never rebuilt while the menu is open: the latest is applied '
        'once it closes', () async {
      tray.bindFocus(
        current: () => (
          running: true,
          paused: false,
          waiting: false,
          label: 'Focusing · 9',
        ),
        onStop: () async {},
        onPause: () async {},
        onResume: () async {},
      );
      host.holdOpen = Completer<void>();
      final opening = tray.openMenu();
      await Future<void>.delayed(Duration.zero);
      expect(host.popUps, 1);
      final built = host.menus.length;
      expect(host.menus.last[3].label, 'Focusing · 9');

      await tray.setFocus(running: true, paused: false, label: 'Focusing · 8');
      await tray.setFocus(running: true, paused: true, label: 'Paused · 8');
      expect(host.menus, hasLength(built), reason: 'held while open');

      host.holdOpen!.complete();
      await opening;
      expect(host.menus, hasLength(built + 1), reason: 'only the latest');
      expect(host.menus.last[3].label, 'Paused · 8');
      expect(host.menus.last[4].key, TrayMenuKeys.resumeFocus);
    });

    test('waiting: no actions, and the hover text says so', () async {
      await tray.setFocus(
        running: false,
        paused: true,
        waiting: true,
        label: 'Paused · 2 min focused',
      );
      expect(host.menus.last.map((i) => i.key), [
        TrayMenuKeys.open,
        TrayMenuKeys.capture,
        null,
        TrayMenuKeys.focusStatus,
        null,
        TrayMenuKeys.quit,
      ]);
      expect(host.toolTips.last, 'Personal OS · focus session waiting');
    });

    test('the focus items call what was bound', () async {
      final calls = <String>[];
      tray.bindFocus(
        current: () => null,
        onStop: () async => calls.add('stop'),
        onPause: () async => calls.add('pause'),
        onResume: () async => calls.add('resume'),
      );
      for (final key in [
        TrayMenuKeys.stopFocus,
        TrayMenuKeys.pauseFocus,
        TrayMenuKeys.resumeFocus,
        TrayMenuKeys.focusStatus,
      ]) {
        tray.onTrayMenuItemClick(MenuItem(key: key));
      }
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['stop', 'pause', 'resume']);
    });
  });
}
