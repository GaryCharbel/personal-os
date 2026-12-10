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
  final _actions = StreamController<NotificationAction>.broadcast();
  bool _ready = false;

  static const _category = 'reminder';
  static const _snoozeInput = 'snooze_choice';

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
    final reminderId = r.payload;
    if (reminderId == null ||
        reminderId.isEmpty ||
        reminderId.startsWith('info:')) {
      if (reminderId != null) {
        _actions.add(
          NotificationAction(NotificationActionKind.open, reminderId),
        );
      }
      return;
    }
    final id = r.actionId ?? '';
    NotificationAction action;
    if (id == 'complete') {
      action = NotificationAction(NotificationActionKind.complete, reminderId);
    } else if (id == 'dismiss') {
      action = NotificationAction(NotificationActionKind.dismiss, reminderId);
    } else if (id == 'snooze' || id.startsWith('snooze:')) {
      // Windows sends the selected dropdown item in data; macOS/Linux encode
      // the option in the action id.
      final choice = id.startsWith('snooze:')
          ? id.substring(7)
          : (r.data[_snoozeInput] as String? ?? 'min15');
      final option = SnoozeOption.values.firstWhere(
        (o) => o.name == choice,
        orElse: () => SnoozeOption.min15,
      );
      action = NotificationAction(
        NotificationActionKind.snooze,
        reminderId,
        snooze: option,
      );
    } else {
      action = NotificationAction(NotificationActionKind.open, reminderId);
    }
    _actions.add(action);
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
        actions: const [
          WindowsAction(content: 'Done', arguments: 'complete'),
          WindowsAction(
            content: 'Snooze',
            arguments: 'snooze',
            inputId: _snoozeInput,
          ),
          WindowsAction(content: 'Open', arguments: 'open'),
          WindowsAction(content: 'Dismiss', arguments: 'dismiss'),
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
