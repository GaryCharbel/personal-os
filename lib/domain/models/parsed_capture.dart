import 'package:freezed_annotation/freezed_annotation.dart';

import 'enums.dart';
import 'recurrence_rule.dart';

part 'parsed_capture.freezed.dart';

/// What a quick-capture line should become.
enum CaptureKind {
  task('Task'),
  reminder('Reminder'),
  event('Event'),
  note('Note');

  const CaptureKind(this.label);
  final String label;
}

/// The interpretation of a quick-capture line. Always shown to the user for
/// confirmation before anything is saved.
@freezed
abstract class ParsedCapture with _$ParsedCapture {
  const ParsedCapture._();

  const factory ParsedCapture({
    required String raw,
    required String title,
    required CaptureKind kind,

    /// Local calendar day, time component zeroed.
    DateTime? date,

    /// Minutes after midnight, local time.
    int? minuteOfDay,
    LifeEnvironment? environment,
    Priority? priority,
    RecurrenceRule? recurrence,
    int? durationMinutes,
    String? projectId,
    @Default(<String>[]) List<String> tags,

    /// Human readable fragments that were recognised ("tomorrow", "3 PM").
    @Default(<String>[]) List<String> recognised,

    /// True when the text was only details ("tomorrow 3pm #x") and nothing
    /// was left for a title; [title] then falls back to the whole text.
    @Default(false) bool untitled,
  }) = _ParsedCapture;

  bool get hasTime => minuteOfDay != null;

  /// Combined local date-time, defaulting to [date] at midnight when no time
  /// was given, or today when only a time was given.
  DateTime? dateTime(DateTime now) {
    if (date == null && minuteOfDay == null) return null;
    final day = date ?? DateTime(now.year, now.month, now.day);
    final m = minuteOfDay ?? 0;
    return DateTime(day.year, day.month, day.day, m ~/ 60, m % 60);
  }
}
