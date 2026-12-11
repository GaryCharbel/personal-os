import 'dart:async';
import 'dart:convert';
import 'dart:ffi'
    show
        DynamicLibrary,
        DynamicLibraryExtension,
        Int16,
        Int32,
        IntPtr,
        Uint32,
        Uint8,
        Void;
import 'dart:io';
import 'dart:ui';

import 'package:path/path.dart' as p;
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../logger.dart';

/// Saved window geometry.
class WindowBounds {
  const WindowBounds(this.rect, {this.maximized = false});
  final Rect rect;
  final bool maximized;

  Map<String, Object> toJson() => {
    'x': rect.left,
    'y': rect.top,
    'w': rect.width,
    'h': rect.height,
    'maximized': maximized,
  };

  static WindowBounds? fromJson(Object? json) {
    if (json is! Map) return null;
    final x = json['x'], y = json['y'], w = json['w'], h = json['h'];
    if (x is! num || y is! num || w is! num || h is! num) return null;
    return WindowBounds(
      Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
      maximized: json['maximized'] == true,
    );
  }
}

/// Returns [saved] if enough of its title bar lies on one of [displays]
/// (work areas); otherwise null, e.g. after the monitor was unplugged.
WindowBounds? validateBounds(
  WindowBounds? saved,
  List<Rect> displays, {
  Size minSize = WindowService.minSize,
  double minVisible = 120,
}) {
  if (saved == null) return null;
  final r = saved.rect;
  if (r.width < minSize.width || r.height < minSize.height) return null;
  // The top strip is what the user drags; it must be reachable.
  final titleBar = Rect.fromLTWH(r.left, r.top, r.width, 40);
  for (final d in displays) {
    final overlap = titleBar.intersect(d);
    if (overlap.width >= minVisible && overlap.height > 0) return saved;
  }
  return null;
}

/// Window setup, geometry persistence (multi-monitor aware) and the
/// close-to-tray behaviour.
class WindowService with WindowListener {
  WindowService(this._stateFile);

  final File _stateFile;
  Timer? _saveDebounce;
  bool _ready = false;

  /// Decides what the close button does (true = hide to tray).
  bool Function() minimizeToTray = () => false;
  Future<void> Function()? onQuitRequested;

  static const minSize = Size(1100, 700);
  static const defaultSize = Size(1440, 900);

  static Future<WindowService> create(Directory dataDir) async =>
      WindowService(File(p.join(dataDir.path, 'window_state.json')));

  Future<void> initialize({required bool startHidden}) async {
    try {
      await windowManager.ensureInitialized();
      final bounds = await _restorableBounds();
      final options = WindowOptions(
        size: bounds?.rect.size ?? defaultSize,
        minimumSize: minSize,
        center: bounds == null,
        title: 'Personal OS',
      );
      await windowManager.waitUntilReadyToShow(options, () async {
        if (bounds != null) {
          await windowManager.setBounds(bounds.rect);
          if (bounds.maximized) await windowManager.maximize();
        }
        if (!startHidden) {
          await windowManager.show();
          await windowManager.focus();
        }
      });
      // We decide what closing means: hide to tray or quit cleanly.
      await windowManager.setPreventClose(true);
      windowManager.addListener(this);
      _ready = true;
    } on Object catch (e, st) {
      log.error('window setup failed; continuing with defaults', e, st);
      // The window may not have been shown yet: never leave it hidden
      // unless hiding was the intent.
      if (!startHidden) {
        try {
          await windowManager.show();
          await windowManager.focus();
        } on Object catch (showError) {
          log.warn('showing the window after setup failed', showError);
        }
      }
    }
  }

