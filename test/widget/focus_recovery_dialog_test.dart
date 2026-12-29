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
}
