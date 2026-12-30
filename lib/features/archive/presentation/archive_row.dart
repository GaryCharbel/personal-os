import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../application/archive.dart';

/// The icon of each kind, the same as its page in the sidebar.
IconData archiveKindIcon(ArchiveKind k) => switch (k) {
  ArchiveKind.task => Icons.task_alt_rounded,
  ArchiveKind.project => Icons.folder_special_rounded,
  ArchiveKind.event => Icons.calendar_month_rounded,
  ArchiveKind.reminder => Icons.notifications_rounded,
  ArchiveKind.note => Icons.sticky_note_2_rounded,
  ArchiveKind.habit => Icons.repeat_rounded,
  ArchiveKind.inbox => Icons.inbox_rounded,
  ArchiveKind.finance => Icons.account_balance_wallet_rounded,
  ArchiveKind.archivedTask => Icons.inventory_2_rounded,
};

/// One deleted thing: what it is, when it was deleted, Restore and Delete
/// forever. The row is a tab stop of its own (R restores it, Delete deletes
/// it forever, asking first); [focusNode] lets the page move the keyboard
/// to it. An archived task (not deleted) has Unarchive (R) only. When the
/// row is narrow (a small window, large text) the buttons
/// show only their icons, with tooltips.
class ArchiveRow extends StatelessWidget {
  const ArchiveRow({
    super.key,
    required this.entry,
    required this.focusNode,
    required this.now,
    required this.showEnvironment,
    required this.onRestore,
    this.onDeleteForever,
    required this.onShowParent,
  });

  final ArchiveEntry entry;
  final FocusNode focusNode;
  final DateTime now;

  /// Shows the Work/Personal pill (when the view shows both).
  final bool showEnvironment;
  final VoidCallback onRestore;

  /// Asks, then deletes it for good; null for an archived task (no such
  /// button, and Delete does nothing).
  final VoidCallback? onDeleteForever;

  /// Goes to the row of the project or task that's deleted too.
  final VoidCallback onShowParent;

