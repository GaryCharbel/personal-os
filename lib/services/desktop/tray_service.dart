import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';

import '../logger.dart';

/// The keys of the tray menu's items.
abstract final class TrayMenuKeys {
  static const open = 'open';
  static const capture = 'capture';
  static const quit = 'quit';

  /// The disabled line saying what focus session is open.
  static const focusStatus = 'focus-status';
  static const pauseFocus = 'focus-pause';
  static const resumeFocus = 'focus-resume';
  static const stopFocus = 'focus-stop';
}

/// One item of the tray menu as plain data (the plugin's own items carry
/// ids and callbacks, so they can't be compared): a [key] and [label], or
/// a separator.
@immutable
class TrayMenuEntry {
  const TrayMenuEntry(this.key, this.label, {this.enabled = true});

  const TrayMenuEntry.separator() : key = null, label = null, enabled = false;

  /// Null for a separator.
  final String? key;
  final String? label;
  final bool enabled;

  bool get isSeparator => key == null;

  @override
  bool operator ==(Object other) =>
      other is TrayMenuEntry &&
      other.key == key &&
      other.label == label &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(key, label, enabled);

  @override
  String toString() => isSeparator
      ? 'TrayMenuEntry.separator()'
      : 'TrayMenuEntry($key, $label${enabled ? '' : ', disabled'})';
}

/// The tray menu's items. Always Open, Quick capture (when [quickCapture])
/// and Quit. While a focus session is open (running or paused) a disabled
/// line saying what runs ([focusLabel], or a plain "Focusing") and Pause or
/// Resume and Stop come above Quit. Pure.
List<TrayMenuEntry> trayMenuItems({
  required bool focusRunning,
  required bool focusPaused,
  String? focusLabel,
  bool quickCapture = true,
}) {
  final open = focusRunning || focusPaused;
  return [
    const TrayMenuEntry(TrayMenuKeys.open, 'Open Personal OS'),
    if (quickCapture)
      const TrayMenuEntry(TrayMenuKeys.capture, 'Quick capture'),
    const TrayMenuEntry.separator(),
    if (open) ...[
      TrayMenuEntry(
        TrayMenuKeys.focusStatus,
        focusLabel ?? (focusPaused ? 'Focus paused' : 'Focusing'),
        enabled: false,
      ),
      focusPaused
          ? const TrayMenuEntry(TrayMenuKeys.resumeFocus, 'Resume focus')
          : const TrayMenuEntry(TrayMenuKeys.pauseFocus, 'Pause focus'),
      const TrayMenuEntry(TrayMenuKeys.stopFocus, 'Stop focus'),
      const TrayMenuEntry.separator(),
    ],
    const TrayMenuEntry(TrayMenuKeys.quit, 'Quit'),
  ];
}

/// The tray icon's hover text: it says when a focus session is open.
String trayToolTip({required bool focusRunning, required bool focusPaused}) =>
    focusPaused
    ? 'Personal OS · focus paused'
    : focusRunning
    ? 'Personal OS · focusing'
    : 'Personal OS';

/// What the tray shows about the open focus session, as [TrayService.setFocus]
/// takes it; null when none is open.
typedef TrayFocusState = ({bool running, bool paused, String? label});

/// What the tray service asks of the system tray. The app uses
/// [PluginTrayHost]; tests record the calls instead.
abstract class TrayHost {
  Future<void> setIcon(String path);
  Future<void> setToolTip(String text);
  Future<void> setMenu(List<TrayMenuEntry> items);
  Future<void> popUpMenu();
  void addListener(TrayListener listener);
  void removeListener(TrayListener listener);
  Future<void> destroy();
}

/// The system tray through the tray_manager plugin (Windows, macOS, Linux).
class PluginTrayHost implements TrayHost {
  @override
  Future<void> setIcon(String path) => trayManager.setIcon(path);

  /// Not on Linux: the tray there has no hover text.
  @override
  Future<void> setToolTip(String text) async {
    if (!Platform.isLinux) await trayManager.setToolTip(text);
  }

  @override
  Future<void> setMenu(List<TrayMenuEntry> items) => trayManager.setContextMenu(
    Menu(
      items: [
        for (final i in items)
          i.isSeparator
              ? MenuItem.separator()
              : MenuItem(key: i.key, label: i.label, disabled: !i.enabled),
      ],
    ),
  );

  @override
  Future<void> popUpMenu() => trayManager.popUpContextMenu();

  @override
  void addListener(TrayListener listener) => trayManager.addListener(listener);

  @override
  void removeListener(TrayListener listener) =>
      trayManager.removeListener(listener);

