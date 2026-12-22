import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/models/enums.dart';
import '../theme/app_theme.dart';
import 'glass.dart';

/// Page title row. Explanatory copy goes in a hover tooltip, never in a
/// subtitle paragraph under the title.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.info,
    this.leading,
    this.actions = const [],
    this.bottom,
  });

  final String title;

  /// Shown as an ⓘ tooltip next to the title.
  final String? info;
  final Widget? leading;
  final List<Widget> actions;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Insets.xxl,
        Insets.xl,
        Insets.xxl,
        Insets.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 12)],
              // The title (and its info icon) gets all the room up to the
              // actions; it only shortens when it really doesn't fit.
              // (A Flexible title next to a Spacer was capped at half.)
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: context.text.headlineMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (info != null) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: info!,
                        child: Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: context.glass.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              ...actions.expand((a) => [const SizedBox(width: 8), a]),
            ],
          ),
          if (bottom != null) ...[const SizedBox(height: Insets.lg), bottom!],
        ],
      ),
    );
  }
}

/// ALL | WORK | PERSONAL segmented toggle.
class EnvironmentToggle extends StatelessWidget {
  const EnvironmentToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.includeAll = true,
  });

  final EnvironmentFilter value;
  final ValueChanged<EnvironmentFilter> onChanged;
  final bool includeAll;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final options = includeAll
        ? EnvironmentFilter.values
        : const [EnvironmentFilter.work, EnvironmentFilter.personal];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: g.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: g.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in options)
            _Segment(
              label: o.label.toUpperCase(),
              selected: o == value,
              color: switch (o) {
                EnvironmentFilter.all => g.accent,
                EnvironmentFilter.work => AppPalette.blue,
                EnvironmentFilter.personal => AppPalette.violet,
              },
              onTap: () => onChanged(o),
            ),
        ],
      ),
    );
  }
}

/// One option of a [SegmentToggle].
class SegmentOption<T> {
  const SegmentOption(this.value, this.label, {this.icon, this.tooltip});
  final T value;
  final String label;
  final IconData? icon;
  final String? tooltip;
}

