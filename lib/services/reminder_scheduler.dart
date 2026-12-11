import 'dart:async';

import '../data/repositories/reminder_repository.dart';
import '../data/repositories/task_repository.dart';
import '../domain/models/enums.dart';
import 'logger.dart';
import 'notification_service.dart';

/// Delivers due reminders while the app runs (including minimised to tray).
///
/// The queue lives in SQLite, so nothing is lost across restarts: on start,
/// reminders that came due while the app was closed are delivered at once
/// (collapsed into a summary when there are many).
class ReminderScheduler {
  ReminderScheduler({
    required this.reminders,
    required this.tasks,
    required this.notifications,
    DateTime Function()? clock,
    this.maxIndividualMissed = 3,
    this.onOpen,
  }) : _clock = clock ?? DateTime.now;

  final ReminderRepository reminders;
  final TaskRepository tasks;
  final NotificationService notifications;
  final DateTime Function() _clock;
  final int maxIndividualMissed;

  /// Called when the user clicks a notification (bring window forward and
  /// navigate). Receives the reminder id.
  final void Function(String reminderId)? onOpen;

  Timer? _timer;
  StreamSubscription<NotificationAction>? _actionSub;
  StreamSubscription<void>? _queueSub;
  bool _replanQueued = false;
  bool _running = false;
  bool _busy = false;
  bool _enabled = true;

  /// Failed delivery attempts per queued notification. A reminder whose
  /// notification fails stays queued and is retried with a growing pause;
  /// after [maxDeliveryAttempts] it's consumed so it can't block the queue.
  final _failures = <String, int>{};
  static const maxDeliveryAttempts = 5;

  bool get enabled => _enabled;

  /// Turning notifications back on delivers what came due meanwhile.
  set enabled(bool value) {
    final resumed = value && !_enabled;
    _enabled = value;
    if (resumed && _running) unawaited(tick(startup: true));
  }

  /// Longest sleep between checks; also covers system clock changes/sleep.
  static const _maxSleep = Duration(seconds: 30);
  static const _retryBackoff = Duration(seconds: 2);

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _actionSub = notifications.actions.listen(handleAction);
    // Reminders changed elsewhere (a task rescheduled, a reminder added):
    // re-plan the next wake-up now instead of at the next periodic check.
    _queueSub = reminders.queueChanges.listen((_) => _replanSoon());
    await reminders.resyncAll();
    await tick(startup: true);
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    unawaited(_actionSub?.cancel());
    unawaited(_queueSub?.cancel());
  }

  /// One re-plan for a burst of changes; none while a tick runs (it re-plans
  /// when it finishes).
  void _replanSoon() {
    if (_busy || _replanQueued || !_running) return;
    _replanQueued = true;
    scheduleMicrotask(() {
      _replanQueued = false;
      if (_running && !_busy) poke();
    });
  }

  /// Delivers everything that's due, then sleeps until the next due item.
  ///
  /// While notifications are switched off nothing is consumed: due reminders
  /// stay queued and are delivered (collapsed if many) when they come back on.
  Future<void> tick({bool startup = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      if (!_enabled) return;
      final now = _clock();
      final due = await reminders.dueAt(now);
      if (due.isEmpty) return;
      final collapse = startup && due.length > maxIndividualMissed;
      if (collapse) {
        await _guard(
          'missed summary',
          () => notifications.showInfo(
            osId: 1,
            title: 'You missed ${due.length} reminders',
            body: due.take(4).map((d) => '• ${d.reminder.title}').join('\n'),
            payload: 'reminders',
          ),
        );
      }
      var failed = 0;
      for (final d in due) {
        // Each delivery is isolated: one failing notification must never
        // block the reminders queued behind it.
        if (!collapse) {
          final ok = await _guard(
            'show reminder',
            () => notifications.showReminder(
              osId: d.queued.osId,
              reminderId: d.reminder.id,
              title: d.reminder.title,
              body: _body(d, now),
            ),
          );
          if (!ok) {
            failed++;
            final attempts = (_failures[d.queued.id] ?? 0) + 1;
            if (attempts < maxDeliveryAttempts) {
              // Not shown: keep it queued and try again shortly.
              _failures[d.queued.id] = attempts;
              continue;
            }
            log.warn('reminder notification gave up', null, {
              'reminder': d.reminder.id,
              'attempts': attempts,
            });
          }
        }
        _failures.remove(d.queued.id);
        await _guard('mark delivered', () => reminders.markDelivered(d, now));
      }
      log.info('reminders delivered', {
        'count': due.length,
        'failed': failed,
        'startup': startup,
      });
    } on Object catch (e, st) {
      log.error('reminder tick failed', e, st);
    } finally {
      _busy = false;
      await _scheduleNext();
    }
  }

  /// Runs [op], logging instead of throwing. Returns false on failure.
  Future<bool> _guard(String what, Future<void> Function() op) async {
    try {
      await op();
      return true;
    } on Object catch (e, st) {
      log.error('reminder $what failed', e, st);
      return false;
    }
  }

  String? _body(DueNotification d, DateTime now) {
    final late = now.difference(d.queued.fireAt);
    final parts = [
      if (d.reminder.notes.isNotEmpty) d.reminder.notes,
      if (late > const Duration(minutes: 5)) 'Missed while the app was closed',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Future<void> _scheduleNext() async {
    _timer?.cancel();
    if (!_running) return;
    var wait = _maxSleep;
    try {
      final next = _enabled ? await reminders.nextPendingAt() : null;
      if (next != null) {
        final until = next.difference(_clock());
        // Still past due after a tick means delivery failed: back off
        // (longer after each failure) instead of spinning.
        if (until < wait) wait = until.isNegative ? _backoff() : until;
      }
    } on Object catch (e, st) {
      // Never leave the scheduler without a timer: try again shortly.
      log.error('reminder scheduling failed', e, st);
      wait = _retryBackoff;
    }
    // Re-check after the await: stop() may have run, and a concurrent call
    // may already have armed a timer.
    _timer?.cancel();
    if (!_running) return;
    _timer = Timer(wait + const Duration(milliseconds: 50), tick);
  }

  Duration _backoff() {
    final worst = _failures.values.fold(1, (a, b) => b > a ? b : a);
    final pause = _retryBackoff * (1 << (worst - 1));
    return pause < _maxSleep ? pause : _maxSleep;
  }

  /// Call after anything that may change the next due time.
  void poke() => unawaited(_scheduleNext());

  Future<void> handleAction(NotificationAction a) async {
    try {
      switch (a.kind) {
        case NotificationActionKind.complete:
          final r = await reminders.getReminder(a.reminderId);
          await reminders.complete(a.reminderId);
          if (r?.taskId != null) {
            await tasks.setStatus(r!.taskId!, TaskStatus.completed);
          }
        case NotificationActionKind.snooze:
          await reminders.snooze(
            a.reminderId,
            a.snooze ?? SnoozeOption.min15,
            now: _clock(),
          );
        case NotificationActionKind.dismiss:
          await reminders.dismiss(a.reminderId);
        case NotificationActionKind.open:
          onOpen?.call(a.reminderId);
      }
    } on Object catch (e, st) {
      log.error('notification action failed', e, st, {'action': a.kind.name});
    }
    poke();
  }
}
