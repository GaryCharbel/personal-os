import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../application/project_actions.dart';
import '../application/project_dashboard.dart';

/// A project's tags and free-form notes, on its dashboard.
class ProjectNotesCard extends ConsumerStatefulWidget {
  const ProjectNotesCard({super.key, required this.project});

  final Project project;

  @override
  ConsumerState<ProjectNotesCard> createState() => _ProjectNotesCardState();
}

class _ProjectNotesCardState extends ConsumerState<ProjectNotesCard> {
  late final _notes = TextEditingController(text: widget.project.notes);
  final _notesFocus = FocusNode();
  final _tag = TextEditingController();

  /// Captured up front: notes are saved on leaving the field, possibly
  /// while the page is going away.
  late ProjectActions _actions;

  /// What the database has (what "changed" is measured against).
  late String _saved = widget.project.notes;
  bool _saving = false;

  bool get _dirty => _notes.text != _saved;

  /// Notes save themselves a moment after the typing stops (as well as on
  /// leaving the field, Ctrl+Enter and leaving the page), so quitting the
  /// app never loses more than the last moment.
  static const _autosaveAfter = Duration(milliseconds: 1500);
  Timer? _autosave;

  void _typed() {
    _autosave?.cancel();
    _autosave = Timer(_autosaveAfter, _saveNotes);
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _notesFocus.addListener(() {
      if (!_notesFocus.hasFocus) _saveNotes();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _actions = ProjectActions.of(context);
  }

  @override
  void didUpdateWidget(ProjectNotesCard old) {
    super.didUpdateWidget(old);
    // Changed elsewhere while nothing is being typed here: show that.
    final now = widget.project.notes;
    if (now != _saved && !_saving) {
      final untouched = !_dirty;
      _saved = now;
      if (untouched) _notes.text = now;
    }
  }

  @override
  void dispose() {
    _autosave?.cancel();
    // Leaving the page with notes not yet saved: save them (quietly: the
    // project may have just been deleted).
    if (_dirty) {
      _actions.saveNotes(widget.project.id, _notes.text, quiet: true);
    }
    _notes.dispose();
    _notesFocus.dispose();
    _tag.dispose();
    super.dispose();
  }

  Future<void> _saveNotes() async {
    if (!_dirty || _saving) return;
    _autosave?.cancel();
    final text = _notes.text;
    setState(() => _saving = true);
    final ok = await _actions.saveNotes(widget.project.id, text);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _saved = text;
    });
    // More was typed while that was being saved: save that too (not after
    // a failure, which would only repeat it).
    if (ok && _dirty) _typed();
  }

  Future<void> _addTag() async {
    final name = _tag.text.trim().replaceFirst(RegExp('^#'), '');
    if (name.isEmpty) return;
    if (name.length > maxTagLength) {
      Toast.error(
        context,
        'Tags can be up to $maxTagLength characters. Shorten it.',
      );
      return;
    }
    final ok = await _actions.addTag(widget.project.id, name);
    // Only now: a failed save keeps what was typed.
    if (ok && mounted) _tag.clear();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final id = widget.project.id;
    final tags = ref.watch(projectTagsProvider(id)).value ?? const <Tag>[];
    return SectionCard(
      key: const Key('project-notes'),
      title: 'Tags and notes',
      info:
          'Tags group projects on the same side (Work or Personal). Notes '
          'save themselves a moment after you stop typing.',
      trailing: Semantics(
        liveRegion: true,
        child: Text(
          _saving
              ? 'Saving…'
              : _dirty
              ? 'Not saved yet'
              : '',
          key: const Key('project-notes-state'),
          style: context.text.labelMedium?.copyWith(color: g.textSecondary),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: Insets.sm),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final t in tags)
                    Tooltip(
                      message: 'Remove #${t.name}',
                      child: Pill(
                        key: ValueKey('project-tag-${t.id}'),
                        label: '#${t.name}  ×',
                        semanticLabel: 'Remove tag ${t.name}',
                        color: Color(t.color | 0xFF000000),
                        onTap: () => _actions.removeTag(id, t),
                      ),
                    ),
                ],
              ),
            ),
          TextField(
            key: const Key('project-add-tag'),
            controller: _tag,
            onSubmitted: (_) => _addTag(),
            decoration: const InputDecoration(
              hintText: 'Add a tag',
              isDense: true,
            ),
          ),
          const SizedBox(height: Insets.md),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter, control: true):
                  _saveNotes,
            },
            child: TextField(
              key: const Key('project-notes-field'),
              controller: _notes,
              focusNode: _notesFocus,
              minLines: 3,
              maxLines: 12,
              onChanged: (_) => _typed(),
              decoration: const InputDecoration(hintText: 'Notes'),
            ),
          ),
        ],
      ),
    );
  }
}
