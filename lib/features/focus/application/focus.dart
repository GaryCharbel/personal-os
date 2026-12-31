import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/focus_repository.dart';
import '../../../domain/services/focus_clock.dart';
import '../../../services/logger.dart';
import '../../capture/application/capture.dart';

/// The open focus session, live; null when none is running. App-wide (not
/// tied to the Focus page): the shortcut and the heartbeat use it too.
final focusRunningProvider = StreamProvider<FocusEntry?>(
  (ref) => ref.watch(focusRepositoryProvider).watchRunning(),
);

/// Today's finished sessions in the current Work/Personal view.
final focusTodayProvider = StreamProvider.autoDispose<List<FocusEntry>>(
  (ref) => ref
      .watch(focusRepositoryProvider)
      .watchDay(
        ref.watch(todayProvider),
        environment: ref.watch(environmentFilterProvider).environment,
      ),
);

/// The set-up's task as it is now (null once it's gone), so the set-up
/// shows its current title and side, and drops it when it's deleted.
final focusSetupTaskProvider = StreamProvider.autoDispose.family<Task?, String>(
  (ref, id) => ref.watch(taskRepositoryProvider).watchTask(id),
);

/// What the next session will be: its mode, its length when custom, the
/// Pomodoro length from Settings, its task (or none) and, without a task,
/// the side it goes to.
class FocusSetup {
  const FocusSetup({
    this.mode = FocusMode.pomodoro,
    this.customMinutes = 50,
    this.pomodoroMinutes = defaultPomodoroMinutes,
    this.task,
    this.environment,
  });

  final FocusMode mode;
  final int customMinutes;

  /// The length of a Pomodoro block, as chosen in Settings.
  final int pomodoroMinutes;
  final Task? task;

  /// Chosen side for a session without a task; null follows the view.
  final LifeEnvironment? environment;

  /// The planned length for [mode] (null for a stopwatch).
  int? get plannedMinutes => switch (mode) {
    FocusMode.pomodoro => pomodoroMinutes,
    FocusMode.custom => customMinutes,
    FocusMode.stopwatch => null,
  };

  FocusSetup copyWith({
    FocusMode? mode,
    int? customMinutes,
    int? pomodoroMinutes,
    Task? Function()? task,
    LifeEnvironment? Function()? environment,
  }) => FocusSetup(
    mode: mode ?? this.mode,
    customMinutes: customMinutes ?? this.customMinutes,
    pomodoroMinutes: pomodoroMinutes ?? this.pomodoroMinutes,
    task: task == null ? this.task : task(),
    environment: environment == null ? this.environment : environment(),
  );
}

/// The next session's setup, kept while the app runs (Ctrl+Shift+F starts
/// what the Focus page has set up). The Pomodoro length follows Settings:
/// read once here and updated in place when it changes, so a change keeps
/// the chosen task, mode and side (watching settings would rebuild the
/// setup and lose them). A running session keeps the length it started
/// with: it's stored on the session.
class FocusSetupController extends Notifier<FocusSetup> {
  @override
  FocusSetup build() {
    ref.listen(
      settingsProvider.select((s) => pomodoroLength(s.pomodoroMinutes)),
      (_, minutes) => state = state.copyWith(pomodoroMinutes: minutes),
    );
    return FocusSetup(
      pomodoroMinutes: pomodoroLength(
        ref.read(settingsProvider).pomodoroMinutes,
      ),
    );
  }

  void set(FocusSetup Function(FocusSetup s) change) => state = change(state);
}

final focusSetupProvider = NotifierProvider<FocusSetupController, FocusSetup>(
  FocusSetupController.new,
);

/// The side a session started now goes to: its task's; else the one picked
/// on the page; else the current view; else the capture default.
final focusEnvironmentProvider = Provider<LifeEnvironment>((ref) {
  final setup = ref.watch(focusSetupProvider);
  return setup.task?.environment ??
      setup.environment ??
      ref.watch(captureEnvironmentProvider);
});

/// How often an open, running session is stamped as alive.
const focusHeartbeatEvery = Duration(minutes: 1);

/// Stamps the open session as alive about once a minute while it runs
/// (not while paused, and not while the user is being asked about it), so
/// a quit, a crash or a sleep can be recovered to where it really stopped.
/// Each beat first looks for a gap ([sleepGap]): after the PC slept, the
/// first beat on waking finds it and asks, instead of counting it. The app
/// coming back to the front checks too. Kept alive by the shell, so it
/// runs on every page and while the window is hidden in the tray.
final focusHeartbeatProvider = Provider<void>((ref) {
  final asking = ref.watch(
    focusRecoveryProvider.select((a) => a.isLoading || a.value != null),
  );
  final open = ref.watch(
    focusRunningProvider.select(
      (a) => a.value == null ? null : (a.value!.session.id, a.value!.paused),
    ),
  );
  if (asking || open == null || open.$2) return;
  final repo = ref.read(focusRepositoryProvider);
  final recovery = ref.read(focusRecoveryProvider.notifier);
  Future<void> beat() async {
    try {
      if (await recovery.checkGap()) return;
      await repo.heartbeat(open.$1);
    } on Object catch (e, st) {
      log.error('focus heartbeat failed', e, st);
    }
  }

  final timer = Timer.periodic(focusHeartbeatEvery, (_) => beat());
  final lifecycle = AppLifecycleListener(onResume: recovery.checkGap);
  ref.onDispose(() {
    timer.cancel();
    lifecycle.dispose();
  });
});

