import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../domain/models/parsed_capture.dart';
import '../../../domain/services/capture_parser.dart';
import '../../../domain/services/category_suggester.dart';
import '../../../services/logger.dart';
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

  /// Creates the note the capture describes. Returns its id, or null (with
  /// an actionable message) if it couldn't be saved.
  Future<String?> saveAsNote(ParsedCapture c) async {
    final note = captureNote(c);
    final draft = NoteDraft(
      environment: c.environment ?? _container.read(captureEnvironmentProvider),
      title: note.title,
      body: note.body,
      tags: c.tags,
    );
    final problem = draft.problem;
    if (problem != null) {
      if (_messenger.mounted) Toast.errorOn(_messenger, problem);
      return null;
    }
    final env = draft.environment;
    try {
      final id = await _container
          .read(noteRepositoryProvider)
          .create(
            environment: env,
            title: draft.title,
            body: draft.body,
            tags: draft.tags,
          );
      if (!_messenger.mounted) return id;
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
      return id;
    } on Object catch (e, st) {
      log.error('saving note capture failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't add the note: $e. Nothing was saved; try again.",
      );
      return null;
    }
  }

  /// Creates the task the capture describes. Returns its id, or null (with
  /// an actionable message) if it couldn't be saved.
  Future<String?> saveAsTask(ParsedCapture c, {String? category}) async {
    final title = captureTitle(c);
    if (title.isEmpty) return null;
    final LifeEnvironment env =
        c.environment ?? _container.read(captureEnvironmentProvider);
    final now = DateTime.now();
    // The preview showed this a moment ago: a time that just passed still
    // counts (it fires right away) rather than being dropped.
    final reminder = reminderTimeFor(c, now, grace: const Duration(minutes: 2));
    // A reminder for a day without a time is due when it goes off.
    final due = reminder.at ?? c.dateTime(now);
    try {
      final tags = _container.read(tagRepositoryProvider);
      final tagIds = [
        for (final name in c.tags) (await tags.getOrCreate(name, env)).id,
      ];
      // A project from the other environment can't hold this task.
      final projects = _container.read(projectsByIdProvider).value ?? const {};
      final project = c.projectId == null ? null : projects[c.projectId];
      final id = await _container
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
                taskId: id,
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
          return id;
        }
      }
      // Say where it went when the current view wouldn't show it, so it
      // never seems lost.
      final view = _container.read(environmentFilterProvider);
      final otherEnv = !view.matches(env);
      final filtered = !otherEnv && await hiddenByTaskFilters(_container, id);
      if (!_messenger.mounted) return id;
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
            _container.read(selectedTaskProvider.notifier).select(id);
            _router.go('/tasks');
          },
        ),
      );
      return id;
    } on Object catch (e, st) {
      log.error('saving capture failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't add “$title”: $e. Nothing was saved; try again.",
      );
      return null;
    }
  }
}
