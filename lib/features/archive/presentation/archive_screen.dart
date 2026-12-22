import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../domain/models/enums.dart';
import '../application/archive.dart';
import '../application/archive_actions.dart';
import 'archive_row.dart';
import 'purge_dialog.dart';

/// Everything deleted, by kind, most recently deleted first, each with
/// Restore and Delete forever; then the archived tasks (not deleted), each
/// with Unarchive only. Empty deletes every deleted item shown forever;
/// archived tasks stay. Follows the Work/Personal view.
class ArchiveScreen extends ConsumerStatefulWidget {
  const ArchiveScreen({super.key});

  @override
  ConsumerState<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends ConsumerState<ArchiveScreen> {
  final _pageFocus = FocusNode(skipTraversal: true, debugLabel: 'archive');
  final _scroll = ScrollController();
  final _emptyFocus = FocusNode(debugLabel: 'archive-empty-button');

  /// Counting or emptying: the Empty button shows it's working, and a
  /// second press is ignored.
  bool _emptying = false;

  /// Each row's focus, by [ArchiveEntry.key]: kept across rebuilds so the
  /// keyboard can be moved to a row (after a restore, or to a project).
  final _rows = <String, FocusNode>{};

  /// Rows being restored or deleted forever: a second click (or key) on
  /// one is ignored, so it can't report "already gone" over the first
  /// one's message. A row stays here until it has left the page (the
  /// change is quicker than the list's update).
  final _busy = <String>{};

  /// Every row's key, in page order (as last built).
  List<String> _order = const [];

  /// A row that went while the keyboard was on it, and the order of the
  /// page then: once it has left the page, the keyboard moves on.
  ({String gone, List<String> order})? _refocus;

  @override
  void dispose() {
    _pageFocus.dispose();
    _scroll.dispose();
    _emptyFocus.dispose();
    for (final n in _rows.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// Row [key]'s context while it's built (a focus node keeps the context
  /// of a row that scrolled away and was dropped), else null.
  BuildContext? _built(String key) {
    final c = _rows[key]?.context;
    return c != null && c.mounted ? c : null;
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
        if (_built(k) == null) _rows.remove(k)?.dispose();
      }
    });
  }

  /// Restores [e], once however often it's asked. When the keyboard was on
  /// its row, it moves to the row that takes its place (the next one, else
  /// the one before), or to the page when it was the last.
  Future<void> _restore(ArchiveEntry e) async {
    if (!_busy.add(e.key)) return;
    final order = _order;
    final hadFocus = _rows[e.key]?.hasFocus ?? false;
    final ok = await ArchiveActions.of(context).restore(e);
    if (!ok) _busy.remove(e.key);
    if (ok && mounted && hadFocus) _focusAfter(e, order);
  }

  /// Asks, then deletes [e] forever, once however often it's asked. The
  /// keyboard moves on as after a restore; cancelled, it goes back to the
  /// row.
  Future<void> _deleteForever(ArchiveEntry e) async {
    if (!_busy.add(e.key)) return;
    final order = _order;
    final hadFocus = _rows[e.key]?.hasFocus ?? false;
    final ok = await ArchiveActions.of(context).deleteForever(
      e,
      confirm: (impact) async =>
          mounted && await confirmPurge(context, e, impact),
    );
    if (!ok) _busy.remove(e.key);
    if (!mounted || !hadFocus) return;
    if (ok) {
      _focusAfter(e, order);
    } else if (_built(e.key) != null) {
      _rows[e.key]!.requestFocus();
    }
  }

  /// Asks, then empties the Archive (only the view's items in the Work or
  /// Personal view). The button shows it's working while the totals are
  /// counted and the items deleted; the page stays usable. Emptied, the
  /// keyboard goes to the page; otherwise back to the button.
  Future<void> _empty() async {
    if (_emptying) return;
    final env = ref.read(environmentFilterProvider).environment;
    setState(() => _emptying = true);
    final ok = await ArchiveActions.of(context).emptyArchive(
      env,
      confirm: (impact) async {
        if (!mounted) return false;
        setState(() => _emptying = false);
        final yes = await confirmEmpty(context, impact, env);
        if (yes && mounted) setState(() => _emptying = true);
        return yes;
      },
    );
    if (!mounted) return;
    setState(() => _emptying = false);
    if (ok) {
      _pageFocus.requestFocus();
    } else if (_emptyFocus.context?.mounted ?? false) {
      _emptyFocus.requestFocus();
    }
  }

