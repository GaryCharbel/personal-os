import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/repositories/focus_repository.dart';
import '../domain/services/focus_clock.dart';
import '../features/focus/application/focus.dart';
import '../features/focus/application/focus_actions.dart';
import '../services/desktop/tray_service.dart';
import '../services/logger.dart';
import 'providers.dart';

/// The longest task title the tray's focus line shows, "…" included.
const trayTaskTitleMax = 28;

/// The id of the notification a stop from the tray shows (one at a time:
/// a newer one replaces it).
const trayFocusNotificationId = 41;

/// The tray menu's line about [e] at [now], kept short and in whole minutes
/// (the menu is rebuilt when it opens or the session changes, not every
/// second): "Focusing: Website relaunch · 12 min left", "… · 3 min over"
/// past the end of a block, "… · 25 min so far" for a stopwatch, "Paused:
/// Website relaunch · 7 min focused". Time left is rounded up, time done
/// down. A long title is cut; without a task (or with a deleted one) it
/// names none. Pure.
String trayFocusLabel(FocusEntry e, DateTime now) {
  final s = e.session;
  final focused = e.focusedAt(now);
  final left = remaining(
    mode: s.mode,
    plannedMinutes: s.plannedMinutes,
    focused: focused,
  );
  final task = e.taskDeleted ? null : e.taskTitle;
  final String head;
  if (task == null) {
    head = e.paused ? 'Focus paused' : 'Focusing';
  } else {
    head = '${e.paused ? 'Paused' : 'Focusing'}: ${_cut(task)}';
  }
  final String time;
  if (e.paused) {
    time = '${_minutes(focused.inMinutes)} focused';
  } else if (left == null) {
    time = '${_minutes(focused.inMinutes)} so far';
  } else if (left == Duration.zero) {
    final over = focused - Duration(minutes: s.plannedMinutes!);
    time = '${_minutes(over.inMinutes)} over';
  } else {
    // Rounded up: 30 seconds left is "1 min left", never "0".
    final up = (left.inSeconds + 59) ~/ 60;
    time = '${_minutes(up)} left';
  }
  return '$head · $time';
}

String _cut(String title) {
  final t = title.trim();
  if (t.length <= trayTaskTitleMax) return t;
  return '${t.substring(0, trayTaskTitleMax - 1).trimRight()}…';
}

