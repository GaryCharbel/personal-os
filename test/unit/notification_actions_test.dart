import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/services/notification_service.dart';

/// What each operating system reports when a notification is used, and
/// what the app makes of it.
void main() {
  const id = '0195b3c2-7d1e-7c3a-9a41-5e2f6d8b9c10';

  (NotificationActionKind, String, SnoozeOption?)? act({
    String? payload,
    String? actionId,
    Map<String, dynamic> data = const {},
  }) {
    final a = notificationActionFor(
      payload: payload,
      actionId: actionId,
      data: data,
    );
    return a == null ? null : (a.kind, a.reminderId, a.snooze);
  }

  group('Windows (one string for both the payload and the action)', () {
    // The plugin sets payload and actionId to the toast's activation
    // argument: a button's own argument, or the payload for the toast.
    (NotificationActionKind, String, SnoozeOption?)? windows(
      String argument, {
      Map<String, dynamic> data = const {},
    }) => act(payload: argument, actionId: argument, data: data);

    test('each button knows which reminder it is for', () {
      expect(windows(windowsActionArgument('complete', id)), (
        NotificationActionKind.complete,
        id,
        null,
      ));
      expect(windows(windowsActionArgument('dismiss', id)), (
        NotificationActionKind.dismiss,
        id,
        null,
      ));
      expect(windows(windowsActionArgument('open', id)), (
        NotificationActionKind.open,
        id,
        null,
      ));
    });

    test('Snooze takes the choice from the dropdown; 15 minutes without', () {
      expect(
        windows(
          windowsActionArgument('snooze', id),
          data: {snoozeInputId: 'hour1'},
        ),
        (NotificationActionKind.snooze, id, SnoozeOption.hour1),
      );
      expect(windows(windowsActionArgument('snooze', id)), (
        NotificationActionKind.snooze,
        id,
        SnoozeOption.min15,
      ));
      expect(
        windows(
          windowsActionArgument('snooze', id),
          data: {snoozeInputId: 'nonsense'},
        ),
        (NotificationActionKind.snooze, id, SnoozeOption.min15),
      );
    });

    test('a click on the toast itself opens that reminder', () {
      expect(windows(id), (NotificationActionKind.open, id, null));
    });

    test("a button that doesn't say which reminder (a toast from an older "
        'version) does nothing, rather than act on a made-up one', () {
      for (final bare in ['complete', 'snooze', 'open', 'dismiss']) {
        expect(windows(bare), isNull, reason: bare);
      }
    });

    test('informational toasts open, with their own payload', () {
      expect(windows('info:reminders'), (
        NotificationActionKind.open,
        'info:reminders',
        null,
      ));
      expect(windows('info:'), (NotificationActionKind.open, 'info:', null));
    });
  });

  group('macOS and Linux (the action id beside the payload)', () {
    test('buttons', () {
      expect(act(payload: id, actionId: 'complete'), (
        NotificationActionKind.complete,
        id,
        null,
      ));
      expect(act(payload: id, actionId: 'dismiss'), (
        NotificationActionKind.dismiss,
        id,
        null,
      ));
      expect(act(payload: id, actionId: 'open'), (
        NotificationActionKind.open,
        id,
        null,
      ));
      expect(act(payload: id, actionId: 'snooze:hour1'), (
        NotificationActionKind.snooze,
        id,
        SnoozeOption.hour1,
      ));
      expect(act(payload: id, actionId: 'snooze:min15'), (
        NotificationActionKind.snooze,
        id,
        SnoozeOption.min15,
      ));
    });

    test('a click on the notification itself opens that reminder', () {
      expect(act(payload: id), (NotificationActionKind.open, id, null));
      expect(act(payload: id, actionId: ''), (
        NotificationActionKind.open,
        id,
        null,
      ));
    });

    test('nothing to go on: nothing', () {
      expect(act(), isNull);
      expect(act(actionId: 'complete'), isNull);
    });
  });

  group('actions on their way to the app', () {
    test('one that arrives before anything listens is kept for the first '
        'listener', () async {
      final actions = NotificationActions();
      addTearDown(actions.close);
      actions.add(const NotificationAction(NotificationActionKind.open, 'a'));
      actions.add(
        const NotificationAction(NotificationActionKind.complete, 'b'),
      );
      final got = <String>[];
      actions.stream.listen((a) => got.add('${a.kind.name}:${a.reminderId}'));
      await Future<void>.delayed(Duration.zero);
      expect(got, ['open:a', 'complete:b']);
      // From then on, straight through; a second listener gets no replay.
      actions.add(
        const NotificationAction(NotificationActionKind.dismiss, 'c'),
      );
      final late = <String>[];
      actions.stream.listen((a) => late.add(a.reminderId));
      await Future<void>.delayed(Duration.zero);
      expect(got, ['open:a', 'complete:b', 'dismiss:c']);
      expect(late, isEmpty);
    });
  });
}
