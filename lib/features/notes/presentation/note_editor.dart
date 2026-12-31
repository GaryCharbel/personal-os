import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_row.dart';
import '../../../data/db/app_database.dart';
import '../../tasks/application/task_list.dart';
import '../application/note_actions.dart';
import '../application/note_draft.dart';
import '../application/note_markdown.dart';
import '../application/notes.dart';
import 'note_markdown_view.dart';

/// Whether a note is being opened (its tags read) right now.
var _opening = false;

/// Opens the editor for a new note, or to change [note]. A second call
/// while one is opening does nothing (two editors on one note would save
/// over each other).
Future<void> showNoteEditor(
  BuildContext context, {
  Note? note,

  /// For a new note: the project it's written for.
  Project? project,

  /// For a new note: the task it's written for (and that task's project).
  Task? task,
}) async {
  if (_opening) return;
  final container = ProviderScope.containerOf(context, listen: false);
  // The actions report through the app's messenger, which outlives the
  // dialog.
  final actions = NoteActions.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final NoteDraft draft;
  if (note == null) {
    draft = task != null
        ? NoteDraft.fresh(
            task.environment,
            taskId: task.id,
            // (its project too, while that project is there: a task
            // keeps its link to a deleted one)
            projectId:
                (container.read(projectsByIdProvider).value ?? const {})
                    .containsKey(task.projectId)
                ? task.projectId
                : null,
          )
        : project != null
        ? NoteDraft.fresh(project.environment, projectId: project.id)
        : NoteDraft.fresh(
            container.read(environmentFilterProvider).environment ??
                LifeEnvironment.work,
          );
  } else {
    final List<String>? tags;
    _opening = true;
    try {
      tags = await actions.tagsOf(note);
    } finally {
      _opening = false;
    }
    // (it said why; without its tags, saving would take them off)
    if (tags == null || !navigator.mounted) return;
    draft = NoteDraft.of(note, tags: tags);
  }
  await showAppDialog<void>(
    context: navigator.context,
    // A click outside doesn't throw away what was typed.
    barrierDismissible: false,
    builder: (_) => NoteEditor(
      initial: draft,
      note: note,
      actions: actions,
      // (a new note written for something is on that thing's side)
      sideOf: note != null
          ? null
          : task != null
          ? 'A note for “${task.title}” is on its side'
          : project != null
          ? 'A note for “${project.name}” is on its side'
          : null,
    ),
  );
}

