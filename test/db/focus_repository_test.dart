import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late FocusRepository focus;
  late TaskRepository tasks;
  // The injected clock: tests move it by hand.
  var now = DateTime.utc(2026, 5, 4, 9);
  void wait(Duration d) => now = now.add(d);

  setUp(() {
    db = newTestDatabase();
    now = DateTime(2026, 5, 4, 9);
    focus = FocusRepository(db, clock: () => now);
    tasks = TaskRepository(db, ActivityRepository(db));
  });
  tearDown(() => db.close());

  Future<String> startPomodoro({String? taskId}) => focus.start(
    mode: FocusMode.pomodoro,
    plannedMinutes: 25,
    taskId: taskId,
    env: LifeEnvironment.work,
  );

  test('start: an open session, with or without a task', () async {
    final id = await startPomodoro();
    final r = await focus.running();
    expect(r!.session.id, id);
    expect(r.session.startedAt, now);
    expect(r.session.endedAt, isNull);
    expect(r.session.plannedMinutes, 25);
    expect(r.taskTitle, isNull);
    expect(r.paused, isFalse);
  });

  test('a stopwatch has no planned length', () async {
    await focus.start(
      mode: FocusMode.stopwatch,
      plannedMinutes: 25,
      env: LifeEnvironment.personal,
    );
    expect((await focus.running())!.session.plannedMinutes, isNull);
  });

  test('start refuses a second session, saying what to do', () async {
    final first = await startPomodoro();
    await expectLater(
      startPomodoro(),
      throwsA(
        isA<FocusAlreadyRunning>().having(
          (e) => e.toString(),
          'message',
          contains('Stop it first'),
        ),
      ),
    );
    expect((await focus.running())!.session.id, first);
    expect(await db.select(db.focusSessions).get(), hasLength(1));
  });

  test('pause and resume: the paused span is left out', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 10));
    expect(await focus.pause(id), FocusChange.done);
    expect(await focus.pause(id), FocusChange.repeat, reason: 'already paused');
    final paused = (await focus.running())!;
    expect(paused.pausedAt, now);
    wait(const Duration(minutes: 7));
    // The clock stands still while paused.
    expect(paused.focusedAt(now), const Duration(minutes: 10));
    expect(await focus.resume(id), FocusChange.done);
    expect(await focus.resume(id), FocusChange.repeat, reason: 'not paused');
    wait(const Duration(minutes: 5));
    final r = (await focus.running())!;
    expect(r.paused, isFalse);
    expect(r.session.pausedSeconds, 7 * 60);
    expect(r.focusedAt(now), const Duration(minutes: 15));
    expect(r.session.interruptions, 0, reason: 'a pause is no interruption');
  });

  test(
    'a pause survives a restart (a new repository on the same data)',
    () async {
      final id = await startPomodoro();
      wait(const Duration(minutes: 3));
      await focus.pause(id);
      final again = FocusRepository(db, clock: () => now);
      wait(const Duration(hours: 2));
      final r = (await again.running())!;
      expect(r.pausedAt, isNotNull);
      expect(r.focusedAt(now), const Duration(minutes: 3));
      await again.resume(id);
      expect((await again.running())!.session.pausedSeconds, 2 * 3600);
    },
  );

  test('interruptions count up', () async {
    final id = await startPomodoro();
    await focus.addInterruption(id);
    await focus.addInterruption(id);
    expect((await focus.running())!.session.interruptions, 2);
  });

  test('stop: kept from a minute up, with notes', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 25));
    final result = await focus.stop(id, notes: '  wrote the outline ');
    expect(result!.outcome, FocusStopOutcome.kept);
    expect(result.focused, const Duration(minutes: 25));
    expect(await focus.running(), isNull);
    final s = (await db.select(db.focusSessions).get()).single;
    expect(s.endedAt, now);
    expect(s.notes, 'wrote the outline');
    expect(await focus.stop(id), isNull, reason: 'already stopped');
  });

  test('stop under a minute throws the session away', () async {
    final id = await startPomodoro();
    wait(const Duration(seconds: 59));
    final result = await focus.stop(id);
    expect(result!.outcome, FocusStopOutcome.thrownAway);
    expect(await db.select(db.focusSessions).get(), isEmpty);
  });

  test('stop while paused ends the pause at the stop', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 20));
    await focus.pause(id);
    wait(const Duration(minutes: 30));
    final result = await focus.stop(id);
    expect(result!.focused, const Duration(minutes: 20));
    final s = (await db.select(db.focusSessions).get()).single;
    expect(s.pausedSeconds, 30 * 60);
    expect(
      await db.select(db.settings).get(),
      isEmpty,
      reason: 'the pause is cleared',
    );
  });

  test('recover: end at the last sign of life', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 1));
    await focus.heartbeat(id);
    wait(const Duration(minutes: 1));
    await focus.heartbeat(id);
    final alive = now;
    // The app was quit; it opens again the next morning.
    wait(const Duration(hours: 14));
    final open = (await focus.running())!;
    expect(open.lastActive, alive);
    final result = await focus.stop(id, at: open.lastActive);
    expect(result!.outcome, FocusStopOutcome.kept);
    expect(result.focused, const Duration(minutes: 2));
  });

  test('recover a paused session: it ends where it was paused', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 12));
    await focus.pause(id);
    final pausedAt = now;
    wait(const Duration(hours: 3));
    final open = (await focus.running())!;
    expect(open.lastActive, pausedAt);
    final result = await focus.stop(id, at: open.lastActive);
    expect(result!.focused, const Duration(minutes: 12));
  });

  test('discard removes it; restore puts it back with its pause', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 4));
    await focus.pause(id);
    final gone = await focus.discard(id);
    expect(gone!.session.id, id);
    expect(gone.pausedAt, isNotNull);
    expect(await focus.running(), isNull);
    expect(await db.select(db.settings).get(), isEmpty);
    expect(await focus.discard(id), isNull, reason: 'already gone');

    expect(await focus.restore(gone.session, pausedAt: gone.pausedAt), isTrue);
    final back = (await focus.running())!;
    expect(back.session.id, id);
    expect(back.pausedAt, gone.pausedAt);
    expect(
      await focus.restore(gone.session, pausedAt: gone.pausedAt),
      isTrue,
      reason: 'putting it back twice is harmless',
    );
    expect(await db.select(db.focusSessions).get(), hasLength(1));
  });

  test(
    'discard leaves a session that has already ended (saved) alone',
    () async {
      final id = await startPomodoro();
      wait(const Duration(minutes: 12));
      await focus.stop(id);
      final saved = await db.select(db.focusSessions).getSingle();
      expect(await focus.discard(id), isNull);
      expect(await db.select(db.focusSessions).getSingle(), saved);
    },
  );

  test('restore refuses an open session when another has started', () async {
    final id = await startPomodoro();
    final gone = (await focus.discard(id))!;
    await startPomodoro();
    expect(await focus.restore(gone.session), isFalse);
  });

  test('heartbeat and interruptions only touch an open session', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 2));
    await focus.stop(id);
    expect(await focus.heartbeat(id), isFalse);
    expect(await focus.addInterruption(id), FocusChange.ended);
    expect(await focus.pause(id), FocusChange.ended);
    expect(await focus.resume(id), FocusChange.ended);
  });

  test('the day: finished sessions by start, latest first, per side, with '
      'their task (a deleted one says so)', () async {
    final t = await tasks.create(
      title: 'Write the report',
      environment: LifeEnvironment.work,
    );
    final day = DateTime(2026, 5, 4);
    // Yesterday, crossing midnight into today: yesterday's.
    now = DateTime(2026, 5, 3, 23, 50);
    final late = await startPomodoro();
    wait(const Duration(minutes: 30));
    await focus.stop(late);
    // Today, two sessions.
    now = DateTime(2026, 5, 4, 9);
    final a = await startPomodoro(taskId: t);
    wait(const Duration(minutes: 25));
    await focus.stop(a);
    wait(const Duration(minutes: 5));
    final b = await focus.start(
      mode: FocusMode.stopwatch,
      env: LifeEnvironment.personal,
    );
    wait(const Duration(minutes: 40));
    await focus.stop(b);
    // Running now: not in the list.
    await startPomodoro();

    final all = await focus.watchDay(day).first;
    expect([for (final e in all) e.session.id], [b, a]);
    expect(all.last.taskTitle, 'Write the report');
    expect(all.last.taskDeleted, isFalse);

    final work = await focus
        .watchDay(day, environment: LifeEnvironment.work)
        .first;
    expect([for (final e in work) e.session.id], [a]);

    final yesterday = await focus.watchDay(DateTime(2026, 5, 3)).first;
    expect([for (final e in yesterday) e.session.id], [late]);

    await tasks.softDelete([t]);
    final after = await focus.watchDay(day).first;
    expect(after.last.taskDeleted, isTrue);
  });

  test('watchRunning follows start, pause and stop', () async {
    final seen = <bool?>[];
    final sub = focus.watchRunning().listen((r) => seen.add(r?.paused));
    await pumpEventQueue();
    final id = await startPomodoro();
    await pumpEventQueue();
    await focus.pause(id);
    await pumpEventQueue();
    wait(const Duration(minutes: 5));
    await focus.stop(id);
    await pumpEventQueue();
    await sub.cancel();
    expect(seen.first, isNull);
    expect(seen, containsAllInOrder([null, false, true, null]));
  });

  test('undo a kept stop: open again, paused as it was', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 10));
    await focus.pause(id);
    final pausedAt = now;
    wait(const Duration(minutes: 2));
    final r = (await focus.stop(id))!;
    expect(r.outcome, FocusStopOutcome.kept);
    expect(r.before.endedAt, isNull);
    expect(r.pausedAt, pausedAt);
    expect(await focus.restore(r.before, pausedAt: r.pausedAt), isTrue);
    final back = (await focus.running())!;
    expect(back.session.id, id);
    expect(back.pausedAt, pausedAt);
    expect(back.session.pausedSeconds, 0);
    expect(back.focusedAt(now), const Duration(minutes: 10));
  });

  test('undo a stop under a minute brings the row back', () async {
    final id = await startPomodoro();
    wait(const Duration(seconds: 20));
    final r = (await focus.stop(id))!;
    expect(r.outcome, FocusStopOutcome.thrownAway);
    expect(await focus.restore(r.before, pausedAt: r.pausedAt), isTrue);
    expect((await focus.running())!.session.id, id);
  });

  test('undo a stop is refused when another session has started', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 5));
    final r = (await focus.stop(id))!;
    final other = await startPomodoro();
    expect(await focus.restore(r.before, pausedAt: r.pausedAt), isFalse);
    expect((await focus.running())!.session.id, other);
    final s = await (db.select(
      db.focusSessions,
    )..where((f) => f.id.equals(id))).getSingle();
    expect(s.endedAt, isNotNull, reason: 'the stopped one stays stopped');
  });

  test(
    'start or stop: two quick calls start, then stop the same session',
    () async {
      final results = await Future.wait([
        focus.startOrStop(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          env: LifeEnvironment.work,
        ),
        focus.startOrStop(
          mode: FocusMode.pomodoro,
          plannedMinutes: 25,
          env: LifeEnvironment.work,
        ),
      ]);
      final started = results.first.started;
      expect(started, isNotNull);
      expect(results.first.stopped, isNull);
      expect(results.last.started, isNull);
      expect(results.last.stopped!.before.id, started);
      expect(results.last.stopped!.outcome, FocusStopOutcome.thrownAway);
      expect(await focus.running(), isNull);
    },
  );

  test('start takes the task as it is now: its side and project', () async {
    final t = await tasks.create(
      title: 'Plan the move',
      environment: LifeEnvironment.work,
    );
    // Moved to Personal after it was picked: the session follows the task.
    await (db.update(db.tasks)..where((x) => x.id.equals(t))).write(
      const TasksCompanion(environment: Value(LifeEnvironment.personal)),
    );
    await focus.start(
      mode: FocusMode.pomodoro,
      plannedMinutes: 25,
      taskId: t,
      env: LifeEnvironment.work,
    );
    final r = (await focus.running())!;
    expect(r.session.environment, LifeEnvironment.personal);
    expect(r.session.taskId, t);
  });

  test('start refuses a deleted task, saying what to do', () async {
    final t = await tasks.create(
      title: 'Plan the move',
      environment: LifeEnvironment.work,
    );
    await tasks.softDelete([t]);
    await expectLater(
      focus.start(
        mode: FocusMode.pomodoro,
        plannedMinutes: 25,
        taskId: t,
        env: LifeEnvironment.work,
      ),
      throwsA(
        isA<FocusTaskGone>().having(
          (e) => e.toString(),
          'message',
          'That task was deleted. Pick another or focus without a task.',
        ),
      ),
    );
    expect(await focus.running(), isNull);
  });

  test('hold: a pause put at the last sign of life; cancelling it counts '
      'the gap', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 5));
    await focus.heartbeat(id);
    final alive = now;
    wait(const Duration(hours: 8)); // the PC slept
    expect(await focus.hold(id, alive), isTrue);
    expect(await focus.hold(id, alive), isFalse, reason: 'already held');
    final held = (await focus.running())!;
    expect(held.pausedAt, alive);
    expect(held.focusedAt(now), const Duration(minutes: 5));
    // Keep running: the 8 hours count.
    expect(await focus.cancelPause(id), isTrue);
    final kept = (await focus.running())!;
    expect(kept.paused, isFalse);
    expect(kept.session.pausedSeconds, 0);
    expect(kept.focusedAt(now), const Duration(hours: 8, minutes: 5));
    expect(kept.session.updatedAt, now, reason: 'alive again');
  });

  test('hold leaves a session the user paused alone', () async {
    final id = await startPomodoro();
    wait(const Duration(minutes: 5));
    await focus.pause(id);
    final pausedAt = now;
    wait(const Duration(hours: 1));
    expect(await focus.hold(id, now), isFalse);
    expect((await focus.running())!.pausedAt, pausedAt);
  });

  test('a custom length outside 1 to 600 minutes is refused in the '
      'repository, whatever the screen thought', () async {
    for (final bad in [0, 601, null]) {
      await expectLater(
        focus.start(
          mode: FocusMode.custom,
          plannedMinutes: bad,
          env: LifeEnvironment.work,
        ),
        throwsA(isA<FocusLengthInvalid>()),
        reason: '$bad minutes',
      );
      await expectLater(
        focus.startOrStop(
          mode: FocusMode.custom,
          plannedMinutes: bad,
          env: LifeEnvironment.work,
        ),
        throwsA(isA<FocusLengthInvalid>()),
      );
    }
    expect(await focus.running(), isNull);
    // With one running, the same call stops it: the length doesn't matter.
    final id = await startPomodoro();
    wait(const Duration(minutes: 2));
    final r = await focus.startOrStop(
      mode: FocusMode.custom,
      plannedMinutes: 0,
      env: LifeEnvironment.work,
    );
    expect(r.stopped!.before.id, id);
    // A stopwatch has no length to check.
    expect(
      await focus.start(mode: FocusMode.stopwatch, env: LifeEnvironment.work),
      isNotNull,
    );
  });

  group('watchTaskFocus', () {
    late String task;
    late String other;

    setUp(() async {
      task = await tasks.create(
        title: 'Website relaunch',
        environment: LifeEnvironment.work,
      );
      other = await tasks.create(
        title: 'Plan the move',
        environment: LifeEnvironment.personal,
      );
    });

    /// A finished session on [taskId]: [focused] of work, with [paused]
    /// of pause in the middle.
    Future<String> session(
      String? taskId,
      Duration focused, {
      Duration paused = Duration.zero,
    }) async {
      final id = await startPomodoro(taskId: taskId);
      wait(focused ~/ 2);
      if (paused > Duration.zero) {
        await focus.pause(id);
        wait(paused);
        await focus.resume(id);
      }
      wait(focused - focused ~/ 2);
      await focus.stop(id);
      wait(const Duration(minutes: 5));
      return id;
    }

    test('adds up the task\'s finished sessions, pauses left out', () async {
      await session(task, const Duration(minutes: 25));
      await session(
        task,
        const Duration(minutes: 45),
        paused: const Duration(minutes: 20),
      );
      expect(
        await focus.watchTaskFocus(task).first,
        const Duration(minutes: 70),
      );
    });

    test('nothing focused is zero', () async {
      expect(await focus.watchTaskFocus(task).first, Duration.zero);
    });

    test(
      'other tasks\' sessions and those without a task do not count',
      () async {
        await session(task, const Duration(minutes: 10));
        await session(other, const Duration(minutes: 30));
        await session(null, const Duration(minutes: 40));
        expect(
          await focus.watchTaskFocus(task).first,
          const Duration(minutes: 10),
        );
        expect(
          await focus.watchTaskFocus(other).first,
          const Duration(minutes: 30),
        );
      },
    );

    test('a discarded session does not count', () async {
      await session(task, const Duration(minutes: 10));
      // Discard is for a session still open: one that has ended is kept.
      final gone = await startPomodoro(taskId: task);
      wait(const Duration(minutes: 30));
      await focus.discard(gone);
      expect(
        await focus.watchTaskFocus(task).first,
        const Duration(minutes: 10),
      );
    });

    test('a running session does not count, paused or not', () async {
      await session(task, const Duration(minutes: 10));
      final id = await startPomodoro(taskId: task);
      wait(const Duration(minutes: 15));
      expect(
        await focus.watchTaskFocus(task).first,
        const Duration(minutes: 10),
      );
      await focus.pause(id);
      expect(
        await focus.watchTaskFocus(task).first,
        const Duration(minutes: 10),
      );
    });

    test('a session whose stop was undone does not count while it is open '
        'again', () async {
      await session(task, const Duration(minutes: 10));
      final id = await startPomodoro(taskId: task);
      wait(const Duration(minutes: 20));
      final r = (await focus.stop(id))!;
      expect(
        await focus.watchTaskFocus(task).first,
        const Duration(minutes: 30),
      );
      expect(await focus.restore(r.before, pausedAt: r.pausedAt), isTrue);
      expect(
        await focus.watchTaskFocus(task).first,
        const Duration(minutes: 10),
      );
    });

    test('re-emits when a session on the task stops, and not for a '
        'heartbeat', () async {
      await session(task, const Duration(minutes: 10));
      final seen = <Duration>[];
      final sub = focus.watchTaskFocus(task).listen(seen.add);
      await pumpEventQueue();
      final id = await startPomodoro(taskId: task);
      await pumpEventQueue();
      wait(const Duration(minutes: 1));
      await focus.heartbeat(id);
      await pumpEventQueue();
      wait(const Duration(minutes: 24));
      await focus.stop(id);
      await pumpEventQueue();
      await sub.cancel();
      expect(seen, [const Duration(minutes: 10), const Duration(minutes: 35)]);
    });
  });
}