/// A small segmented switch (same look as [EnvironmentToggle]), e.g. a view
/// switcher.
class SegmentToggle<T> extends StatelessWidget {
  const SegmentToggle({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final List<SegmentOption<T>> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: g.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: g.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in options)
            Tooltip(
              message: o.tooltip ?? o.label,
              child: Semantics(
                button: true,
                selected: o.value == value,
                label: o.label,
                // One clear label, not "Board" plus the upper-case text.
                excludeSemantics: true,
                onTap: () => onChanged(o.value),
                child: _Segment(
                  label: o.label.toUpperCase(),
                  icon: o.icon,
                  selected: o.value == value,
                  color: g.accent,
                  onTap: () => onChanged(o.value),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
    this.icon,
  });
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: context.motion(Motion.medium),
          curve: Motion.curve,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.2) : Colors.transparent,
            borderRadius: BorderRadius.circular(Radii.sm),
            border: Border.all(
              color: selected
                  ? color.withValues(alpha: 0.5)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 15,
                  color: selected ? g.textPrimary : g.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: context.text.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: selected ? g.textPrimary : g.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// KPI tile: label left, icon chip right, bold figure below.
class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.color,
    this.footnote,
    this.onTap,
    this.shrinkFigure = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color? color;
  final String? footnote;
  final VoidCallback? onTap;

  /// Keeps the figure on one line with figures of equal width: too long
  /// for the tile, it shrinks (to no less than 75%) and then ends in an
  /// ellipsis (see [ShrinkingFigure]). Off, a long figure wraps.
  final bool shrinkFigure;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final c = color ?? g.accent;
    return Semantics(
      label: '$label: $value',
      button: onTap != null,
      child: MouseRegion(
        cursor: onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          onTap: onTap,
          child: GlassSurface(
            padding: const EdgeInsets.all(Insets.lg),
            tint: c.withValues(alpha: 0.12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: context.text.labelLarge?.copyWith(
                          color: g.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconChip(icon: icon, color: c),
                  ],
                ),
                const SizedBox(height: 10),
                if (shrinkFigure)
                  ShrinkingFigure(
                    value,
                    style: context.text.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: g.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  )
                else
                  Text(
                    value,
                    style: context.text.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: g.textPrimary,
                    ),
                  ),
                if (footnote != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    footnote!,
                    style: context.text.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A figure on one line. Too long for its space (a large amount), it
/// shrinks, but never below [minScale] of its size: past that it stays
/// there and ends in an ellipsis, so it is never unreadably small. (A
/// render object rather than a LayoutBuilder, so it also works inside
/// IntrinsicHeight rows.)
class ShrinkingFigure extends SingleChildRenderObjectWidget {
  ShrinkingFigure(String value, {super.key, TextStyle? style})
    : super(
        child: Text(
          value,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      );

  /// The smallest the figure gets before it is cut instead.
  static const minScale = 0.75;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderShrinkingFigure();
}

class _RenderShrinkingFigure extends RenderProxyBox {
  double _scale = 1;

  static double _scaleFor(double room, double natural) => natural <= room
      ? 1
      : (room / natural).clamp(ShrinkingFigure.minScale, 1).toDouble();

  /// The figure's layout in [constraints]: the scale it is drawn at, and
  /// the constraints its text is laid out in (wider than [constraints] by
  /// that scale; narrower than the text only when it has to be cut).
  /// [measure] gives the text's size in some constraints (a real or a
  /// dry layout), so both layouts follow the same rule.
  static ({double scale, BoxConstraints child}) _plan(
    BoxConstraints constraints,
    Size Function(BoxConstraints) measure,
  ) {
    final free = constraints.loosen().copyWith(maxWidth: double.infinity);
    final room = constraints.maxWidth;
    if (!room.isFinite) return (scale: 1, child: free);
    final natural = measure(free).width;
    final scale = _scaleFor(room, natural);
    if (natural * scale <= room) return (scale: scale, child: free);
    // At the smallest size and still too long: cut it, with an ellipsis.
    return (
      scale: scale,
      child: constraints.loosen().copyWith(maxWidth: room / scale),
    );
  }

  @override
  void performLayout() {
    final child = this.child!;
    final plan = _plan(constraints, (c) {
      child.layout(c, parentUsesSize: true);
      return child.size;
    });
    _scale = plan.scale;
    child.layout(plan.child, parentUsesSize: true);
    size = constraints.constrain(child.size * _scale);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child!;
    final plan = _plan(constraints, child.getDryLayout);
    return constraints.constrain(child.getDryLayout(plan.child) * plan.scale);
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final d = child!.getDistanceToActualBaseline(baseline);
    return d == null ? null : d * _scale;
  }

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final child = this.child!;
    final plan = _plan(constraints, child.getDryLayout);
    final d = child.getDryBaseline(plan.child, baseline);
    return d == null ? null : d * plan.scale;
  }

  /// The narrowest it goes without cutting the figure: shrunk as far as
  /// it shrinks. (Narrower still, it ends in an ellipsis.)
  @override
  double computeMinIntrinsicWidth(double height) =>
      child!.getMaxIntrinsicWidth(double.infinity) * ShrinkingFigure.minScale;

  /// Its full size: the figure at 100%.
  @override
  double computeMaxIntrinsicWidth(double height) =>
      child!.getMaxIntrinsicWidth(double.infinity);

  @override
  double computeMinIntrinsicHeight(double width) => _height(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _height(width);

  double _height(double width) {
    final child = this.child!;
    final natural = child.getMaxIntrinsicWidth(double.infinity);
    final h = child.getMaxIntrinsicHeight(double.infinity);
    return width.isFinite ? h * _scaleFor(width, natural) : h;
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      false;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_scale == 1) return super.paint(context, offset);
    context.pushTransform(
      needsCompositing,
      offset,
      Matrix4.diagonal3Values(_scale, _scale, 1),
      (context, offset) => context.paintChild(child!, offset),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.scaleByDouble(_scale, _scale, 1, 1);
  }
}

class IconChip extends StatelessWidget {
  const IconChip({
    super.key,
    required this.icon,
    required this.color,
    this.size = 32,
  });
  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(size * 0.3),
    ),
    child: Icon(icon, size: size * 0.55, color: color),
  );
}

/// Section card with a title row and content.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.info,
    this.padding = const EdgeInsets.all(Insets.lg),
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final String? info;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return GlassSurface(
      shadowStrength: 0.5,
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(title, style: context.text.titleMedium),
              if (info != null) ...[
                const SizedBox(width: 6),
                Tooltip(
                  message: info!,
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 15,
                    color: g.textSecondary,
                  ),
                ),
              ],
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: Insets.md),
          // Ink (ListTile hover, InkWell) must paint above the card fill.
          Material(type: MaterialType.transparency, child: child),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Center(
      child:
          Padding(
                padding: EdgeInsets.all(compact ? Insets.lg : Insets.xxl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconChip(
                      icon: icon,
                      color: g.accent,
                      size: compact ? 36 : 52,
                    ),
                    SizedBox(height: compact ? 10 : 16),
                    Text(
                      title,
                      style: compact
                          ? context.text.titleSmall
                          : context.text.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    if (message != null) ...[
                      const SizedBox(height: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: Text(
                          message!,
                          style: context.text.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                    if (action != null) ...[
                      const SizedBox(height: 16),
                      action!,
                    ],
                  ],
                ),
              )
              .animate(target: context.reduceMotion ? 1 : null)
              .fadeIn(duration: context.motion(Motion.medium))
              .slideY(begin: 0.04, end: 0),
    );
  }
}

/// Actionable error block: what happened + what to do + retry.
class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    required this.error,
    this.onRetry,
    this.what = 'Something went wrong loading this view.',
  });

  final Object error;
  final VoidCallback? onRetry;
  final String what;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.error_outline_rounded,
      title: what,
      message:
          '$error\n\nYour data is stored locally and is safe. Try again; if it '
          'keeps failing, restore the latest backup from Settings → Data.',
      action: onRetry == null
          ? null
          : OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Try again'),
            ),
    );
  }
}

