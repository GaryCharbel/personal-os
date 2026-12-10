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
  bool _running = false;
  bool _busy = false;
  bool enabled = true;

  /// Longest sleep between checks; also covers system clock changes/sleep.
  static const _maxSleep = Duration(seconds: 30);

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _actionSub = notifications.actions.listen(handleAction);
    await reminders.resyncAll();
    await tick(startup: true);
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    unawaited(_actionSub?.cancel());
  }

  /// Delivers everything that's due, then sleeps until the next due item.
  Future<void> tick({bool startup = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      final now = _clock();
      final due = await reminders.dueAt(now);
      if (due.isNotEmpty) {
        final missed = startup && due.length > maxIndividualMissed;
        if (missed && enabled) {
          await notifications.showInfo(
            osId: 1,
            title: 'You missed ${due.length} reminders',
            body: due.take(4).map((d) => '• ${d.reminder.title}').join('\n'),
            payload: 'reminders',
          );
        }
        for (final d in due) {
          if (enabled && !missed) {
            await notifications.showReminder(
              osId: d.queued.osId,
              reminderId: d.reminder.id,
              title: d.reminder.title,
              body: _body(d, now),
            );
          }
          await reminders.markDelivered(d, now);
        }
        log.info('reminders delivered', {
          'count': due.length,
          'startup': startup,
        });
      }
    } on Object catch (e, st) {
      log.error('reminder tick failed', e, st);
    } finally {
      _busy = false;
      await _scheduleNext();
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
    final next = await reminders.nextPendingAt();
    var wait = _maxSleep;
    if (next != null) {
      final until = next.difference(_clock());
      if (until < wait) wait = until.isNegative ? Duration.zero : until;
    }
    _timer = Timer(wait + const Duration(milliseconds: 50), tick);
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