class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    required this.initial,
    required this.actions,
    this.note,
    this.sideOf,
    this.heading,
    this.headingInfo,
    this.onSave,
  });

  final NoteDraft initial;
  final NoteActions actions;

  /// The note being changed; null for a new one.
  final Note? note;

  /// Why a new note's side can't be changed (it's written for a project
  /// or a task, and is on its side); null when it can.
  final String? sideOf;

  /// A new note's title in the box ('New note' when null).
  final String? heading;

  /// Shown as an ⓘ tooltip after a new one's [heading] (where it came from).
  final String? headingInfo;

  /// Saves a new note instead of [actions] (e.g. made from an Inbox item):
  /// true when it was saved and the box can close; otherwise it said why.
  final Future<bool> Function(NoteDraft draft)? onSave;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late LifeEnvironment _environment = widget.initial.environment;
  late String? _projectId = widget.initial.projectId;
  late String? _taskId = widget.initial.taskId;
  late final _title = TextEditingController(text: widget.initial.title);
  late final _body = TextEditingController(text: widget.initial.body);
  final _bodyFocus = FocusNode();
  final _tag = TextEditingController();
  late List<String> _tags = widget.initial.tags;

  /// Holds the keyboard while reading, so the dialog's shortcuts work
  /// before anything is clicked.
  final _readingFocus = FocusNode(skipTraversal: true);
  String? _problem;
  bool _saving = false;

  /// What's saved: the note as opened, then as last saved from here.
  late NoteDraft _saved = widget.initial;

  /// Reading (formatted, checklists tickable) or writing (the text). A
  /// note with text opens for reading.
  late bool _reading = _editing && widget.initial.body.trim().isNotEmpty;

  bool get _editing => widget.note != null;

  /// The side can't change: the note exists, or it's for a project.
  bool get _sideFixed => _editing || widget.sideOf != null;

  NoteDraft get _current => NoteDraft(
    environment: _environment,
    title: _title.text,
    body: _body.text,
    tags: _tags,
    projectId: _projectId,
    taskId: _taskId,
  );

  /// Whether closing now would lose something typed.
  bool get _dirty => !_current.sameAs(_saved) || _tag.text.trim().isNotEmpty;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _bodyFocus.dispose();
    _tag.dispose();
    _readingFocus.dispose();
    super.dispose();
  }

  void _typed() {
    // Once a problem is showing, keep it current as they fix it; and the
    // way out follows whether there's something to lose.
    setState(() {
      if (_problem != null) _problem = _current.problem;
    });
  }

  /// Adds what's typed in the tag field (several at once with commas).
  void _addTag() {
    var d = _current;
    for (final name in _tag.text.split(',')) {
      d = d.withTag(name);
    }
    _tag.clear();
    setState(() {
      _tags = d.tags;
      if (_problem != null) _problem = _current.problem;
    });
  }

  void _removeTag(String name) => setState(() {
    _tags = _current.withoutTag(name).tags;
    if (_problem != null) _problem = _current.problem;
  });

  void _setReading(bool reading) {
    if (reading == _reading) return;
    setState(() => _reading = reading);
    (reading ? _readingFocus : _bodyFocus).requestFocus();
  }

  /// Ticks (or unticks) checklist line [index]. With nothing else unsaved
  /// the tick is saved at once; otherwise it's one more unsaved change.
  Future<void> _toggleTask(int index) async {
    if (_saving) return;
    final clean = _editing && !_dirty;
    final before = _body.text;
    final ticked = toggleTask(before, index);
    if (ticked == before) return;
    setState(() => _body.text = ticked);
    if (!clean) return;
    final draft = _current;
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.actions.saveTick(draft, widget.note!);
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          if (saved) {
            _saved = draft;
          } else {
            // It said why; the box goes back, as nothing was changed.
            _body.text = before;
          }
        });
      }
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    // A tag typed but not yet added is meant to be saved too.
    if (_tag.text.trim().isNotEmpty) _addTag();
    final draft = _current;
    final problem = draft.problem;
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    // Nothing changed: there's nothing to save.
    if (_editing && !_dirty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      final onSave = widget.onSave;
      saved = onSave != null && !_editing
          ? await onSave(draft)
          : await widget.actions.save(draft, editing: widget.note);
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

  /// Closes without saving; asks first when something would be lost.
  Future<void> _leave() async {
    if (_saving) return;
    if (_dirty) {
      final discard = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('note-discard'),
          title: Text(
            _editing ? 'Discard your changes?' : 'Discard this note?',
          ),
          content: const Text('What you typed hasn’t been saved.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              key: const Key('note-discard-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Escape and Cancel go through [_leave].
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.keyE, control: true): () =>
              _setReading(!_reading),
          // (a dialog that a click outside doesn't close ignores Escape)
          const SingleActivator(LogicalKeyboardKey.escape): _leave,
        },
        child: Focus(
          focusNode: _readingFocus,
          // (when writing, the text field takes the keyboard instead)
          autofocus: _reading,
          child: AlertDialog(
            key: const Key('note-editor'),
            title: InfoTitle(
              !_editing
                  ? widget.heading ?? 'New note'
                  : _reading
                  ? 'Note'
                  : 'Edit note',
              info: _editing ? null : widget.headingInfo,
            ),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const Key('note-title'),
                      controller: _title,
                      autofocus: !_editing,
                      maxLength: NoteDraft.maxTitle,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _bodyFocus.requestFocus(),
                      onChanged: (_) => _typed(),
                      style: context.text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Title',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: Insets.md),
                    Row(
                      children: [
                        Tooltip(
                          message: _editing
                              ? 'A note stays on its side; it moves only when its '
                                    'task or project does'
                              : widget.sideOf ?? 'Work or Personal',
                          child: IgnorePointer(
                            ignoring: _sideFixed,
                            child: Opacity(
                              opacity: _sideFixed ? 0.6 : 1,
                              child: SegmentToggle<LifeEnvironment>(
                                value: _environment,
                                options: [
                                  for (final e in LifeEnvironment.values)
                                    SegmentOption(e, e.label.toUpperCase()),
                                ],
                                onChanged: (e) => setState(() {
                                  if (e == _environment) return;
                                  _environment = e;
                                  // (a project is on one side)
                                  _projectId = null;
                                }),
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        Tooltip(
                          message:
                              'Read it formatted (checklists can be ticked), '
                              'or write its text. Ctrl+E switches.',
                          child: SegmentToggle<bool>(
                            key: const Key('note-mode'),
                            value: _reading,
                            options: const [
                              SegmentOption(true, 'READ'),
                              SegmentOption(false, 'WRITE'),
                            ],
                            onChanged: _setReading,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Insets.md),
                    if (_reading)
                      _ReadingPane(
                        body: _body.text,
                        onToggleTask: _toggleTask,
                        onOpenLink: widget.actions.openLink,
                      )
                    else
                      TextField(
                        key: const Key('note-body'),
                        controller: _body,
                        focusNode: _bodyFocus,
                        autofocus: _editing,
                        minLines: 8,
                        maxLines: 14,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        onChanged: (_) => _typed(),
                        decoration: const InputDecoration(
                          hintText:
                              'Write your note. Markdown works: # heading, '
                              '- list, - [ ] checklist, **bold**',
                        ),
                      ),
                    const SizedBox(height: Insets.sm),
                    if (_taskId case final taskId?)
                      FormRow(
                        label: 'Task',
                        children: [
                          Expanded(
                            child: _TaskLink(
                              taskId: taskId,
                              onRemove: () => setState(() => _taskId = null),
                            ),
                          ),
                        ],
                      ),
                    FormRow(
                      label: 'Project',
                      children: [
                        Expanded(
                          child: _ProjectChoice(
                            environment: _environment,
                            value: _projectId,
                            onChanged: (id) => setState(() => _projectId = id),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Insets.md),
                    Wrap(
                      key: const Key('note-tags'),
                      spacing: Insets.sm,
                      runSpacing: Insets.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final t in _tags)
                          InputChip(
                            key: ValueKey('note-tag-$t'),
                            label: Text('#$t'),
                            visualDensity: VisualDensity.compact,
                            deleteButtonTooltipMessage: 'Remove #$t',
                            onDeleted: () => _removeTag(t),
                          ),
                        SizedBox(
                          width: 170,
                          child: Tooltip(
                            message:
                                'Tags group notes on the same side (Work or '
                                'Personal). Enter adds it; commas add several.',
                            child: TextField(
                              key: const Key('note-add-tag'),
                              controller: _tag,
                              textInputAction: TextInputAction.done,
                              // Enter adds it and stays for the next one
                              // (the default drops the keyboard).
                              onEditingComplete: _addTag,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                hintText: 'Add a tag',
                                isDense: true,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_problem != null) ...[
                      const SizedBox(height: Insets.md),
                      Row(
                        key: const Key('note-problem'),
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
              // Nothing to save or lose: just a way out.
              if (_editing && !_dirty)
                FilledButton(
                  key: const Key('note-close'),
                  onPressed: _leave,
                  child: const Text('Close'),
                )
              else ...[
                TextButton(
                  key: const Key('note-cancel'),
                  onPressed: _leave,
                  child: const Text('Cancel'),
                ),
                Tooltip(
                  message: 'Save (Ctrl+Enter)',
                  child: FilledButton(
                    key: const Key('note-save'),
                    onPressed: _saving ? null : _save,
                    child: Text(_editing ? 'Save' : 'Add note'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A note's text, formatted: where the text field is when writing.
class _ReadingPane extends StatelessWidget {
  const _ReadingPane({
    required this.body,
    required this.onToggleTask,
    required this.onOpenLink,
  });

  final String body;
  final ValueChanged<int> onToggleTask;
  final ValueChanged<String> onOpenLink;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Container(
      key: const Key('note-reading'),
      constraints: const BoxConstraints(minHeight: 200, maxHeight: 340),
      decoration: BoxDecoration(
        color: g.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: g.border),
      ),
      child: body.trim().isEmpty
          ? Center(
              child: Text(
                'Nothing written yet. Switch to Write.',
                style: context.text.bodyMedium?.copyWith(
                  color: g.textSecondary,
                ),
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(Insets.lg),
              child: NoteMarkdown(
                body: body,
                onToggleTask: onToggleTask,
                onOpenLink: onOpenLink,
              ),
            ),
    );
  }
}

/// The project a note belongs to: one on its side, or none.
class _ProjectChoice extends ConsumerWidget {
  const _ProjectChoice({
    required this.environment,
    required this.value,
    required this.onChanged,
  });

  final LifeEnvironment environment;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(projectsInProvider(environment)).value ?? const [];
    // Its own project stays in the list when archived (archived projects
    // aren't offered otherwise), so it doesn't read as "No project".
    final own = ref.watch(projectsByIdProvider.select((m) => m.value?[value]));
    final projects = [
      ...open,
      if (own != null &&
          own.environment == environment &&
          !open.any((p) => p.id == own.id))
        own,
    ];
    // A project that isn't there any more (deleted; it can still be
    // restored): the note keeps it until another, or none, is picked.
    final gone = value != null && !projects.any((p) => p.id == value);
    return Tooltip(
      message: 'The project this note belongs to (its dashboard lists it)',
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          key: const Key('note-project'),
          value: value,
          isExpanded: true,
          isDense: true,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          style: context.text.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: context.glass.textPrimary,
          ),
          hint: const Text('No project'),
          items: [
            const DropdownMenuItem(value: null, child: Text('No project')),
            if (gone)
              DropdownMenuItem(
                value: value,
                enabled: false,
                child: const Text('A deleted project'),
              ),
            for (final p in projects)
              DropdownMenuItem(
                value: p.id,
                child: Row(
                  children: [
                    Icon(
                      Icons.folder_rounded,
                      size: 16,
                      color: Color(p.color | 0xFF000000),
                    ),
                    const SizedBox(width: Insets.sm),
                    Expanded(
                      child: Text(p.name, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// The task a note belongs to, with a way to take the link off. (A note is
/// linked to a task from the task's details.)
class _TaskLink extends ConsumerWidget {
  const _TaskLink({required this.taskId, required this.onRemove});

  final String taskId;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final task = ref.watch(noteTaskProvider(taskId));
    final t = task.value;
    final gone = task.hasValue && (t == null || t.deletedAt != null);
    return Row(
      key: const Key('note-task'),
      children: [
        Icon(
          Icons.task_alt_rounded,
          size: 16,
          color: gone ? g.textSecondary : g.accent,
        ),
        const SizedBox(width: Insets.sm),
        Expanded(
          child: Text(
            gone
                ? 'A deleted task'
                : task.hasError
                ? 'Couldn’t load the task'
                : t?.title ?? '…',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: gone ? g.textSecondary : g.textPrimary,
            ),
          ),
        ),
        IconButton(
          key: const Key('note-task-remove'),
          tooltip: 'Take this note off the task',
          icon: const Icon(Icons.close_rounded, size: 18),
          onPressed: onRemove,
        ),
      ],
    );
  }
}