class LoadingState extends StatelessWidget {
  const LoadingState({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: 26,
      height: 26,
      child: CircularProgressIndicator(
        strokeWidth: 2.4,
        color: context.glass.accent,
      ),
    ),
  );
}

/// Small priority flag/dot.
class PriorityDot extends StatelessWidget {
  const PriorityDot({super.key, required this.priority, this.size = 10});
  final Priority priority;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (priority == Priority.none) return SizedBox(width: size, height: size);
    return Tooltip(
      message: priority.label,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: AppPalette.priority(priority),
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppPalette.priority(priority).withValues(alpha: 0.5),
              blurRadius: 6,
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact pill label.
class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.label,
    this.color,
    this.icon,
    this.onTap,
  });
  final String label;
  final Color? color;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final c = color ?? g.textSecondary;
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: c),
            const SizedBox(width: 4),
          ],
          // Shrinks with an ellipsis in narrow places (board cards).
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall?.copyWith(
                color: g.isDark ? Color.lerp(c, Colors.white, 0.35) : c,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return pill;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: pill),
    );
  }
}

/// Round animated checkbox with a pop + checkmark draw.
class AnimatedCheck extends StatelessWidget {
  const AnimatedCheck({
    super.key,
    required this.checked,
    required this.onChanged,
    this.color,
    this.size = 22,
    this.semanticLabel,
    this.focusable = false,
  });

  final bool checked;
  final ValueChanged<bool> onChanged;
  final Color? color;
  final double size;
  final String? semanticLabel;

  /// A tab stop of its own, toggled with Space or Enter (a ring shows the
  /// focus). For places where the tick has no other keyboard path.
  final bool focusable;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final c = color ?? g.accent;
    void toggle() {
      HapticFeedback.selectionClick();
      onChanged(!checked);
    }

