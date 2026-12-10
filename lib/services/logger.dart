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
  String? _path;
  static const _maxBytes = 2 * 1024 * 1024;

  String? get path => _path;

  Future<void> init(Directory dir) async {
    try {
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, 'personal_os.log'));
      if (await file.exists() && await file.length() > _maxBytes) {
        final old = File(p.join(dir.path, 'personal_os.1.log'));
        if (await old.exists()) await old.delete();
        await file.rename(old.path);
      }
      _path = file.path;
      _sink = File(file.path).openWrite(mode: FileMode.append);
    } on Object catch (e) {
      debugPrint('Logger init failed: $e');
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
