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
import '../application/project_actions.dart';
import '../application/project_draft.dart';

/// Opens the editor for a new project, or to change [project].
Future<void> showProjectEditor(BuildContext context, {Project? project}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final draft = project != null
      ? ProjectDraft.of(project)
      : ProjectDraft.fresh(
          container.read(environmentFilterProvider).environment ??
              LifeEnvironment.work,
        );
  // The actions report through the app's messenger, which outlives the
  // dialog.
  final actions = ProjectActions.of(context);
  return showAppDialog<void>(
    context: context,
    builder: (_) =>
        ProjectEditor(initial: draft, project: project, actions: actions),
  );
}

class ProjectEditor extends StatefulWidget {
  const ProjectEditor({
    super.key,
    required this.initial,
    required this.actions,
    this.project,
  });

  final ProjectDraft initial;
  final ProjectActions actions;

  /// The project being changed; null for a new one.
  final Project? project;

  @override
  State<ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<ProjectEditor> {
  late ProjectDraft _d = widget.initial;
  late final _name = TextEditingController(text: widget.initial.name);
  late final _description = TextEditingController(
    text: widget.initial.description,
  );
  String? _problem;
  bool _saving = false;

  bool get _editing => widget.project != null;

  ProjectDraft get _current =>
      _d.copyWith(name: _name.text, description: _description.text);

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _set(ProjectDraft d) => setState(() {
    _d = d;
    // Once a problem is showing, keep it current as they fix it.
    if (_problem != null) _problem = d.copyWith(name: _name.text).problem;
  });

  Future<void> _save() async {
    if (_saving) return;
    final draft = _current;
    final problem = draft.problem;
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.actions.save(draft, editing: widget.project);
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

  Future<void> _pickDay({
    required DateTime? current,
    required void Function(DateTime) onPicked,
  }) async {
    final first = DateTime(2000), last = DateTime(2100);
    final start = current ?? DateTime.now();
    final p = await showDatePicker(
      context: context,
      // (a stored date outside the picker's range opens at its nearest end)
      initialDate: start.isBefore(first)
          ? first
          : start.isAfter(last)
          ? last
          : start,
      firstDate: first,
      lastDate: last,
    );
    if (p != null) onPicked(p);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    String day(DateTime? at) =>
        at == null ? 'None' : DateFormat('EEE d MMM yyyy').format(at);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
      },
      child: AlertDialog(
        key: const Key('project-editor'),
        title: Text(_editing ? 'Edit project' : 'New project'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('project-name'),
                  controller: _name,
                  autofocus: true,
                  maxLength: ProjectDraft.maxName,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  onChanged: (_) {
                    if (_problem != null) _set(_d);
                  },
                  style: context.text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Project name',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: Insets.md),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Tooltip(
                    message: _editing
                        ? 'A project stays on the side it was created on'
                        : 'Work or Personal',
                    child: IgnorePointer(
                      ignoring: _editing,
                      child: Opacity(
                        opacity: _editing ? 0.6 : 1,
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
                  label: 'Status',
                  children: [
                    _Choice<ProjectStatus>(
                      key: const Key('project-status'),
                      tooltip: 'Where the project stands',
                      value: d.status,
                      values: ProjectStatus.values,
                      label: (s) => s.label,
                      onChanged: (s) => _set(_d.copyWith(status: s)),
                    ),
                  ],
                ),
                FormRow(
                  label: 'Priority',
                  children: [
                    _Choice<Priority>(
                      key: const Key('project-priority'),
                      tooltip: 'How important it is',
                      value: d.priority,
                      values: Priority.values,
                      label: (p) => p.label,
                      onChanged: (p) => _set(_d.copyWith(priority: p)),
                    ),
                  ],
                ),
                FormRow(
                  label: 'Starts',
                  children: [
                    ValueButton(
                      key: const Key('project-start'),
                      tooltip: 'Pick the start date',
                      label: day(d.startDate),
                      onPressed: () => _pickDay(
                        current: d.startDate,
                        onPicked: (p) => _set(_d.copyWith(startDate: () => p)),
                      ),
                    ),
                    if (d.startDate != null)
                      IconButton(
                        key: const Key('project-start-clear'),
                        tooltip: 'No start date',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () =>
                            _set(_d.copyWith(startDate: () => null)),
                      ),
                  ],
                ),
                FormRow(
                  label: 'Deadline',
                  children: [
                    ValueButton(
                      key: const Key('project-deadline'),
                      tooltip: 'Pick the deadline',
                      label: day(d.deadline),
                      onPressed: () => _pickDay(
                        current: d.deadline ?? d.startDate,
                        onPicked: (p) => _set(_d.copyWith(deadline: () => p)),
                      ),
                    ),
                    if (d.deadline != null)
                      IconButton(
                        key: const Key('project-deadline-clear'),
                        tooltip: 'No deadline',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () =>
                            _set(_d.copyWith(deadline: () => null)),
                      ),
                  ],
                ),
                FormRow(
                  label: 'Colour',
                  children: [
                    _ColorRow(
                      value: d.color,
                      onChanged: (c) => _set(_d.copyWith(color: c)),
                    ),
                  ],
                ),
                const SizedBox(height: Insets.sm),
                TextField(
                  key: const Key('project-description'),
                  controller: _description,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(hintText: 'Description'),
                ),
                if (_problem != null) ...[
                  const SizedBox(height: Insets.md),
                  Row(
                    key: const Key('project-problem'),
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
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          Tooltip(
            message: 'Save (Ctrl+Enter)',
            child: FilledButton(
              key: const Key('project-save'),
              onPressed: _saving ? null : _save,
              child: Text(_editing ? 'Save' : 'Add project'),
            ),
          ),
        ],
      ),
    );
  }
}

/// One of a few values, picked from a menu (looks like a [ValueButton]).
class _Choice<T> extends StatelessWidget {
  const _Choice({
    super.key,
    required this.tooltip,
    required this.value,
    required this.values,
    required this.label,
    required this.onChanged,
  });

  final String tooltip;
  final T value;
  final List<T> values;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final v in values)
        MenuItemButton(
          onPressed: () => onChanged(v),
          leadingIcon: Icon(v == value ? Icons.check_rounded : null, size: 18),
          child: Text(label(v)),
        ),
    ],
    builder: (context, menu, _) => ValueButton(
      tooltip: tooltip,
      label: label(value),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
  );
}

/// The project's colour: one of the app's swatches.
class _ColorRow extends StatelessWidget {
  const _ColorRow({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Wrap(
      spacing: Insets.xs,
      children: [
        for (final (i, c) in AppPalette.swatches.indexed)
          Tooltip(
            message: AppPalette.swatchNames[i],
            child: Semantics(
              button: true,
              selected: c.toARGB32() == (value | 0xFF000000),
              label: AppPalette.swatchNames[i],
              child: InkWell(
                key: Key('project-color-$i'),
                customBorder: const CircleBorder(),
                onTap: () => onChanged(c.toARGB32()),
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      width: 2,
                      color: c.toARGB32() == (value | 0xFF000000)
                          ? g.textPrimary
                          : Colors.transparent,
                    ),
                  ),
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