/// "under 1 min", "12 min", "1 h", "1 h 5 min".
String _minutes(int minutes) {
  if (minutes < 1) return 'under 1 min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

/// What the tray shows for [e] at [now]; null when no session is open.
TrayFocusState? trayFocusFor(FocusEntry? e, DateTime now) => e == null
    ? null
    : (running: !e.paused, paused: e.paused, label: trayFocusLabel(e, now));

/// A notification's title and body after a stop from the tray.
typedef TrayStopNotice = ({String title, String body});

/// What the notification says after [r], a stop from the tray of a session
/// on [taskTitle] (null without a task, or when [taskDeleted]): saved, and
/// for how long, or thrown away for being under a minute. Pure.
TrayStopNotice trayStopNotice(
  FocusStopResult r, {
  String? taskTitle,
  bool taskDeleted = false,
}) {
  switch (r.outcome) {
    case FocusStopOutcome.kept:
      final on = taskTitle == null
          ? ''
          : taskDeleted
          ? ' on a deleted task'
          : ' on $taskTitle';
      return (
        title: 'Focus session saved',
        body: 'Focus session saved: ${_spoken(r.focused.inMinutes)}$on.',
      );
    case FocusStopOutcome.thrownAway:
      return (
        title: 'Focus session not saved',
        body: 'Focus stopped after under a minute, so it was not saved.',
      );
  }
}

/// The notification when a stop from the tray failed.
const TrayStopNotice trayStopFailedNotice = (
  title: 'Couldn’t stop focus',
  body:
      'The focus session is still running. Open Personal OS and stop it on '
      'the Focus page.',
);

/// "1 minute", "24 minutes", "1 hour", "2 hours 5 minutes".
String _spoken(int minutes) {
  String unit(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return unit(m, 'minute');
  return m == 0 ? unit(h, 'hour') : '${unit(h, 'hour')} ${unit(m, 'minute')}';
}

/// Keeps the tray menu in step with the open focus session and carries out
/// its Pause, Resume and Stop through the same [FocusActions] as the Focus
/// page (messages, with Undo, go to [messenger], the app-wide one). The
/// line is refreshed when the session changes, when the menu opens, and
/// once a minute while a session is open (the Linux tray opens its menu
/// itself, without telling the app). A stop from the tray also shows a
/// notification, since the window may be hidden: what was saved, or what
/// went wrong (when notifications are on in Settings).
class TrayFocusLink {
  TrayFocusLink({
    required ProviderContainer container,
    required TrayService tray,
    required ScaffoldMessengerState? Function() messenger,
  }) : _container = container,
       _tray = tray,
       _messenger = messenger;

  final ProviderContainer _container;
  final TrayService _tray;
  final ScaffoldMessengerState? Function() _messenger;

  ProviderSubscription<AsyncValue<FocusEntry?>>? _sub;
  Timer? _tick;

  DateTime _now() => _container.read(focusClockProvider)();

  FocusEntry? get _entry => _container.read(focusRunningProvider).value;

  /// Starts following the session and binds the menu's focus items.
  void start() {
    _tray.bindFocus(
      current: () => trayFocusFor(_entry, _now()),
      onStop: stop,
      onPause: pause,
      onResume: resume,
    );
    _sub = _container.listen(
      focusRunningProvider,
      (_, _) => _push(),
      fireImmediately: true,
    );
  }

  void _push() {
    final e = _entry;
    if (e == null) {
      _tick?.cancel();
      _tick = null;
    } else {
      _tick ??= Timer.periodic(const Duration(minutes: 1), (_) => _push());
    }
    final f = trayFocusFor(e, _now());
    unawaited(
      _tray.setFocus(
        running: f?.running ?? false,
        paused: f?.paused ?? false,
        label: f?.label,
      ),
    );
  }

  FocusActions? _actions() {
    final m = _messenger();
    return m == null ? null : FocusActions.on(_container, m);
  }

  Future<FocusEntry?> _open() =>
      _container.read(focusRepositoryProvider).running();

  /// Stops the open session as the Focus page's Stop does (saved with
  /// Undo; under a minute not saved), and says so in a notification.
  Future<void> stop() async {
    try {
      final e = await _open();
      if (e == null) return; // Stopped elsewhere meanwhile: nothing to do.
      final actions = _actions();
      final r = actions == null ? null : await actions.stop(e);
      if (r != null) {
        await _notify(
          trayStopNotice(r, taskTitle: e.taskTitle, taskDeleted: e.taskDeleted),
        );
        return;
      }
      // Nothing came back: stopped elsewhere at that moment, or it failed
      // (the app shows why); only a session still open is a failure.
      final still = await _open();
      if (still?.session.id == e.session.id) {
        await _notify(trayStopFailedNotice);
      }
    } on Object catch (e, st) {
      log.error('stopping focus from the tray failed', e, st);
      await _notify(trayStopFailedNotice);
    }
  }

  /// Pauses the open session.
  Future<void> pause() async {
    final e = await _openOrNull();
    if (e != null && !e.paused) await _actions()?.pause(e);
  }

  /// Resumes the open, paused session.
  Future<void> resume() async {
    final e = await _openOrNull();
    if (e != null && e.paused) await _actions()?.resume(e);
  }

  Future<FocusEntry?> _openOrNull() async {
    try {
      return await _open();
    } on Object catch (e, st) {
      log.error('reading the focus session for the tray failed', e, st);
      return null;
    }
  }

  Future<void> _notify(TrayStopNotice n) async {
    if (!_container.read(settingsProvider).notificationsEnabled) return;
    try {
      await _container
          .read(notificationServiceProvider)
          .showInfo(
            osId: trayFocusNotificationId,
            title: n.title,
            body: n.body,
            payload: 'focus',
          );
    } on Object catch (e, st) {
      log.error('focus notification from the tray failed', e, st);
    }
  }

  void dispose() {
    _sub?.close();
    _sub = null;
    _tick?.cancel();
    _tick = null;
  }
}
