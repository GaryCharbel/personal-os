import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/purge_impact.dart';
import '../application/archive.dart';
import 'archive_row.dart';

/// Asks before [e] is deleted forever, saying what goes with it and what
/// stays ([impact]) and that there's no Undo. True when confirmed. Cancel
/// has the keyboard first, so Enter never deletes by accident; Esc cancels.
Future<bool> confirmPurge(
  BuildContext context,
  ArchiveEntry e,
  PurgeImpact impact,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => PurgeDialog(entry: e, impact: impact),
  );
  return result ?? false;
}

/// The question [confirmPurge] asks.
class PurgeDialog extends StatelessWidget {
  const PurgeDialog({super.key, required this.entry, required this.impact});

  final ArchiveEntry entry;
  final PurgeImpact impact;

  /// The widest the question and its lists get.
  static const maxWidth = 460.0;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final danger = AppPalette.dangerText(isDark: g.isDark);
    final goes = purgeGoes(impact);
    final kept = purgeKept(impact);
    final strong = context.text.titleSmall?.copyWith(
      fontWeight: FontWeight.w800,
      color: g.textPrimary,
    );
    return AlertDialog(
      key: const Key('archive-purge-dialog'),
      icon: Icon(Icons.delete_forever_rounded, color: danger, size: 32),
      // A long title wraps (three lines at most) inside the dialog's
      // width instead of widening it; the whole title is in the tooltip.
      title: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxWidth),
        child: Tooltip(
          message: entry.title,
          waitDuration: const Duration(milliseconds: 500),
          child: Text(
            'Delete “${entry.title}” forever?',
            key: const Key('archive-purge-title'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxWidth, minWidth: 340),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                goes.isEmpty
                    ? 'Only this ${entry.kind.noun} goes.'
                    : 'Goes with this ${entry.kind.noun}',
                key: const Key('archive-purge-goes'),
                style: strong,
              ),
              for (final line in goes) _Line(text: line, color: danger),
              if (kept.isNotEmpty) ...[
                const SizedBox(height: Insets.md),
                Text(
                  'Stays',
                  key: const Key('archive-purge-kept'),
                  style: strong,
                ),
                for (final line in kept)
                  _Line(text: line, color: g.textSecondary),
              ],
              const SizedBox(height: Insets.lg),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AppPalette.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(Radii.sm),
                  border: Border.all(
                    color: AppPalette.danger.withValues(alpha: 0.45),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(Insets.md),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: danger),
                      const SizedBox(width: Insets.sm),
                      Expanded(
                        child: Text(
                          'This can’t be undone: there’s no Undo.',
                          style: context.text.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: g.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('archive-purge-cancel'),
          autofocus: true,
          style: archiveFocusOutline(g.accent),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const Key('archive-purge-confirm'),
          style: archiveFocusOutline(g.textPrimary).merge(
            FilledButton.styleFrom(
              backgroundColor: AppPalette.dangerFill,
              foregroundColor: AppPalette.onDanger,
              textStyle: context.text.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          onPressed: () => Navigator.of(context).pop(true),
          icon: const Icon(Icons.delete_forever_rounded, size: 18),
          label: const Text('Delete forever'),
        ),
      ],
    );
  }
}

/// One thing that goes or stays, as a bullet.
class _Line extends StatelessWidget {
  const _Line({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = context.text.bodyMedium?.copyWith(
      color: context.glass.textPrimary,
      fontWeight: FontWeight.w600,
    );
    // The bullet sits in a box one line of text high, so it stays centred
    // on the first line at any text size.
    final line = MediaQuery.textScalerOf(
      context,
    ).scale((style?.fontSize ?? 14) * (style?.height ?? 1.4));
    return Padding(
      padding: const EdgeInsets.only(top: Insets.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: line,
            child: Center(child: Icon(Icons.circle, size: 7, color: color)),
          ),
          const SizedBox(width: Insets.sm),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}
