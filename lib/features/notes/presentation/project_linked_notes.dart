import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../application/note_markdown.dart';
import '../application/notes.dart';
import 'note_editor.dart';

/// The notes linked to a project, on its dashboard: pinned first, then the
/// most recently edited. Click one to open it; write a new one for the
/// project from here.
class ProjectLinkedNotes extends ConsumerWidget {
  const ProjectLinkedNotes({super.key, required this.project});

  final Project project;

  /// How many notes the card lists (the rest are on the Notes page).
  static const maxRows = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = ref.watch(projectNotesProvider(project.id));
    return SectionCard(
      key: const Key('project-linked-notes'),
      title: 'Linked notes',
      info:
          'Notes from the Notes page that belong to this project. Link one '
          'by picking this project in the note; write a new one here.',
      trailing: Tooltip(
        message: 'Write a note for this project',
        child: TextButton.icon(
          key: const Key('project-note-add'),
          onPressed: () => showNoteEditor(context, project: project),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('New note'),
        ),
      ),
      child: notes.when(
        skipLoadingOnReload: true,
        loading: () => const LoadingState(),
        error: (e, _) => ErrorState(
          error: e,
          what: "Couldn't load this project's notes.",
          onRetry: () => ref.invalidate(projectNotesProvider(project.id)),
        ),
        data: (notes) {
          final page = notesPageOf(notes);
          final all = [...page.pinned, ...page.others];
          if (all.isEmpty) {
            return const EmptyState(
              key: Key('project-linked-notes-empty'),
              compact: true,
              icon: Icons.sticky_note_2_outlined,
              title: 'No notes linked',
              message: 'Write one with New note.',
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final n in all.take(maxRows)) _NoteRow(note: n),
              if (all.length > maxRows)
                Padding(
                  padding: const EdgeInsets.only(top: Insets.sm),
                  child: Text(
                    '${all.length - maxRows} more in Notes',
                    key: const Key('project-linked-notes-more'),
                    style: context.text.labelMedium?.copyWith(
                      color: context.glass.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _NoteRow extends ConsumerWidget {
  const _NoteRow({required this.note});

  final Note note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final n = note;
    final heading = noteHeading(n);
    final details = [
      if (taskProgress(n.body) case final p?) '${p.done}/${p.total} done',
      editedLabel(n, ref.watch(dateFormatsProvider), ref.watch(todayProvider)),
    ].join(' · ');
    return Semantics(
      button: true,
      label: 'Open note: $heading',
      child: InkWell(
        key: ValueKey('project-note-${n.id}'),
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: () => showNoteEditor(context, note: n),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Insets.xs,
            vertical: 6,
          ),
          child: Row(
            children: [
              Icon(
                n.pinned
                    ? Icons.push_pin_rounded
                    : Icons.sticky_note_2_outlined,
                size: 18,
                color: n.pinned ? g.accent : g.textSecondary,
                semanticLabel: n.pinned ? 'Pinned' : null,
              ),
              const SizedBox(width: Insets.md),
              Expanded(
                child: Text(
                  heading,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: g.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: Insets.md),
              // (the name keeps most of the row; the details shorten first)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelMedium?.copyWith(
                    color: g.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
