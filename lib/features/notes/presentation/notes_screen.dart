import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../tasks/application/task_list.dart';
import '../application/note_actions.dart';
import '../application/note_markdown.dart';
import '../application/notes.dart';
import 'note_editor.dart';

/// N: write a note.
class _NewNoteIntent extends Intent {
  const _NewNoteIntent();
}

/// "/": go to the search.
class _SearchIntent extends Intent {
  const _SearchIntent();
}

/// True while the user is typing in a text field: then a letter belongs to
/// the field, not to the page's single-key shortcuts.
bool _editingText() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context != null &&
      (context.widget is EditableText ||
          context.findAncestorWidgetOfExactType<EditableText>() != null);
}

/// A single-key shortcut's action: steps aside (lets the key through)
/// while a text field has the keyboard.
class _KeyAction<T extends Intent> extends CallbackAction<T> {
  _KeyAction({required super.onInvoke});

  @override
  bool isEnabled(T intent) => !_editingText();
}

/// Every note as a card: pinned ones first, then the most recently edited.
/// Follows the Work/Personal view; narrowed by the search and a tag.
class NotesScreen extends ConsumerStatefulWidget {
  const NotesScreen({super.key, this.openNoteId});

  /// A note to open to read as the page shows (a link from the palette);
  /// if it's gone, the page says so.
  final String? openNoteId;

  @override
  ConsumerState<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends ConsumerState<NotesScreen> {
  late final _search = TextEditingController(
    text: ref.read(notesSearchProvider),
  );
  final _searchFocus = FocusNode();
  final _pageFocus = FocusNode(skipTraversal: true);

  /// The latest link being opened: an earlier one still reading the
  /// database gives way to it.
  int _openToken = 0;

  @override
  void initState() {
    super.initState();
    _openLinkedSoon(widget.openNoteId);
  }

  @override
  void didUpdateWidget(NotesScreen old) {
    super.didUpdateWidget(old);
    if (widget.openNoteId != old.openNoteId) {
      _openLinkedSoon(widget.openNoteId);
    }
  }

  void _openLinkedSoon(String? id) {
    if (id == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _openLinked(id));
  }

  /// Opens note [id] to read, or says it's gone. The link is used up: the
  /// address goes back to plain Notes, so the same note can be asked for
  /// again.
  Future<void> _openLinked(String id) async {
    if (!mounted) return;
    final token = ++_openToken;
    final actions = NoteActions.of(context);
    GoRouter.of(context).go('/notes');
    final note = await ref.read(noteRepositoryProvider).getNote(id);
    if (!mounted || token != _openToken) return;
    if (note == null || note.deletedAt != null) {
      actions.linkGone();
      return;
    }
    // Something else is open on top (a dialog included): don't put the
    // note over it.
    if (!isTopRoute(context)) return;
    await showNoteEditor(context, note: note);
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _pageFocus.dispose();
    super.dispose();
  }

  void _add() => showNoteEditor(context);

  void _goToSearch() {
    _searchFocus.requestFocus();
    _search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _search.text.length,
    );
  }

  void _setSearch(String query) {
    if (_search.text != query) _search.text = query;
    ref.read(notesSearchProvider.notifier).set(query);
  }

  void _clearFilters() {
    _setSearch('');
    ref.read(notesTagFilterProvider.notifier).set(null);
  }

