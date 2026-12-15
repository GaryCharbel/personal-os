import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../data/repositories/reminder_repository.dart';
import 'logger.dart';

/// What the user did with a reminder notification.
enum NotificationActionKind { open, complete, snooze, dismiss }

class NotificationAction {
  const NotificationAction(this.kind, this.reminderId, {this.snooze});
  final NotificationActionKind kind;
  final String reminderId;
  final SnoozeOption? snooze;
}

/// What the user did, from what the operating system reported: the
/// notification's [payload], the [actionId] of a button, and [data] (the
/// Windows snooze choice). Null when there's nothing to act on. Pure.
///
/// macOS and Linux report a button as its id plus the notification's
/// payload (the reminder id). Windows reports ONE string for both: a
/// button's own argument, or the payload for a click on the toast itself.
/// So Windows buttons carry the reminder id in their argument, as
/// `button:reminder-id` (see [windowsActionArgument]).
NotificationAction? notificationActionFor({
  required String? payload,
  required String? actionId,
  Map<String, dynamic> data = const {},
}) {
  var reminderId = payload;
  var button = actionId ?? '';
  if (payload != null && actionId == payload) {
    // Windows: a button ("complete:<id>") or the toast itself ("<id>").
    final cut = payload.indexOf(':');
    final kind = cut < 0 ? '' : payload.substring(0, cut);
    if (_windowsButtons.contains(kind)) {
      button = kind;
      reminderId = payload.substring(cut + 1);
    } else if (_windowsButtons.contains(payload)) {
      // A button on a toast shown by a version that didn't say which
      // reminder it was for: there's no telling, so nothing to do.
      return null;
    } else {
      button = '';
    }
  }
  if (reminderId == null) return null;
  if (reminderId.isEmpty || reminderId.startsWith('info:')) {
    return NotificationAction(NotificationActionKind.open, reminderId);
  }
  if (button == 'complete') {
    return NotificationAction(NotificationActionKind.complete, reminderId);
  }
  if (button == 'dismiss') {
    return NotificationAction(NotificationActionKind.dismiss, reminderId);
  }
  if (button == 'snooze' || button.startsWith('snooze:')) {
    // Windows sends the selected dropdown item in data; macOS/Linux encode
    // the option in the action id.
    final choice = button.startsWith('snooze:')
        ? button.substring(7)
        : (data[snoozeInputId] as String? ?? 'min15');
    return NotificationAction(
      NotificationActionKind.snooze,
      reminderId,
      snooze: SnoozeOption.values.firstWhere(
        (o) => o.name == choice,
        orElse: () => SnoozeOption.min15,
      ),
    );
  }
  return NotificationAction(NotificationActionKind.open, reminderId);
}

const _windowsButtons = {'complete', 'snooze', 'open', 'dismiss'};

/// The id of the Windows toast's snooze dropdown.
const snoozeInputId = 'snooze_choice';

/// A Windows toast button's argument: the button and the reminder it's
/// for (Windows reports nothing else when it's pressed).
String windowsActionArgument(String button, String reminderId) =>
    '$button:$reminderId';

/// Actions on their way to the app. One that arrives before anything
/// listens (a notification clicked while the app was starting) is kept and
/// handed to the first listener, instead of being dropped.
class NotificationActions {
  late final _controller = StreamController<NotificationAction>.broadcast(
    onListen: _flush,
  );
  final _early = <NotificationAction>[];

  Stream<NotificationAction> get stream => _controller.stream;

  void add(NotificationAction a) {
    if (_controller.isClosed) return;
    if (_controller.hasListener) {
      _controller.add(a);
    } else if (_early.length < 20) {
      _early.add(a);
    }
  }

  void _flush() {
    final waiting = List.of(_early);
    _early.clear();
    // After the listener is attached (onListen runs just before).
    scheduleMicrotask(() {
      for (final a in waiting) {
        if (!_controller.isClosed) _controller.add(a);
      }
    });
  }

  Future<void> close() => _controller.close();
}

/// Native desktop notifications (Windows toast, macOS UserNotifications,
/// Linux libnotify) with Done / Snooze / Open actions.
abstract class NotificationService {
  Stream<NotificationAction> get actions;
  Future<bool> initialize();
  Future<bool> requestPermission();
  Future<void> showReminder({
    required int osId,
    required String reminderId,
    required String title,
    String? body,
  });
  Future<void> showInfo({
    required int osId,
    required String title,
    String? body,
    String? payload,
  });
  Future<void> cancel(int osId);
  void dispose();
}

class LocalNotificationService implements NotificationService {
  LocalNotificationService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  final _actions = NotificationActions();
  bool _ready = false;

  static const _category = 'reminder';
  static const _snoozeInput = snoozeInputId;

  @override
  Stream<NotificationAction> get actions => _actions.stream;

