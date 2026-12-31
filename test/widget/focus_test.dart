import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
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
import 'package:personal_os/features/focus/application/focus_history.dart';
import 'package:personal_os/features/focus/presentation/focus_screen.dart';

import '../helpers/app_harness.dart';
import '../helpers/contrast.dart';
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
    AppSettings settings = const AppSettings(),
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    location: location,
    settings: settings,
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
    expect(find.text('Choose a task'), findsOneWidget);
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

  for (final mode in [AppThemeMode.light, AppThemeMode.dark]) {
    // The default glass and none at all (the palest card).
    for (final glass in [const AppSettings().glassIntensity, 0.0]) {
      testWidgets('the interruption labels and the paused caption are '
          'readable (${mode.name} theme, glass $glass)', (tester) async {
        // A finished session with two interruptions, then one running with
        // one, paused.
        final done = await focus.start(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          env: LifeEnvironment.work,
        );
        await focus.addInterruption(done);
        await focus.addInterruption(done);
        clock = clock.add(const Duration(minutes: 25));
        await focus.stop(done);
        final now = await focus.start(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          env: LifeEnvironment.work,
        );
        await focus.addInterruption(now);
        await open(
          tester,
          settings: AppSettings(themeMode: mode, glassIntensity: glass),
        );
        await tap(tester, 'focus-pause');

        // Against the card, its tint and the pill's under every page glow
        // at once: darker than anywhere on screen.
        expectReadablePill(tester, '2 interruptions'); // the day's list
        expectReadablePill(tester, '1 interruption'); // the running session
        expect(
          contrastBehind(tester, find.byKey(const Key('focus-clock-caption'))),
          greaterThanOrEqualTo(4.5),
          reason: 'the paused caption on its card',
        );
      });
    }
  }

  testWidgets('the clock turns over on the whole second of the app clock, '
      'as the top bar chip does', (tester) async {
    await open(tester);
    await tap(tester, 'focus-start');
    // The app clock moves to 0.4 s into a second; the next tick shows it.
    final start = clock;
    clock = start.add(const Duration(seconds: 5, milliseconds: 400));
    for (var i = 0; i < 1100 && face(tester) != '24:54'; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(face(tester), '24:54');
    // The next whole second is 0.6 s away: the clock turns over then, not a
    // second after its last tick.
    clock = start.add(const Duration(seconds: 7));
    await tester.pump(const Duration(milliseconds: 590));
    expect(face(tester), '24:54');
    await tester.pump(const Duration(milliseconds: 10));
    expect(face(tester), '24:53');
  });

  for (final env in [LifeEnvironment.work, LifeEnvironment.personal]) {
    // The default glass and none at all (the palest card).
    for (final glass in [const AppSettings().glassIntensity, 0.0]) {
      testWidgets('the running timer’s pills read on its ${env.label} tint '
          '(light theme, glass $glass)', (tester) async {
        final s = await focus.start(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          env: env,
        );
        await focus.addInterruption(s);
        await open(
          tester,
          settings: AppSettings(
            themeMode: AppThemeMode.light,
            glassIntensity: glass,
          ),
        );
        final card = find.byKey(const Key('focus-timer'));
        final pills = tester
            .widgetList<Pill>(
              find.descendant(of: card, matching: find.byType(Pill)),
            )
            .map((p) => p.label)
            .toList();
        // The mode, the side, when it started and the interruption.
        expect(pills, hasLength(4));
        expect(pills.first, 'Pomodoro 25m');
        expect(pills, contains(env.label));
        // Against the card's own tint (as painted where each pill sits),
        // the card and the pill's tint under every page glow at once.
        for (final label in pills.skip(1)) {
          expectReadablePill(tester, label, within: card);
        }
        // The mode's label (its icon is the accent itself, never darkened:
        // tracked separately).
        expect(
          contrastBehind(
            tester,
            find.descendant(of: card, matching: find.text(pills.first)),
          ),
          greaterThanOrEqualTo(4.5),
          reason: '"${pills.first}" text',
        );
      });
    }
  }

  testWidgets('stopping under a minute throws it away and says so', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'focus-start');
    await wait(tester, const Duration(seconds: 40));
    await tap(tester, 'focus-stop');
    expect(find.text('Under a minute: not saved.'), findsOneWidget);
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
    // (Under the gap threshold: a longer jump with no heartbeat in
    // between would be a gap, asked about.)
    await wait(tester, const Duration(minutes: 2, seconds: 50));
    expect(face(tester), '02:50');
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

  Future<void> ctrlShiftF(WidgetTester tester, {int repeats = 0}) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
    for (var i = 0; i < repeats; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyF);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  testWidgets('Ctrl+Shift+F starts from any page, even while typing in a '
      'field (and shows the timer), and stops, with Undo', (tester) async {
    await open(tester, location: '/tasks');
    // The add-task field has the keyboard.
    await tester.tap(find.byKey(const Key('add-task-field')));
    await settleApp(tester);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>(),
      isNotNull,
    );
    await ctrlShiftF(tester);
    await settleApp(tester);
    expect(await running(tester), isNotNull);
    expect(find.byKey(const Key('focus-pause')), findsOneWidget);
    clock = clock.add(const Duration(minutes: 5));
    await ctrlShiftF(tester);
    await settleApp(tester);
    expect(await running(tester), isNull);
    expect(find.textContaining('Focus saved: 5m'), findsOneWidget);
    // Undo: running again, from the same start.
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    final back = (await running(tester))!;
    expect(back.session.endedAt, isNull);
    expect(back.focusedAt(clock), const Duration(minutes: 5));
  });

  testWidgets('holding Ctrl+Shift+F or Space acts once', (tester) async {
    await open(tester);
    await ctrlShiftF(tester, repeats: 4);
    await settleApp(tester);
    expect(await running(tester), isNotNull, reason: 'started once');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await settleApp(tester);
    expect((await running(tester))!.paused, isTrue, reason: 'paused once');
  });

  testWidgets('a double press starts and then stops the same session, '
      'without an error; Undo brings it back', (tester) async {
    await open(tester);
    await ctrlShiftF(tester);
    await ctrlShiftF(tester);
    await settleApp(tester);
    expect(await running(tester), isNull);
    expect(find.text('Under a minute: not saved.'), findsOneWidget);
    expect(find.textContaining('already'), findsNothing);
    expect(
      await tester.runAsync(() => db.select(db.focusSessions).get()),
      isEmpty,
    );
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(await running(tester), isNotNull);
  });

  testWidgets('Undo of a stop is refused once another session has started', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'focus-start');
    clock = clock.add(const Duration(minutes: 3));
    await tap(tester, 'focus-stop');
    final first = (await tester.runAsync(
      () => db.select(db.focusSessions).getSingle(),
    ))!;
    await tester.runAsync(
      () => focus.start(mode: FocusMode.stopwatch, env: LifeEnvironment.work),
    );
    await settleApp(tester);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.textContaining('It can’t be undone'), findsOneWidget);
    final still = await tester.runAsync(
      () => (db.select(
        db.focusSessions,
      )..where((f) => f.id.equals(first.id))).getSingle(),
    );
    expect(still!.endedAt, isNotNull);
  });

  testWidgets('a double click on Pause says nothing', (tester) async {
    await open(tester);
    await tap(tester, 'focus-start');
    await tester.tap(find.byKey(const Key('focus-pause')));
    await tester.tap(find.byKey(const Key('focus-pause')));
    await settleApp(tester);
    expect(find.textContaining('already ended'), findsNothing);
  });

  testWidgets('Space in the custom minutes field types (it starts nothing)', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('CUSTOM'));
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('focus-custom-minutes')));
    await settleApp(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settleApp(tester);
    expect(await running(tester), isNull);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>(),
      isNotNull,
      reason: 'the field keeps the keyboard',
    );
  });

  testWidgets('a task deleted after it was picked: Start refuses and clears '
      'it', (tester) async {
    final t = await tasks.create(
      title: 'Draft the launch plan',
      environment: LifeEnvironment.personal,
    );
    await open(tester);
    await tester.tap(find.text('PERSONAL').last);
    await settleApp(tester);
    await tap(tester, 'focus-task');
    await tester.tap(find.text('Draft the launch plan'));
    await settleApp(tester);
    await tester.runAsync(() => tasks.softDelete([t]));
    await tap(tester, 'focus-start');
    expect(await running(tester), isNull);
    expect(
      find.text('That task was deleted. Pick another or focus without a task.'),
      findsOneWidget,
    );
    expect(find.text('Choose a task'), findsOneWidget);
  });

  testWidgets('the heartbeat: once a minute while running, not while paused, '
      'none once stopped', (tester) async {
    await open(tester);
    await tap(tester, 'focus-start');
    Future<DateTime> lastAlive() async =>
        (await tester.runAsync(focus.running))!.session.updatedAt;
    final started = await lastAlive();
    clock = clock.add(const Duration(seconds: 61));
    await tester.pump(const Duration(seconds: 61));
    await settleApp(tester);
    expect(await lastAlive(), clock, reason: 'stamped after a minute');
    expect(await lastAlive(), isNot(started));

    await tap(tester, 'focus-pause');
    final paused = await lastAlive();
    clock = clock.add(const Duration(minutes: 2));
    await tester.pump(const Duration(minutes: 2));
    await settleApp(tester);
    expect(await lastAlive(), paused, reason: 'no beat while paused');

    await tap(tester, 'focus-stop');
    await tester.pump(const Duration(minutes: 2));
    await settleApp(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the PC slept 8 hours while a session ran: held and asked, '
      'not counted', (tester) async {
    await open(tester);
    await tap(tester, 'focus-start');
    final id = (await running(tester))!.session.id;
    clock = DateTime(2026, 5, 4, 9, 10);
    await tester.runAsync(() => focus.heartbeat(id)); // last sign: 9:10
    await settleApp(tester);
    clock = DateTime(2026, 5, 4, 17, 10); // woke up
    await tester.pump(const Duration(seconds: 1));
    await settleApp(tester);
    expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
    expect(find.text('Focus went quiet for 8h'), findsOneWidget);
    expect(find.text('Keep running (+8h)'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('focus-recovery-consequence')))
          .data,
      'Ending at 9:10 AM saves 10m. Keeping it running counts the 8h since.',
    );
    final held = (await running(tester))!;
    expect(held.pausedAt, DateTime(2026, 5, 4, 9, 10));
    // The dialog stays up a while: nothing moves its last activity.
    clock = clock.add(const Duration(minutes: 2));
    await tester.pump(const Duration(minutes: 2));
    await settleApp(tester);
    expect((await running(tester))!.lastActive, DateTime(2026, 5, 4, 9, 10));

    await tap(tester, 'focus-recovery-end');
    final s = (await tester.runAsync(
      () => db.select(db.focusSessions).getSingle(),
    ))!;
    expect(s.endedAt, DateTime(2026, 5, 4, 9, 10));
    expect(find.textContaining('Focus saved at 9:10 AM: 10m'), findsOneWidget);
  });

  group('the PC slept, seen from another page', () {
    /// A session on the Tasks page, last seen at 9:10, then 8 hours of
    /// silence.
    Future<String> sleptOn(WidgetTester tester) async {
      await open(tester, location: '/tasks');
      final id = (await tester.runAsync(
        () => focus.start(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          env: LifeEnvironment.work,
        ),
      ))!;
      await settleApp(tester);
      clock = DateTime(2026, 5, 4, 9, 10);
      await tester.runAsync(() => focus.heartbeat(id));
      await settleApp(tester);
      clock = DateTime(2026, 5, 4, 17, 10);
      return id;
    }

    Future<void> expectHeldAndEnd(WidgetTester tester, String id) async {
      expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
      expect(find.text('Keep running (+8h)'), findsOneWidget);
      expect((await running(tester))!.pausedAt, DateTime(2026, 5, 4, 9, 10));
      await tap(tester, 'focus-recovery-end');
      final s = (await tester.runAsync(
        () => db.select(db.focusSessions).getSingle(),
      ))!;
      expect(s.id, id);
      expect(s.endedAt, DateTime(2026, 5, 4, 9, 10));
      expect(
        find.textContaining('Focus saved at 9:10 AM: 10m'),
        findsOneWidget,
      );
    }

    testWidgets('the next heartbeat finds the gap and asks', (tester) async {
      final id = await sleptOn(tester);
      expect(find.byKey(const Key('focus-timer')), findsNothing);
      await tester.pump(focusHeartbeatEvery);
      await settleApp(tester);
      await expectHeldAndEnd(tester, id);
    });

    testWidgets('the app coming back to the front finds the gap and asks', (
      tester,
    ) async {
      final id = await sleptOn(tester);
      // Away and back, one step at a time (as the platform reports it).
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
      await settleApp(tester);
      await expectHeldAndEnd(tester, id);
    });
  });

  testWidgets('the set-up follows its task: moved to the other side or '
      'renamed it shows that; deleted, it is taken off with a message', (
    tester,
  ) async {
    final t = await tasks.create(
      title: 'Draft the launch plan',
      environment: LifeEnvironment.work,
    );
    await open(tester);
    await tester.tap(find.text('WORK').last);
    await settleApp(tester);
    await tap(tester, 'focus-task');
    await tester.tap(find.text('Draft the launch plan'));
    await settleApp(tester);
    expect(find.text('Draft the launch plan'), findsOneWidget);

    await tester.runAsync(
      () => (db.update(db.tasks)..where((x) => x.id.equals(t))).write(
        const TasksCompanion(
          title: Value('Draft the relaunch plan'),
          environment: Value(LifeEnvironment.personal),
        ),
      ),
    );
    await settleApp(tester);
    expect(find.text('Draft the relaunch plan'), findsOneWidget);
    expect(find.text('Personal'), findsOneWidget, reason: 'its side pill');

    await tester.runAsync(() => tasks.softDelete([t]));
    await settleApp(tester);
    expect(find.text('Choose a task'), findsOneWidget);
    expect(
      find.textContaining('That task was deleted, so it was taken off'),
      findsOneWidget,
    );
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
      // The safest choice is last (primary); the order on screen.
      double x(String key) => tester.getCenter(find.byKey(Key(key))).dx;
      expect(x('focus-recovery-discard'), lessThan(x('focus-recovery-keep')));
      expect(x('focus-recovery-keep'), lessThan(x('focus-recovery-end')));
      // Held at its last activity while the question is open.
      expect((await running(tester))!.pausedAt, DateTime(2026, 5, 4, 9, 2));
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
      expect(find.text('Keep running (+2h 28m)'), findsOneWidget);
      await tap(tester, 'focus-recovery-keep');
      expect(find.byKey(const Key('focus-recovery')), findsNothing);
      expect(await running(tester), isNotNull);
      // 9:00 to 11:30: past the 25 minutes.
      expect(face(tester), '00:00');
      expect(
        find.text('Kept running: the 2h 28m since count.'),
        findsOneWidget,
      );
      // 9:00 to 11:30, the gap included.
      expect(
        (await running(tester))!.focusedAt(clock),
        const Duration(hours: 2, minutes: 30),
      );
      // The page has the keyboard back: Space pauses.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settleApp(tester);
      expect((await running(tester))!.paused, isTrue);
    });

    testWidgets('the page behind never takes the keyboard, even when the app '
        'goes to Focus under it', (tester) async {
      await leftOpen();
      await open(tester, location: '/overview');
      final dialog = find.byKey(const Key('focus-recovery'));
      expect(dialog, findsOneWidget);
      final held = (await running(tester))!.pausedAt;

      // The app changes page while the question is open (as a
      // notification's Open or a shortcut could).
      GoRouter.of(tester.element(find.byType(AppShell))).go('/focus');
      await settleApp(tester);
      expect(find.byKey(const Key('focus-pause')), findsOneWidget);

      bool inDialog() {
        final at = FocusManager.instance.primaryFocus?.context;
        if (at == null) return false;
        var found = false;
        at.visitAncestorElements((e) {
          found = e.widget.key == const Key('focus-recovery');
          return !found;
        });
        return found;
      }

      expect(inDialog(), isTrue, reason: 'the Focus page took the keyboard');
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settleApp(tester);
        expect(inDialog(), isTrue, reason: 'Tab left the dialog');
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settleApp(tester);
        expect(inDialog(), isTrue, reason: 'Shift+Tab left the dialog');
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

      // The page's keys do nothing behind it.
      final c = containerOf(tester);
      final span = c.read(focusHistorySpanProvider);
      final anchor = c.read(focusHistoryAnchorProvider);
      for (final key in [
        LogicalKeyboardKey.keyD,
        LogicalKeyboardKey.keyW,
        LogicalKeyboardKey.pageUp,
        LogicalKeyboardKey.home,
      ]) {
        await tester.sendKeyEvent(key);
        await settleApp(tester);
      }
      await ctrlShiftF(tester);
      await settleApp(tester);
      expect(c.read(focusHistorySpanProvider), span);
      expect(c.read(focusHistoryAnchorProvider), anchor);
      expect(dialog, findsOneWidget);
      final still = (await running(tester))!;
      expect(still.pausedAt, held, reason: 'still held, not resumed');
      expect(inDialog(), isTrue);

      // Its own keys still work: Enter presses the focused choice.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleApp(tester);
      expect(dialog, findsNothing);
      // The page has the keyboard again (the one it took underneath).
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<FocusScreen>(),
        isNotNull,
      );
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
