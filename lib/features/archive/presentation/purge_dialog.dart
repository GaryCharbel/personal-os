import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../domain/models/enums.dart';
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
  final result = await showAppDialog<bool>(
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
          message: entry.hoverText,
          waitDuration: const Duration(milliseconds: 500),
          child: Text(
            'Delete “${entry.heading}” forever?',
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
              const _NoUndo(),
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

/// Asks before the Archive (only [env]'s items when given: the
/// Work/Personal view) is emptied, giving the totals per kind, what goes
/// with them and what stays, and that there's no Undo. Deleting needs
/// "I understand" ticked first, so it's never one click or one key away.
/// True when confirmed. Cancel has the keyboard first; Esc cancels.
Future<bool> confirmEmpty(
  BuildContext context,
  EmptyImpact impact,
  LifeEnvironment? env,
) async {
  final result = await showAppDialog<bool>(
    context: context,
    builder: (context) => EmptyArchiveDialog(impact: impact, env: env),
  );
  return result ?? false;
}

/// The question [confirmEmpty] asks.
class EmptyArchiveDialog extends StatefulWidget {
  const EmptyArchiveDialog({super.key, required this.impact, this.env});

  final EmptyImpact impact;
  final LifeEnvironment? env;

  @override
  State<EmptyArchiveDialog> createState() => _EmptyArchiveDialogState();
}

class _EmptyArchiveDialogState extends State<EmptyArchiveDialog> {
  bool _understood = false;

  /// The list's scroll: its bar is always shown when it doesn't all fit
  /// (large text), so it's clear there's more, the tick box included.
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final danger = AppPalette.dangerText(isDark: g.isDark);
    final impact = widget.impact;
    final goes = emptyGoes(impact);
    final kept = emptyKept(impact, widget.env);
    final total = impact.total;
    final strong = context.text.titleSmall?.copyWith(
      fontWeight: FontWeight.w800,
      color: g.textPrimary,
    );
    final confirm = FilledButton.icon(
      key: const Key('archive-empty-confirm'),
      style: archiveFocusOutline(g.textPrimary).merge(
        FilledButton.styleFrom(
          backgroundColor: AppPalette.dangerFill,
          foregroundColor: AppPalette.onDanger,
          textStyle: context.text.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      onPressed: _understood ? () => Navigator.of(context).pop(true) : null,
      icon: const Icon(Icons.delete_forever_rounded, size: 18),
      label: Text('Delete $total forever'),
    );
    return AlertDialog(
      key: const Key('archive-empty-dialog'),
      icon: Icon(Icons.delete_sweep_rounded, color: danger, size: 32),
      title: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: PurgeDialog.maxWidth),
        child: Text(
          emptyTitle(impact, widget.env),
          key: const Key('archive-empty-title'),
          textAlign: TextAlign.center,
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: PurgeDialog.maxWidth,
          minWidth: 340,
        ),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            key: const Key('archive-empty-scroll'),
            controller: _scroll,
            // Room for the bar, clear of the text.
            padding: const EdgeInsets.only(right: Insets.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Goes',
                  key: const Key('archive-empty-items'),
                  style: strong,
                ),
                for (final line in emptyItems(impact, widget.env))
                  _Line(text: line, color: danger),
                if (goes.isNotEmpty) ...[
                  const SizedBox(height: Insets.md),
                  Text(
                    'Goes with them',
                    key: const Key('archive-empty-goes'),
                    style: strong,
                  ),
                  for (final line in goes) _Line(text: line, color: danger),
                ],
                if (kept.isNotEmpty) ...[
                  const SizedBox(height: Insets.md),
                  Text(
                    'Stays',
                    key: const Key('archive-empty-kept'),
                    style: strong,
                  ),
                  for (final line in kept)
                    _Line(text: line, color: g.textSecondary),
                ],
                const SizedBox(height: Insets.lg),
                const _NoUndo(),
                const SizedBox(height: Insets.sm),
                _Understood(
                  total: total,
                  value: _understood,
                  onChanged: (v) => setState(() => _understood = v),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('archive-empty-cancel'),
          autofocus: true,
          style: archiveFocusOutline(g.accent),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        _understood
            ? confirm
            : Tooltip(message: 'Tick “I understand” first', child: confirm),
      ],
    );
  }
}

/// "I understand": a tick box with its label, both clickable, reached
/// with Tab and ticked with Space. Its focus is an outline round both.
class _Understood extends StatefulWidget {
  const _Understood({
    required this.total,
    required this.value,
    required this.onChanged,
  });

  final int total;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  State<_Understood> createState() => _UnderstoodState();
}

class _UnderstoodState extends State<_Understood> {
  final _focus = FocusNode(debugLabel: 'archive-empty-understood');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final total = widget.total;
    final label =
        'I understand ${total == 1 ? 'this item' : 'these $total items'} '
        'can’t be brought back';
    final shape = BorderRadius.circular(Radii.sm);
    return ListenableBuilder(
      listenable: _focus,
      builder: (context, child) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: shape,
          border: Border.all(
            color: _focus.hasFocus ? g.accent : g.accent.withValues(alpha: 0),
            width: 2,
          ),
        ),
        child: child,
      ),
      child: InkWell(
        onTap: () => widget.onChanged(!widget.value),
        canRequestFocus: false,
        borderRadius: shape,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Insets.xs),
          child: Row(
            children: [
              Checkbox(
                key: const Key('archive-empty-understood'),
                focusNode: _focus,
                // Read out with the box; the text beside it isn't read twice.
                semanticLabel: label,
                value: widget.value,
                // Focus shows as the outline only, never a filled halo.
                overlayColor: WidgetStateProperty.resolveWith(
                  (s) =>
                      s.contains(WidgetState.focused) &&
                          !s.contains(WidgetState.hovered)
                      ? g.accent.withValues(alpha: 0)
                      : null,
                ),
                onChanged: (v) => widget.onChanged(v ?? false),
              ),
              const SizedBox(width: Insets.xs),
              Expanded(
                child: ExcludeSemantics(
                  child: Text(
                    label,
                    style: context.text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: g.textPrimary,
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

/// "This can't be undone", in a red-edged box.
class _NoUndo extends StatelessWidget {
  const _NoUndo();

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final danger = AppPalette.dangerText(isDark: g.isDark);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppPalette.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: AppPalette.danger.withValues(alpha: 0.45)),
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
