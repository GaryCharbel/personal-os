import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../tasks/application/task_list.dart';
import '../../tasks/presentation/widgets/repeat_dialog.dart';
import '../../tasks/presentation/widgets/task_picker_dialog.dart';
import '../application/event_actions.dart';

/// Opens the event editor: [event] to edit it, otherwise a new event at
/// [at], or on [day] (today when null), in the current Work/Personal view
/// (Work when showing both).
Future<void> showEventEditor(
  BuildContext context, {
  Event? event,
  DateTime? day,

  /// A start time picked on the time grid (instead of [day]'s default).
  DateTime? at,

  /// The occurrence of repeating [event] that was clicked (its start):
  /// the editor shows it, and saving or deleting asks "this one or all".
  DateTime? occurrence,

  /// A new event for this task (added from its details): linked to it, on
  /// its side (Work or Personal).
  Task? forTask,

  /// The app's theme, when opened from an area that re-themes its
  /// contents (the task details panel).
  ThemeData? theme,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final now = DateTime.now();
  final env =
      forTask?.environment ??
      container.read(environmentFilterProvider).environment ??
      LifeEnvironment.work;
  final repeatingOccurrence = event?.recurrence != null ? occurrence : null;
  final draft = event != null
      ? (repeatingOccurrence != null
            ? EventDraft.ofOccurrence(event, repeatingOccurrence)
            : EventDraft.of(event))
      : at != null
      ? EventDraft.at(at, env)
      : EventDraft.on(
          day ?? now,
          container.read(environmentFilterProvider).environment ??
              LifeEnvironment.work,
          now: now,
        );
  final linked = forTask == null
      ? draft
      : draft.copyWith(taskId: () => forTask.id);
  return showDialog<void>(
    context: context,
    builder: (_) {
      final editor = EventEditor(
        initial: linked,
        event: event,
        occurrence: repeatingOccurrence,
      );
      return theme == null ? editor : Theme(data: theme, child: editor);
    },
  );
}

/// What a change to one occurrence of a repeating event applies to.
enum OccurrenceScope { one, all }

/// Asks whether [verb] ('Save', 'Delete', 'Move') applies to only the
/// occurrence or to the whole series; null when cancelled.
Future<OccurrenceScope?> askOccurrenceScope(
  BuildContext context, {
  required String verb,
}) => showDialog<OccurrenceScope>(
  context: context,
  builder: (context) => AlertDialog(
    key: const Key('occurrence-scope'),
    title: Text('$verb a repeating event'),
    content: const Text('Only this one, or every time it repeats?'),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      OutlinedButton(
        key: const Key('occurrence-scope-all'),
        onPressed: () => Navigator.of(context).pop(OccurrenceScope.all),
        child: const Text('All of them'),
      ),
      FilledButton(
        key: const Key('occurrence-scope-one'),
        onPressed: () => Navigator.of(context).pop(OccurrenceScope.one),
        child: const Text('Only this one'),
      ),
    ],
  ),
);

/// How long before an event its reminder goes off (minutes; null = none).
const reminderChoices = <int?>[null, 0, 5, 10, 15, 30, 60, 1440];

String reminderLabel(int? m) => switch (m) {
  null => 'No reminder',
  0 => 'When it starts',
  60 => '1 hour before',
  1440 => '1 day before',
  _ => '$m minutes before',
};

class EventEditor extends ConsumerStatefulWidget {
  const EventEditor({
    super.key,
    required this.initial,
    this.event,
    this.occurrence,
  });

  final EventDraft initial;

  /// The event being edited; null for a new one.
  final Event? event;

  /// The occurrence of a repeating [event] being edited (its start).
  final DateTime? occurrence;

