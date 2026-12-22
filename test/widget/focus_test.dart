import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FocusRepository focus;
  late TaskRepository tasks;
  // The injected clock: the tests move it; real time never matters.
  late DateTime clock;
  final day = DateTime(2026, 5, 4);

  setUp(() async {
    db = newTestDatabase();
    clock = DateTime(2026, 5, 4, 9);
    focus = FocusRepository(db, clock: () => clock);
    tasks = TaskRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_focus_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    String location = '/focus',
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    location: location,
    overrides: [
      focusClockProvider.overrideWithValue(() => clock),
      todayProvider.overrideWithValue(day),
    ],
  );

  /// Moves the clock on by [d] and lets the timer tick.
  Future<void> wait(WidgetTester tester, Duration d) async {
    clock = clock.add(d);
    await tester.pump(const Duration(seconds: 1));
  }

  String face(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('focus-clock'))).data!;

  Future<FocusEntry?> running(WidgetTester tester) =>
      tester.runAsync(focus.running).then((e) => e);

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await settleApp(tester);
  }

  testWidgets('nothing yet: the set-up, a Pomodoro by default, and an empty '
      'day', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('focus-start')), findsOneWidget);
    expect(face(tester), '25:00');
    expect(find.byKey(const Key('focus-today-empty')), findsOneWidget);
    expect(find.text('No task'), findsOneWidget);
  });

  testWidgets('start, run, pause (Space too), interruption, stop', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'focus-start');
    expect(find.textContaining('Focus started: Pomodoro, 25m'), findsOneWidget);
    final started = await running(tester);
    expect(started, isNotNull);
    expect(started!.session.startedAt, clock);
    expect(face(tester), '25:00');

    // The countdown follows the clock, from the stored start.
    await wait(tester, const Duration(minutes: 1, seconds: 5));
    expect(face(tester), '23:55');

    await tap(tester, 'focus-pause');
    expect((await running(tester))!.paused, isTrue);
    expect(find.text('Resume'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('focus-clock-caption'))).data,
      startsWith('Paused'),
    );
    // Paused: the clock stands still.
    await wait(tester, const Duration(minutes: 10));
    expect(face(tester), '23:55');

    // Space resumes (the page has the keyboard), and pauses again.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settleApp(tester);
    expect((await running(tester))!.paused, isFalse);
    await wait(tester, const Duration(minutes: 1));
    expect(face(tester), '22:55');

    await tap(tester, 'focus-interruption');
    expect(find.text('1 interruption'), findsOneWidget);
    expect((await running(tester))!.session.interruptions, 1);

    await tap(tester, 'focus-stop');
    expect(await running(tester), isNull);
    expect(find.textContaining('Focus saved: 2m'), findsOneWidget);
    expect(find.byKey(const Key('focus-start')), findsOneWidget);
    // The day lists it, with its length and interruption.
    expect(
      find.byKey(ValueKey('focus-session-${started.session.id}')),
      findsOneWidget,
    );
    expect(find.text('1 interruption'), findsOneWidget);
    expect(find.byKey(const Key('focus-today-total')), findsOneWidget);
  });

  testWidgets('stopping under a minute throws it away and says so', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'focus-start');
    await wait(tester, const Duration(seconds: 40));
    await tap(tester, 'focus-stop');
    expect(find.textContaining('under a minute'), findsOneWidget);
    expect(find.textContaining('wasn’t saved'), findsOneWidget);
    expect(
      await tester.runAsync(() => db.select(db.focusSessions).get()),
      isEmpty,
    );
    expect(find.byKey(const Key('focus-today-empty')), findsOneWidget);
  });

  testWidgets('a stopwatch counts up; a custom length is checked', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('CUSTOM'));
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('focus-custom-minutes')), '0');
    await settleApp(tester);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('focus-start')))
          .onPressed,
      isNull,
    );
    await tester.enterText(find.byKey(const Key('focus-custom-minutes')), '45');
    await settleApp(tester);
    expect(face(tester), '45:00');

    await tester.tap(find.text('STOPWATCH'));
    await settleApp(tester);
    await tap(tester, 'focus-start');
    await wait(tester, const Duration(minutes: 3, seconds: 2));
    expect(face(tester), '03:02');
    expect((await running(tester))!.session.mode, FocusMode.stopwatch);
  });

  testWidgets('with a task: picked from the list; a deleted task says so', (
    tester,
  ) async {
    final t = await tasks.create(
      title: 'Draft the launch plan',
      environment: LifeEnvironment.work,
    );
    await open(tester);
    // The task picker lists the side shown: pick Work first.
    await tester.tap(find.text('WORK').last);
    await settleApp(tester);
    await tap(tester, 'focus-task');
    await tester.tap(find.text('Draft the launch plan'));
    await settleApp(tester);
    await tap(tester, 'focus-start');
    final r = (await running(tester))!;
    expect(r.session.taskId, t);
    expect(r.session.environment, LifeEnvironment.work);
    expect(
      tester.widget<Text>(find.byKey(const Key('focus-running-task'))).data,
      'Draft the launch plan',
    );

    await tester.runAsync(() => tasks.softDelete([t]));
    await settleApp(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('focus-running-task'))).data,
      '(deleted task)',
    );
  });

  testWidgets('the day follows the Work/Personal view; a session keeps its '
      'side', (tester) async {
    final a = await focus.start(
      mode: FocusMode.pomodoro,
      plannedMinutes: 25,
      env: LifeEnvironment.work,
    );
    clock = clock.add(const Duration(minutes: 25));
    await focus.stop(a);
    final b = await focus.start(
      mode: FocusMode.stopwatch,
      env: LifeEnvironment.personal,
    );
    clock = clock.add(const Duration(minutes: 10));
    await focus.stop(b);
    await open(tester);
    expect(find.byKey(ValueKey('focus-session-$a')), findsOneWidget);
    expect(find.byKey(ValueKey('focus-session-$b')), findsOneWidget);

    final container = containerOf(tester);
    container
        .read(environmentFilterProvider.notifier)
        .set(EnvironmentFilter.personal);
    await settleApp(tester);
    expect(find.byKey(ValueKey('focus-session-$a')), findsNothing);
    expect(find.byKey(ValueKey('focus-session-$b')), findsOneWidget);
  });

  testWidgets('Ctrl+Shift+F starts from any page (and shows the timer), and '
      'stops', (tester) async {
    await open(tester, location: '/tasks');
    Future<void> press() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleApp(tester);
    }

    // Leave the add-task field, so the shortcut reaches the shell.
    FocusManager.instance.primaryFocus?.unfocus();
    await settleApp(tester);
    await press();
    expect(await running(tester), isNotNull);
    expect(find.byKey(const Key('focus-pause')), findsOneWidget);
    clock = clock.add(const Duration(minutes: 5));
    await press();
    expect(await running(tester), isNull);
    expect(find.textContaining('Focus saved: 5m'), findsOneWidget);
  });

  group('recovery at launch', () {
    Future<String> leftOpen() async {
      final id = await focus.start(
        mode: FocusMode.pomodoro,
        plannedMinutes: 25,
        env: LifeEnvironment.work,
      );
      clock = clock.add(const Duration(minutes: 1));
      await focus.heartbeat(id);
      clock = clock.add(const Duration(minutes: 1));
      await focus.heartbeat(id); // last sign of life: 9:02
      // Personal OS was quit; it opens again at 11:30.
      clock = DateTime(2026, 5, 4, 11, 30);
      return id;
    }

    testWidgets('offered, not dismissable by accident; End at last activity', (
      tester,
    ) async {
      final id = await leftOpen();
      await open(tester);
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
      expect(
        find.textContaining('End at last activity (9:02 AM)'),
        findsOneWidget,
      );
      // Escape and a click outside leave it up.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settleApp(tester);
      await tester.tapAt(const Offset(5, 5));
      await settleApp(tester);
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
      expect(await running(tester), isNotNull, reason: 'never auto-stopped');

      await tap(tester, 'focus-recovery-end');
      expect(find.byKey(const Key('focus-recovery')), findsNothing);
      expect(await running(tester), isNull);
      final s = (await tester.runAsync(
        () => db.select(db.focusSessions).getSingle(),
      ))!;
      expect(s.id, id);
      expect(s.endedAt, DateTime(2026, 5, 4, 9, 2));
      expect(find.textContaining('Focus saved at 9:02 AM: 2m'), findsOneWidget);
    });

    testWidgets('Keep running: it carries on from where it started', (
      tester,
    ) async {
      await leftOpen();
      await open(tester);
      await tap(tester, 'focus-recovery-keep');
      expect(find.byKey(const Key('focus-recovery')), findsNothing);
      expect(await running(tester), isNotNull);
      // 9:00 to 11:30: past the 25 minutes.
      expect(face(tester), '00:00');
      expect(find.textContaining('Kept running'), findsOneWidget);
    });

    testWidgets('Discard, with Undo', (tester) async {
      final id = await leftOpen();
      await open(tester);
      await tap(tester, 'focus-recovery-discard');
      expect(await running(tester), isNull);
      await tester.tap(find.text('Undo'));
      await settleApp(tester);
      expect((await running(tester))!.session.id, id);
    });
  });

  group('smallest window (1100x700)', () {
    const small = Size(1100, 700);
    const longTitle =
        'Prepare the quarterly planning workshop materials for the whole '
        'regional team, with the budget appendix and the speaker notes';

    testWidgets('set-up, running and a long day: nothing overflows', (
      tester,
    ) async {
      final t = await tasks.create(
        title: longTitle,
        environment: LifeEnvironment.work,
      );
      for (var i = 0; i < 12; i++) {
        final id = await focus.start(
          mode: FocusMode.values[i % 3],
          plannedMinutes: 25,
          taskId: i.isEven ? t : null,
          env: i.isEven ? LifeEnvironment.work : LifeEnvironment.personal,
        );
        for (var k = 0; k < i; k++) {
          await focus.addInterruption(id);
        }
        clock = clock.add(const Duration(minutes: 25));
        await focus.stop(id);
      }
      await open(tester, size: small);
      expect(tester.takeException(), isNull);
      // Custom length shown, a long task picked.
      await tester.tap(find.text('CUSTOM'));
      await settleApp(tester);
      await tester.tap(find.text('WORK').last);
      await settleApp(tester);
      await tap(tester, 'focus-task');
      await tester.tap(find.text(longTitle).last);
      await settleApp(tester);
      expect(tester.takeException(), isNull);
      await tap(tester, 'focus-start');
      for (var k = 0; k < 14; k++) {
        await tap(tester, 'focus-interruption');
      }
      await tap(tester, 'focus-pause');
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byKey(const Key('focus-page')),
        const Offset(0, -2000),
      );
      await settleApp(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the recovery dialog fits', (tester) async {
      final t = await tasks.create(
        title: longTitle,
        environment: LifeEnvironment.work,
      );
      await focus.start(
        mode: FocusMode.custom,
        plannedMinutes: 90,
        taskId: t,
        env: LifeEnvironment.work,
      );
      clock = clock.add(const Duration(days: 1));
      await open(tester, size: small);
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

/// The app's provider container, from the shell.
ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(AppShell)));
