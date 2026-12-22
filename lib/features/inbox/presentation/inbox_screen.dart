import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../application/inbox.dart';
import '../application/inbox_actions.dart';
import 'inbox_editor.dart';

/// N: add something to the Inbox.
class _NewItemIntent extends Intent {
  const _NewItemIntent();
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

/// What's waiting to be organised, newest first. Follows the Work/Personal
/// view (items kept without a side show in both).
class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  final _pageFocus = FocusNode(skipTraversal: true);

  /// Each row's focus, so Delete can hand the keyboard to the next row.
  final _rowFocus = <String, FocusNode>{};

  @override
  void dispose() {
    _pageFocus.dispose();
    for (final f in _rowFocus.values) {
      f.dispose();
    }
    super.dispose();
  }

  FocusNode _focusOf(String id) =>
      _rowFocus.putIfAbsent(id, () => FocusNode(debugLabel: 'inbox $id'));

  Future<void> _add() async {
    await showInboxEditor(context);
    // Back to the page, so N adds another.
    if (mounted) _pageFocus.requestFocus();
  }

  /// Deletes [item] (with Undo). When the keyboard was on its row (or its
  /// Delete button), it moves to the row that takes its place, or the page
  /// when it was the last. A click on an unpicked row's Delete leaves focus
  /// where it was: moving it would draw the outline round another row.
  Future<void> _delete(InboxItem item, List<InboxItem> items) async {
    final hadFocus = _focusOf(item.id).hasFocus;
    final i = items.indexWhere((x) => x.id == item.id);
    final next = i + 1 < items.length
        ? items[i + 1]
        : i > 0
        ? items[i - 1]
        : null;
    final deleted = await InboxActions.of(context).delete(item);
    if (!deleted || !hadFocus || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      (next == null ? _pageFocus : _focusOf(next.id)).requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(inboxItemsProvider);
    // Forget the focus of rows that are gone.
    final ids = {for (final i in items.value ?? const <InboxItem>[]) i.id};
    if (items.hasValue) {
      _rowFocus.removeWhere((id, f) {
        if (ids.contains(id)) return false;
        WidgetsBinding.instance.addPostFrameCallback((_) => f.dispose());
        return true;
      });
    }
    final count = items.value?.length;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.keyN): _NewItemIntent(),
      },
      child: Actions(
        actions: {
          _NewItemIntent: _KeyAction<_NewItemIntent>(
            onInvoke: (_) {
              _add();
              return null;
            },
          ),
        },
        child: Focus(
          focusNode: _pageFocus,
          autofocus: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: 'Inbox',
                info:
                    'What you captured to organise later, newest first. '
                    'Follows the Work/Personal view; items kept without a '
                    'side show in both. Alt+Enter in quick capture (Ctrl+'
                    'Space) keeps text here as typed, and a capture that '
                    'can’t be added as a task lands here instead of being '
                    'lost. Add one with N; Tab to a row and press Delete to '
                    'delete it.',
                actions: [
                  if (count != null && count > 0)
                    Tooltip(
                      message: count == 1
                          ? '1 item waiting'
                          : '$count items waiting',
                      child: Pill(
                        key: const Key('inbox-count'),
                        label: '$count',
                      ),
                    ),
                  Tooltip(
                    message: 'Add to Inbox (N)',
                    child: FilledButton.icon(
                      key: const Key('inbox-new'),
                      onPressed: _add,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add'),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: items.when(
                  skipLoadingOnReload: true,
                  loading: () => const LoadingState(),
                  error: (e, _) => ErrorState(
                    error: e,
                    what: "Couldn't load your Inbox.",
                    onRetry: () => ref.invalidate(inboxItemsProvider),
                  ),
                  data: (items) => items.isEmpty
                      ? const EmptyState(
                          key: Key('inbox-empty'),
                          icon: Icons.inbox_outlined,
                          title: 'Nothing waiting.',
                          message:
                              'Ctrl+Space captures; Alt+Enter keeps it here.',
                        )
                      : ListView.separated(
                          key: const Key('inbox-list'),
                          padding: const EdgeInsets.fromLTRB(
                            Insets.xxl,
                            0,
                            Insets.xxl,
                            Insets.xxl,
                          ),
                          itemCount: items.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: Insets.md),
                          itemBuilder: (context, i) => _InboxRow(
                            key: ValueKey('inbox-item-${items[i].id}'),
                            item: items[i],
                            focusNode: _focusOf(items[i].id),
                            onDelete: () => _delete(items[i], items),
                          ),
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

/// One waiting item: its text, what kind of thing it is, its side, and
/// when it was captured. Focusable: Delete deletes it.
class _InboxRow extends ConsumerStatefulWidget {
  const _InboxRow({
    super.key,
    required this.item,
    required this.focusNode,
    required this.onDelete,
  });

  final InboxItem item;
  final FocusNode focusNode;
  final VoidCallback onDelete;

  @override
  ConsumerState<_InboxRow> createState() => _InboxRowState();
}

class _InboxRowState extends ConsumerState<_InboxRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final item = widget.item;
    final now = ref.watch(nowProvider);
    final side = item.environment;
    final captured = 'Captured ${timeAgo(item.createdAt, now)}';
    return Semantics(
      label: 'Inbox item: ${item.content}. $captured',
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (v) => setState(() => _focused = v),
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.delete) {
            widget.onDelete();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          // A click picks the row, so Delete works on it.
          onTap: widget.focusNode.requestFocus,
          behavior: HitTestBehavior.opaque,
          // The focus outline: a 2 px accent border drawn over the card's
          // edge (a foreground, never a fill).
          child: Container(
            key: ValueKey('inbox-focus-ring-${item.id}'),
            foregroundDecoration: _focused
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(Radii.lg),
                    border: Border.all(color: g.accent, width: 2),
                  )
                : null,
            child: GlassCard(
              padding: const EdgeInsets.fromLTRB(
                Insets.lg,
                Insets.md,
                Insets.sm,
                Insets.md,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.content,
                          key: ValueKey('inbox-content-${item.id}'),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: g.textPrimary,
                          ),
                        ),
                        const SizedBox(height: Insets.sm),
                        Wrap(
                          spacing: Insets.sm,
                          runSpacing: Insets.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Pill(
                              key: ValueKey('inbox-kind-${item.id}'),
                              // Neutral: only the side pill is coloured (in the
                              // app's Work/Personal colours).
                              label: item.kind.label,
                            ),
                            if (side != null)
                              Pill(
                                key: ValueKey('inbox-side-${item.id}'),
                                label: side.label,
                                color: AppPalette.environment(side),
                              ),
                            Text(
                              captured,
                              key: ValueKey('inbox-when-${item.id}'),
                              style: context.text.labelMedium?.copyWith(
                                color: g.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: ValueKey('inbox-delete-${item.id}'),
                    tooltip: 'Delete (Del)',
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    onPressed: widget.onDelete,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
