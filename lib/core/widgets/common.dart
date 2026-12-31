import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/models/enums.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';
import 'focus_ring.dart';
import 'glass.dart';

export 'focus_ring.dart';

/// A dialog's title with, when [info] is given, an ⓘ tooltip after it
/// (never a line of explanation under it).
class InfoTitle extends StatelessWidget {
  const InfoTitle(this.title, {super.key, this.info});

  final String title;
  final String? info;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
      if (info != null) ...[
        const SizedBox(width: Insets.sm),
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
  );
}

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
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // The title (and its info icon) gets all the room up to
                    // the actions; it only shortens when it really doesn't
                    // fit. (A Flexible title next to a Spacer was capped at
                    // half.) The actions wrap onto more lines rather than
                    // squeeze the title below its width (or a quarter of
                    // the row): this only happens with very large text.
                    final titleRoom =
                        math.min(
                          _titleWidth(context),
                          constraints.maxWidth / 4,
                        ) +
                        (info != null ? 8.0 + 18 : 0); // the info icon
                    final actionsRoom = math.max(
                      0.0,
                      constraints.maxWidth - titleRoom - 8,
                    );
                    return Row(
                      children: [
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
                        if (actions.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: actionsRoom),
                            child: Wrap(
                              alignment: WrapAlignment.end,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: actions,
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
          if (bottom != null) ...[const SizedBox(height: Insets.lg), bottom!],
        ],
      ),
    );
  }

  /// The title's width on one line at the current text size.
  double _titleWidth(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: title, style: context.text.headlineMedium),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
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
    return _SegmentGroup<EnvironmentFilter>(
      value: value,
      onChanged: onChanged,
      wrap: false,
      segments: [
        for (final o in options)
          _SegmentSpec(
            value: o,
            label: o.label,
            color: switch (o) {
              EnvironmentFilter.all => g.accent,
              EnvironmentFilter.work => AppPalette.blue,
              EnvironmentFilter.personal => AppPalette.violet,
            },
          ),
      ],
    );
  }
}

/// One option of a [SegmentToggle].
class SegmentOption<T> {
  const SegmentOption(
    this.value,
    this.label, {
    this.icon,
    this.tooltip,
    this.enabled = true,
  });
  final T value;
  final String label;
  final IconData? icon;
  final String? tooltip;

  /// Off, the segment is dimmed, can't be picked, and the keys skip it.
  final bool enabled;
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
    return _SegmentGroup<T>(
      value: value,
      onChanged: onChanged,
      // One line when it fits; with very large text it wraps rather than
      // overflow.
      wrap: true,
      segments: [
        for (final o in options)
          _SegmentSpec(
            value: o.value,
            label: o.label,
            icon: o.icon,
            tooltip: o.tooltip ?? o.label,
            color: context.glass.accent,
            enabled: o.enabled,
          ),
      ],
    );
  }
}

/// One segment as a [_SegmentGroup] draws it.
class _SegmentSpec<T> {
  const _SegmentSpec({
    required this.value,
    required this.label,
    required this.color,
    this.icon,
    this.tooltip,
    this.enabled = true,
  });

  final T value;

  /// As a screen reader says it; shown in capitals.
  final String label;
  final Color color;
  final IconData? icon;
  final String? tooltip;
  final bool enabled;
}

/// The segments of a toggle, run as one keyboard control, like a group of
/// radio buttons: one Tab stop (the picked segment, or the first that can
/// be picked when none is), Left and Right move to the next segment and
/// pick it (going round at the ends; a held arrow picks once per press),
/// Space and Enter pick the one with the keyboard. Switched-off segments
/// are skipped. Any other key (Home and End too, which pages use, and any
/// key held with Ctrl, Alt, Shift or the Windows key) goes on to the page,
/// so its shortcuts keep working. A click picks without taking the
/// keyboard, so the focus outline only ever shows for the keyboard. When
/// the choice changes while the toggle has the keyboard (a click, or a page
/// shortcut), the keyboard moves to the new choice, so the outline and the
/// arrows go on from there.
class _SegmentGroup<T> extends StatefulWidget {
  const _SegmentGroup({
    required this.value,
    required this.segments,
    required this.onChanged,
    required this.wrap,
  });

