import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/repositories/focus_repository.dart';
import '../../../domain/services/focus_clock.dart';
import '../../../services/logger.dart';
import 'focus.dart';
import 'focus_chip.dart';

/// The operating system's id for the "focus block done" notification: one
/// at a time, a newer one replaces it. (1 is the missed-reminders summary,
/// 2 the test notification; reminders use large hashed ids.)
const focusBlockNotificationId = 3;

/// What a block reaching its length says, in the notification and in the
/// app's own toast. Names the task (its title only, as reminders do) and
/// nothing else about the session.
class FocusBlockDone {
  const FocusBlockDone({
    required this.sessionId,
    required this.title,
    required this.body,
  });

  final String sessionId;

  /// "Focus block done: Website relaunch", or "Focus block done" without a
  /// task (or when its task was deleted).
  final String title;

  /// "25 minutes focused. The timer keeps counting until you stop it."
  final String body;

  /// Title and body as one line, for the toast. A title already ending
  /// in a full stop (a task named "Send the report.") gets no second one.
  String get message =>
      RegExp(r'[.!?]$').hasMatch(title) ? '$title $body' : '$title. $body';
}

/// The words for [entry]'s block having run its length. Pure.
FocusBlockDone focusBlockDone(FocusEntry entry) {
  final s = entry.session;
  final task = entry.taskDeleted ? null : entry.taskTitle;
  final length = spokenSpan(Duration(minutes: s.plannedMinutes ?? 0));
  return FocusBlockDone(
    sessionId: s.id,
    title: task == null ? 'Focus block done' : 'Focus block done: $task',
    body: '$length focused. The timer keeps counting until you stop it.',
  );
}

/// Which sessions' blocks were announced while the app runs, and the
/// latest announcement (the shell shows it as a toast). Never rebuilt, so
/// what it remembers lasts as long as the app.
///
/// Nothing is stored: after a restart a session the previous run already
/// announced is recognised because it had run its length by the last time
/// that run saw it alive (see [focusedWhenFirstSeen]).
class FocusBlockAnnouncements extends Notifier<FocusBlockDone?> {
  final _announced = <String>{};
  final _firstSeen = <String, Duration>{};
  final _asked = <String>{};
  final _answeredAt = <String, DateTime>{};

  @override
  FocusBlockDone? build() => null;

  /// How long the session had been focused at its last sign of life when
  /// this run first saw it ([focused] the first time it's asked, the same
  /// answer after). Its whole length or more means an earlier run watched
  /// it reach the end, so it was announced then.
  Duration focusedWhenFirstSeen(String sessionId, Duration focused) =>
      _firstSeen.putIfAbsent(sessionId, () => focused);

  /// The app is asking what to do with the session (left open, or quiet
  /// for a while).
  void askedAbout(String sessionId) => _asked.add(sessionId);

  /// When the latest question about the session was answered: [now] the
  /// first time it's looked at after the question went away. A block that
  /// ended before then ended in the time asked about: the question was its
  /// announcement, so it isn't announced again.
  DateTime? answeredAt(String sessionId, DateTime now) {
    if (_asked.remove(sessionId)) _answeredAt[sessionId] = now;
    return _answeredAt[sessionId];
  }

  bool isAnnounced(String sessionId) => _announced.contains(sessionId);

  /// Marks the session announced; false when it already was.
  bool claim(String sessionId) => _announced.add(sessionId);

  void _show(FocusBlockDone done) => state = done;
}

final focusBlockAnnouncementsProvider =
    NotifierProvider<FocusBlockAnnouncements, FocusBlockDone?>(
      FocusBlockAnnouncements.new,
    );

/// Announces once, when a running Pomodoro or custom block reaches its
/// length: a notification (when notifications are on in Settings; clicking
/// it opens the Focus page) and a toast in the app. The session carries on
/// as overtime; nothing stops it.
///
/// One timer, set for [FocusEntry.blockEnd] from the app's clock and set
/// again whenever the session changes: a pause (no end until it resumes,
/// then a later one), a stop, a new session, and each heartbeat (about once
/// a minute), so a clock changed meanwhile is caught within a minute.
///
/// A block that ended while the PC slept briefly is announced on waking.
/// After a longer silence the app asks what to do with the session (see
/// [focusRecoveryProvider]), at launch too: then that question is the
/// response, and a block that ended in the time asked about isn't announced
/// at all, whatever the answer. Nothing is announced while a question is
/// open. Kept alive by the shell.
final focusBlockEndProvider = Provider<void>((ref) {
  final asking = ref.watch(
    focusRecoveryProvider.select(
      (a) => (
        loading: a.isLoading,
        about: a.value?.entry.session.id,
        open: a.value != null,
      ),
    ),
  );
  final open = ref.watch(focusRunningProvider).value;
  final announcements = ref.read(focusBlockAnnouncementsProvider.notifier);
  if (asking.about != null) announcements.askedAbout(asking.about!);
  if (open == null) return;
  final id = open.session.id;
  // Noted before anything else, so the first sight at launch counts.
  final firstSeen = announcements.focusedWhenFirstSeen(
    id,
    open.focusedAt(open.lastActive),
  );
  final end = open.blockEnd;
  if (asking.loading || asking.open) return;
  if (end == null || announcements.isAnnounced(id)) return;
  final clock = ref.watch(focusClockProvider);
  final answered = announcements.answeredAt(id, clock());
  if (firstSeen >= Duration(minutes: open.session.plannedMinutes!) ||
      (answered != null && !end.isAfter(answered))) {
    // An earlier run saw it run its length (announced then), or it ended
    // in a gap the user was just asked about.
    announcements.claim(id);
    return;
  }

  final recovery = ref.read(focusRecoveryProvider.notifier);
  final notifications = ref.read(notificationServiceProvider);
  Timer? timer;

  Future<void> announce() async {
    if (!announcements.claim(id)) return;
    final done = focusBlockDone(open);
    announcements._show(done);
    if (!ref.read(settingsProvider).notificationsEnabled) return;
    try {
      await notifications.showInfo(
        osId: focusBlockNotificationId,
        title: done.title,
        body: done.body,
        payload: focusNotificationPayload,
      );
    } on Object catch (e, st) {
      log.error('focus block notification failed', e, st);
    }
  }

  Future<void> due() async {
    final now = clock();
    if (now.isBefore(end)) {
      // Early (the clock was set back): wait for the rest.
      timer = Timer(end.difference(now), due);
      return;
    }
    if (sleepGap(lastAlive: open.session.updatedAt, now: now) != null) {
      // Quiet for a while: maybe the PC slept. The recovery check asks
      // about a real gap (and this build is replaced); else it's announced.
      if (await recovery.checkGap() || !ref.mounted) return;
    }
    await announce();
  }

  final now = clock();
  timer = Timer(now.isBefore(end) ? end.difference(now) : Duration.zero, due);
  ref.onDispose(() => timer?.cancel());
});
