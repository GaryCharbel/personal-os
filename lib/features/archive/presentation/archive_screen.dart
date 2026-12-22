import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../application/archive.dart';
import '../application/archive_actions.dart';
import 'archive_row.dart';

/// Everything deleted, by kind, most recently deleted first, each with
/// Restore. Follows the Work/Personal view.
class ArchiveScreen extends ConsumerStatefulWidget {
  const ArchiveScreen({super.key});

  @override
  ConsumerState<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends ConsumerState<ArchiveScreen> {
  final _pageFocus = FocusNode(skipTraversal: true, debugLabel: 'archive');

  /// Each row's focus, by [ArchiveEntry.key]: kept across rebuilds so the
  /// keyboard can be moved to a row (after a restore, or to a project).
  final _rows = <String, FocusNode>{};

  @override
  void dispose() {
    _pageFocus.dispose();
    for (final n in _rows.values) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _rowFocus(String key) =>
      _rows.putIfAbsent(key, () => FocusNode(debugLabel: 'archive-$key'));

  /// Drops the focus of rows that are gone, once they're off the screen.
  void _prune(Set<String> shown) {
    final gone = [
      for (final k in _rows.keys)
        if (!shown.contains(k)) k,
    ];
    if (gone.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final k in gone) {
        // (it may have come back meanwhile, with Undo)
        if (_rows[k]?.context == null) _rows.remove(k)?.dispose();
      }
    });
  }

  /// Restores [e]. When the keyboard was on its row, it moves to the row
  /// that takes its place (the next one, else the one before), or to the
  /// page when it was the last.
  Future<void> _restore(ArchiveEntry e, List<ArchiveEntry> order) async {
    final hadFocus = _rows[e.key]?.hasFocus ?? false;
    final ok = await ArchiveActions.of(context).restore(e);
    if (!ok || !mounted || !hadFocus) return;
    final i = order.indexWhere((x) => x.key == e.key);
    final next = i + 1 < order.length
        ? order[i + 1]
        : i > 0
        ? order[i - 1]
        : null;
    (next == null ? _pageFocus : _rowFocus(next.key)).requestFocus();
  }

  /// Scrolls to the row of [e]'s project (deleted too) and puts the
  /// keyboard on it.
  void _showParent(ArchiveEntry e) {
    final node = _rows['${ArchiveKind.project.name}:${e.parentId}'];
    final rowContext = node?.context;
    if (node == null || rowContext == null) {
      Toast.info(
        context,
        '“${e.parentTitle}” isn’t in this view. Switch the view to All to '
        'see it.',
      );
      return;
    }
    Scrollable.ensureVisible(
      rowContext,
      alignment: 0.3,
      duration: context.motion(Motion.medium),
      curve: Motion.curve,
    );
    node.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(archiveProvider);
    return Focus(
      focusNode: _pageFocus,
      autofocus: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeader(
            title: 'Archive',
            info:
                'What you delete lands here: tasks, projects, events, '
                'reminders and notes, the most recently deleted first. '
                'Follows the Work/Personal view. Restore one with its '
                'button, or with R on its row (Tab moves between rows); '
                'Undo deletes it again. A task or note whose project is '
                'deleted too comes back without it: restore the project '
                'as well to put it back in.',
          ),
          Expanded(
            child: page.when(
              skipLoadingOnReload: true,
              loading: () => const LoadingState(),
              error: (e, _) => ErrorState(
                error: e,
                what: "Couldn't load the Archive.",
                onRetry: () => reloadArchive(ref),
              ),
              data: (groups) {
                _prune({
                  for (final g in groups)
                    for (final e in g.entries) e.key,
                });
                return groups.isEmpty
                    ? const EmptyState(
                        key: Key('archive-empty'),
                        icon: Icons.inventory_2_rounded,
                        title: 'Nothing deleted',
                        message:
                            'What you delete lands here, ready to restore.',
                      )
                    : _list(groups);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(List<ArchiveGroup> groups) {
    final now = ref.watch(nowProvider);
    final allShown = ref.watch(environmentFilterProvider).environment == null;
    final order = [for (final g in groups) ...g.entries];
    // Every row is built (not lazily), so the keyboard can be moved to any
    // of them, even far down the page.
    return SingleChildScrollView(
      key: const Key('archive-list'),
      padding: const EdgeInsets.fromLTRB(Insets.xxl, 0, Insets.xxl, Insets.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final g in groups) ...[
            SectionCard(
              key: ValueKey('archive-group-${g.kind.name}'),
              title: g.kind.label,
              trailing: Pill(
                key: ValueKey('archive-count-${g.kind.name}'),
                label: '${g.entries.length}',
              ),
              padding: const EdgeInsets.fromLTRB(
                Insets.lg,
                Insets.md,
                Insets.lg,
                Insets.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final e in g.entries)
                    ArchiveRow(
                      key: ValueKey('archive-row-${e.key}'),
                      entry: e,
                      focusNode: _rowFocus(e.key),
                      now: now,
                      showEnvironment: allShown,
                      onRestore: () => _restore(e, order),
                      onShowParent: () => _showParent(e),
                    ),
                ],
              ),
            ),
            const SizedBox(height: Insets.lg),
          ],
        ],
      ),
    );
  }
}
