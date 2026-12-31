import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_row.dart';
import '../../../data/db/app_database.dart';
import '../../tasks/presentation/widgets/repeat_dialog.dart';
import '../application/reminder_actions.dart';
import '../application/reminder_draft.dart';

/// Opens the editor for a new reminder, or to change [reminder] (not an
/// event's reminder: that one is changed in its event).
Future<void> showReminderEditor(BuildContext context, {Reminder? reminder}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final draft = reminder != null
      ? ReminderDraft.of(reminder)
      : ReminderDraft.fresh(
          container.read(environmentFilterProvider).environment ??
              LifeEnvironment.personal,
          container.read(nowProvider),
        );
  // The page's actions report through the app's messenger, which outlives
  // the dialog.
  final actions = ReminderActions.of(context);
  return showAppDialog<void>(
    context: context,
    builder: (_) =>
        ReminderEditor(initial: draft, reminder: reminder, actions: actions),
  );
}

class ReminderEditor extends ConsumerStatefulWidget {
  const ReminderEditor({
    super.key,
    required this.initial,
    required this.actions,
    this.reminder,
    this.heading,
    this.headingInfo,
    this.onSave,
    this.askBeforeDiscard = false,
  });

  final ReminderDraft initial;
  final ReminderActions actions;

  /// The reminder being changed; null for a new one.
  final Reminder? reminder;

  /// A new reminder's title in the box ('New reminder' when null).
  final String? heading;

  /// Shown as an ⓘ tooltip after a new one's [heading] (where it came from).
  final String? headingInfo;

  /// Leaving with something changed (Esc, Cancel, a click outside) asks
  /// first instead of losing it (a box filled in from the Inbox).
  final bool askBeforeDiscard;

  /// Saves a new reminder, going off at the time given, instead of
  /// [actions] (e.g. made from an Inbox item): true when it was saved and
  /// the box can close; otherwise it said why.
  final Future<bool> Function(ReminderDraft draft, DateTime at)? onSave;

