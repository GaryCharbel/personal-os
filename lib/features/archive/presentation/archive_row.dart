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
};

/// One deleted thing: what it is, when it was deleted, and Restore. The row
/// is a tab stop of its own (R restores it); [focusNode] lets the page move
/// the keyboard to it.
class ArchiveRow extends StatelessWidget {
  const ArchiveRow({
    super.key,
    required this.entry,
    required this.focusNode,
    required this.now,
    required this.showEnvironment,
    required this.onRestore,
    required this.onShowParent,
  });

  final ArchiveEntry entry;
  final FocusNode focusNode;
  final DateTime now;

  /// Shows the Work/Personal pill (when the view shows both).
  final bool showEnvironment;
  final VoidCallback onRestore;

  /// Goes to the row of the project or task that's deleted too.
  final VoidCallback onShowParent;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyR) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    onRestore();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final e = entry;
    final ago = 'deleted ${timeAgo(e.deletedAt, now)}';
    final shape = BorderRadius.circular(Radii.md);
    return Focus(
      focusNode: focusNode,
      onKeyEvent: _onKey,
      child: Semantics(
        container: true,
        label: '${e.kind.noun} ${e.title}, $ago',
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
              child: Row(
                children: [
                  IconChip(icon: archiveKindIcon(e.kind), color: g.accent),
                  const SizedBox(width: Insets.md),
                  Expanded(child: _details(context, ago)),
                  const SizedBox(width: Insets.md),
                  Tooltip(
                    message: 'Restore “${e.title}” (R)',
                    child: OutlinedButton.icon(
                      key: ValueKey('archive-restore-${e.key}'),
                      onPressed: onRestore,
                      icon: const Icon(Icons.restore_rounded, size: 18),
                      label: const Text('Restore'),
                    ),
                  ),
                ],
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: e.title,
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
        const SizedBox(height: Insets.xs),
        Row(
          children: [
            if (showEnvironment) ...[
              Pill(
                label: e.environment.label,
                color: AppPalette.environment(e.environment),
              ),
              const SizedBox(width: Insets.sm),
            ],
            Text(
              ago,
              key: ValueKey('archive-ago-${e.key}'),
              style: context.text.labelMedium?.copyWith(
                color: g.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (e.parentDeleted) ...[
              const SizedBox(width: Insets.sm),
              Flexible(
                child: _ParentLink(entry: e, onTap: onShowParent),
              ),
            ],
          ],
        ),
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
    // Amber reads on the dark glass; on the light theme it's darkened so
    // the small text keeps its contrast.
    final color = g.isDark
        ? AppPalette.warning
        : Color.lerp(AppPalette.warning, g.textPrimary, 0.5)!;
    final quiet = entry.kind == ArchiveKind.reminder && isTask
        ? ' A restored reminder stays quiet until its task is back.'
        : '';
    return Tooltip(
      message:
          'Its $what, “$name”, is deleted too. Restoring this '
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
        label: Text(
          '$what deleted too',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}
