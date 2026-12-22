/// What the local log may keep of an error, a message or a value.
///
/// The log is what someone attaches to a bug report, so it must never hold
/// what was typed. An error's own text can: a SQLite error lists the values
/// it was saving, and the app's errors quote titles and file names for the
/// person reading them. So only an error's type and the codes that say what
/// failed are kept; the stack trace says where.
library;

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart'
    show CouldNotRollBackException, DriftWrappedException, InvalidDataException;
// The app's database runs on a background isolate: its errors arrive
// wrapped in a DriftRemoteException.
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart' show SqliteException;

/// Longest error description, message or text value kept in a log line.
const maxLoggedErrorLength = 300;
const maxLoggedMessageLength = 160;

/// [error] as its type plus only the parts known to carry no content: a
/// SQLite result code, operation and message (the engine's text, never the
/// values), a drift validation rule's field, a file error's OS code. Any
/// other error is its type alone.
String describeError(Object error) =>
    _cap(_describe(error, 0), maxLoggedErrorLength);

String _describe(Object error, int depth) {
  final type = error.runtimeType.toString();
  if (depth > 3) return type;
  String inner(Object? cause) =>
      cause == null ? 'unknown' : _describe(cause, depth + 1);
  return switch (error) {
    SqliteException(:final operation, :final explanation) =>
      'SqliteException(${error.extendedResultCode}): '
          '${operation == null ? '' : 'while $operation, '}'
          '${error.message}${explanation == null ? '' : ', $explanation'}',
    DriftRemoteException(:final remoteCause) => '$type: ${inner(remoteCause)}',
    DriftWrappedException(:final cause) => '$type: ${inner(cause)}',
    CouldNotRollBackException(:final cause, :final exception) =>
      '$type: ${inner(exception)}; rolled back because of ${inner(cause)}',
    InvalidDataException(:final errors) =>
      '$type: ${[for (final e in errors.entries) '${e.key.dartGetterName}: ${e.value.message}'].join('; ')}',
    FileSystemException(:final message, :final osError) =>
      '$type: $message'
          '${osError == null ? '' : ' (OS error ${osError.errorCode}: ${osError.message})'}',
    TimeoutException(:final duration) => '$type after $duration',
    _ => type,
  }.replaceAll(RegExp(r'\s*\n\s*'), ' ');
}

/// A log message as one capped line. Messages name the operation; they are
/// written in code, never built from what was typed.
String logMessage(String message) =>
    _cap(message.replaceAll(RegExp(r'\s*\n\s*'), ' '), maxLoggedMessageLength);

final _identifier = RegExp(r'^[A-Za-z0-9_.:\-]{0,64}$');

/// A structured log value: numbers, flags and identifiers (ids, enum names,
/// codes) are kept; any other text is replaced by its length, so a title or
/// a note passed by mistake never reaches the file.
Object? logValue(Object? value) => switch (value) {
  null || num() || bool() => value,
  Enum() => value.name,
  String() when _identifier.hasMatch(value) => value,
  String() => '<text omitted, ${value.length} chars>',
  _ => '<${value.runtimeType} omitted>',
};

String _cap(String s, int max) =>
    s.length <= max ? s : '${s.substring(0, max - 1)}…';
