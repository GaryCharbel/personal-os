import 'dart:io';

import 'package:tray_manager/tray_manager.dart';

import '../logger.dart';

/// System tray icon with a small menu. Optional: if the desktop has no tray
/// (some Linux setups) the app keeps working without it.
class TrayService with TrayListener {
  bool _available = false;
  void Function()? _onOpen;
  void Function()? _onQuickCapture;
  Future<void> Function()? _onQuit;

  bool get isAvailable => _available;

  static const _open = 'open';
  static const _capture = 'capture';
  static const _quit = 'quit';

  Future<void> initialize({
    required void Function() onOpen,
    required Future<void> Function() onQuit,
    void Function()? onQuickCapture,
  }) async {
    _onOpen = onOpen;
    _onQuit = onQuit;
    _onQuickCapture = onQuickCapture;
    try {
      await trayManager.setIcon(
        Platform.isWindows ? 'assets/icons/tray.ico' : 'assets/icons/tray.png',
      );
      if (!Platform.isLinux) await trayManager.setToolTip('Personal OS');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: _open, label: 'Open Personal OS'),
            if (onQuickCapture != null)
              MenuItem(key: _capture, label: 'Quick capture'),
            MenuItem.separator(),
            MenuItem(key: _quit, label: 'Quit'),
          ],
        ),
      );
      trayManager.addListener(this);
      _available = true;
    } on Object catch (e, st) {
      log.error('tray unavailable', e, st);
    }
  }

  @override
  void onTrayIconMouseDown() => _onOpen?.call();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case _open:
        _onOpen?.call();
      case _capture:
        _onQuickCapture?.call();
      case _quit:
        _onQuit?.call();
    }
  }

  Future<void> dispose() async {
    if (!_available) return;
    trayManager.removeListener(this);
    await trayManager.destroy();
  }
}