  @override
  ConsumerState<EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends ConsumerState<EventEditor> {
  late EventDraft _d = widget.initial;
  late final _title = TextEditingController(text: _d.title);
  late final _location = TextEditingController(text: _d.location);
  late final _category = TextEditingController(text: _d.category ?? '');
  late final _notes = TextEditingController(text: _d.description);

  /// Shown once a save was tried with something to fix.
  String? _problem;

  /// Anything changed since it opened (picked values or typed text).
  bool _edited = false;
  bool _saving = false;

  bool get _editing => widget.event != null;

  @override
  void initState() {
    super.initState();
    // Typing counts as a change too (text, not the cursor moving).
    for (final c in [_title, _location, _category, _notes]) {
      final initial = c.text;
      c.addListener(() {
        if (!_edited && c.text != initial) setState(() => _edited = true);
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _category.dispose();
    _notes.dispose();
    super.dispose();
  }

  EventDraft get _current => _d.copyWith(
    title: _title.text,
    location: _location.text,
    category: () => _category.text,
    description: _notes.text,
  );

  void _set(EventDraft d) => setState(() {
    _d = d;
    _edited = true;
    if (_problem != null) _problem = _current.validate();
  });

  Future<void> _save() async {
    if (_saving) return;
    final draft = _current;
    final problem = draft.validate();
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final actions = EventActions.of(context);
    final navigator = Navigator.of(context);
    final series = widget.event, occurrence = widget.occurrence;
    // Nothing changed: nothing to save (and no question to ask).
    if (series != null && !_edited) {
      navigator.pop();
      return;
    }
    // One occurrence of a repeating event: this one, or all of them?
    OccurrenceScope? scope;
    if (series != null && occurrence != null) {
      scope = await askOccurrenceScope(context, verb: 'Save');
      if (scope == null || !mounted) return;
    }
    setState(() => _saving = true);
    final ok = switch (scope) {
      OccurrenceScope.one => await actions.saveOccurrence(
        series!,
        occurrence!,
        draft,
      ),
      OccurrenceScope.all => await actions.save(
        draft.asSeries(series!, occurrence!),
        existing: series,
      ),
      null => await actions.save(draft, existing: series),
    };
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) navigator.pop();
  }

  Future<void> _delete() async {
    final navigator = Navigator.of(context);
    final actions = EventActions.of(context);
    final series = widget.event!, occurrence = widget.occurrence;
    var ok = false;
    if (occurrence != null) {
      final scope = await askOccurrenceScope(context, verb: 'Delete');
      if (scope == null || !mounted) return;
      ok = scope == OccurrenceScope.one
          ? await actions.deleteOccurrence(series, occurrence)
          : await actions.delete(series);
    } else {
      ok = await actions.delete(series);
    }
    if (ok && mounted) navigator.pop();
  }

  Future<DateTime?> _pickDay(DateTime initial) => showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );

  Future<TimeOfDay?> _pickTime(int hour, int minute) => showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: hour, minute: minute),
  );

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final d = _d;
    final repeating = widget.event?.recurrence != null;
    String day(DateTime x) => DateFormat('EEE d MMM yyyy').format(x);
    String time(int h, int m) => formats.time(DateTime(2000, 1, 1, h, m));

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
      },
      child: AlertDialog(
        key: const Key('event-editor'),
        title: Row(
          children: [
            Expanded(child: Text(_editing ? 'Edit event' : 'New event')),
            if (repeating)
              Tooltip(
                message:
                    'A repeating event: changes apply to every time it '
                    'repeats. Ctrl+Enter saves.',
                child: Icon(
                  Icons.repeat_rounded,
                  size: 18,
                  color: g.textSecondary,
                ),
              ),
          ],
        ),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('event-title'),
                  controller: _title,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  onChanged: (_) {
                    if (_problem != null) {
                      setState(() => _problem = _current.validate());
                    }
                  },
                  style: context.text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: const InputDecoration(hintText: 'What is it?'),
                ),
                const SizedBox(height: Insets.md),
                Row(
                  children: [
                    SegmentToggle<LifeEnvironment>(
                      value: d.environment,
                      options: [
                        for (final e in LifeEnvironment.values)
                          SegmentOption(e, e.label.toUpperCase()),
                      ],
                      // A project or task belongs to one side: switching
                      // sides drops the link.
                      onChanged: (e) => e == d.environment
                          ? null
                          : _set(
                              d.copyWith(
                                environment: e,
                                projectId: () => null,
                                taskId: () => null,
                              ),
                            ),
                    ),
                    const Spacer(),
                    Text('All day', style: context.text.labelLarge),
                    const SizedBox(width: Insets.sm),
                    Switch(
                      key: const Key('event-all-day'),
                      value: d.allDay,
                      onChanged: (v) => _set(d.withAllDay(v)),
                    ),
                  ],
                ),
                const SizedBox(height: Insets.sm),
                _Row(
                  label: 'Starts',
                  children: [
                    _ValueButton(
                      key: const Key('event-start-date'),
                      tooltip: 'Pick the start date',
                      label: day(d.startDay),
                      onPressed: () async {
                        final p = await _pickDay(d.startDay);
                        if (p != null) {
                          _set(d.withStart(p, d.startHour, d.startMinute));
                        }
                      },
                    ),
                    if (!d.allDay)
                      _ValueButton(
                        key: const Key('event-start-time'),
                        tooltip: 'Pick the start time (the end moves with it)',
                        label: time(d.startHour, d.startMinute),
                        onPressed: () async {
                          final p = await _pickTime(d.startHour, d.startMinute);
                          if (p != null) {
                            _set(d.withStart(d.startDay, p.hour, p.minute));
                          }
                        },
                      ),
                  ],
                ),
                _Row(
                  label: d.allDay ? 'Last day' : 'Ends',
                  children: [
                    _ValueButton(
                      key: const Key('event-end-date'),
                      tooltip: d.allDay
                          ? 'Pick the last day it covers'
                          : 'Pick the end date',
                      label: day(d.endDay),
                      onPressed: () async {
                        final p = await _pickDay(d.endDay);
                        if (p != null) _set(d.copyWith(endDay: p));
                      },
                    ),
                    if (!d.allDay)
                      _ValueButton(
                        key: const Key('event-end-time'),
                        tooltip: 'Pick the end time',
                        label: time(d.endHour, d.endMinute),
                        onPressed: () async {
                          final p = await _pickTime(d.endHour, d.endMinute);
                          if (p != null) {
                            _set(
                              d.copyWith(endHour: p.hour, endMinute: p.minute),
                            );
                          }
                        },
                      ),
                  ],
                ),
                _Row(
                  label: 'Repeats',
                  children: [
                    _ValueButton(
                      key: const Key('event-repeat'),
                      tooltip: 'How often it repeats, and until when',
                      label: d.recurrence?.describe() ?? "Doesn't repeat",
                      onPressed: () async {
                        final r = await showDialog<RepeatResult>(
                          context: context,
                          builder: (_) => RepeatDialog(
                            initial: d.recurrence,
                            starts: d.start,
                          ),
                        );
                        if (r != null) {
                          _set(d.copyWith(recurrence: () => r.rule));
                        }
                      },
                    ),
                  ],
                ),
                _Row(
                  label: 'Reminder',
                  children: [
                    DropdownButton<int?>(
                      key: const Key('event-reminder'),
                      value: d.reminderMinutes,
                      underline: const SizedBox(),
                      items: [
                        for (final m in {
                          ...reminderChoices,
                          // An unusual saved value stays selectable.
                          d.reminderMinutes,
                        })
                          DropdownMenuItem(
                            value: m,
                            child: Text(reminderLabel(m)),
                          ),
                      ],
                      onChanged: (m) =>
                          _set(d.copyWith(reminderMinutes: () => m)),
                    ),
                  ],
                ),
                _Row(
                  label: 'Colour',
                  children: [_ColorChoice(draft: d, onChanged: _set)],
                ),
                _Row(
                  label: 'Where',
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('event-location'),
                        controller: _location,
                        decoration: const InputDecoration(
                          hintText: 'Place or link',
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                _Row(
                  label: 'Category',
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('event-category'),
                        controller: _category,
                        decoration: const InputDecoration(
                          hintText: 'e.g. Meeting, Travel',
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                _Row(
                  label: 'Project',
                  children: [
                    Expanded(
                      child: _ProjectChoice(draft: d, onChanged: _set),
                    ),
                  ],
                ),
                _Row(
                  label: 'Task',
                  children: [
                    Expanded(
                      child: _TaskChoice(
                        draft: d,
                        onChanged: _set,
                        edited: _edited,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Insets.sm),
                TextField(
                  key: const Key('event-notes'),
                  controller: _notes,
                  minLines: 2,
                  maxLines: 6,
                  decoration: const InputDecoration(hintText: 'Notes'),
                ),
                if (_problem != null) ...[
                  const SizedBox(height: Insets.md),
                  Row(
                    key: const Key('event-problem'),
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: AppPalette.danger,
                      ),
                      const SizedBox(width: Insets.sm),
                      Expanded(
                        child: Text(
                          _problem!,
                          style: context.text.bodyMedium?.copyWith(
                            color: AppPalette.danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (_editing)
            TextButton.icon(
              key: const Key('event-delete'),
              onPressed: _delete,
              style: TextButton.styleFrom(foregroundColor: AppPalette.danger),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: Text(
                repeating && widget.occurrence == null
                    ? 'Delete series'
                    : 'Delete',
              ),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          Tooltip(
            message: 'Save (Ctrl+Enter)',
            child: FilledButton(
              key: const Key('event-save'),
              onPressed: _saving ? null : _save,
              child: Text(_editing ? 'Save' : 'Add event'),
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled line of the form.
class _Row extends StatelessWidget {
  const _Row({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(
            label,
            style: context.text.labelLarge?.copyWith(
              color: context.glass.textSecondary,
            ),
          ),
        ),
        for (final c in children) ...[c, const SizedBox(width: Insets.sm)],
      ],
    ),
  );
}

/// A value that opens its picker (a date, a time, a repeat rule).
class _ValueButton extends StatelessWidget {
  const _ValueButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onPressed,
  });

  final String label;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: OutlinedButton(
      onPressed: onPressed,
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    ),
  );
}

/// "Auto" (its Work/Personal colour) or one of the swatches.
class _ColorChoice extends StatelessWidget {
  const _ColorChoice({required this.draft, required this.onChanged});

  final EventDraft draft;
  final ValueChanged<EventDraft> onChanged;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    Widget dot(int? value, Color color, String tooltip, Key key) {
      // Stored colours may lack alpha: compare opaque.
      final selected =
          (draft.color == null ? null : draft.color! | 0xFF000000) == value;
      return Tooltip(
        message: tooltip,
        child: Semantics(
          selected: selected,
          button: true,
          label: tooltip,
          child: InkWell(
            key: key,
            customBorder: const CircleBorder(),
            onTap: () => onChanged(draft.copyWith(color: () => value)),
            child: Container(
              width: 24,
              height: 24,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? g.textPrimary : Colors.transparent,
                  width: 2,
                ),
              ),
              child: value == null
                  ? const Icon(
                      Icons.auto_awesome_rounded,
                      size: 13,
                      color: Colors.white,
                    )
                  : null,
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        dot(
          null,
          AppPalette.environment(draft.environment),
          'Automatic: the ${draft.environment.label} colour',
          const Key('event-color-auto'),
        ),
        for (final (i, c) in AppPalette.swatches.indexed)
          dot(
            c.toARGB32(),
            c,
            AppPalette.swatchNames[i],
            Key('event-color-$i'),
          ),
      ],
    );
  }
}

class _ProjectChoice extends ConsumerWidget {
  const _ProjectChoice({required this.draft, required this.onChanged});

  final EventDraft draft;
  final ValueChanged<EventDraft> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects =
        ref.watch(projectsInProvider(draft.environment)).value ?? const [];
    final current = projects.any((p) => p.id == draft.projectId)
        ? draft.projectId
        : null;
    return DropdownButton<String?>(
      key: const Key('event-project'),
      value: current,
      isExpanded: true,
      underline: const SizedBox(),
      hint: const Text('No project'),
      items: [
        const DropdownMenuItem(value: null, child: Text('No project')),
        for (final p in projects)
          DropdownMenuItem(
            value: p.id,
            child: Row(
              children: [
                Icon(Icons.folder_rounded, size: 16, color: Color(p.color)),
                const SizedBox(width: Insets.sm),
                Expanded(child: Text(p.name, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
      onChanged: (v) => onChanged(draft.copyWith(projectId: () => v)),
    );
  }
}

/// The linked task, or null once it's deleted (in the trash too: the
/// event keeps the link, and gets it back if the task is restored).
final _linkedTaskProvider = StreamProvider.autoDispose.family<Task?, String>(
  (ref, id) => ref
      .watch(taskRepositoryProvider)
      .watchTask(id)
      .map((t) => t?.deletedAt == null ? t : null),
);

class _TaskChoice extends ConsumerWidget {
  const _TaskChoice({
    required this.draft,
    required this.onChanged,
    required this.edited,
  });

  final EventDraft draft;
  final ValueChanged<EventDraft> onChanged;

  /// Unsaved changes in the editor: opening the task (which closes it)
  /// waits until they're saved.
  final bool edited;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = draft.taskId;
    final task = id == null ? null : ref.watch(_linkedTaskProvider(id)).value;
    return Row(
      children: [
        Flexible(
          child: Tooltip(
            message: 'Link a task this event is for',
            child: TextButton(
              key: const Key('event-task'),
              onPressed: () async {
                final picked = await showDialog<Task>(
                  context: context,
                  builder: (_) => TaskPickerDialog(
                    environment: draft.environment,
                    exclude: {?id},
                    title: 'Link which task?',
                  ),
                );
                if (picked != null) {
                  onChanged(draft.copyWith(taskId: () => picked.id));
                }
              },
              child: Text(
                id == null ? 'No task' : (task?.title ?? 'A deleted task'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        if (id != null && task != null)
          IconButton(
            key: const Key('event-task-open'),
            tooltip: edited
                ? 'Save or cancel your changes first, then open the task'
                : 'Open the task',
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            onPressed: edited
                ? null
                : () {
                    // Close the editor, then show the task's details.
                    Navigator.of(context).pop();
                    ref.read(selectedTaskProvider.notifier).select(id);
                  },
          ),
        if (id != null)
          IconButton(
            key: const Key('event-task-clear'),
            tooltip: 'Unlink the task',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () => onChanged(draft.copyWith(taskId: () => null)),
          ),
      ],
    );
  }
}
