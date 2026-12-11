import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';

import '../logger.dart';

/// Whether the system-wide quick capture shortcut works right now.
enum HotkeyStatus {
  /// Turned off in Settings (or not registered yet).
  off,

  /// Registered: works from any app.
  active,

  /// Couldn't be registered: usually another app already uses the combination.
  unavailable,
}

/// The system-wide quick capture shortcut (Ctrl+Shift+Space). An interface so
/// tests and platforms without global hotkeys can stand in.
abstract class GlobalHotkeys {
  /// The combination, as shown to the user.
  static const label = 'Ctrl + Shift + Space';

  /// Registers the shortcut; [onPressed] runs on each press.
  Future<HotkeyStatus> enable(void Function() onPressed);

  Future<void> disable();
}

/// [GlobalHotkeys] through the OS (hotkey_manager).
class SystemGlobalHotkeys implements GlobalHotkeys {
  final _hotKey = HotKey(
    identifier: 'quick-capture',
    key: PhysicalKeyboardKey.space,
    modifiers: [HotKeyModifier.control, HotKeyModifier.shift],
  );
  bool _registered = false;

  /// Enable/disable run one after another, so a quick off-on-off can't
  /// leave the shortcut registered while switched off.
  Future<void> _last = Future.value();

  Future<T> _inOrder<T>(Future<T> Function() op) {
    final next = _last.then((_) => op());
    _last = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  Future<HotkeyStatus> enable(void Function() onPressed) =>
      _inOrder(() => _enable(onPressed));

  @override
  Future<void> disable() => _inOrder(_disable);

  Future<HotkeyStatus> _enable(void Function() onPressed) async {
    try {
      await hotKeyManager.register(_hotKey, keyDownHandler: (_) => onPressed());
      _registered = true;
      log.info('global quick capture shortcut registered');
      return HotkeyStatus.active;
    } on Object catch (e) {
      log.warn('global quick capture shortcut unavailable', e);
      return HotkeyStatus.unavailable;
    }
  }

  Future<void> _disable() async {
    if (!_registered) return;
    try {
      await hotKeyManager.unregister(_hotKey);
    } on Object catch (e) {
      log.warn('unregistering the quick capture shortcut', e);
    }
    _registered = false;
  }
}