    final check = _check(context, c, toggle);
    if (!focusable) return check;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            toggle();
            return null;
          },
        ),
      },
      child: Builder(
        builder: (context) => DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              if (Focus.of(context).hasPrimaryFocus)
                BoxShadow(color: g.textPrimary, spreadRadius: 3),
            ],
          ),
          child: check,
        ),
      ),
    );
  }

  Widget _check(BuildContext context, Color c, VoidCallback toggle) {
    return Semantics(
      checked: checked,
      label: semanticLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: toggle,
          child: AnimatedContainer(
            duration: context.motion(Motion.medium),
            curve: Curves.easeOutBack,
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: checked ? c : Colors.transparent,
              border: Border.all(
                color: checked ? c : c.withValues(alpha: 0.7),
                width: 1.8,
              ),
              // Always one shadow, faded rather than removed: the bouncy
              // curve overshoots, and shrinking a shadow to nothing past
              // its end gives a negative blur (an error when unticking).
              boxShadow: [
                BoxShadow(
                  color: checked
                      ? c.withValues(alpha: 0.45)
                      : c.withValues(alpha: 0),
                  blurRadius: 10,
                ),
              ],
            ),
            child: AnimatedSwitcher(
              duration: context.motion(Motion.fast),
              transitionBuilder: (child, a) =>
                  ScaleTransition(scale: a, child: child),
              child: checked
                  ? Icon(
                      Icons.check_rounded,
                      key: const ValueKey(true),
                      size: size * 0.7,
                      color: Colors.white,
                    )
                  : SizedBox(
                      key: const ValueKey(false),
                      width: size,
                      height: size,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Success / error toasts with actionable copy.
abstract final class Toast {
  static const _actionDuration = Duration(seconds: 6);

  static void success(
    BuildContext context,
    String message, {
    SnackBarAction? action,
  }) => _show(
    context,
    message,
    Icons.check_circle_rounded,
    AppPalette.success,
    action,
  );

  static void error(BuildContext context, String message) => _show(
    context,
    message,
    Icons.error_rounded,
    AppPalette.danger,
    null,
    duration: const Duration(seconds: 6),
  );

  static void info(BuildContext context, String message) =>
      _show(context, message, Icons.info_rounded, context.glass.accent, null);

  /// For code that outlives the widget that started it (an action that
  /// closes its own panel): capture `ScaffoldMessenger.of(context)` first,
  /// then report through it after any await.
  /// [undo]: the action undoes what was just done, so the toast stays
  /// long enough to notice it and reach the button.
  static void successOn(
    ScaffoldMessengerState messenger,
    String message, {
    SnackBarAction? action,
    bool undo = false,
  }) {
    if (!messenger.mounted) return;
    _present(
      messenger,
      message,
      Icons.check_circle_rounded,
      AppPalette.success,
      action,
      Duration(seconds: undo ? 6 : 3),
    );
  }

  static void errorOn(ScaffoldMessengerState messenger, String message) {
    if (!messenger.mounted) return;
    _present(
      messenger,
      message,
      Icons.error_rounded,
      AppPalette.danger,
      null,
      const Duration(seconds: 6),
    );
  }

  static void _show(
    BuildContext context,
    String message,
    IconData icon,
    Color color,
    SnackBarAction? action, {
    Duration duration = const Duration(seconds: 3),
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    _present(messenger, message, icon, color, action, duration);
  }

  static void _present(
    ScaffoldMessengerState messenger,
    String message,
    IconData icon,
    Color color,
    SnackBarAction? action,
    Duration duration,
  ) {
    // A toast with an action (Undo) stays long enough to reach the button.
    final shownFor = action != null && duration < _actionDuration
        ? _actionDuration
        : duration;
    // Flutter 3.50 keeps every SnackBar with an action up until it's
    // dismissed. Toasts leave after their duration, except for screen-reader
    // and switch users, who keep the action until they get to it.
    final persist =
        action != null &&
        (MediaQuery.maybeAccessibleNavigationOf(messenger.context) ?? false);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: shownFor,
          persist: persist,
          action: action,
          content: Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      );
  }
}

/// Confirmation dialog for destructive actions. Returns true when confirmed.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  bool destructive = true,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Text(message),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: AppPalette.danger)
              : null,
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Glass icon button with tooltip (all icon-only buttons need a label).
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.size = 36,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? g.accent.withValues(alpha: 0.18) : g.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: BorderSide(
            color: selected ? g.accent.withValues(alpha: 0.45) : g.border,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.md),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: size * 0.5,
              color: selected ? g.textPrimary : g.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
