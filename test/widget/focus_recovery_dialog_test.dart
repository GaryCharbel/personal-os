import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// The "session left open" dialog in the smallest window with the largest
/// text: all of it can be reached, and its choices work.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late DateTime clock;
  late FocusRepository focus;

  setUp(() async {
    db = newTestDatabase();
    clock = DateTime(2026, 5, 4, 9);
    focus = FocusRepository(db, clock: () => clock);
    tmp = await Directory.systemTemp.createTemp('pos_focus_dialog_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  const titles = {
    'short': 'Write the FAQ',
    'long':
        'Prepare the quarterly planning workshop materials for the whole '
        'regional team, with the budget appendix and the speaker notes',
  };

  for (final paused in [false, true]) {
    for (final MapEntry(key: length, value: title) in titles.entries) {
      testWidgets('2x text at 1100x700, a ${paused ? 'paused' : 'running'} '
          'session, a $length title: nothing overflows, and End works', (
        tester,
      ) async {
        final t = await TaskRepository(
          db,
          ActivityRepository(db),
        ).create(title: title, environment: LifeEnvironment.work);
        final id = await focus.start(
          mode: FocusMode.stopwatch,
          taskId: t,
          env: LifeEnvironment.work,
        );
        clock = DateTime(2026, 5, 4, 9, 40);
        paused ? await focus.pause(id) : await focus.heartbeat(id);
        clock = DateTime(2026, 5, 5, 11, 30);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpPersonalOs(
          tester,
          db: db,
          dataDir: tmp,
          size: const Size(1100, 700),
          location: '/overview',
          overrides: [
            focusClockProvider.overrideWithValue(() => clock),
            todayProvider.overrideWithValue(DateTime(2026, 5, 5)),
          ],
        );
        expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('focus-recovery-block-ended')),
          findsNothing,
          reason: 'a stopwatch has no block to end',
        );

        // The last fact and every choice are inside the window, or can be
        // scrolled there.
        const window = Rect.fromLTWH(0, 0, 1100, 700);
        for (final key in [
          'focus-recovery-last',
          'focus-recovery-discard',
          'focus-recovery-keep',
          'focus-recovery-end',
        ]) {
          final it = find.byKey(Key(key), skipOffstage: false);
          await tester.ensureVisible(it);
          await tester.pump();
          final r = tester.getRect(it);
          expect(window.contains(r.topLeft), isTrue, reason: '$key $r');
          expect(window.contains(r.bottomRight), isTrue, reason: '$key $r');
        }
        await tester.tap(find.byKey(const Key('focus-recovery-end')));
        await settleApp(tester);
        expect(find.byKey(const Key('focus-recovery')), findsNothing);
        expect(await tester.runAsync(focus.running), isNull);
        expect(tester.takeException(), isNull);
      });
    }
  }

  // (On Windows: a phone's scroll views take the page keys by themselves.)
  testWidgets('from the keyboard: End has the focus, Page Down shows the last '
      'line, Enter chooses End', (tester) async {
    final t = await TaskRepository(
      db,
      ActivityRepository(db),
    ).create(title: titles['long']!, environment: LifeEnvironment.work);
    final id = await focus.start(
      mode: FocusMode.stopwatch,
      taskId: t,
      env: LifeEnvironment.work,
    );
    final lastAlive = clock = DateTime(2026, 5, 4, 9, 40);
    await focus.heartbeat(id);
    clock = DateTime(2026, 5, 5, 11, 30);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: const Size(1100, 700),
      location: '/overview',
      overrides: [
        focusClockProvider.overrideWithValue(() => clock),
        todayProvider.overrideWithValue(DateTime(2026, 5, 5)),
      ],
    );
    final end = find.byKey(const Key('focus-recovery-end'));
    bool endHasFocus() => Focus.of(
      tester.element(find.descendant(of: end, matching: find.byType(Text))),
    ).hasPrimaryFocus;
    expect(endHasFocus(), isTrue);

    final last = find.byKey(
      const Key('focus-recovery-last'),
      skipOffstage: false,
    );
    // The choices stay put under the part that scrolls.
    final edge = tester.getRect(end).top;
    expect(tester.getRect(last).bottom, greaterThan(edge));
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settleApp(tester);
    expect(tester.getRect(last).bottom, lessThanOrEqualTo(edge));
    expect(endHasFocus(), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(find.byKey(const Key('focus-recovery')), findsNothing);
    final saved = await tester.runAsync(
      () => db.select(db.focusSessions).getSingle(),
    );
    expect(saved!.endedAt, lastAlive);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  /// A [mode] session of [minutes] started at 9:00, last seen at [last],
  /// the app opened at [now].
  Future<void> leftOpen(
    WidgetTester tester, {
    FocusMode mode = FocusMode.pomodoro,
    int? minutes = 25,
    String? title,
    bool paused = false,
    required DateTime last,
    required DateTime now,
    Size size = const Size(1440, 900),
  }) async {
    final t = title == null
        ? null
        : await TaskRepository(
            db,
            ActivityRepository(db),
          ).create(title: title, environment: LifeEnvironment.work);
    final id = await focus.start(
      mode: mode,
      plannedMinutes: minutes,
      taskId: t,
      env: LifeEnvironment.work,
    );
    clock = last;
    paused ? await focus.pause(id) : await focus.heartbeat(id);
    clock = now;
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      size: size,
      location: '/overview',
      overrides: [
        focusClockProvider.overrideWithValue(() => clock),
        todayProvider.overrideWithValue(DateTime(now.year, now.month, now.day)),
      ],
    );
    expect(find.byKey(const Key('focus-recovery')), findsOneWidget);
  }

  String? blockEnded(WidgetTester tester) {
    final f = find.byKey(const Key('focus-recovery-block-ended'));
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
  }

  testWidgets('a block that ended in the time asked about: the question '
      'says so, with its real length', (tester) async {
    await leftOpen(
      tester,
      last: DateTime(2026, 5, 4, 9, 10),
      now: DateTime(2026, 5, 4, 11),
    );
    expect(blockEnded(tester), 'The 25-minute block ended during this time.');
    // Read with the rest of the dialog.
    expect(
      find.bySemanticsLabel(
        RegExp('The 25-minute block ended during this time'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('under 2 hours it is said in minutes', (tester) async {
    await leftOpen(
      tester,
      mode: FocusMode.custom,
      minutes: 90,
      last: DateTime(2026, 5, 4, 9, 10),
      now: DateTime(2026, 5, 4, 13),
    );
    expect(blockEnded(tester), 'The 90-minute block ended during this time.');
  });

  testWidgets('not said when the block has not ended yet', (tester) async {
    await leftOpen(
      tester,
      mode: FocusMode.custom,
      minutes: 90,
      last: DateTime(2026, 5, 4, 9, 10),
      now: DateTime(2026, 5, 4, 9, 30),
    );
    expect(blockEnded(tester), isNull);
  });

  testWidgets('not said for a session paused before the gap (it stood '
      'still)', (tester) async {
    await leftOpen(
      tester,
      paused: true,
      last: DateTime(2026, 5, 4, 9, 10),
      now: DateTime(2026, 5, 4, 11),
    );
    expect(find.text('Keep it paused'), findsOneWidget);
    expect(blockEnded(tester), isNull);
  });

  testWidgets('a block that ends while the question is open: said at that '
      'moment', (tester) async {
    // Asleep from 9:10 to 9:20; the 25 minutes end at 9:25, asked about.
    await leftOpen(
      tester,
      last: DateTime(2026, 5, 4, 9, 10),
      now: DateTime(2026, 5, 4, 9, 20),
    );
    expect(blockEnded(tester), isNull);
    clock = DateTime(2026, 5, 4, 9, 24, 59);
    await tester.pump(const Duration(minutes: 4, seconds: 59));
    expect(blockEnded(tester), isNull);
    clock = DateTime(2026, 5, 4, 9, 25);
    await tester.pump(const Duration(seconds: 1));
    expect(blockEnded(tester), 'The 25-minute block ended during this time.');
    await tester.tap(find.byKey(const Key('focus-recovery-end')));
    await settleApp(tester);
    expect(find.byKey(const Key('focus-recovery')), findsNothing);
  });

  testWidgets('closed before the end: its timer goes with it', (tester) async {
    await leftOpen(
      tester,
      last: DateTime(2026, 5, 4, 9, 10),
      now: DateTime(2026, 5, 4, 9, 20),
    );
    await tester.tap(find.byKey(const Key('focus-recovery-end')));
    await settleApp(tester);
    expect(find.byKey(const Key('focus-recovery')), findsNothing);
    clock = DateTime(2026, 5, 4, 9, 30);
    await tester.pump(const Duration(minutes: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('not said when it ended before the last sign of life (it was '
      'announced then)', (tester) async {
    await leftOpen(
      tester,
      last: DateTime(2026, 5, 4, 9, 40),
      now: DateTime(2026, 5, 4, 11),
    );
    expect(blockEnded(tester), isNull);
  });

  for (final MapEntry(key: length, value: title) in titles.entries) {
    testWidgets('2x text at 1100x700, a block ended meanwhile, a $length '
        'title: the sentence fits and can be reached', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await leftOpen(
        tester,
        title: title,
        mode: FocusMode.custom,
        minutes: 150,
        last: DateTime(2026, 5, 4, 9, 40),
        now: DateTime(2026, 5, 5, 11, 30),
        size: const Size(1100, 700),
      );
      expect(tester.takeException(), isNull);
      const window = Rect.fromLTWH(0, 0, 1100, 700);
      for (final key in [
        'focus-recovery-block-ended',
        'focus-recovery-last',
        'focus-recovery-end',
      ]) {
        final it = find.byKey(Key(key), skipOffstage: false);
        await tester.ensureVisible(it);
        await tester.pump();
        final r = tester.getRect(it);
        expect(window.contains(r.topLeft), isTrue, reason: '$key $r');
        expect(window.contains(r.bottomRight), isTrue, reason: '$key $r');
      }
      expect(
        blockEnded(tester),
        'The 2-hour 30-minute block ended during this time.',
      );
      expect(tester.takeException(), isNull);
    });
  }
}