  @override
  ConsumerState<ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends ConsumerState<ReminderEditor> {
  late ReminderDraft _d = widget.initial;
  late final _title = TextEditingController(text: widget.initial.title);
  late final _notes = TextEditingController(text: widget.initial.notes);
  String? _problem;
  bool _saving = false;

  bool get _editing => widget.reminder != null;

  /// Whether closing now would lose a change.
  bool get _dirty =>
      !identical(_d, widget.initial) ||
      _title.text != widget.initial.title ||
      _notes.text != widget.initial.notes;

  /// Closes when nothing would be lost, or once the person says to
  /// discard it.
  Future<void> _leave() async {
    if (_saving) return;
    if (_dirty && !await confirmDiscard(context)) return;
    if (mounted) Navigator.of(context).pop();
  }

  ReminderDraft get _current =>
      _d.copyWith(title: _title.text, notes: _notes.text);

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _set(ReminderDraft d) => setState(() {
    _d = d;
    // Once a problem is showing, keep it current as they fix it.
    if (_problem != null) {
      _problem = d
          .copyWith(title: _title.text)
          .resolve(ref.read(nowProvider), original: widget.reminder)
          .problem;
    }
  });

  Future<void> _save() async {
    if (_saving) return;
    final draft = _current;
    final resolved = draft.resolve(
      ref.read(nowProvider),
      original: widget.reminder,
    );
    final at = resolved.at;
    if (at == null) {
      setState(() => _problem = resolved.problem);
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      final onSave = widget.onSave;
      saved = onSave != null && !_editing
          ? await onSave(draft, at)
          : await widget.actions.save(draft, at, editing: widget.reminder);
    } finally {
      // Whatever happened, the form is usable again (or closed).
      if (mounted) {
        if (saved) {
          Navigator.of(context).pop();
        } else {
          setState(() => _saving = false);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final formats = ref.watch(dateFormatsProvider);
    final d = _d;
    // A task's reminder stays on its task's side.
    final ofTask = widget.reminder?.taskId != null;
    return PopScope(
      // With [askBeforeDiscard], Esc, Cancel and a click outside go
      // through [_leave].
      canPop: !widget.askBeforeDiscard,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
          // (a box a click outside doesn't close ignores Escape on its own)
          if (widget.askBeforeDiscard)
            const SingleActivator(LogicalKeyboardKey.escape): _leave,
        },
        child: AlertDialog(
          key: const Key('reminder-editor'),
          title: InfoTitle(
            _editing ? 'Edit reminder' : widget.heading ?? 'New reminder',
            info: _editing ? null : widget.headingInfo,
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('reminder-title'),
                    controller: _title,
                    autofocus: true,
                    maxLength: 300,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _save(),
                    onChanged: (_) {
                      if (_problem != null) _set(_d);
                    },
                    style: context.text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Remind me to…',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: Insets.md),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Tooltip(
                      message: ofTask
                          ? 'A task’s reminder is on its task’s side'
                          : 'Work or Personal',
                      child: IgnorePointer(
                        ignoring: ofTask,
                        child: Opacity(
                          opacity: ofTask ? 0.6 : 1,
                          child: SegmentToggle<LifeEnvironment>(
                            value: d.environment,
                            options: [
                              for (final e in LifeEnvironment.values)
                                SegmentOption(e, e.label.toUpperCase()),
                            ],
                            onChanged: (e) => _set(d.copyWith(environment: e)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: Insets.sm),
                  FormRow(
                    label: 'When',
                    children: [
                      ValueButton(
                        key: const Key('reminder-date'),
                        tooltip: 'Pick the day',
                        label: DateFormat('EEE d MMM yyyy').format(d.day),
                        onPressed: () async {
                          final p = await showDatePicker(
                            context: context,
                            initialDate: d.day,
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                          );
                          if (p != null) _set(_d.copyWith(day: p));
                        },
                      ),
                      ValueButton(
                        key: const Key('reminder-time'),
                        tooltip: 'Pick the time',
                        label: formats.time(d.at),
                        onPressed: () async {
                          final p = await showTimePicker(
                            context: context,
                            initialTime: TimeOfDay(
                              hour: d.hour,
                              minute: d.minute,
                            ),
                          );
                          if (p != null) {
                            _set(_d.copyWith(hour: p.hour, minute: p.minute));
                          }
                        },
                      ),
                    ],
                  ),
                  // A task's reminder is a point before its due date: it
                  // doesn't repeat (a repeating task copies it instead).
                  if (!ofTask)
                    FormRow(
                      label: 'Repeats',
                      children: [
                        ValueButton(
                          key: const Key('reminder-repeat'),
                          tooltip: 'How often it repeats, and until when',
                          label: d.recurrence?.describe() ?? "Doesn't repeat",
                          onPressed: () async {
                            final r = await showAppDialog<RepeatResult>(
                              context: context,
                              builder: (_) => RepeatDialog(
                                initial: d.recurrence,
                                starts: d.at,
                              ),
                            );
                            if (r != null) {
                              _set(_d.copyWith(recurrence: () => r.rule));
                            }
                          },
                        ),
                      ],
                    ),
                  const SizedBox(height: Insets.sm),
                  TextField(
                    key: const Key('reminder-notes'),
                    controller: _notes,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(hintText: 'Notes'),
                  ),
                  if (_problem != null) ...[
                    const SizedBox(height: Insets.md),
                    Row(
                      key: const Key('reminder-problem'),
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
            TextButton(
              key: const Key('reminder-cancel'),
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Cancel'),
            ),
            Tooltip(
              message: 'Save (Ctrl+Enter)',
              child: FilledButton(
                key: const Key('reminder-save'),
                onPressed: _saving ? null : _save,
                child: Text(_editing ? 'Save' : 'Add reminder'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
