import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/inbox_repository.dart';
import '../../../domain/models/parsed_capture.dart';
import '../../../domain/services/capture_parser.dart';
import '../../../domain/services/category_suggester.dart';
import '../../../services/logger.dart';
import '../../inbox/application/inbox.dart';
import '../../inbox/application/inbox_actions.dart';
import '../../notes/application/note_draft.dart';
import '../../notes/application/notes.dart';
import '../../tasks/application/task_actions.dart';
import '../../tasks/application/task_list.dart';

/// The environment new captures go to when the text doesn't say: the
/// current view, else the default from Settings.
final captureEnvironmentProvider = Provider<LifeEnvironment>(
  (ref) =>
      ref.watch(environmentFilterProvider).environment ??
      ref.watch(settingsProvider.select((s) => s.defaultCaptureEnvironment)),
);

/// Text typed in an open quick capture box and not yet saved (null when
/// there's none), so quitting the app can keep it.
class UnsavedCapture extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? text) =>
      state = text == null || text.trim().isEmpty ? null : text;
}

final unsavedCaptureProvider = NotifierProvider<UnsavedCapture, String?>(
  UnsavedCapture.new,
);

/// Ends text that had to be shortened to fit the Inbox.
const shortenedNote = ' … (shortened to fit the Inbox)';

/// [text] as the Inbox can hold it: trimmed, and when it's longer than the
/// Inbox's limit, cut to fit with [shortenedNote] at the end (never in the
/// middle of an emoji), so it's never refused.
String textForInbox(String text) {
  final t = text.trim();
  if (InboxRepository.lengthOf(t) <= InboxRepository.maxLength) return t;
  var cut = InboxRepository.maxLength - shortenedNote.length;
  // (don't leave half of a two-unit character)
  final unit = t.codeUnitAt(cut - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) cut--;
  return '${t.substring(0, cut).trimRight()}$shortenedNote';
}

/// On quit: keeps text still typed in the quick capture box in the Inbox
/// (as typed, for both sides; shortened when over the limit), so quitting
/// never loses it. True when something was kept.
///
/// The text is taken before saving, so a second quit while this one saves
/// finds nothing (one copy); it's put back when saving fails. Bounded in
/// time. A failure is logged with the error's type only: an error's text can
/// repeat what was typed.
Future<bool> keepUnsavedCapture(ProviderContainer container) async {
  final text = container.read(unsavedCaptureProvider);
  if (text == null) return false;
  final unsaved = container.read(unsavedCaptureProvider.notifier)..set(null);
  try {
    await container
        .read(inboxRepositoryProvider)
        .add(textForInbox(text))
        .timeout(const Duration(seconds: 2));
    log.info('kept unsaved capture text in the Inbox on quit');
    return true;
  } on Object catch (e) {
    if (container.read(unsavedCaptureProvider) == null) unsaved.set(text);
    log.error(
      'keeping unsaved capture text on quit failed',
      e.runtimeType.toString(),
    );
    return false;
  }
}

/// Categories in use per environment, with counts (for suggestions).
final categoryUsageProvider = StreamProvider.autoDispose
    .family<List<CategoryUsage>, LifeEnvironment>(
      (ref, env) => ref.watch(taskRepositoryProvider).watchCategoryUsage(env),
    );

/// The offline interpreter, knowing the user's projects (so "Acme" in the
/// text links the project) and date format.
final captureParserProvider = Provider<CaptureParser>((ref) {
  final projects = ref.watch(projectsByIdProvider).value?.values ?? const [];
  return CaptureParser(
    projects: [
      for (final p in projects)
        // (an archived project isn't offered for new tasks)
        if (p.status != ProjectStatus.archived)
          ProjectHint(id: p.id, name: p.name, environment: p.environment),
    ],
    monthFirst: !ref.watch(settingsProvider.select((s) => s.dayFirst)),
    defaultEnvironment: ref.watch(captureEnvironmentProvider),
  );
});

