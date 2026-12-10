import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:nativeapi/nativeapi.dart' as na;
import 'package:path/path.dart' as p;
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
class WindowService {
  WindowService(this._stateFile);

  final File _stateFile;
  Timer? _saveDebounce;
  Window? _window;
  ListenerId? _listener;
  bool _closing = false;

  /// Decides what the close button does (true = hide to tray).
  bool Function() minimizeToTray = () => false;
  Future<void> Function()? onQuitRequested;

  static const minSize = Size(1100, 700);
  static const defaultSize = Size(1440, 900);

  static Future<WindowService> create(Directory dataDir) async =>
      WindowService(File(p.join(dataDir.path, 'window_state.json')));

  Future<void> initialize({required bool startHidden}) async {
    final window = WindowManager.instance.getCurrent();
    if (window == null) {
      log.warn('no native window handle; window features disabled');
      return;
    }
    _window = window;
    window
      ..title = 'Personal OS'
      ..minimumSize = minSize.toNative();

    final bounds = await _restorableBounds();
    if (bounds != null) {
      window.bounds = bounds.rect.toNative();
      if (bounds.maximized) window.maximize();
    } else {
      window
        ..setSize(defaultSize.toNative(), false)
        ..center();
    }
    if (!startHidden) {
      window
        ..show()
        ..focus();
    }

    _listener = window.addListener((event) async {
      switch (event) {
        case WindowMovedEvent() ||
            WindowResizedEvent() ||
            WindowMaximizedEvent() ||
            WindowRestoredEvent():
          _scheduleSave();
        case WindowCloseRequestedEvent(:final request):
          if (_closing) return; // our own destroy(): let it through
          log.info('close requested', {'toTray': minimizeToTray()});
          // We decide what closing means: hide to tray or quit cleanly.
          request.cancel();
          await save();
          if (minimizeToTray()) {
            window.hide();
          } else {
            await onQuitRequested?.call();
          }
        default:
          break;
      }
    });
  }

  Future<WindowBounds?> _restorableBounds() async {
    try {
      if (!await _stateFile.exists()) return null;
      final saved = WindowBounds.fromJson(
        jsonDecode(await _stateFile.readAsString()),
      );
      final displays = [
        for (final d in na.DisplayManager.instance.getAll())
          d.workArea.toRect(),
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
    final w = _window;
    if (w == null || w.isMinimized) return; // minimised geometry is meaningless
    try {
      final state = WindowBounds(w.bounds.toRect(), maximized: w.isMaximized);
      final tmp = File('${_stateFile.path}.tmp');
      await tmp.writeAsString(jsonEncode(state.toJson()));
      await tmp.rename(_stateFile.path);
    } on Object catch (e) {
      log.warn('could not save window bounds', e);
    }
  }

  void showAndFocus() {
    final w = _window;
    if (w == null) return;
    if (w.isMinimized) w.restore();
    w
      ..show()
      ..focus();
  }

  /// Closes the native window for good (after cleanup).
  void destroy() {
    final w = _window;
    if (w == null) return;
    _closing = true;
    w.close();
  }

  void dispose() {
    _saveDebounce?.cancel();
    if (_listener != null) _window?.removeListener(_listener!);
  }
}
