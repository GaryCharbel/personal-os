import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../application/note_actions.dart';
import '../application/note_markdown.dart';
import '../application/notes.dart';
import 'note_editor.dart';

/// Every note as a card: pinned ones first, then the most recently edited.
/// Follows the Work/Personal view.
class NotesScreen extends ConsumerWidget {
  const NotesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(notesPageProvider);
    void add() => showNoteEditor(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN): add,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): add,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Notes',
              info:
                  'Your notes, pinned ones first, then the most recently '
                  'edited. Follows the Work/Personal view. Click a note to '
                  'read it (formatted, with checklists you can tick) or '
                  'change it; pin it to keep it on top, or delete it, '
                  'from its card. Write one with N; Markdown works.',
              actions: [
                Tooltip(
                  message: 'New note (N)',
                  child: FilledButton.icon(
                    key: const Key('notes-new'),
                    onPressed: add,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New note'),
                  ),
                ),
              ],
            ),
            Expanded(
              child: page.when(
                skipLoadingOnReload: true,
                loading: () => const LoadingState(),
                error: (e, _) => ErrorState(
                  error: e,
                  what: "Couldn't load your notes.",
                  onRetry: () => ref.invalidate(notesListProvider),
                ),
                data: (page) => page.pinned.isEmpty && page.others.isEmpty
                    ? const EmptyState(
                        key: Key('notes-empty'),
                        icon: Icons.sticky_note_2_outlined,
                        title: 'No notes yet',
                        message: 'Write one with N.',
                      )
                    : _Notes(page: page),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notes extends StatelessWidget {
  const _Notes({required this.page});

  final NotesPage page;

  static const _grid = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 360,
    mainAxisExtent: 200,
    mainAxisSpacing: Insets.lg,
    crossAxisSpacing: Insets.lg,
  );

  @override
  Widget build(BuildContext context) {
    Widget title(String text, int count) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: Insets.md),
        child: Row(
          children: [
            Text(
              text,
              style: context.text.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: context.glass.textPrimary,
              ),
            ),
            const SizedBox(width: Insets.sm),
            Pill(label: '$count'),
          ],
        ),
      ),
    );
    Widget cards(String key, List<Note> notes) => SliverGrid(
      key: Key(key),
      gridDelegate: _grid,
      delegate: SliverChildBuilderDelegate(
        (context, i) => _NoteCard(note: notes[i]),
        childCount: notes.length,
        findChildIndexCallback: (k) {
          final i = notes.indexWhere((n) => ValueKey('note-${n.id}') == k);
          return i < 0 ? null : i;
        },
      ),
    );
    return CustomScrollView(
      key: const Key('notes-list'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            Insets.xxl,
            0,
            Insets.xxl,
            Insets.xxl,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              if (page.pinned.isNotEmpty) ...[
                title('Pinned', page.pinned.length),
                cards('notes-pinned', page.pinned),
                if (page.others.isNotEmpty)
                  const SliverToBoxAdapter(child: SizedBox(height: Insets.xl)),
              ],
              if (page.others.isNotEmpty) ...[
                // (with nothing pinned, the page's own title is enough)
                if (page.pinned.isNotEmpty) title('Others', page.others.length),
                cards('notes-others', page.others),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _NoteCard extends ConsumerWidget {
  _NoteCard({required this.note}) : super(key: ValueKey('note-${note.id}'));

  final Note note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final n = note;
    final formats = ref.watch(dateFormatsProvider);
    final today = ref.watch(todayProvider);
    final allShown = ref.watch(environmentFilterProvider).environment == null;
    final heading = noteHeading(n);
    final preview = notePreview(n);
    final footer = [
      if (allShown) n.environment.label,
      // (how far its checklist is, short enough to stay on the line)
      if (taskProgress(n.body) case final p?) '${p.done}/${p.total} done',
      editedLabel(n, formats, today),
    ].join(' · ');
    return Semantics(
      button: true,
      label: 'Open note: $heading',
      child: GlassCard(
        onTap: () => showNoteEditor(context, note: n),
        padding: const EdgeInsets.fromLTRB(
          Insets.lg,
          Insets.sm,
          Insets.sm,
          Insets.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    heading,
                    key: ValueKey('note-heading-${n.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: g.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey('note-pin-${n.id}'),
                  isSelected: n.pinned,
                  tooltip: n.pinned ? 'Unpin' : 'Pin to the top',
                  icon: const Icon(Icons.push_pin_outlined, size: 18),
                  selectedIcon: Icon(
                    Icons.push_pin_rounded,
                    size: 18,
                    color: g.accent,
                  ),
                  onPressed: () =>
                      NoteActions.of(context).setPinned(n, pinned: !n.pinned),
                ),
                IconButton(
                  key: ValueKey('note-delete-${n.id}'),
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  onPressed: () => NoteActions.of(context).delete(n),
                ),
              ],
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: Insets.sm),
                child: Text(
                  preview,
                  key: ValueKey('note-preview-${n.id}'),
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    color: g.textSecondary,
                    height: 1.35,
                  ),
                ),
              ),
            ),
            const SizedBox(height: Insets.xs),
            Text(
              footer,
              key: ValueKey('note-footer-${n.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelMedium?.copyWith(
                color: g.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
