import '../../../data/db/app_database.dart';
import '../../../domain/models/parsed_capture.dart';
import '../../../domain/services/capture_parser.dart';
import '../../calendar/application/event_actions.dart';
import '../../capture/application/capture.dart';
import '../../notes/application/note_draft.dart';
import '../../reminders/application/reminder_draft.dart';
import 'inbox.dart';

/// What a waiting Inbox item can be made into.
enum OrganiseKind {
  task('Task', 'a task', 'task', CaptureKind.task, EntityType.task),
  note('Note', 'a note', 'note', CaptureKind.note, EntityType.note),
  reminder(
    'Reminder',
    'a reminder',
    'reminder',
    CaptureKind.reminder,
    EntityType.reminder,
  ),
  event('Event', 'an event', 'event', CaptureKind.event, EntityType.event);

  const OrganiseKind(
    this.label,
    this.what,
    this._prefix,
    this.capture,
    this.entity,
  );

  /// Its name ('Task').
  final String label;

  /// It in a sentence ('a task').
  final String what;

  /// The word quick capture reads it from ("note: …").
  final String _prefix;

  /// What quick capture calls it.
  final CaptureKind capture;

  /// What the organised item is linked to.
  final EntityType entity;
}

/// A kind word quick capture reads at the start of a text ("note:",
/// "remind me to", "e:"), with the space after it.
final _kindWord = RegExp(
  r'^\s*(?:(?:note|n|event|e|reminder|r|task|t|todo)\s*:\s*|'
  r'remind\s+me\s+(?:to\s+|about\s+|that\s+)?)',
  caseSensitive: false,
);

/// [content] as quick capture would read it as [kind]: a kind word it
/// starts with swapped for [kind]'s ("note: buy milk" as a task is "task:
/// buy milk").
String organiseInput(String content, OrganiseKind kind) =>
    '${kind._prefix}: ${content.trimLeft().replaceFirst(_kindWord, '')}';

/// Item text [text] read the way quick capture reads it (dates, tags,
/// priority, project), as [kind]. A note is read whole; anything else from
/// its start (see [captureParseInput]).
///
/// Its side: one a tag in the text names (#work, #personal), else the
/// item's own [side], else what the parser makes of it (the words, or the
/// current view's default).
ParsedCapture organiseParse(
  CaptureParser parser,
  String text,
  OrganiseKind kind, {
  LifeEnvironment? side,
  DateTime? now,
}) {
  final input = organiseInput(
    kind == OrganiseKind.note ? text : captureParseInput(text),
    kind,
  );
  final c = parser.parse(input, now: now);
  return c.copyWith(environment: taggedSide(c) ?? side ?? c.environment);
}

/// [projectId] when that project is on [env]'s side (in [projectSides]);
/// null otherwise (a project holds only its own side's items).
String? _projectOn(
  String? projectId,
  LifeEnvironment env,
  Map<String, LifeEnvironment> projectSides,
) => projectId != null && projectSides[projectId] == env ? projectId : null;

/// The note [c] (read as a note) becomes, as the note editor opens with it.
NoteDraft organiseNoteDraft(
  ParsedCapture c, {
  Map<String, LifeEnvironment> projectSides = const {},
}) {
  final env = c.environment ?? LifeEnvironment.work;
  final note = captureNote(c);
  var draft = NoteDraft(
    environment: env,
    title: note.title,
    body: note.body,
    projectId: _projectOn(c.projectId, env, projectSides),
  );
  for (final t in c.tags) {
    draft = draft.withTag(t);
  }
  return draft;
}

/// The longest reminder or event title.
const _maxTitle = 300;

String _titleOf(ParsedCapture c) {
  final t = captureTitle(c);
  return t.length > _maxTitle ? t.substring(0, _maxTitle).trimRight() : t;
}

/// The item's [whole] text when the title made of [c] doesn't carry all of
/// it (it was read only from its start, or the title had to be cut), so
/// it goes in the notes and nothing is lost; '' when the title does.
String _overflow(ParsedCapture c, String whole) {
  final w = whole.trim();
  return w.length > capturePreviewMax || captureTitle(c).length > _maxTitle
      ? w
      : '';
}

/// The reminder [c] (read as a reminder) becomes, as the reminder editor
/// opens with it, at [now]: at the time it names (a day without a time at
/// 9:00; a repeat from its next time), or the next full hour when it names
/// none. A time that has passed is kept as written: the editor says so
/// when saving. When the title can't carry the item's [whole] text, the
/// whole text goes in its notes.
ReminderDraft organiseReminderDraft(
  ParsedCapture c,
  DateTime now, {
  String whole = '',
}) {
  final env = c.environment ?? LifeEnvironment.work;
  final fresh = ReminderDraft.fresh(env, now);
  final written = c.date != null && c.minuteOfDay == null
      ? DateTime(
          c.date!.year,
          c.date!.month,
          c.date!.day,
          reminderDefaultMinute ~/ 60,
          reminderDefaultMinute % 60,
        )
      : c.dateTime(now);
  final at = reminderTimeFor(c, now).at ?? written;
  return fresh.copyWith(
    title: _titleOf(c),
    day: at == null ? null : DateTime(at.year, at.month, at.day),
    hour: at?.hour,
    minute: at?.minute,
    recurrence: () => c.recurrence,
    notes: _overflow(c, whole),
  );
}

/// The event [c] (read as an event) becomes, as the event editor opens
/// with it, at [now]: at the time it names, for as long as it says (an
/// hour when it doesn't); all day on a day named without a time; today
/// from the next whole hour when it names no day. A timed one gets
/// [defaultReminder] (Settings), an all-day one none, as a new event does.
/// When the title can't carry the item's [whole] text, the whole text
/// goes in its description.
EventDraft organiseEventDraft(
  ParsedCapture c,
  DateTime now, {
  String whole = '',
  int? defaultReminder,
  Map<String, LifeEnvironment> projectSides = const {},
}) {
  final env = c.environment ?? LifeEnvironment.work;
  final EventDraft base;
  if (c.hasTime) {
    final start = c.dateTime(now)!;
    // (by the clock, so a clock-change day keeps the length it says)
    final end = DateTime(
      start.year,
      start.month,
      start.day,
      start.hour,
      start.minute + (c.durationMinutes ?? 60),
    );
    base = EventDraft.at(start, env).copyWith(
      endDay: DateTime(end.year, end.month, end.day),
      endHour: end.hour,
      endMinute: end.minute,
    );
  } else if (c.date case final day?) {
    base = EventDraft.on(
      day,
      env,
      now: now,
    ).copyWith(allDay: true, endDay: DateTime(day.year, day.month, day.day));
  } else {
    base = EventDraft.on(now, env, now: now);
  }
  return base.copyWith(
    title: _titleOf(c),
    recurrence: () => c.recurrence,
    reminderMinutes: () => base.allDay ? null : defaultReminder,
    projectId: () => _projectOn(c.projectId, env, projectSides),
    description: _overflow(c, whole),
  );
}