/// The task's title, or '' when the text was only details ("tomorrow 3pm").
String captureTitle(ParsedCapture c) => c.untitled ? '' : c.title.trim();

/// The longest task title (the column's limit); longer text can still be
/// kept in the Inbox.
const captureTitleMax = 500;

/// The most of the text the preview reads. The interpreter scans the whole
/// text dozens of times (and once per project for names), so its cost grows
/// with the length; past this, the text can't be a task title anyway (only
/// kept in the Inbox, which stores it whole, unread).
const capturePreviewMax = 600;

/// What the preview interprets of [text]: all of it, or its first
/// [capturePreviewMax] characters, counted from its first non-blank one
/// (as [tooLongToAdd] counts), so leading blank lines never cut its end.
String captureParseInput(String text) {
  final t = text.trimLeft();
  return t.length <= capturePreviewMax ? t : t.substring(0, capturePreviewMax);
}

/// Whether [text] (as typed) is too long to be added as what [c] reads as
/// (it can still be kept in the Inbox): text past what the preview reads
/// (a note would lose its end), or a task title over [captureTitleMax].
bool tooLongToAdd(String text, ParsedCapture c) =>
    text.trim().length > capturePreviewMax ||
    (c.kind != CaptureKind.note && captureTitle(c).length > captureTitleMax);

/// The note a "note: …" capture becomes: its first line is the title
/// (when it fits one), the rest its text; a single long line is all text.
({String title, String body}) captureNote(ParsedCapture c) {
  final text = c.title.trim();
  final br = text.indexOf('\n');
  final first = (br < 0 ? text : text.substring(0, br)).trim();
  if (first.length > NoteDraft.maxTitle) return (title: '', body: text);
  return (title: first, body: br < 0 ? '' : text.substring(br + 1).trim());
}

/// A reminder with a date but no time goes off at 9:00 that day.
const reminderDefaultMinute = 9 * 60;

/// When a reminder capture ("remind me to … at 10am") will notify, or why it
/// won't (then it's added as a task without a reminder). Shown in the
/// preview before saving, and used to save, so the two agree.
///
/// Times are wall-clock (9:00 stays 9:00 on a clock-change day). A
/// repeating reminder whose first time has passed moves to the next
/// occurrence. [grace]: on save, a time that passed moments ago (shown as
/// upcoming in the preview) still counts; it fires right away.
({DateTime? at, String? problem}) reminderTimeFor(
  ParsedCapture c,
  DateTime now, {
  Duration grace = Duration.zero,
}) {
  if (c.kind != CaptureKind.reminder) return (at: null, problem: null);
  final date = c.date;
  if (date == null && c.minuteOfDay == null) {
    return (
      at: null,
      problem:
          'No time given, so it’s added as a task without a reminder. Add '
          'one, e.g. “at 5pm”, “tomorrow 9am” or “in 1 hour”.',
    );
  }
  var at = date != null && c.minuteOfDay == null
      ? DateTime(
          date.year,
          date.month,
          date.day,
          reminderDefaultMinute ~/ 60,
          reminderDefaultMinute % 60,
        )
      : c.dateTime(now)!;
  if (!at.isAfter(now.subtract(grace))) {
    final next = c.recurrence?.nextAfter(at, now);
    if (next == null) {
      return (
        at: null,
        problem:
            'That time has already passed, so it’s added without a reminder. '
            'Give a later time to be reminded.',
      );
    }
    at = next;
  }
  return (at: at, problem: null);
}

/// Saves a confirmed capture. Like TaskActions, it reports through the
/// app-level messenger (the dialog closes right after).
class CaptureActions {
  CaptureActions._(this._container, this._messenger, this._router);

  factory CaptureActions.of(BuildContext context) => CaptureActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
    GoRouter.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;
  final GoRouter _router;

  late final _inbox = InboxActions(_container, _messenger, _router);