  @override
  Widget build(BuildContext context) {
    // The search can be cleared from outside (a captured note's Open):
    // the field follows.
    ref.listen(notesSearchProvider, (_, q) {
      if (_search.text != q) _search.text = q;
    });
    final page = ref.watch(notesPageProvider);
    final query = ref.watch(notesSearchProvider);
    final inUse = ref.watch(notesTagsInUseProvider);
    final tagId = ref.watch(notesActiveTagProvider);
    final allShown = ref.watch(environmentFilterProvider).environment == null;
    final narrowed = query.trim().isNotEmpty || tagId != null;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.keyN): _NewNoteIntent(),
        // (by character: on some keyboards / is typed with Shift)
        CharacterActivator('/'): _SearchIntent(),
      },
      child: Actions(
        actions: {
          _NewNoteIntent: _KeyAction<_NewNoteIntent>(
            onInvoke: (_) {
              _add();
              return null;
            },
          ),
          _SearchIntent: _KeyAction<_SearchIntent>(
            onInvoke: (_) {
              _goToSearch();
              return null;
            },
          ),
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyN, control: true): _add,
            const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                _goToSearch,
          },
          child: Focus(
            focusNode: _pageFocus,
            autofocus: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: 'Notes',
                  info:
                      'Your notes, pinned ones first, then the most recently '
                      'edited. Follows the Work/Personal view. Click a note '
                      'to read it (formatted, with checklists you can tick) '
                      'or change it; pin it to keep it on top, or delete it, '
                      'from its card. Write one with N; Markdown works. '
                      'Search with / (titles, text and tags), or click a tag '
                      'to see only its notes.',
                  actions: [
                    SizedBox(
                      width: 260,
                      child: CallbackShortcuts(
                        bindings: {
                          // Escape: clear what's typed, then leave the field.
                          const SingleActivator(LogicalKeyboardKey.escape): () {
                            if (_search.text.isNotEmpty) {
                              _setSearch('');
                            } else {
                              _pageFocus.requestFocus();
                            }
                          },
                        },
                        child: TextField(
                          key: const Key('notes-search'),
                          controller: _search,
                          focusNode: _searchFocus,
                          onChanged: _setSearch,
                          // Enter keeps the keyboard here (the default
                          // drops it, and the page's shortcuts with it).
                          onEditingComplete: () {},
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: 'Search notes ( / )',
                            isDense: true,
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 18,
                            ),
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    key: const Key('notes-search-clear'),
                                    tooltip: 'Clear the search',
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                    ),
                                    onPressed: () => _setSearch(''),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    Tooltip(
                      message: 'New note (N)',
                      child: FilledButton.icon(
                        key: const Key('notes-new'),
                        onPressed: _add,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('New note'),
                      ),
                    ),
                  ],
                  bottom: inUse.isEmpty
                      ? null
                      : _TagFilter(
                          tags: inUse,
                          selected: tagId,
                          showSide: allShown,
                          onSelected: (id) =>
                              ref.read(notesTagFilterProvider.notifier).set(id),
                        ),
                ),
                Expanded(
                  child: page.when(
                    skipLoadingOnReload: true,
                    loading: () => const LoadingState(),
                    error: (e, _) => ErrorState(
                      error: e,
                      what: "Couldn't load your notes.",
                      onRetry: () {
                        ref.invalidate(notesListProvider);
                        ref.invalidate(noteTagsProvider);
                      },
                    ),
                    data: (page) {
                      if (page.pinned.isNotEmpty || page.others.isNotEmpty) {
                        return _Notes(page: page);
                      }
                      if (narrowed && page.hidden > 0) {
                        return EmptyState(
                          key: const Key('notes-no-match'),
                          icon: Icons.search_off_rounded,
                          title: 'No notes match',
                          message: page.hidden == 1
                              ? 'Your 1 note is hidden by the search or tag.'
                              : 'Your ${page.hidden} notes are hidden by '
                                    'the search or tag.',
                          action: OutlinedButton(
                            key: const Key('notes-clear-filters'),
                            onPressed: _clearFilters,
                            child: const Text('Show all notes'),
                          ),
                        );
                      }
                      return const EmptyState(
                        key: Key('notes-empty'),
                        icon: Icons.sticky_note_2_outlined,
                        title: 'No notes yet',
                        message: 'Write one with N.',
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The tags the notes in view use: click one to see only its notes, again
/// to see them all.
class _TagFilter extends StatelessWidget {
  const _TagFilter({
    required this.tags,
    required this.selected,
    required this.showSide,
    required this.onSelected,
  });

  final List<({Tag tag, int count})> tags;
  final String? selected;

  /// Both sides are in view: a name used on both says which is which.
  final bool showSide;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final names = <String, int>{};
    for (final t in tags) {
      final k = t.tag.name.toLowerCase();
      names[k] = (names[k] ?? 0) + 1;
    }
    return ConstrainedBox(
      key: const Key('notes-tags'),
      // Up to two lines; more scroll (down, never sideways).
      constraints: const BoxConstraints(maxHeight: 84),
      child: SingleChildScrollView(
        child: Wrap(
          spacing: Insets.sm,
          runSpacing: Insets.sm,
          children: [
            for (final t in tags)
              _chip(
                context,
                t,
                twice: showSide && names[t.tag.name.toLowerCase()]! > 1,
              ),
          ],
        ),
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    ({Tag tag, int count}) t, {
    required bool twice,
  }) {
    final on = t.tag.id == selected;
    final name = twice
        ? '#${t.tag.name} (${t.tag.environment.label})'
        : '#${t.tag.name}';
    return Tooltip(
      message: on
          ? 'Show all notes'
          : t.count == 1
          ? 'Only the note tagged $name'
          : 'Only the ${t.count} notes tagged $name',
      child: FilterChip(
        key: ValueKey('notes-tag-${t.tag.id}'),
        label: Text('$name  ${t.count}'),
        selected: on,
        showCheckmark: false,
        selectedColor: context.glass.accent.withValues(alpha: 0.35),
        visualDensity: VisualDensity.compact,
        onSelected: (_) => onSelected(on ? null : t.tag.id),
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
            // A section title on the page itself, not on a card.
            Pill(
              key: ValueKey('notes-count-${text.toLowerCase()}'),
              label: '$count',
              onCard: false,
            ),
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
    final tags =
        ref.watch(noteTagsProvider.select((t) => t.value?[n.id])) ??
        const <Tag>[];
    final heading = noteHeading(n);
    final preview = notePreview(n);
    final project = ref.watch(
      projectsByIdProvider.select((m) => m.value?[n.projectId]),
    );
    final task = n.taskId == null
        ? null
        : ref.watch(noteTaskProvider(n.taskId!)).value;
    final footer = [
      if (allShown) n.environment.label,
      // (how far its checklist is, short enough to stay on the line)
      if (taskProgress(n.body) case final p?) '${p.done}/${p.total} done',
      editedLabel(n, formats, today),
    ].join(' · ');
    // What it's linked to, on a line of its own (the task first, so a long
    // project name can't hide it).
    final links = [
      if (task != null && task.deletedAt == null) 'Task: ${task.title}',
      ?project?.name,
    ].join(' · ');
    // (the card's height is fixed: a line less of text per extra row, so
    // nothing is cut mid-line)
    final extraRows = (tags.isEmpty ? 0 : 1) + (links.isEmpty ? 0 : 1);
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
                  maxLines: 5 - extraRows,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    color: g.textSecondary,
                    height: 1.35,
                  ),
                ),
              ),
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: Insets.xs),
              Text(
                [for (final t in tags) '#${t.name}'].join('  '),
                key: ValueKey('note-tags-${n.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelMedium?.copyWith(
                  color: g.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            if (links.isNotEmpty) ...[
              const SizedBox(height: Insets.xs),
              Tooltip(
                message: links,
                child: Text(
                  links,
                  key: ValueKey('note-links-${n.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelMedium?.copyWith(
                    color: g.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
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