  @override
  Future<void> destroy() => trayManager.destroy();
}

/// System tray icon with a small menu. Optional: if the desktop has no tray
/// (some Linux setups) the app keeps working without it. While a focus
/// session is open the menu says so and offers Pause or Resume and Stop.
class TrayService with TrayListener {
  TrayService({TrayHost? host}) : _host = host ?? PluginTrayHost();

  final TrayHost _host;
  bool _available = false;
  void Function()? _onOpen;
  void Function()? _onQuickCapture;
  Future<void> Function()? _onQuit;

  TrayFocusState? Function()? _focusNow;
  Future<void> Function()? _onStopFocus;
  Future<void> Function()? _onPauseFocus;
  Future<void> Function()? _onResumeFocus;

  /// What the menu and hover text show now; null until set, or after a
  /// failed update (so the next one is sent again).
  List<TrayMenuEntry>? _items;
  String? _toolTip;
  TrayFocusState? _focus;

  bool get isAvailable => _available;

  Future<void> initialize({
    required void Function() onOpen,
    required Future<void> Function() onQuit,
    void Function()? onQuickCapture,
  }) async {
    _onOpen = onOpen;
    _onQuit = onQuit;
    _onQuickCapture = onQuickCapture;
    try {
      await _host.setIcon(
        Platform.isWindows ? 'assets/icons/tray.ico' : 'assets/icons/tray.png',
      );
      _toolTip = 'Personal OS';
      await _host.setToolTip(_toolTip!);
      final items = _menuFor(_focus);
      await _host.setMenu(items);
      _items = items;
      _host.addListener(this);
      _available = true;
    } on Object catch (e, st) {
      log.error('tray unavailable', e, st);
    }
  }

  /// What a focus session's menu items do, and [current], read just before
  /// the menu opens so its line is up to date.
  void bindFocus({
    required TrayFocusState? Function() current,
    required Future<void> Function() onStop,
    required Future<void> Function() onPause,
    required Future<void> Function() onResume,
  }) {
    _focusNow = current;
    _onStopFocus = onStop;
    _onPauseFocus = onPause;
    _onResumeFocus = onResume;
  }

  List<TrayMenuEntry> _menuFor(TrayFocusState? f) => trayMenuItems(
    focusRunning: f?.running ?? false,
    focusPaused: f?.paused ?? false,
    focusLabel: f?.label,
    quickCapture: _onQuickCapture != null,
  );

  /// Shows the open focus session ([running] or [paused], with [label]) or
  /// none. The menu and hover text are sent to the tray only when what
  /// they show changed.
  Future<void> setFocus({
    required bool running,
    required bool paused,
    String? label,
  }) async {
    final open = running || paused;
    _focus = open ? (running: running, paused: paused, label: label) : null;
    if (!_available) return;
    final items = _menuFor(_focus);
    final tip = trayToolTip(focusRunning: running, focusPaused: paused);
    // Marked as sent before the await, so a second call meanwhile with the
    // same state sends nothing.
    if (!listEquals(items, _items)) {
      _items = items;
      try {
        await _host.setMenu(items);
      } on Object catch (e, st) {
        _items = null;
        log.error('tray menu update failed', e, st);
      }
    }
    if (tip != _toolTip) {
      _toolTip = tip;
      try {
        await _host.setToolTip(tip);
      } on Object catch (e, st) {
        _toolTip = null;
        log.error('tray hover text update failed', e, st);
      }
    }
  }

  /// Brings the focus line up to date, then pops the menu up.
  Future<void> openMenu() async {
    try {
      if (_focusNow != null) {
        final f = _focusNow!();
        await setFocus(
          running: f?.running ?? false,
          paused: f?.paused ?? false,
          label: f?.label,
        );
      }
      await _host.popUpMenu();
    } on Object catch (e, st) {
      log.error('tray menu failed to open', e, st);
    }
  }

  @override
  void onTrayIconMouseDown() => _onOpen?.call();

  @override
  void onTrayIconRightMouseDown() => unawaited(openMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case TrayMenuKeys.open:
        _onOpen?.call();
      case TrayMenuKeys.capture:
        _onQuickCapture?.call();
      case TrayMenuKeys.quit:
        _onQuit?.call();
      case TrayMenuKeys.stopFocus:
        _onStopFocus?.call();
      case TrayMenuKeys.pauseFocus:
        _onPauseFocus?.call();
      case TrayMenuKeys.resumeFocus:
        _onResumeFocus?.call();
    }
  }

  Future<void> dispose() async {
    if (!_available) return;
    _host.removeListener(this);
    await _host.destroy();
  }
}