  /// Below this row width (at normal text size) Delete forever shows only
  /// its icon; below [restoreCompactBelow] Restore does too.
  static const purgeCompactBelow = 700.0;
  static const restoreCompactBelow = 380.0;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final delete = onDeleteForever;
    if (key != LogicalKeyboardKey.keyR &&
        (key != LogicalKeyboardKey.delete || delete == null)) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    key == LogicalKeyboardKey.delete ? delete!() : onRestore();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final e = entry;
    final ago = '${archiveVerb(e)} ${timeAgo(e.deletedAt, now)}';
    final shape = BorderRadius.circular(Radii.md);
    return Focus(
      focusNode: focusNode,
      onKeyEvent: _onKey,
      child: Semantics(
        container: true,
        label: [
          '${e.kind.noun} ${e.hoverText}',
          ago,
          ?e.detail,
          if (e.wasArchived) 'archived before it was deleted',
        ].join(', '),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: focusNode.requestFocus,
          child: ListenableBuilder(
            listenable: focusNode,
            // The focus ring is an outline drawn over the row. Always the
            // same box (only its colour changes): swapping widgets here
            // would rebuild the Restore button and drop its focus.
            builder: (context, child) => DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: shape,
                border: Border.all(
                  color: focusNode.hasPrimaryFocus
                      ? g.accent
                      : g.accent.withValues(alpha: 0),
                  width: 2,
                ),
              ),
              child: child,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Insets.sm,
                vertical: Insets.sm,
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final scale = MediaQuery.textScalerOf(context);
                  bool narrow(double below) =>
                      box.maxWidth < scale.scale(below);
                  return Row(
                    children: [
                      IconChip(icon: archiveKindIcon(e.kind), color: g.accent),
                      const SizedBox(width: Insets.md),
                      Expanded(child: _details(context, ago)),
                      const SizedBox(width: Insets.md),
                      _RestoreButton(
                        entry: e,
                        compact: narrow(restoreCompactBelow),
                        onPressed: onRestore,
                      ),
                      if (onDeleteForever case final purge?) ...[
                        const SizedBox(width: Insets.sm),
                        _DeleteForeverButton(
                          entry: e,
                          compact: narrow(purgeCompactBelow),
                          onPressed: purge,
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _details(BuildContext context, String ago) {
    final g = context.glass;
    final e = entry;
    final meta = context.text.labelMedium?.copyWith(
      color: g.textSecondary,
      fontWeight: FontWeight.w600,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Tooltip(
                message: e.hoverText,
                waitDuration: const Duration(milliseconds: 500),
                child: Text(
                  e.title,
                  key: ValueKey('archive-title-${e.key}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: g.textPrimary,
                  ),
                ),
              ),
            ),
            // A habit or task archived before it was deleted: not the same
            // as an archived one, so it says where it goes back.
            if (e.wasArchived) ...[
              const SizedBox(width: Insets.sm),
              // (shrinks with an ellipsis when the row is short of room)
              Flexible(
                child: Tooltip(
                  message: e.kind == ArchiveKind.task
                      ? 'It was archived before it was deleted. Restored, it '
                            'stays archived: it goes back among the archived '
                            'tasks on this page.'
                      : 'It was archived before it was deleted. Restored, it '
                            'stays archived: Show archived habits on the '
                            'Habits page lists it.',
                  child: Pill(
                    key: ValueKey('archive-was-archived-${e.key}'),
                    label: 'archived before it was deleted',
                    icon: Icons.inventory_2_rounded,
                    color: g.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: Insets.xs),
        // Wraps when short of room (large text), so the link to a deleted
        // project or task goes onto a line of its own rather than being cut.
        Wrap(
          spacing: Insets.sm,
          runSpacing: Insets.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // (an Inbox item with no side has none; its detail says so)
            if (showEnvironment && e.environment != null)
              Pill(
                label: e.environment!.label,
                color: AppPalette.environment(e.environment!),
              ),
            Text(
              ago,
              key: ValueKey('archive-ago-${e.key}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: meta,
            ),
            if (e.parentDeleted) _ParentLink(entry: e, onTap: onShowParent),
          ],
        ),
        // A line of its own, so neither it nor when it was deleted is cut
        // short in a small window.
        if (e.detail case final detail?) ...[
          const SizedBox(height: Insets.xs),
          Text(
            detail,
            key: ValueKey('archive-detail-${e.key}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: meta?.copyWith(
              color: g.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    );
  }
}

/// "project deleted too" / "task deleted too": goes to that one's row.
class _ParentLink extends StatelessWidget {
  const _ParentLink({required this.entry, required this.onTap});

  final ArchiveEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final name = entry.parentTitle ?? '';
    final isTask = entry.parentKind == ArchiveKind.task;
    final what = isTask ? 'task' : 'project';
    final color = AppPalette.warningText(isDark: g.isDark);
    final quiet = entry.kind == ArchiveKind.reminder && isTask
        ? ' A restored reminder stays quiet until its task is back.'
        : '';
    return Tooltip(
      message:
          'Its $what, “$name”, is deleted too. '
          '${entry.kind.isDeleted ? 'Restoring' : 'Unarchiving'} this '
          "doesn't bring the $what back: go to it to restore it as well."
          '$quiet',
      child: TextButton.icon(
        key: ValueKey('archive-parent-${entry.key}'),
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: color,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          textStyle: context.text.labelMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        icon: Icon(
          isTask ? Icons.link_off_rounded : Icons.folder_off_rounded,
          size: 15,
        ),
        // (on a line of its own when short of room; two lines at most)
        label: Text(
          '$what deleted too',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

/// A button's keyboard focus shown as an outline in [color] (the accent,
/// as on a focused row: its border, thicker), not the default fill. [side] is its border
/// otherwise (null: the theme's).
///
/// [tint]: the hover and press wash (the button's own colour, as a red one
/// for a destructive button); null keeps the theme's.
ButtonStyle archiveFocusOutline(Color color, {BorderSide? side, Color? tint}) =>
    ButtonStyle(
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(color: color, width: 2)
            : side,
      ),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return tint?.withValues(alpha: 0.14);
        }
        if (states.contains(WidgetState.hovered)) {
          return tint?.withValues(alpha: 0.08);
        }
        // Focus shows as the outline only, never a fill.
        if (states.contains(WidgetState.focused)) {
          return color.withValues(alpha: 0);
        }
        return null;
      }),
    );

/// Restore (Unarchive for an archived task): outlined, with its label
/// unless [compact].
class _RestoreButton extends StatelessWidget {
  const _RestoreButton({
    required this.entry,
    required this.compact,
    required this.onPressed,
  });

  final ArchiveEntry entry;
  final bool compact;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final key = ValueKey('archive-restore-${entry.key}');
    final deleted = entry.kind.isDeleted;
    final verb = deleted ? 'Restore' : 'Unarchive';
    final icon = Icon(
      deleted ? Icons.restore_rounded : Icons.unarchive_rounded,
      size: 18,
    );
    final focus = archiveFocusOutline(context.glass.accent);
    return Tooltip(
      message: deleted
          ? 'Restore “${entry.quote}” (R)'
          : 'Unarchive “${entry.quote}” (R). Archived tasks aren’t deleted: '
                'to delete one, unarchive it first.',
      child: compact
          ? IconButton.outlined(
              key: key,
              onPressed: onPressed,
              icon: icon,
              style: focus,
            )
          : OutlinedButton.icon(
              key: key,
              onPressed: onPressed,
              icon: icon,
              label: Text(verb),
              style: focus,
            ),
    );
  }
}

/// Delete forever: red outline, red bold label (only its icon when
/// [compact]), so it reads as destructive without looking faded.
class _DeleteForeverButton extends StatelessWidget {
  const _DeleteForeverButton({
    required this.entry,
    required this.compact,
    required this.onPressed,
  });

  final ArchiveEntry entry;
  final bool compact;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final danger = AppPalette.dangerText(isDark: context.glass.isDark);
    final key = ValueKey('archive-purge-${entry.key}');
    final side = BorderSide(color: danger.withValues(alpha: 0.7), width: 1.5);
    const icon = Icon(Icons.delete_forever_rounded, size: 18);
    return Tooltip(
      message: 'Delete “${entry.quote}” forever, asking first (Delete)',
      child: compact
          ? IconButton.outlined(
              key: key,
              onPressed: onPressed,
              icon: icon,
              style: archiveFocusOutline(
                context.glass.accent,
                side: side,
                tint: danger,
              ).merge(IconButton.styleFrom(foregroundColor: danger)),
            )
          : OutlinedButton.icon(
              key: key,
              onPressed: onPressed,
              icon: icon,
              label: const Text('Delete forever'),
              style:
                  archiveFocusOutline(
                    context.glass.accent,
                    side: side,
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