  /// Keeps what was typed ([c]'s raw text, as typed) in the Inbox, to
  /// organise later: Alt+Enter. On the side the text names (#work,
  /// #personal), else the current view's (none when viewing both). True
  /// when it was kept (it says so); otherwise it said why.
  ///
  /// [raw] is the whole text when [c] was read from only its start (see
  /// [captureParseInput]).
  Future<bool> keepInInbox(
    ParsedCapture c, {
    String? raw,
    void Function(String message)? onFailed,
  }) async =>
      await _inbox.keep(
        onFailed: onFailed,
        raw ?? c.raw,
        kind: inboxKindFor(c.kind),
        env:
            taggedSide(c) ??
            _container.read(environmentFilterProvider).environment,
      ) !=
      null;

  /// Creates the note the capture describes ("note: …"). True when the
  /// text was saved: as that note, or, when adding the note failed, in the
  /// Inbox instead (so it's never lost). False when the note can't be saved
  /// as written (it said why, so it can be fixed in the box), or when even
  /// the Inbox couldn't keep it (it said why; the text stays in the box).
  ///
  /// [onFailed] gets the message when nothing could be saved (the box shows
  /// it); without it, a toast says it.
  Future<bool> saveAsNote(
    ParsedCapture c, {
    void Function(String message)? onFailed,
  }) async {
    final note = captureNote(c);
    final draft = NoteDraft(
      environment: c.environment ?? _container.read(captureEnvironmentProvider),
      title: note.title,
      body: note.body,
      tags: c.tags,
    );
    final problem = draft.problem;
    if (problem != null) {
      if (onFailed != null) {
        onFailed(problem);
      } else if (_messenger.mounted) {
        Toast.errorOn(_messenger, problem);
      }
      return false;
    }
    final env = draft.environment;
    try {
      await _container
          .read(noteRepositoryProvider)
          .create(
            environment: env,
            title: draft.title,
            body: draft.body,
            tags: draft.tags,
          );
    } on Object catch (e, st) {
      log.error('saving note capture failed', e, st);
      // Not lost: kept in the Inbox, as typed, to organise later.
      final kept = await _inbox.keep(
        c.raw,
        kind: inboxKindFor(c.kind),
        env: env,
        announce: false,
        failed: 'Couldn’t add it as a note, nor keep it in your Inbox',
        onFailed: onFailed,
      );
      if (kept == null) return false;
      _inbox.keptInstead(env: env, what: 'a note');
      return true;
    }
    if (!_messenger.mounted) return true;
    final view = _container.read(environmentFilterProvider);
    final otherEnv = !view.matches(env);
    // What the note is known by, short enough for a message.
    var name = draft.title.isNotEmpty
        ? draft.title
        : plainLine(draft.body.split('\n').first);
    if (name.isEmpty) name = 'Untitled note';
    if (name.length > 60) name = '${name.substring(0, 60)}…';
    Toast.successOn(
      _messenger,
      otherEnv
          ? 'Note added to ${env.label}: “$name”. You’re viewing '
                '${view.label}; Open switches to it.'
          : 'Note added: “$name”.',
      action: SnackBarAction(
        label: 'Open',
        onPressed: () {
          if (otherEnv) {
            _container
                .read(environmentFilterProvider.notifier)
                .set(EnvironmentFilter.values.byName(env.name));
          }
          // (so a search or tag left on the page doesn't hide it)
          _container.read(notesSearchProvider.notifier).set('');
          _container.read(notesTagFilterProvider.notifier).set(null);
          _router.go('/notes');
        },
      ),
    );
    return true;
  }

