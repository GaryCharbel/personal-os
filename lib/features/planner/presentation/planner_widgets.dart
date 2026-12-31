import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';

/// A section title inside a planner sheet: bold, with an optional count
/// and ⓘ tooltip, and something on the right ([trailing]).
class PlannerSectionTitle extends StatelessWidget {
  const PlannerSectionTitle({
    super.key,
    required this.title,
    required this.icon,
    this.count,
    this.info,
    this.trailing,
    this.color,
  });

  final String title;
  final IconData icon;
  final int? count;
  final String? info;
  final Widget? trailing;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Row(
      children: [
        Icon(icon, size: 18, color: color ?? g.accent),
        const SizedBox(width: Insets.sm),
        // The title gets the room up to [trailing], which sits at the end.
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: Insets.sm),
                Text(
                  '$count',
                  style: context.text.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: g.textSecondary,
                  ),
                ),
              ],
              if (info != null) ...[
                const SizedBox(width: Insets.sm),
                Tooltip(
                  message: info!,
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: g.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: Insets.sm), trailing!],
      ],
    );
  }
}

/// A choice that is on or off, reachable with Tab and switched with Enter
/// or Space. Its state shows as an icon and bold text as well as colour,
/// and keyboard focus as an outline.
class OutlinedChoice extends StatefulWidget {
  const OutlinedChoice({
    super.key,
    required this.selected,
    required this.onChanged,
    required this.child,
    this.tooltip,
    this.semanticLabel,
    this.padding = const EdgeInsets.symmetric(
      horizontal: Insets.md,
      vertical: Insets.sm,
    ),
  });

  final bool selected;
  final VoidCallback onChanged;
  final Widget child;
  final String? tooltip;
  final String? semanticLabel;
  final EdgeInsetsGeometry padding;

  @override
  State<OutlinedChoice> createState() => _OutlinedChoiceState();
}

class _OutlinedChoiceState extends State<OutlinedChoice> {
  bool _focused = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final on = widget.selected;
    final border = _focused
        ? g.accent
        : on
        ? g.accent.withValues(alpha: 0.6)
        : g.border;
    final choice = Semantics(
      button: true,
      selected: on,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        mouseCursor: SystemMouseCursors.click,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onChanged(),
          ),
        },
        child: GestureDetector(
          onTap: widget.onChanged,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: context.motion(Motion.fast),
            curve: Motion.curve,
            padding: widget.padding,
            decoration: BoxDecoration(
              color: on
                  ? g.accent.withValues(alpha: 0.18)
                  : _hover
                  ? g.surfaceStrong
                  : g.surface,
              borderRadius: BorderRadius.circular(Radii.md),
              // Focus is an outline, never a fill.
              border: Border.all(color: border, width: _focused ? 2 : 1),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
    return widget.tooltip == null
        ? choice
        : Tooltip(message: widget.tooltip!, child: choice);
  }
}

/// The line under a sheet's fields when something can't be saved.
class PlannerProblem extends StatelessWidget {
  const PlannerProblem({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(
        Icons.error_outline_rounded,
        size: 18,
        color: AppPalette.danger,
      ),
      const SizedBox(width: Insets.sm),
      Expanded(
        child: Text(
          message,
          style: context.text.bodyMedium?.copyWith(
            color: AppPalette.danger,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ],
  );
}

/// Asks before throwing away typed text. True to discard. [kept] says
/// what is saved anyway.
Future<bool> confirmPlannerDiscard(
  BuildContext context, {
  required Key key,
  required String title,
  String? kept,
}) async {
  final discard = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: key,
      title: Text(title),
      content: Text(
        kept == null
            ? 'What you typed hasn’t been saved.'
            : 'What you typed hasn’t been saved. $kept',
      ),
      actions: [
        TextButton(
          key: const Key('planner-discard-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Discard'),
        ),
        // Keeping what was typed is the main choice, and Enter's.
        FilledButton(
          key: const Key('planner-keep-editing'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep editing'),
        ),
      ],
    ),
  );
  return discard ?? false;
}

/// A text field's counter that appears only near the limit: visible
/// characters typed, out of [max] (an emoji counts once).
InputCounterWidgetBuilder nearLimitCounter(int max) =>
    (context, {required currentLength, required isFocused, maxLength}) {
      if (currentLength < max * 0.8) return null;
      final over = currentLength > max;
      return Text(
        '$currentLength / $max',
        style: context.text.labelSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: over ? AppPalette.danger : null,
        ),
      );
    };