  /// Once [e]'s row has left the page, puts the keyboard on the row that
  /// takes its place: the first row after it in [order] that's still there
  /// (rows next to it may have gone with it: a task's reminder), else the
  /// nearest one before it, else the page.
  void _focusAfter(ArchiveEntry e, List<String> order) {
    _refocus = (gone: e.key, order: order);
    if (!_order.contains(e.key)) _refocusSoon();
  }

  void _refocusSoon() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyRefocus());

  void _applyRefocus() {
    final r = _refocus;
    if (r == null || !mounted || _order.contains(r.gone)) return;
    _refocus = null;
    final shown = _order.toSet();
    final i = r.order.indexOf(r.gone);
    String? next;
    for (var j = i + 1; j < r.order.length && next == null; j++) {
      if (shown.contains(r.order[j])) next = r.order[j];
    }
    for (var j = i - 1; j >= 0 && next == null; j--) {
      if (shown.contains(r.order[j])) next = r.order[j];
    }
    (next == null ? _pageFocus : _rowFocus(next)).requestFocus();
  }

  /// Scrolls to the row of [e]'s project or task (deleted too) and puts the
  /// keyboard on it. Rows far away aren't built: it jumps near where the
  /// row must be, then lets it build, a few times at most.
  Future<void> _showParent(ArchiveEntry e) async {
    final key = e.parentKey;
    final target = key == null ? -1 : _order.indexOf(key);
    if (key == null || target < 0) {
      final what = e.parentKind == ArchiveKind.task ? 'task' : 'project';
      Toast.info(
        context,
        'Its $what, “${e.parentTitle}”, isn’t in this view. Switch the view '
        'to All to see it.',
      );
      return;
    }
    final duration = context.motion(Motion.medium);
    for (var tries = 0; tries < 8; tries++) {
      final rowContext = _built(key);
      if (rowContext != null && rowContext.mounted) {
        _rows[key]!.requestFocus();
        await Scrollable.ensureVisible(
          rowContext,
          alignment: 0.3,
          duration: duration,
          curve: Motion.curve,
        );
        return;
      }
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      final built = [
        for (final (i, k) in _order.indexed)
          if (_built(k) != null) i,
      ];
      final double to;
      if (built.isEmpty) {
        to = p.maxScrollExtent * target / _order.length;
      } else {
        // Rows are alike: one built row's height stands for all.
        final box = _built(_order[built.first])?.findRenderObject();
        final extent = box is RenderBox && box.hasSize ? box.size.height : 64;
        final middle = (built.first + built.last) / 2;
        to = p.pixels + (target - middle) * extent;
      }
      _scroll.jumpTo(to.clamp(p.minScrollExtent, p.maxScrollExtent));
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    // Never built (the list changed under it, or it's too far to reach).
    final what = e.parentKind == ArchiveKind.task ? 'task' : 'project';
    Toast.info(
      context,
      'Couldn’t scroll to its $what, “${e.parentTitle}”. It’s in the '
      '${e.parentKind == ArchiveKind.task ? 'Tasks' : 'Projects'} group '
      'on this page: scroll to it, or try the link again.',
    );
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
          PageHeader(
            title: 'Archive',
            actions: [
              // (only archived tasks: nothing for Empty to delete)
              if (page.value?.any((g) => g.kind.isDeleted) ?? false)
                _EmptyButton(
                  focusNode: _emptyFocus,
                  busy: _emptying,
                  environment: ref.watch(environmentFilterProvider).environment,
                  onPressed: _empty,
                ),
            ],
            info:
                'Two kinds of groups. Deleted things land here: '
                '${archiveKindsInWords()}, the most recently deleted first. '
                'Restore one with its button, or with R on its row (Tab '
                'moves between rows); Undo deletes it again. Something whose '
                'project or task is deleted too comes back without it: '
                'restore that as well to put it back in. Delete forever (or '
                'Delete on its row) asks first, saying what goes with it; '
                'that has no Undo. Empty deletes every deleted thing on the '
                'page forever (in the Work or Personal view, only that '
                'view’s), asking first with the totals. '
                'Archived tasks are a group of their own: they aren’t '
                'deleted, just put away from the Tasks page. Unarchive one '
                '(or R) to put it back with the status it had; Empty leaves '
                'them, and to delete one for good, unarchive and delete it '
                'first. An archived habit isn’t here at all: it stays on the '
                'Habits page, under Show archived habits; a deleted habit '
                'that was archived first comes back archived. Follows the '
                'Work/Personal view; an Inbox item kept without a side '
                'shows in both.',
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
                _order = [
                  for (final g in groups)
                    for (final e in g.entries) e.key,
                ];
                final shown = _order.toSet();
                _prune(shown);
                // Restored rows that have left can be restored again
                // (after Undo).
                _busy.retainAll(shown);
                if (_refocus case final r? when !shown.contains(r.gone)) {
                  _refocusSoon();
                }
                final side = ref.watch(environmentFilterProvider).environment;
                return groups.isEmpty
                    ? EmptyState(
                        key: const Key('archive-empty'),
                        icon: Icons.inventory_2_rounded,
                        title: side == null
                            ? 'Nothing deleted'
                            : 'Nothing deleted in ${side.label}',
                        message:
                            'Deleted ${archiveKindsInWords()} land here, '
                            'ready to restore.',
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
    final card = GlassDecoration.of(context, shadowStrength: 0.5);
    // One scroll view; each group's rows are built only near the screen,
    // so a long Archive stays quick.
    return CustomScrollView(
      key: const Key('archive-list'),
      controller: _scroll,
      slivers: [
        SliverPadding(
          // Room at the end so the last row can scroll clear of a toast.
          padding: const EdgeInsets.fromLTRB(
            Insets.xxl,
            0,
            Insets.xxl,
            Insets.xxl * 3,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              for (final (i, g) in groups.indexed) ...[
                if (i > 0)
                  const SliverToBoxAdapter(child: SizedBox(height: Insets.lg)),
                DecoratedSliver(
                  key: ValueKey('archive-group-${g.kind.name}'),
                  decoration: card,
                  sliver: SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      Insets.lg,
                      Insets.lg,
                      Insets.lg,
                      Insets.sm,
                    ),
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        SliverToBoxAdapter(child: _GroupHeader(group: g)),
                        SliverList.builder(
                          itemCount: g.entries.length,
                          itemBuilder: (context, i) {
                            final e = g.entries[i];
                            return Material(
                              // Ink (button hover) paints above the card.
                              type: MaterialType.transparency,
                              child: ArchiveRow(
                                key: ValueKey('archive-row-${e.key}'),
                                entry: e,
                                focusNode: _rowFocus(e.key),
                                now: now,
                                showEnvironment: allShown,
                                onRestore: () => _restore(e),
                                onDeleteForever: e.kind.isDeleted
                                    ? () => _deleteForever(e)
                                    : null,
                                onShowParent: () => _showParent(e),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A group's title and how many it holds (as a [SectionCard]'s header).
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.group});

  final ArchiveGroup group;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Insets.md),
    child: Row(
      children: [
        Text(group.kind.label, style: context.text.titleMedium),
        const Spacer(),
        Pill(
          key: ValueKey('archive-count-${group.kind.name}'),
          label: '${group.entries.length}',
        ),
      ],
    ),
  );
}

/// Empty: deletes everything the page shows forever, asking first. Red
/// outline and bold red label, like a row's Delete forever; while it's
/// counting or deleting, a spinner and "Emptying…".
class _EmptyButton extends StatelessWidget {
  const _EmptyButton({
    required this.focusNode,
    required this.busy,
    required this.environment,
    required this.onPressed,
  });

  final FocusNode focusNode;
  final bool busy;
  final LifeEnvironment? environment;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final danger = AppPalette.dangerText(isDark: context.glass.isDark);
    final env = environment;
    return Tooltip(
      message: busy
          ? 'Emptying the Archive…'
          : env == null
          ? 'Delete every deleted item shown here forever, asking first; '
                'archived tasks stay'
          : 'Delete every deleted ${env.label} item shown here forever, '
                'asking first; archived tasks stay',
      child: OutlinedButton.icon(
        key: const Key('archive-empty-button'),
        focusNode: focusNode,
        onPressed: onPressed,
        icon: busy
            ? SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  key: const Key('archive-emptying'),
                  strokeWidth: 2,
                  color: danger,
                ),
              )
            : const Icon(Icons.delete_sweep_rounded, size: 18),
        label: Text(busy ? 'Emptying…' : 'Empty'),
        style:
            archiveFocusOutline(
              context.glass.accent,
              side: BorderSide(
                color: danger.withValues(alpha: 0.7),
                width: 1.5,
              ),
              tint: danger,
            ).merge(
              OutlinedButton.styleFrom(
                foregroundColor: danger,
                textStyle: context.text.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
      ),
    );
  }
}
