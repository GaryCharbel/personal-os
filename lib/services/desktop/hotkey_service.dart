import 'dart:io';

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

  /// Why it couldn't be registered, and what to do, for this platform.
  static String unavailableMessage({bool? linux}) => (linux ?? Platform.isLinux)
      ? 'Your desktop didn’t allow a global shortcut (on Wayland it needs '
            'the Global Shortcuts portal, and may ask for permission). Allow '
            'it in your desktop’s settings, then turn this off and on again. '
            'Ctrl + Space still works inside Personal OS.'
      : '$label is already used by another app, so it can’t open quick '
            'capture. Close or change that app’s shortcut, then turn this '
            'off and on again. Ctrl + Space still works inside Personal OS.';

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

  bool _clearedLeftovers = false;

  Future<HotkeyStatus> _enable(void Function() onPressed) async {
    try {
      if (!_clearedLeftovers) {
        // A hot restart keeps the native registration but not our state.
        _clearedLeftovers = true;
        await hotKeyManager.unregisterAll();
      }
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
