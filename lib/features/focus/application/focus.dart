import 'dart:async';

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

/// What the next session will be: its mode, its length when custom, its
/// task (or none) and, without a task, the side it goes to.
class FocusSetup {
  const FocusSetup({
    this.mode = FocusMode.pomodoro,
    this.customMinutes = 50,
    this.task,
    this.environment,
  });

  final FocusMode mode;
  final int customMinutes;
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
    Task? Function()? task,
    LifeEnvironment? Function()? environment,
  }) => FocusSetup(
    mode: mode ?? this.mode,
    customMinutes: customMinutes ?? this.customMinutes,
    task: task == null ? this.task : task(),
    environment: environment == null ? this.environment : environment(),
  );
}

/// Custom sessions run from 1 minute to 10 hours.
const customMinutesRange = (min: 1, max: 600);

/// The next session's setup, kept while the app runs (Ctrl+Shift+F starts
/// what the Focus page has set up).
class FocusSetupController extends Notifier<FocusSetup> {
  @override
  FocusSetup build() => const FocusSetup();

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
/// (not while paused), so a quit or a crash can be recovered to where it
/// really stopped. Kept alive by the shell, so it runs on every page and
/// while the window is hidden in the tray.
final focusHeartbeatProvider = Provider<void>((ref) {
  final open = ref.watch(
    focusRunningProvider.select(
      (a) => a.value == null ? null : (a.value!.session.id, a.value!.paused),
    ),
  );
  if (open == null || open.$2) return;
  final repo = ref.read(focusRepositoryProvider);
  final timer = Timer.periodic(focusHeartbeatEvery, (_) {
    repo.heartbeat(open.$1).catchError((Object e, StackTrace st) {
      log.error('focus heartbeat failed', e, st);
      return false;
    });
  });
  ref.onDispose(timer.cancel);
});

/// A session found open at launch, waiting for the user to say what to do
/// with it; null once dealt with (or when there was none). Read once: a
/// session started after launch is never offered.
class FocusRecoveryController extends AsyncNotifier<FocusEntry?> {
  @override
  Future<FocusEntry?> build() => ref.read(focusRepositoryProvider).running();

  /// The choice was made (or the session is gone).
  void resolved() => state = const AsyncData(null);
}

final focusRecoveryProvider =
    AsyncNotifierProvider<FocusRecoveryController, FocusEntry?>(
      FocusRecoveryController.new,
    );