  Future<WindowBounds?> _restorableBounds() async {
    try {
      if (!await _stateFile.exists()) return null;
      final saved = WindowBounds.fromJson(
        jsonDecode(await _stateFile.readAsString()),
      );
      final displays = [
        for (final d in await screenRetriever.getAllDisplays())
          Rect.fromLTWH(
            d.visiblePosition?.dx ?? 0,
            d.visiblePosition?.dy ?? 0,
            d.visibleSize?.width ?? d.size.width,
            d.visibleSize?.height ?? d.size.height,
          ),
      ];
      return validateBounds(saved, displays);
    } on Object catch (e) {
      log.warn('could not restore window bounds', e);
      return null;
    }
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 600), save);
  }

  Future<void> save() async {
    if (!_ready) return;
    try {
      // Minimised geometry is meaningless.
      if (await windowManager.isMinimized()) return;
      final state = WindowBounds(
        await windowManager.getBounds(),
        maximized: await windowManager.isMaximized(),
      );
      final tmp = File('${_stateFile.path}.tmp');
      await tmp.writeAsString(jsonEncode(state.toJson()));
      await tmp.rename(_stateFile.path);
    } on Object catch (e) {
      log.warn('could not save window bounds', e);
    }
  }

  /// Brings the window back and gives it the keyboard (tray, global
  /// shortcut). [fromShortcut]: the global shortcut asked, so Windows'
  /// focus-stealing protection may need a nudge (see [_nudgeForeground]).
  Future<void> showAndFocus({bool fromShortcut = false}) async {
    if (!_ready) return;
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
    if (!fromShortcut || !Platform.isWindows) return;
    // Windows sometimes leaves a window brought forward from the background
    // without the keyboard. Only then, nudge it.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (await windowManager.isFocused()) return;
    await _waitForModifiersReleased();
    _nudgeForeground();
    await windowManager.focus();
  }

  static final _user32 = Platform.isWindows
      ? DynamicLibrary.open('user32.dll')
      : null;

  /// Waits (up to 1 s) until Ctrl and Shift are let go: an Alt tap while
  /// Shift is held would be Alt+Shift, which switches the keyboard layout.
  static Future<void> _waitForModifiersReleased() async {
    try {
      final keyState = _user32!
          .lookupFunction<Int16 Function(Int32), int Function(int)>(
            'GetAsyncKeyState',
          );
      const vkShift = 0x10, vkControl = 0x11, vkMenu = 0x12;
      bool down(int vk) => keyState(vk) & 0x8000 != 0;
      for (var i = 0; i < 20; i++) {
        if (!down(vkShift) && !down(vkControl) && !down(vkMenu)) return;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } on Object catch (e) {
      log.warn('reading the keyboard state', e);
    }
  }

  /// Windows only lets the app that received the last input take the
  /// foreground. A tap of Alt counts as that input (the usual workaround for
  /// launchers). Only used when a normal focus was refused.
  static void _nudgeForeground() {
    try {
      final keybdEvent = _user32!
          .lookupFunction<
            Void Function(Uint8, Uint8, Uint32, IntPtr),
            void Function(int, int, int, int)
          >('keybd_event');
      const vkMenu = 0x12, keyUp = 0x0002;
      keybdEvent(vkMenu, 0, 0, 0);
      keybdEvent(vkMenu, 0, keyUp, 0);
    } on Object catch (e) {
      log.warn('could not allow the window to take focus', e);
    }
  }

  @override
  void onWindowMoved() => _scheduleSave();
  @override
  void onWindowResized() => _scheduleSave();
  @override
  void onWindowMaximize() => _scheduleSave();
  @override
  void onWindowUnmaximize() => _scheduleSave();

  @override
  Future<void> onWindowClose() async {
    log.info('close requested', {'toTray': minimizeToTray()});
    await save();
    if (minimizeToTray()) {
      await windowManager.hide();
    } else {
      await onQuitRequested?.call();
    }
  }

  /// Closes the native window for good (after cleanup). Bypasses the
  /// prevent-close handling above.
  Future<void> destroy() async {
    _saveDebounce?.cancel();
    windowManager.removeListener(this);
    await windowManager.destroy();
  }
}