  @override
  Future<bool> initialize() async {
    try {
      final settings = InitializationSettings(
        macOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          notificationCategories: [
            DarwinNotificationCategory(
              _category,
              actions: [
                DarwinNotificationAction.plain('complete', 'Mark done'),
                DarwinNotificationAction.plain('snooze:min15', 'Snooze 15 min'),
                DarwinNotificationAction.plain('snooze:hour1', 'Snooze 1 hour'),
                DarwinNotificationAction.plain(
                  'open',
                  'Open',
                  options: {DarwinNotificationActionOption.foreground},
                ),
              ],
            ),
          ],
        ),
        linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
        windows: const WindowsInitializationSettings(
          appName: 'Personal OS',
          appUserModelId: 'GaryCharbel.PersonalOS',
          guid: '7c8f3e52-1b4a-4f7e-9d2c-5a6b8e1f3d40',
        ),
      );
      _ready =
          await _plugin.initialize(
            settings: settings,
            onDidReceiveNotificationResponse: _onResponse,
          ) ??
          false;
      return _ready;
    } on Object catch (e, st) {
      log.error('Notifications unavailable', e, st);
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (Platform.isMacOS) {
      final mac = _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >();
      return await mac?.requestPermissions(
            alert: true,
            sound: true,
            badge: false,
          ) ??
          false;
    }
    // Windows and Linux don't gate local notifications behind a prompt.
    return _ready;
  }

  void _onResponse(NotificationResponse r) {
    final action = notificationActionFor(
      payload: r.payload,
      actionId: r.actionId,
      data: r.data,
    );
    if (action != null) _actions.add(action);
  }

  @override
  Future<void> showReminder({
    required int osId,
    required String reminderId,
    required String title,
    String? body,
  }) async {
    if (!_ready) return;
    final details = NotificationDetails(
      macOS: const DarwinNotificationDetails(
        categoryIdentifier: _category,
        presentSound: true,
      ),
      linux: const LinuxNotificationDetails(
        actions: [
          LinuxNotificationAction(key: 'complete', label: 'Done'),
          LinuxNotificationAction(key: 'snooze:min15', label: 'Snooze 15m'),
          LinuxNotificationAction(key: 'open', label: 'Open'),
        ],
        urgency: LinuxNotificationUrgency.critical,
      ),
      windows: WindowsNotificationDetails(
        scenario: WindowsNotificationScenario.reminder,
        inputs: [
          WindowsSelectionInput(
            id: _snoozeInput,
            defaultItem: SnoozeOption.min15.name,
            items: [
              for (final o in SnoozeOption.values)
                WindowsSelection(id: o.name, content: o.label),
            ],
          ),
        ],
        // Each button says which reminder it's for: Windows reports only
        // the pressed button's argument.
        actions: [
          WindowsAction(
            content: 'Done',
            arguments: windowsActionArgument('complete', reminderId),
          ),
          WindowsAction(
            content: 'Snooze',
            arguments: windowsActionArgument('snooze', reminderId),
            inputId: _snoozeInput,
          ),
          WindowsAction(
            content: 'Open',
            arguments: windowsActionArgument('open', reminderId),
          ),
          WindowsAction(
            content: 'Dismiss',
            arguments: windowsActionArgument('dismiss', reminderId),
          ),
        ],
      ),
    );
    await _plugin.show(
      id: osId,
      title: title,
      body: body,
      notificationDetails: details,
      payload: reminderId,
    );
  }

  @override
  Future<void> showInfo({
    required int osId,
    required String title,
    String? body,
    String? payload,
  }) async {
    if (!_ready) return;
    await _plugin.show(
      id: osId,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        macOS: DarwinNotificationDetails(),
        linux: LinuxNotificationDetails(),
        windows: WindowsNotificationDetails(),
      ),
      payload: 'info:${payload ?? ''}',
    );
  }

  @override
  Future<void> cancel(int osId) async {
    if (_ready) await _plugin.cancel(id: osId);
  }

  @override
  void dispose() => unawaited(_actions.close());
}

/// No-op implementation for tests and unsupported platforms.
class NullNotificationService implements NotificationService {
  final _actions = StreamController<NotificationAction>.broadcast();
  final shown = <String>[];

  /// Titles whose delivery throws, to simulate OS notification failures.
  @visibleForTesting
  final failFor = <String>{};

  @override
  Stream<NotificationAction> get actions => _actions.stream;
  @override
  Future<bool> initialize() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> showReminder({
    required int osId,
    required String reminderId,
    required String title,
    String? body,
  }) async {
    if (failFor.contains(title)) throw StateError('toast failed: $title');
    shown.add(title);
  }

  @override
  Future<void> showInfo({
    required int osId,
    required String title,
    String? body,
    String? payload,
  }) async => shown.add(title);
  @override
  Future<void> cancel(int osId) async {}

  @visibleForTesting
  void simulate(NotificationAction a) => _actions.add(a);

  @override
  void dispose() => unawaited(_actions.close());
}
