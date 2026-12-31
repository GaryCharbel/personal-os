import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/features/focus/application/focus.dart';
import 'package:personal_os/features/focus/application/focus_block_end.dart';
import 'package:personal_os/services/notification_service.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// Records what was shown, with its body and payload.
class _FakeNotifications extends NullNotificationService {
  final infos = <({int osId, String title, String? body, String? payload})>[];

  /// Every notification fails (the system refused it).
  bool fail = false;

  @override
  Future<void> showInfo({
    required int osId,
    required String title,
    String? body,
    String? payload,
  }) async {
    if (fail) throw StateError('toast failed');
    infos.add((osId: osId, title: title, body: body, payload: payload));
  }
}

/// The recovery question, played by the test: [gap] says whether the next
/// gap check finds one (and asks).
class _FakeRecovery extends FocusRecoveryController {
  bool gap = false;
  int checks = 0;

  @override
  Future<FocusRecoveryPrompt?> build() async => null;

  @override
  Future<bool> checkGap() async {
    checks++;
    if (!gap) return false;
    state = AsyncData(
      FocusRecoveryPrompt(entry: _lastEntry!, held: true, afterGap: true),
    );
    return true;
  }
}

FocusEntry? _lastEntry;

void main() {
  // The app clock: the tests move it together with the fake timers.
  late DateTime clock;
  final start = DateTime(2026, 5, 4, 9);
  late StreamController<FocusEntry?> running;
  late _FakeNotifications notifications;
  late _FakeRecovery recovery;
  late List<FocusBlockDone> toasts;

  setUp(() {
    clock = start;
    running = StreamController<FocusEntry?>.broadcast();
    notifications = _FakeNotifications();
    toasts = [];
    _lastEntry = null;
  });
  tearDown(() => unawaited(running.close()));

  FocusEntry entry({
    String id = 's1',
    FocusMode mode = FocusMode.pomodoro,
    int? planned = 25,
    DateTime? startedAt,
    DateTime? alive,
    int pausedSeconds = 0,
    DateTime? pausedAt,
    String? task = 'Website relaunch',
    bool taskDeleted = false,
  }) {
    final s = startedAt ?? start;
    return FocusEntry(
      session: FocusSession(
        id: id,
        createdAt: s,
        updatedAt: alive ?? s,
        environment: LifeEnvironment.work,
        mode: mode,
        plannedMinutes: mode == FocusMode.stopwatch ? null : planned,
        startedAt: s,
        pausedSeconds: pausedSeconds,
        interruptions: 0,
        notes: 'private notes that must never show',
      ),
      taskTitle: task,
      taskDeleted: taskDeleted,
      pausedAt: pausedAt,
    );
  }

  /// A container like the app's, its focus block watcher running.
  Future<ProviderContainer> watch(
    WidgetTester tester, {
    bool notificationsOn = true,
  }) async {
    final c = ProviderContainer(
      overrides: [
        focusClockProvider.overrideWithValue(() => clock),
        focusRunningProvider.overrideWith((ref) => running.stream),
        focusRecoveryProvider.overrideWith(() => recovery = _FakeRecovery()),
        notificationServiceProvider.overrideWithValue(notifications),
        initialSettingsProvider.overrideWithValue(
          AppSettings(notificationsEnabled: notificationsOn),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(focusBlockEndProvider, (_, _) {});
    c.listen(focusBlockAnnouncementsProvider, (_, d) {
      if (d != null) toasts.add(d);
    });
    await tester.pump(Duration.zero);
    return c;
  }

  /// The running session is now [e] (null: none).
  Future<void> emit(WidgetTester tester, FocusEntry? e) async {
    _lastEntry = e;
    running.add(e);
    // The stream, Riverpod's rebuild and a timer due now: a turn each.
    for (var i = 0; i < 4; i++) {
      await tester.pump(Duration.zero);
    }
  }

  /// Real (fake) time and the app clock move on by [d] together.
  Future<void> advance(WidgetTester tester, Duration d) async {
    clock = clock.add(d);
    await tester.pump(d);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
  }

  test('the words name the task, and only the task', () {
    final done = focusBlockDone(entry());
    expect(done.title, 'Focus block done: Website relaunch');
    expect(
      done.body,
      '25 minutes focused. The timer keeps counting until you stop it.',
    );
    expect(
      done.message,
      'Focus block done: Website relaunch. 25 minutes focused. The timer '
      'keeps counting until you stop it.',
    );
    expect(
      focusBlockDone(entry(task: 'Send the Q3 report.')).message,
      'Focus block done: Send the Q3 report. 25 minutes focused. The timer '
      'keeps counting until you stop it.',
      reason: 'a title ending in a full stop is not given a second one',
    );
    expect(
      focusBlockDone(entry(task: 'Ship it?')).message,
      startsWith('Focus block done: Ship it? 25 minutes'),
    );
    expect(focusBlockDone(entry(task: null)).title, 'Focus block done');
    expect(
      focusBlockDone(entry(taskDeleted: true)).title,
      'Focus block done',
      reason: 'a deleted task is not named',
    );
    expect(
      focusBlockDone(entry(mode: FocusMode.custom, planned: 90)).body,
      startsWith('1 hour 30 minutes focused.'),
    );
    expect(focusBlockDone(entry(planned: 1)).body, startsWith('1 minute '));
  });

  testWidgets('fires once at the end, not before', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 24, seconds: 59));
    expect(notifications.infos, isEmpty);
    expect(toasts, isEmpty);

    await advance(tester, const Duration(seconds: 1));
    expect(notifications.infos, hasLength(1));
    final shown = notifications.infos.single;
    expect(shown.osId, focusBlockNotificationId);
    expect(shown.title, 'Focus block done: Website relaunch');
    expect(
      shown.body,
      '25 minutes focused. The timer keeps counting until you stop it.',
    );
    expect(shown.payload, focusNotificationPayload);
    expect(shown.body, isNot(contains('private')));
    expect(toasts.single.sessionId, 's1');

    // Overtime: it keeps counting and says nothing more.
    await advance(tester, const Duration(minutes: 30));
    expect(notifications.infos, hasLength(1));
    expect(toasts, hasLength(1));
    c.dispose();
  });

  testWidgets('a stopwatch never fires', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry(mode: FocusMode.stopwatch));
    await advance(tester, const Duration(hours: 3));
    expect(notifications.infos, isEmpty);
    expect(toasts, isEmpty);
    c.dispose();
  });

  testWidgets('not while paused; a resume moves the end later', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 20));
    await emit(tester, entry(pausedAt: clock, alive: clock));
    await advance(tester, const Duration(minutes: 10)); // past 25 minutes
    expect(notifications.infos, isEmpty, reason: 'paused: no end');

    // Resumed at 9:30 after 10 minutes paused: the end moves to 9:35.
    await emit(tester, entry(pausedSeconds: 600, alive: clock));
    await advance(tester, const Duration(minutes: 4, seconds: 59));
    expect(notifications.infos, isEmpty);
    await advance(tester, const Duration(seconds: 1));
    expect(notifications.infos, hasLength(1));
    c.dispose();
  });

  testWidgets('once only across rebuilds (heartbeats, pause and resume in '
      'overtime)', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 25));
    expect(notifications.infos, hasLength(1));
    for (var i = 0; i < 3; i++) {
      await advance(tester, const Duration(minutes: 1));
      await emit(tester, entry(alive: clock));
    }
    await emit(tester, entry(alive: clock, pausedAt: clock));
    await advance(tester, const Duration(minutes: 1));
    await emit(tester, entry(alive: clock, pausedSeconds: 60));
    await advance(tester, const Duration(minutes: 5));
    expect(notifications.infos, hasLength(1));
    expect(toasts, hasLength(1));
    c.dispose();
  });

  testWidgets('notifications off in Settings: the toast only', (tester) async {
    final c = await watch(tester, notificationsOn: false);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 25));
    expect(notifications.infos, isEmpty);
    expect(toasts.single.title, 'Focus block done: Website relaunch');
    c.dispose();
  });

  testWidgets('a session stopped before the end never fires', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 10));
    await emit(tester, null);
    await advance(tester, const Duration(hours: 1));
    expect(notifications.infos, isEmpty);
    expect(toasts, isEmpty);
    c.dispose();
  });

  testWidgets('a new session after the first fires again', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 25));
    await emit(tester, null);
    await emit(
      tester,
      entry(id: 's2', mode: FocusMode.custom, planned: 5, startedAt: clock),
    );
    await advance(tester, const Duration(minutes: 5));
    expect(notifications.infos.map((n) => n.body), [
      startsWith('25 minutes'),
      startsWith('5 minutes'),
    ]);
    expect(toasts.map((d) => d.sessionId), ['s1', 's2']);
    c.dispose();
  });

  testWidgets('the clock set forward past the end: fires once, at the next '
      'heartbeat', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 23));
    clock = clock.add(const Duration(minutes: 2, seconds: 30)); // 9:25:30
    await emit(tester, entry(alive: clock)); // the heartbeat
    expect(notifications.infos, hasLength(1));
    expect(recovery.checks, 0, reason: 'alive just now: no gap to ask about');
    // The original timer's moment comes and goes: nothing more.
    await advance(tester, const Duration(minutes: 5));
    expect(notifications.infos, hasLength(1));
    c.dispose();
  });

  testWidgets('the clock set back: the timer waits for the rest', (
    tester,
  ) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 20));
    clock = clock.subtract(const Duration(minutes: 2)); // 9:18
    // The timer is due, but the app clock says 9:23: two minutes to go.
    await advance(tester, const Duration(minutes: 5));
    expect(notifications.infos, isEmpty);
    await advance(tester, const Duration(minutes: 1, seconds: 59));
    expect(notifications.infos, isEmpty);
    await advance(tester, const Duration(seconds: 1));
    expect(notifications.infos, hasLength(1));
    c.dispose();
  });

  testWidgets('the end passed while the PC slept long: the recovery '
      'question is the response, not announced even when kept running', (
    tester,
  ) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 10));
    await emit(tester, entry(alive: clock)); // last sign of life: 9:10
    // Asleep until 11:00; the timer runs late, on waking.
    recovery.gap = true;
    clock = DateTime(2026, 5, 4, 11);
    await tester.pump(const Duration(minutes: 15));
    await tester.pump(Duration.zero);
    expect(recovery.checks, 1);
    expect(notifications.infos, isEmpty, reason: 'the app asks instead');
    expect(toasts, isEmpty);

    // "Keep running": the pause is dropped and the session is alive now.
    recovery.gap = false;
    recovery.resolved();
    await emit(tester, entry(alive: clock));
    await advance(tester, const Duration(minutes: 30));
    expect(notifications.infos, isEmpty);
    expect(toasts, isEmpty);
    c.dispose();
  });

  testWidgets('asked about a gap before the end and kept running: announced '
      'at the end', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 5));
    // A question about a gap at 9:05 (the PC slept a few minutes)...
    recovery.gap = true;
    await recovery.checkGap();
    await tester.pump(Duration.zero);
    // ...answered at 9:10: keep running.
    await advance(tester, const Duration(minutes: 5));
    recovery
      ..gap = false
      ..resolved();
    await emit(tester, entry(alive: clock));
    await advance(tester, const Duration(minutes: 14, seconds: 59));
    expect(notifications.infos, isEmpty);
    await advance(tester, const Duration(seconds: 1));
    expect(notifications.infos, hasLength(1));
    c.dispose();
  });

  testWidgets('woken without a long gap: announced on waking', (tester) async {
    final c = await watch(tester);
    await emit(tester, entry());
    await advance(tester, const Duration(minutes: 24));
    await emit(tester, entry(alive: clock));
    // The timer fires late (the PC slept 4 minutes), the gap check finds
    // nothing to ask about.
    clock = clock.add(const Duration(minutes: 4));
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(Duration.zero);
    expect(recovery.checks, 1);
    expect(notifications.infos, hasLength(1));
    c.dispose();
  });

  testWidgets('after a restart mid-overtime it is not announced again', (
    tester,
  ) async {
    // The previous run last saw it alive at 9:40, 15 minutes past its end.
    clock = DateTime(2026, 5, 4, 9, 45);
    final c = await watch(tester);
    await emit(tester, entry(alive: DateTime(2026, 5, 4, 9, 40)));
    // Kept running at launch.
    await emit(tester, entry(alive: clock));
    await advance(tester, const Duration(minutes: 10));
    expect(notifications.infos, isEmpty);
    expect(toasts, isEmpty);
    c.dispose();
  });

  testWidgets('quit before the end and reopened after it: asked about, '
      'not announced', (tester) async {
    clock = DateTime(2026, 5, 4, 13);
    final c = await watch(tester);
    // Last seen alive at 9:20, five minutes before its end: asked about.
    recovery.gap = true;
    await emit(tester, entry(alive: DateTime(2026, 5, 4, 9, 20)));
    expect(recovery.checks, 1);
    expect(notifications.infos, isEmpty);
    // "Keep running".
    recovery.gap = false;
    recovery.resolved();
    await emit(tester, entry(alive: clock));
    await advance(tester, const Duration(minutes: 5));
    expect(notifications.infos, isEmpty);
    expect(toasts, isEmpty);
    c.dispose();
  });
  group('in the app', () {
    late AppDatabase db;
    late Directory tmp;
    late FocusRepository focus;
    late TaskRepository tasks;

    setUp(() async {
      db = newTestDatabase();
      focus = FocusRepository(db, clock: () => clock);
      tasks = TaskRepository(db, ActivityRepository(db));
      tmp = await Directory.systemTemp.createTemp('pos_block_end_test');
    });
    tearDown(() async {
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<void> open(
      WidgetTester tester, {
      required String location,
      Size size = const Size(1440, 900),
      bool notificationsOn = true,
    }) => pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: size,
      location: location,
      settings: AppSettings(notificationsEnabled: notificationsOn),
      overrides: [
        focusClockProvider.overrideWithValue(() => clock),
        todayProvider.overrideWithValue(DateTime(2026, 5, 4)),
        notificationServiceProvider.overrideWithValue(notifications),
      ],
    );

    /// A one-minute block on [title], started now.
    Future<void> startBlock(
      WidgetTester tester,
      String title, {
      int minutes = 1,
    }) async {
      final t = (await tester.runAsync(
        () => tasks.create(title: title, environment: LifeEnvironment.work),
      ))!;
      await tester.runAsync(
        () => focus.start(
          mode: FocusMode.custom,
          plannedMinutes: minutes,
          taskId: t,
          env: LifeEnvironment.work,
        ),
      );
      await settleApp(tester);
    }

    /// [d] goes by in steps of under a minute, the heartbeat keeping up.
    Future<void> runFor(WidgetTester tester, Duration d) async {
      var left = d;
      while (left > Duration.zero) {
        final step = left > const Duration(seconds: 50)
            ? const Duration(seconds: 50)
            : left;
        clock = clock.add(step);
        await tester.pump(step);
        await settleApp(tester);
        left -= step;
      }
    }

    /// The block's minute goes by (the heartbeat beats too).
    Future<void> blockEnds(WidgetTester tester) async {
      clock = clock.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      await settleApp(tester);
    }

    String location(WidgetTester tester) => GoRouter.of(
      tester.element(find.byType(AppShell)),
    ).routerDelegate.currentConfiguration.uri.path;

    testWidgets('the toast on the Focus page, and the notification', (
      tester,
    ) async {
      await open(tester, location: '/focus');
      await startBlock(tester, 'Website relaunch');
      expect(find.textContaining('Focus block done'), findsNothing);
      await blockEnds(tester);
      expect(
        find.text(
          'Focus block done: Website relaunch. 1 minute focused. The timer '
          'keeps counting until you stop it.',
        ),
        findsOneWidget,
      );
      expect(
        notifications.infos.single.title,
        'Focus block done: '
        'Website relaunch',
      );
      // The timer keeps counting: still running, nothing stopped.
      expect((await tester.runAsync(focus.running))!.session.endedAt, isNull);
      await tester.pump(const Duration(seconds: 7));
      await settleApp(tester);
      await blockEnds(tester);
      expect(find.textContaining('Focus block done'), findsNothing);
      expect(notifications.infos, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('on another page at the smallest window, notifications off: '
        'the toast only, long name and all', (tester) async {
      await open(
        tester,
        location: '/tasks',
        size: const Size(1100, 700),
        notificationsOn: false,
      );
      final long = 'Website relaunch ${'with a very long task name ' * 4}'
          .trim();
      await startBlock(tester, long);
      await blockEnds(tester);
      expect(find.textContaining('Focus block done: $long'), findsOneWidget);
      expect(notifications.infos, isEmpty);
      expect(location(tester), '/tasks');
      expect(tester.takeException(), isNull);
    });

    testWidgets('an Undo toast showing when the block ends keeps its Undo; '
        'the block-done toast comes after it', (tester) async {
      await open(tester, location: '/tasks');
      await startBlock(tester, 'Website relaunch');
      clock = clock.add(const Duration(seconds: 59));
      await tester.pump(const Duration(seconds: 59));
      await settleApp(tester);
      var undone = 0;
      Toast.successOn(
        ScaffoldMessenger.of(tester.element(find.byType(AppShell))),
        'Task deleted.',
        undo: true,
        action: SnackBarAction(label: 'Undo', onPressed: () => undone++),
      );
      await settleApp(tester);
      expect(find.text('Undo'), findsOneWidget);

      clock = clock.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await settleApp(tester);
      expect(notifications.infos, hasLength(1), reason: 'the block ended');
      expect(find.text('Undo'), findsOneWidget, reason: 'not taken down');
      expect(find.textContaining('Focus block done'), findsNothing);
      // Still there a few seconds on, and it works.
      await tester.pump(const Duration(seconds: 2));
      await settleApp(tester);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(undone, 1);
      // A moment for Undo's own result (none here), then the waiting one.
      await tester.pump(const Duration(seconds: 1));
      await settleApp(tester);
      expect(find.textContaining('Focus block done: Website'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a toast the user causes while block-done waits shows at '
        'once; block-done follows it', (tester) async {
      await open(tester, location: '/tasks');
      await startBlock(tester, 'Website relaunch');
      clock = clock.add(const Duration(seconds: 59));
      await tester.pump(const Duration(seconds: 59));
      await settleApp(tester);
      final messenger = ScaffoldMessenger.of(
        tester.element(find.byType(AppShell)),
      );
      Toast.successOn(
        messenger,
        'Task deleted.',
        undo: true,
        action: SnackBarAction(label: 'Undo', onPressed: () {}),
      );
      await settleApp(tester);
      clock = clock.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await settleApp(tester);
      expect(notifications.infos, hasLength(1), reason: 'the block ended');
      // The user does something else: its result shows now.
      Toast.successOn(messenger, 'Note saved.');
      await settleApp(tester);
      expect(find.text('Note saved.'), findsOneWidget);
      expect(find.textContaining('Focus block done'), findsNothing);
      // Then, once it is gone, the waiting one.
      await tester.pump(const Duration(seconds: 4));
      await settleApp(tester);
      expect(find.text('Note saved.'), findsNothing);
      expect(find.textContaining('Focus block done: Website'), findsOneWidget);
    });

    testWidgets('pressing Undo with block-done waiting: Undo\'s own result '
        'first, even after a wait', (tester) async {
      await open(tester, location: '/tasks');
      await startBlock(tester, 'Website relaunch');
      clock = clock.add(const Duration(seconds: 59));
      await tester.pump(const Duration(seconds: 59));
      await settleApp(tester);
      final messenger = ScaffoldMessenger.of(
        tester.element(find.byType(AppShell)),
      );
      Toast.successOn(
        messenger,
        'Task deleted.',
        undo: true,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            // The undo writes first, then reports.
            await Future<void>.delayed(const Duration(milliseconds: 200));
            Toast.successOn(messenger, 'Task restored.');
          },
        ),
      );
      await settleApp(tester);
      clock = clock.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await settleApp(tester);
      await tester.tap(find.text('Undo'));
      await tester.pump(const Duration(milliseconds: 250));
      await settleApp(tester);
      expect(find.text('Task restored.'), findsOneWidget);
      expect(find.textContaining('Focus block done'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await settleApp(tester);
      expect(find.textContaining('Focus block done: Website'), findsOneWidget);
    });

    testWidgets('a block-done toast with nothing to protect still replaces a '
        'plain one', (tester) async {
      await open(tester, location: '/tasks');
      await startBlock(tester, 'Website relaunch');
      clock = clock.add(const Duration(seconds: 59));
      await tester.pump(const Duration(seconds: 59));
      await settleApp(tester);
      Toast.successOn(
        ScaffoldMessenger.of(tester.element(find.byType(AppShell))),
        'Saved.',
      );
      await settleApp(tester);
      clock = clock.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await settleApp(tester);
      expect(find.textContaining('Focus block done: Website'), findsOneWidget);
      expect(find.text('Saved.'), findsNothing);
    });

    testWidgets('the notification failing is logged; the toast still shows', (
      tester,
    ) async {
      notifications.fail = true;
      final printed = <String>[];
      final before = debugPrint;
      debugPrint = (m, {wrapWidth}) => printed.add(m ?? '');
      addTearDown(() => debugPrint = before);
      await open(tester, location: '/focus');
      await startBlock(tester, 'Website relaunch');
      await blockEnds(tester);
      expect(find.textContaining('Focus block done: Website'), findsOneWidget);
      expect(
        printed.where((l) => l.contains('focus block notification failed')),
        hasLength(1),
      );
    });

    testWidgets('launch: a block that ended while the app was closed is told '
        'in the question; kept running, nothing more is announced', (
      tester,
    ) async {
      // Started 9:00, last seen 9:10, 25 minutes; opened at 11:00.
      final id = (await tester.runAsync(
        () => focus.start(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          env: LifeEnvironment.work,
        ),
      ))!;
      clock = DateTime(2026, 5, 4, 9, 10);
      await tester.runAsync(() => focus.heartbeat(id));
      clock = DateTime(2026, 5, 4, 11);
      await open(tester, location: '/focus');
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
      expect(
        find.text('The 25-minute block ended during this time.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('focus-recovery-keep')));
      await settleApp(tester);
      expect((await tester.runAsync(focus.running))!.paused, isFalse);
      await runFor(tester, const Duration(minutes: 3));
      expect(notifications.infos, isEmpty);
      expect(find.textContaining('Focus block done'), findsNothing);
    });

    testWidgets('launch: a block not ended yet, kept running, is announced at '
        'its end', (tester) async {
      // A 15-minute block from 9:00, last seen 9:05, opened at 9:08.
      final id = (await tester.runAsync(
        () => focus.start(
          mode: FocusMode.custom,
          plannedMinutes: 15,
          env: LifeEnvironment.work,
        ),
      ))!;
      clock = DateTime(2026, 5, 4, 9, 5);
      await tester.runAsync(() => focus.heartbeat(id));
      clock = DateTime(2026, 5, 4, 9, 8);
      await open(tester, location: '/focus');
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
      expect(find.textContaining('block ended during'), findsNothing);
      await tester.tap(find.byKey(const Key('focus-recovery-keep')));
      await settleApp(tester);
      await runFor(tester, const Duration(minutes: 6, seconds: 50));
      expect(notifications.infos, isEmpty);
      await runFor(tester, const Duration(seconds: 20)); // past 9:15
      expect(notifications.infos.single.title, 'Focus block done');
      await runFor(tester, const Duration(minutes: 2));
      expect(notifications.infos, hasLength(1));
    });

    testWidgets('Undo of a stop after the end: not announced again', (
      tester,
    ) async {
      await open(tester, location: '/focus');
      await startBlock(tester, 'Website relaunch');
      await blockEnds(tester);
      expect(notifications.infos, hasLength(1));
      await tester.tap(find.byKey(const Key('focus-stop')));
      await settleApp(tester);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(await tester.runAsync(focus.running), isNotNull);
      await runFor(tester, const Duration(minutes: 2));
      expect(notifications.infos, hasLength(1));
    });

    testWidgets('Undo of a stop before the end: announced at its time', (
      tester,
    ) async {
      await open(tester, location: '/focus');
      await startBlock(tester, 'Website relaunch', minutes: 3);
      await runFor(tester, const Duration(minutes: 1, seconds: 10));
      await tester.tap(find.byKey(const Key('focus-stop')));
      await settleApp(tester);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect(await tester.runAsync(focus.running), isNotNull);
      // The time between the stop and the Undo counted: the end stays 3
      // minutes after the start.
      await runFor(tester, const Duration(minutes: 1, seconds: 40));
      expect(notifications.infos, isEmpty);
      await runFor(tester, const Duration(seconds: 20));
      expect(notifications.infos, hasLength(1));
    });

    testWidgets('a click on the notification opens the Focus page', (
      tester,
    ) async {
      await open(tester, location: '/tasks');
      // Started after the first frame in the app (runStartupTasks).
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      );
      await tester.runAsync(
        () => container.read(reminderSchedulerProvider).start(),
      );
      notifications.simulate(
        const NotificationAction(NotificationActionKind.open, 'info:focus'),
      );
      await settleApp(tester);
      expect(location(tester), '/focus');
    });
  });
}
