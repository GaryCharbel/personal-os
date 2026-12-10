import 'dart:io';

import 'package:tray_manager/tray_manager.dart';

import '../logger.dart';

/// System tray icon with a small menu. Optional: if the platform has no tray
/// (some Linux desktops) the app keeps working without it.
class TrayService {
  TrayIcon? _icon;
  Menu? _menu;

  bool get isAvailable => _icon != null;

  Future<void> initialize({
    required void Function() onOpen,
    required Future<void> Function() onQuit,
    void Function()? onQuickCapture,
  }) async {
    try {
      final icon = TrayIcon.create();
      if (icon == null) {
        log.warn('tray unavailable on this desktop');
        return;
      }
      icon.icon = ImageAsset.fromAsset(
        Platform.isWindows ? 'assets/icons/tray.ico' : 'assets/icons/tray.png',
      );
      icon.setTooltip('Personal OS');

      final menu = Menu.create()!;
      MenuItem item(String label, void Function() action) {
        final i = MenuItem.createWithLabelAndType(label, MenuItemType.normal)!;
        i.addListener((e) {
          if (e is MenuItemClickedEvent) action();
        });
        return i;
      }

      menu.addItem(item('Open Personal OS', onOpen));
      if (onQuickCapture != null) {
        menu.addItem(item('Quick capture', onQuickCapture));
      }
      menu
        ..addSeparator()
        ..addItem(item('Quit', () => onQuit()));

      icon
        ..setContextMenu(menu)
        ..setContextMenuTrigger(ContextMenuTrigger.rightClicked)
        ..addListener((e) {
          if (e is TrayIconClickedEvent || e is TrayIconDoubleClickedEvent) {
            onOpen();
          }
        })
        ..setVisible(true);
      _icon = icon;
      _menu = menu;
    } on Object catch (e, st) {
      log.error('tray init failed', e, st);
    }
  }

  void dispose() {
    _icon?.setVisible(false);
    _icon?.dispose();
    _menu?.dispose();
  }
}