  final T value;
  final List<_SegmentSpec<T>> segments;
  final ValueChanged<T> onChanged;

  /// Whether the segments wrap onto more lines when they don't fit.
  final bool wrap;

  @override
  State<_SegmentGroup<T>> createState() => _SegmentGroupState<T>();
}

class _SegmentGroupState<T> extends State<_SegmentGroup<T>> {
  final _nodes = <FocusNode>[];

  @override
  void initState() {
    super.initState();
    _fitNodes();
  }

  @override
  void didUpdateWidget(covariant _SegmentGroup<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _fitNodes();
    if (widget.value != oldWidget.value) _followChoice(widget.value);
  }

  @override
  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  /// One focus node per segment.
  void _fitNodes() {
    while (_nodes.length < widget.segments.length) {
      _nodes.add(FocusNode(debugLabel: 'segment ${_nodes.length}'));
    }
    while (_nodes.length > widget.segments.length) {
      _nodes.removeLast().dispose();
    }
  }

  /// While a segment has the keyboard, hands it to the one showing [value]
  /// (when that one can be picked). Never takes the keyboard otherwise.
  void _followChoice(T value) {
    if (_focused == null) return;
    final i = widget.segments.indexWhere((o) => o.value == value);
    if (i < 0 || !widget.segments[i].enabled) return;
    if (!_nodes[i].hasPrimaryFocus) _nodes[i].requestFocus();
  }

  /// A click: picks, and moves the keyboard along only if the toggle
  /// already had it.
  void _tapped(int i) {
    _followChoice(widget.segments[i].value);
    _pick(i);
  }

  /// The segment with the keyboard, if one has it.
  int? get _focused {
    final i = _nodes.indexWhere((n) => n.hasPrimaryFocus);
    return i < 0 ? null : i;
  }

  /// The segment Tab lands on: the one with the keyboard, else the picked
  /// one, else the first that can be picked (none when all are off).
  int? get _tabStop {
    final focused = _focused;
    if (focused != null) return focused;
    final s = widget.segments;
    final picked = s.indexWhere((o) => o.value == widget.value);
    if (picked >= 0 && s[picked].enabled) return picked;
    final first = s.indexWhere((o) => o.enabled);
    return first < 0 ? null : first;
  }

  /// The next segment that can be picked from [from], [step] at a time,
  /// going round at the ends.
  int? _next(int from, int step) {
    final n = widget.segments.length;
    for (var k = 1; k <= n; k++) {
      final i = (from + step * k) % n;
      if (widget.segments[i].enabled) return i;
    }
    return null;
  }

  void _pick(int i) {
    final o = widget.segments[i];
    if (!o.enabled || o.value == widget.value) return;
    widget.onChanged(o.value);
  }