  /// Creates the task the capture describes. True when the text was saved:
  /// as that task, or, when adding the task failed, in the Inbox instead
  /// (so it's never lost). False when there's no title yet, or when even
  /// the Inbox couldn't keep it (it said why; the text stays in the box).
  ///
  /// [onFailed] gets the message when nothing could be saved (the box shows
  /// it); without it, a toast says it.
  Future<bool> saveAsTask(
    ParsedCapture c, {
    String? category,
    void Function(String message)? onFailed,
  }) async {
    final title = captureTitle(c);
    if (title.isEmpty || title.length > captureTitleMax) return false;
    final LifeEnvironment env =
        c.environment ?? _container.read(captureEnvironmentProvider);
    final now = DateTime.now();
    // The preview showed this a moment ago: a time that just passed still
    // counts (it fires right away) rather than being dropped.
    final reminder = reminderTimeFor(c, now, grace: const Duration(minutes: 2));
    // A reminder for a day without a time is due when it goes off.
    final due = reminder.at ?? c.dateTime(now);
    String? id;
    try {
      final tags = _container.read(tagRepositoryProvider);
      final tagIds = [
        for (final name in c.tags) (await tags.getOrCreate(name, env)).id,
      ];
      // A project from the other environment can't hold this task.
      final projects = _container.read(projectsByIdProvider).value ?? const {};
      final project = c.projectId == null ? null : projects[c.projectId];
      final taskId = await _container
          .read(taskRepositoryProvider)
          .create(
            title: title,
            environment: env,
            priority: c.priority ?? Priority.none,
            dueAt: due,
            hasDueTime: c.hasTime || reminder.at != null,
            estimatedMinutes: c.durationMinutes,
            recurrence: c.recurrence,
            category: category,
            projectId: project?.environment == env ? project!.id : null,
            tagIds: tagIds,
          );
      id = taskId;
      final remindAt = reminder.at;
      // What the toast adds about the reminder: when, or why there's none.
      var reminderNote = switch (reminder.problem) {
        null => '',
        final p when p.startsWith('No time') => ' No reminder: no time given.',
        _ => ' No reminder: that time has passed.',
      };
      if (remindAt != null) {
        try {
          await _container
              .read(reminderRepositoryProvider)
              .create(
                title: title.length > 300 ? title.substring(0, 300) : title,
                environment: env,
                remindAt: remindAt,
                taskId: taskId,
              );
          // The scheduler sleeps until its next known reminder: wake it.
          _container.read(reminderSchedulerProvider).poke();
          reminderNote =
              ' Reminder set for '
              '${_container.read(dateFormatsProvider).due(remindAt, hasTime: true)}.';
        } on Object catch (e, st) {
          log.error('capture reminder failed', e, st);
          Toast.errorOn(
            _messenger,
            'Added “$title”, but couldn’t set its reminder: $e. Open the '
            'task and add the reminder from its details.',
          );
          return true;
        }
      }
      // Say where it went when the current view wouldn't show it, so it
      // never seems lost.
      final view = _container.read(environmentFilterProvider);
      final otherEnv = !view.matches(env);
      final filtered =
          !otherEnv && await hiddenByTaskFilters(_container, taskId);
      if (!_messenger.mounted) return true;
      Toast.successOn(
        _messenger,
        (otherEnv
                ? 'Added “$title” to ${env.label}. You’re viewing '
                      '${view.label}; Open switches to it.'
                : filtered
                ? 'Added “$title”. It’s hidden by the current filters; clear '
                      'them to see it.'
                : 'Added “$title”.') +
            reminderNote,
        action: SnackBarAction(
          label: 'Open',
          onPressed: () {
            if (otherEnv) {
              _container
                  .read(environmentFilterProvider.notifier)
                  .set(EnvironmentFilter.values.byName(env.name));
            }
            _container.read(selectedTaskProvider.notifier).select(taskId);
            _router.go('/tasks');
          },
        ),
      );
      return true;
    } on Object catch (e, st) {
      log.error('saving capture failed', e, st);
      // The task was added; only saying so failed.
      if (id != null) return true;
      // Not lost: kept in the Inbox, as typed, to organise later.
      final kept = await _inbox.keep(
        c.raw,
        kind: inboxKindFor(c.kind),
        env: env,
        announce: false,
        failed: 'Couldn’t add it as a task, nor keep it in your Inbox',
        onFailed: onFailed,
      );
      if (kept == null) return false;
      _inbox.keptInstead(env: env);
      return true;
    }
  }
}