/// A session to ask the user about: found open at launch, or gone quiet
/// for longer than [sleepGapThreshold] while the app ran (the PC slept).
class FocusRecoveryPrompt {
  const FocusRecoveryPrompt({
    required this.entry,
    required this.held,
    required this.afterGap,
  });

  /// The session as it is while the question is open: held (paused) at
  /// its last activity, so nothing more counts meanwhile.
  final FocusEntry entry;

  /// The pause is ours (it was running): "Keep running" drops it and the
  /// time since counts. False when the user had paused it: it stays paused.
  final bool held;

  /// Found by the gap check while running (not at launch).
  final bool afterGap;

  /// Whether the session's Pomodoro or custom block reached its length in
  /// the time asked about: after its last sign of life, by [now]. Only for
  /// a session that was running (held by the question); a stopwatch has no
  /// block, and one the user paused stood still.
  bool blockEndedBy(DateTime now) {
    final end = blockEndInGap;
    return end != null && !end.isAfter(now);
  }

  /// When the block reaches (or reached) its length if the time asked about
  /// counts, as "Keep running" would have it; null when that isn't after
  /// its last sign of life (it ended before, and was announced then), for a
  /// stopwatch, and for a session the user paused.
  DateTime? get blockEndInGap {
    if (!held) return null;
    final s = entry.session;
    final end = blockEndsAt(
      mode: s.mode,
      plannedMinutes: s.plannedMinutes,
      startedAt: s.startedAt,
      pausedSeconds: s.pausedSeconds,
      endedAt: s.endedAt,
    );
    return end != null && end.isAfter(entry.lastActive) ? end : null;
  }

  /// What "Keep running" adds at [now]; zero for a session the user paused.
  Duration gapAt(DateTime now) {
    final since = entry.pausedAt;
    if (!held || since == null) return Duration.zero;
    final gap = now.difference(since);
    return gap.isNegative ? Duration.zero : gap;
  }
}

/// The session to ask about, or null when there's none (or it was dealt
/// with). Built once at launch; [checkGap] raises one later. Never stops a
/// session by itself.
class FocusRecoveryController extends AsyncNotifier<FocusRecoveryPrompt?> {
  @override
  Future<FocusRecoveryPrompt?> build() async {
    final open = await ref.read(focusRepositoryProvider).running();
    return open == null ? null : _hold(open, afterGap: false);
  }

  /// Holds [e] and returns the question to ask, or null when there's
  /// nothing to ask any more: it was stopped (and maybe another started)
  /// at that very moment, so a question (and its Discard) must not be
  /// about a session already saved.
  Future<FocusRecoveryPrompt?> _hold(
    FocusEntry e, {
    required bool afterGap,
  }) async {
    final repo = ref.read(focusRepositoryProvider);
    final held = !e.paused && await repo.hold(e.session.id, e.lastActive);
    final now = await repo.running();
    if (now == null || now.session.id != e.session.id) return null;
    return FocusRecoveryPrompt(entry: now, held: held, afterGap: afterGap);
  }

  bool _checking = false;

  /// Whether the running session has gone quiet for longer than
  /// [sleepGapThreshold]: then it's held at its last sign of life and the
  /// user is asked. True when a prompt is up (new or already there).
  Future<bool> checkGap() async {
    if (state.isLoading || state.value != null) return true;
    // One check at a time; meanwhile the heartbeat mustn't stamp the
    // session alive (it would hide the gap being looked at).
    if (_checking) return true;
    _checking = true;
    try {
      final e = await ref.read(focusRepositoryProvider).running();
      if (e == null || e.paused) return false;
      final now = ref.read(focusClockProvider)();
      if (sleepGap(lastAlive: e.session.updatedAt, now: now) == null) {
        return false;
      }
      final prompt = await _hold(e, afterGap: true);
      if (prompt == null) return false;
      if (ref.mounted) state = AsyncData(prompt);
      return true;
    } finally {
      _checking = false;
    }
  }

  /// The choice was made (or the session is gone).
  void resolved() => state = const AsyncData(null);
}

final focusRecoveryProvider =
    AsyncNotifierProvider<FocusRecoveryController, FocusRecoveryPrompt?>(
      FocusRecoveryController.new,
    );
