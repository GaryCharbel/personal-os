import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

enum LogLevel { debug, info, warn, error }

/// Structured JSON-lines logger writing to a rotating local file. Nothing
/// leaves the machine (no telemetry).
class AppLogger {
  AppLogger._();

  IOSink? _sink;
  Directory? _dir;
  int _bytesSinceCheck = 0;
  bool _rotating = false;
  String? _path;
  static const _maxBytes = 2 * 1024 * 1024;

  String? get path => _path;

  Future<void> init(Directory dir) async {
    _dir = dir;
    try {
      await dir.create(recursive: true);
      await _open(rotateIfLarge: true);
    } on Object catch (e) {
      debugPrint('Logger init failed: $e');
    }
  }

  Future<void> _open({required bool rotateIfLarge}) async {
    final dir = _dir!;
    final file = File(p.join(dir.path, 'personal_os.log'));
    if (rotateIfLarge &&
        await file.exists() &&
        await file.length() > _maxBytes) {
      final old = File(p.join(dir.path, 'personal_os.1.log'));
      if (await old.exists()) await old.delete();
      await file.rename(old.path);
    }
    _path = file.path;
    _sink = File(file.path).openWrite(mode: FileMode.append);
  }

  /// Rotation while running (the app can live in the tray for weeks): every
  /// ~64 KB written, check the size and roll over past [_maxBytes].
  Future<void> _maybeRotate() async {
    if (_rotating || _dir == null || _path == null) return;
    _rotating = true;
    try {
      if (await File(_path!).length() <= _maxBytes) return;
      final sink = _sink;
      _sink = null;
      await sink?.flush();
      await sink?.close();
      await _open(rotateIfLarge: true);
    } on Object catch (e) {
      debugPrint('Log rotation failed: $e');
    } finally {
      _rotating = false;
    }
  }

  void _write(
    LogLevel level,
    String message, [
    Object? error,
    StackTrace? stack,
    Map<String, Object?>? data,
  ]) {
    final entry = <String, Object?>{
      'ts': DateTime.now().toUtc().toIso8601String(),
      'level': level.name,
      'msg': message,
      if (error != null) 'error': error.toString(),
      if (stack != null)
        'stack': stack.toString().split('\n').take(12).join('\n'),
      ...?data,
    };
    final line = jsonEncode(entry);
    if (kDebugMode) debugPrint(line);
    _sink?.writeln(line);
    _bytesSinceCheck += line.length;
    if (_bytesSinceCheck > 64 * 1024) {
      _bytesSinceCheck = 0;
      unawaited(_maybeRotate());
    }
  }

  void debug(String m, [Map<String, Object?>? data]) =>
      _write(LogLevel.debug, m, null, null, data);
  void info(String m, [Map<String, Object?>? data]) =>
      _write(LogLevel.info, m, null, null, data);
  void warn(String m, [Object? e, Map<String, Object?>? data]) =>
      _write(LogLevel.warn, m, e, null, data);
  void error(
    String m,
    Object e, [
    StackTrace? st,
    Map<String, Object?>? data,
  ]) => _write(LogLevel.error, m, e, st, data);

  /// Measures an async operation and logs it when it is slow.
  Future<T> timed<T>(
    String label,
    Future<T> Function() op, {
    int warnMs = 250,
  }) async {
    final sw = Stopwatch()..start();
    try {
      return await op();
    } finally {
      sw.stop();
      if (sw.elapsedMilliseconds >= warnMs) {
        warn('slow: $label', null, {'ms': sw.elapsedMilliseconds});
      }
    }
  }

  Future<void> flush() async => _sink?.flush();
}

final log = AppLogger._();