  void _moveTo(int i) {
    _nodes[i].requestFocus();
    _pick(i);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isShiftPressed ||
        keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final at = _focused;
    if (at == null) return KeyEventResult.ignored;
    final forward = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    final int? to;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowLeft:
        // A held arrow picks once; its repeats are kept from the page.
        if (event is KeyRepeatEvent) return KeyEventResult.handled;
        final step = event.logicalKey == LogicalKeyboardKey.arrowRight
            ? forward
            : -forward;
        to = _next(at, step);
      case LogicalKeyboardKey.space ||
          LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter:
        // A held key picks once.
        if (event is KeyDownEvent) _pick(at);
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
    if (to != null) _moveTo(to);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final stop = _tabStop;
    final segments = [
      for (final (i, o) in widget.segments.indexed)
        _segment(context, i, o, isStop: i == stop),
    ];
    return Semantics(
      container: true,
      explicitChildNodes: true,
      role: SemanticsRole.radioGroup,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _onKey,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: g.surface,
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(color: g.border),
          ),
          child: widget.wrap
              ? Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: segments,
                )
              : Row(mainAxisSize: MainAxisSize.min, children: segments),
        ),
      ),
    );
  }

  Widget _segment(
    BuildContext context,
    int i,
    _SegmentSpec<T> o, {
    required bool isStop,
  }) {
    final selected = o.value == widget.value;
    Widget segment = _Segment(
      label: o.label.toUpperCase(),
      icon: o.icon,
      selected: selected,
      enabled: o.enabled,
      color: o.color,
      onTap: o.enabled ? () => _tapped(i) : null,
    );
    if (o.tooltip != null) {
      segment = Tooltip(message: o.tooltip, child: segment);
    }
    return Focus(
      focusNode: _nodes[i],
      canRequestFocus: o.enabled,
      // Only one segment is a Tab stop; the arrows reach the others.
      skipTraversal: !isStop,
      onFocusChange: (_) => setState(() {}),
      // (Said below, on the segment's own node.)
      includeSemantics: false,
      child: Semantics(
        container: true,
        focusable: o.enabled,
        focused: _nodes[i].hasFocus,
        inMutuallyExclusiveGroup: true,
        checked: selected,
        enabled: o.enabled,
        label: o.label,
        // One clear label, not "Board" plus the upper-case text.
        excludeSemantics: true,
        onTap: o.enabled ? () => _tapped(i) : null,
        // The shared focus outline, drawn outside the segment's edge.
        child: FocusRing(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: segment,
        ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.color,
    required this.onTap,
    this.icon,
  });
  final String label;
  final bool selected;
  final bool enabled;
  final Color color;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        onTap: onTap,
        child: Opacity(
          // Switched off: dimmed.
          opacity: enabled ? 1 : 0.4,
          child: AnimatedContainer(
            duration: context.motion(Motion.medium),
            curve: Motion.curve,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: selected
                  ? color.withValues(alpha: 0.2)
                  : Colors.transparent,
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
    this.valueColor,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color? color;

  /// The figure's colour (a readable danger text colour for a figure
  /// below zero, say); the primary text colour when null.
  final Color? valueColor;
  final String? footnote;
  final VoidCallback? onTap;

  /// Keeps the figure on one line with figures of equal width: too long
  /// for the tile, it shrinks (to no less than 75%) and then ends in an
  /// ellipsis (see [ShrinkingFigure]). Off, a long figure wraps.
  final bool shrinkFigure;

  /// The tile's padding on every side.
  static const _padding = Insets.lg;

  static TextStyle? _labelStyle(BuildContext context) =>
      context.text.labelLarge?.copyWith(fontWeight: FontWeight.w600);

  /// The narrowest tile that shows each of [labels] whole on its line
  /// beside the icon chip, at the current text size (a narrower one cuts
  /// its label short with "…").
  static double minWidthFor(BuildContext context, Iterable<String> labels) {
    var widest = 0.0;
    for (final l in labels) {
      final painter = TextPainter(
        text: TextSpan(text: l, style: _labelStyle(context)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    return widest.ceilToDouble() + 2 * _padding + IconChip.defaultSize;
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final c = color ?? g.accent;
    final figureStyle = context.text.headlineSmall?.copyWith(
      fontWeight: FontWeight.w800,
      color: valueColor ?? g.textPrimary,
      // Figures of one width: a narrow "1" otherwise closes up on the word
      // after it ("1of 6").
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Semantics(
      label: '$label: $value',
      button: onTap != null,
      child: MouseRegion(
        cursor: onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          onTap: onTap,
          child: GlassSurface(
            padding: const EdgeInsets.all(_padding),
            tint: c.withValues(alpha: 0.12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: _labelStyle(
                          context,
                        )?.copyWith(color: g.textSecondary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconChip(icon: icon, color: c),
                  ],
                ),
                const SizedBox(height: 10),
                if (shrinkFigure)
                  ShrinkingFigure(value, style: figureStyle)
                else
                  Text(value, style: figureStyle),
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
    this.size = defaultSize,
  });

  static const defaultSize = 32.0;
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
    this.fill = false,
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final String? info;
  final EdgeInsetsGeometry padding;

  /// Whether [child] takes all the height the card is given (a card made
  /// as tall as the one next to it). Otherwise the card is as tall as its
  /// child.
  final bool fill;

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
          if (fill)
            Expanded(
              child: Material(type: MaterialType.transparency, child: child),
            )
          else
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
    final content =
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
                    _MaxWidth(
                      maxWidth: 360,
                      child: Text(
                        message!,
                        style: context.text.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                  if (action != null) ...[const SizedBox(height: 16), action!],
                ],
              ),
            )
            .animate(target: context.reduceMotion ? 1 : null)
            .fadeIn(duration: context.motion(Motion.medium))
            .slideY(begin: 0.04, end: 0);
    // In a short space (very large text, a small window) it scrolls instead
    // of overflowing; where its height is unbounded it is as tall as its
    // content. No LayoutBuilder: a scroll view passes a request for its
    // height ahead of layout through to its content, so an IntrinsicHeight
    // around it (cards made as tall as each other) still works. (Not the
    // page's primary scroll view: it mustn't take the page's controller.)
    return Center(child: SingleChildScrollView(primary: false, child: content));
  }
}

/// Like `ConstrainedBox(maxWidth: ...)`, except that its height is also
/// measured at that width when asked ahead of layout. (A ConstrainedBox
/// measures its text at the full width offered, where it takes fewer lines,
/// so an IntrinsicHeight around an empty state came out too short.)
class _MaxWidth extends SingleChildRenderObjectWidget {
  const _MaxWidth({required this.maxWidth, super.child});

  final double maxWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMaxWidth(maxWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderMaxWidth renderObject) =>
      renderObject.maxWidth = maxWidth;
}

class _RenderMaxWidth extends RenderConstrainedBox {
  _RenderMaxWidth(double maxWidth)
    : super(additionalConstraints: BoxConstraints(maxWidth: maxWidth));

  set maxWidth(double value) =>
      additionalConstraints = BoxConstraints(maxWidth: value);

  double get _max => additionalConstraints.maxWidth;

  @override
  double computeMinIntrinsicHeight(double width) =>
      super.computeMinIntrinsicHeight(math.min(width, _max));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      super.computeMaxIntrinsicHeight(math.min(width, _max));
}

/// Actionable error block: what happened + what to do + retry.
class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    required this.error,
    this.onRetry,
    this.what = 'Something went wrong loading this view.',
    this.backupAdvice = true,
  });

  final Object error;
  final VoidCallback? onRetry;
  final String what;

  /// Whether to add that the data is safe and to restore the latest backup
  /// if it keeps failing. False when [error] already says what can be done
  /// and a backup would not help.
  final bool backupAdvice;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.error_outline_rounded,
      title: what,
      message: !backupAdvice
          ? '$error'
          : '$error\n\nYour data is stored locally and is safe. Try again; '
                'if it keeps failing, restore the latest backup from '
                'Settings → Data.',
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

/// A key combination drawn as key caps, e.g. 'Ctrl + K' as two caps.
class KeyCaps extends StatelessWidget {
  const KeyCaps({super.key, required this.keys});

  /// The keys, joined by ' + '.
  final String keys;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Semantics(
      label: keys,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final k in keys.split(' + '))
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              margin: const EdgeInsets.only(left: 4),
              decoration: BoxDecoration(
                color: g.surfaceStrong,
                borderRadius: BorderRadius.circular(Radii.sm),
                border: Border.all(color: g.border),
              ),
              child: Text(
                k,
                style: context.text.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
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
    this.textColor,
    this.icon,
    this.onTap,
    this.semanticLabel,
    this.onCard = true,
  });
  final String label;
  final Color? color;

  /// Whether the pill sits on a card (the usual place) or straight on the
  /// page, which the label's colour is worked out against (see
  /// [labelColor]).
  final bool onCard;

  /// The label's and icon's colour instead of [color]: for an icon that
  /// must read too (the label alone is darkened to read on its own, see
  /// [labelColor]). Defaults to [color].
  final Color? textColor;
  final IconData? icon;
  final VoidCallback? onTap;

  /// For a pill with [onTap]: what a screen reader calls the button.
  final String? semanticLabel;

  /// The label colour for [fg] on a pill tinted [tint]. Dark theme: [fg]
  /// lightened toward white. Light theme: [fg] darkened within its own hue
  /// and saturation (a red label stays a bold red, never a greyed brown;
  /// a grey stays grey), only as far as it takes to read at 4.5:1 on the
  /// tint over a card ([onCard], the default) or straight over the page
  /// (`onCard: false`) at the current glass setting, under every page glow
  /// at full strength (darker than anywhere it sits). A card tinted
  /// [cardAccent] (see [GlassCard.accent]) counts that tint as strong as
  /// the card paints it anywhere. Worked out once per colour, card tint and
  /// setting, then remembered.
  static Color labelColor(
    Color fg, {
    required Color tint,
    required GlassTokens g,
    bool onCard = true,
    Color? cardAccent,
  }) {
    if (g.isDark) return Color.lerp(fg, Colors.white, 0.35)!;
    var behind = g.background;
    for (final glow in AmbientBackground.glows(g)) {
      behind = Color.alphaBlend(glow.color, behind);
    }
    // (a card's tint only counts on a card)
    final accent = onCard ? cardAccent : null;
    if (onCard) behind = Color.alphaBlend(g.surface, behind);
    if (accent != null) {
      behind = Color.alphaBlend(
        accent.withValues(alpha: GlassCard.accentStrength),
        behind,
      );
    }
    behind = Color.alphaBlend(tint.withValues(alpha: 0.14), behind);
    // (a few dozen colours at most, but the glass slider makes a new card
    // colour at every step while it is dragged)
    if (_labels.length > 256) _labels.clear();
    return _labels.putIfAbsent((
      fg,
      behind,
      accent,
    ), () => darkenedToRead(fg, behind));
  }

  /// Labels by colour, what is behind them and the card's tint (the tint is
  /// already in what is behind; keyed on too so two tints never share).
  static final _labels = <(Color, Color, Color?), Color>{};

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final c = color ?? g.textSecondary;
    final fg = textColor ?? c;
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
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          // Shrinks with an ellipsis in narrow places (board cards).
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall?.copyWith(
                color: labelColor(
                  fg,
                  tint: c,
                  g: g,
                  onCard: onCard,
                  cardAccent: onCard ? GlassCard.accentOf(context) : null,
                ),
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return pill;
    // A pill that does something is a button: a tab stop, pressed with
    // Space or Enter, with a ring while it has the keyboard.
    return Semantics(
      button: true,
      // (what pressing it does, when the label alone doesn't say)
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onTap!();
              return null;
            },
          ),
        },
        // The shared focus outline (drawn over, outside its edge: a shadow
        // would show through the pill's see-through fill).
        child: FocusRing(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          child: GestureDetector(onTap: onTap, child: pill),
        ),
      ),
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
      // The shared focus outline (drawn over, outside its edge: a shadow
      // would fill an unticked circle).
      child: FocusRing(shape: const CircleBorder(), child: check),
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

  /// Per messenger: whether the toast it showed last has an action.
  static final _hasAction = Expando<bool>('toast has an action');

  /// Per messenger: the toast in front, while it's up.
  static final _front =
      Expando<ScaffoldFeatureController<SnackBar, SnackBarClosedReason>>(
        'toast in front',
      );

  /// Per messenger: the one message waiting for the toast in front to
  /// close ([successQueued]). Kept here, not in Flutter's list, so a toast
  /// the user causes meanwhile still shows at once, ahead of it.
  static final _waiting = Expando<({String message, Duration duration})>(
    'toast waiting',
  );

  /// How long a message waits after an action button (Undo) was pressed,
  /// so the action's own result, reported after its write, comes first.
  static const _afterAction = Duration(milliseconds: 800);

  /// Takes down the toast on screen unless it has an action (Undo, Open):
  /// for a box that opens over it. A toast with an action stays, so what it
  /// offers isn't lost.
  static void hidePlain(ScaffoldMessengerState? messenger) {
    if (messenger == null || !messenger.mounted) return;
    if (_hasAction[messenger] == true) return;
    messenger.hideCurrentSnackBar();
  }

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
    bool long = false,
  }) {
    if (!messenger.mounted) return;
    _present(
      messenger,
      message,
      Icons.check_circle_rounded,
      AppPalette.success,
      action,
      // [long]: a message of several sentences needs as long as an error.
      Duration(seconds: undo || long ? 6 : 3),
    );
  }

  /// A success message nobody asked for just now (set off by a timer):
  /// shown like [successOn], except that a toast with an action (Undo)
  /// is never taken down for it. Then it waits until the toasts in front,
  /// including any the user causes meanwhile, have closed. One message
  /// waits at a time: a newer one takes its place.
  static void successQueued(
    ScaffoldMessengerState messenger,
    String message, {
    bool long = false,
  }) {
    if (!messenger.mounted) return;
    final duration = Duration(seconds: long ? 6 : 3);
    if (_hasAction[messenger] == true && _front[messenger] != null) {
      _waiting[messenger] = (message: message, duration: duration);
      return;
    }
    _present(
      messenger,
      message,
      Icons.check_circle_rounded,
      AppPalette.success,
      null,
      duration,
    );
  }

  /// Shows the waiting message, unless a toast is in front again (its
  /// closing calls this once more).
  static void _showWaiting(ScaffoldMessengerState messenger) {
    final next = _waiting[messenger];
    if (next == null || _front[messenger] != null || !messenger.mounted) {
      return;
    }
    _waiting[messenger] = null;
    _present(
      messenger,
      next.message,
      Icons.check_circle_rounded,
      AppPalette.success,
      null,
      next.duration,
    );
  }

  /// [info] for code that outlives the widget that started it (see
  /// [successOn]). The messenger sits above the app's theme, so the colour
  /// is the palette's blue, not the theme accent.
  static void infoOn(ScaffoldMessengerState messenger, String message) {
    if (!messenger.mounted) return;
    _present(
      messenger,
      message,
      Icons.info_rounded,
      AppPalette.blue,
      null,
      const Duration(seconds: 4),
    );
  }

  /// [action]: a way to deal with it (e.g. Open where the thing went).
  static void errorOn(
    ScaffoldMessengerState messenger,
    String message, {
    SnackBarAction? action,
  }) {
    if (!messenger.mounted) return;
    _present(
      messenger,
      message,
      Icons.error_rounded,
      AppPalette.danger,
      action,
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
    _hasAction[messenger] = action != null;
    final persist =
        action != null &&
        (MediaQuery.maybeAccessibleNavigationOf(messenger.context) ?? false);
    messenger.hideCurrentSnackBar();
    final controller = messenger.showSnackBar(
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
    _front[messenger] = controller;
    controller.closed.then((reason) {
      // Replaced by a newer toast: that one's closing takes over.
      if (!identical(_front[messenger], controller)) return;
      _front[messenger] = null;
      if (_waiting[messenger] == null) return;
      if (reason == SnackBarClosedReason.action) {
        Timer(_afterAction, () => _showWaiting(messenger));
      } else {
        _showWaiting(messenger);
      }
    });
  }
}

/// Asks before closing a box with unsaved typing. Keep editing is the
/// primary choice (Enter picks it); true only when they chose Discard.
Future<bool> confirmDiscard(
  BuildContext context, {
  String title = 'Discard what you typed?',
  String message = 'It hasn’t been saved.',
}) async {
  final discard = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('discard-prompt'),
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          key: const Key('discard-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Discard'),
        ),
        FilledButton(
          key: const Key('discard-keep'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep editing'),
        ),
      ],
    ),
  );
  return discard ?? false;
}

/// Confirmation dialog for destructive actions. Returns true when confirmed.
/// With [focusCancel], Cancel has the focus when it opens instead of the
/// confirm button, for actions that can't be undone.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  bool destructive = true,
  bool focusCancel = false,
}) async {
  final result = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Text(message),
      ),
      actions: [
        TextButton(
          autofocus: focusCancel,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: AppPalette.danger)
              : null,
          autofocus: !focusCancel,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Glass icon button with tooltip (all icon-only buttons need a label).
/// Without [onPressed] it's off: faded and skipped by Tab, with its
/// tooltip still shown on hover.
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
          child: FocusRing(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(
                icon,
                size: size * 0.5,
                // Off (no [onPressed]): faded, so it doesn't read as one to
                // press; the tooltip says why.
                color: onPressed == null
                    ? g.textSecondary.withValues(alpha: 0.4)
                    : selected
                    ? g.textPrimary
                    : g.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
