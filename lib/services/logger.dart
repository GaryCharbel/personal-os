import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'log_redaction.dart';

enum LogLevel { debug, info, warn, error }

/// Structured JSON-lines logger writing to a rotating local file. Nothing
/// leaves the machine (no telemetry).
///
/// Writes are synchronous appends to a [RandomAccessFile]: each line is a
/// few hundred bytes that the OS caches, so this costs microseconds, and it
/// means rotation is a simple close → rename → reopen with no async window in
/// which lines could be buffered, reordered or lost.
class AppLogger {
  AppLogger._();

  RandomAccessFile? _file;
  Directory? _dir;
  String? _path;

  /// Size of the current file, tracked as we write.
  int _size = 0;

  /// After a failed rename (e.g. a scanner holds the file), the size at which
  /// to try again, so a failure isn't retried on every line.
  int? _retryAt;
  static const _maxBytes = 2 * 1024 * 1024;
  static const _fileName = 'personal_os.log';
  static const _rotatedName = 'personal_os.1.log';

  /// First line of every log file in the current format (errors reduced to
  /// their type and codes, see log_redaction.dart). A file without it was
  /// written before, when an error's text could repeat what was typed.
  static const formatMarker = '{"logFormat":2}';

  String? get path => _path;

  Future<void> init(Directory dir) async {
    close();
    _dir = dir;
    try {
      await dir.create(recursive: true);
      _clearOldFormat(dir);
      _openCurrent();
      if (_size > _maxBytes) _rotate();
    } on Object catch (e) {
      debugPrint('Logger init failed: $e');
    }
  }

  /// Deletes this folder's two log files once, when the current one was
  /// written before [formatMarker] existed. Only those two files; the older
  /// first, so that if it can't go (a scanner holds it) the current one
  /// stays unmarked and both are tried again next start. Never throws.
  void _clearOldFormat(Directory dir) {
    final current = File(p.join(dir.path, _fileName));
    try {
      if (!current.existsSync() || _startsWithMarker(current)) return;
      final rotated = File(p.join(dir.path, _rotatedName));
      if (FileSystemEntity.typeSync(rotated.path) !=
          FileSystemEntityType.notFound) {
        rotated.deleteSync();
      }
      current.deleteSync();
    } on Object catch (e) {
      debugPrint('Clearing the old log failed, trying next start: $e');
    }
  }

  static bool _startsWithMarker(File file) {
    final marker = utf8.encode(formatMarker);
    final raf = file.openSync();
    try {
      final head = raf.readSync(marker.length);
      return listEquals(head, marker);
    } finally {
      raf.closeSync();
    }
  }

  void _openCurrent() {
    final file = File(p.join(_dir!.path, _fileName));
    _path = file.path;
    _file = file.openSync(mode: FileMode.append);
    _size = _file!.lengthSync();
    // A new file starts with the marker, so the next start keeps it.
    if (_size == 0) _append(formatMarker);
  }

  /// Rolls the log over. If the rename fails, logging continues in the
  /// current file and the rotation is retried after another [_maxBytes].
  /// A file from before [formatMarker] (its clear failed at start) is
  /// deleted rather than kept: kept, the next start would see a marked
  /// current file and never clear it.
  void _rotate() {
    final dir = _dir;
    if (dir == null) return;
    try {
      _file?.closeSync();
      _file = null;
      final current = File(p.join(dir.path, _fileName));
      final rotated = File(p.join(dir.path, _rotatedName));
      if (rotated.existsSync()) rotated.deleteSync();
      if (_startsWithMarker(current)) {
        current.renameSync(rotated.path);
      } else {
        current.deleteSync();
      }
      _retryAt = null;
    } on Object catch (e) {
      debugPrint('Log rotation failed, continuing in place: $e');
      _retryAt = _size + _maxBytes;
    }
    try {
      _openCurrent();
    } on Object catch (e) {
      debugPrint('Log file could not be reopened: $e');
    }
  }

  void _append(String line) {
    final file = _file;
    if (file == null) return;
    try {
      final bytes = utf8.encode('$line\n');
      file.writeFromSync(bytes);
      _size += bytes.length;
      if (_size > (_retryAt ?? _maxBytes)) _rotate();
    } on Object catch (e) {
      debugPrint('Log write failed: $e');
    }
  }

  void _write(
    LogLevel level,
    String message, [
    Object? error,
    StackTrace? stack,
    Map<String, Object?>? data,
  ]) {
    // Everything passes through log_redaction: the file must never hold
    // what was typed, whatever a call site hands over.
    final entry = <String, Object?>{
      'ts': DateTime.now().toUtc().toIso8601String(),
      'level': level.name,
      'msg': logMessage(message),
      if (error != null) 'error': describeError(error),
      if (stack != null)
        'stack': stack.toString().split('\n').take(12).join('\n'),
      for (final MapEntry(:key, :value) in (data ?? const {}).entries)
        key: logValue(value),
    };
    final line = jsonEncode(entry);
    if (kDebugMode) debugPrint(line);
    _append(line);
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

  /// Pushes buffered bytes to disk (e.g. before the app quits).
  Future<void> flush() async {
    try {
      _file?.flushSync();
    } on Object catch (e) {
      debugPrint('Log flush failed: $e');
    }
  }

  /// Closes the file (app shutdown, tests).
  void close() {
    try {
      _file?.closeSync();
    } on Object {
      // Already closed or never opened.
    }
    _file = null;
  }
}

final log = AppLogger._();
