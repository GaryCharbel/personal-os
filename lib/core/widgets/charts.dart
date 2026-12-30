import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// One bar of a [BarChart].
class ChartBar {
  const ChartBar({
    required this.value,
    required this.tooltip,
    this.label,
    this.emphasis = false,
  });

  final int value;

  /// Shown above the bar on hover or keyboard focus, and read by screen
  /// readers ("Tue 17 Mar: 3 completed").
  final String tooltip;

  /// Text under the bar; null leaves it unlabelled (long ranges label only
  /// some bars so the labels never crowd).
  final String? label;

  /// Drawn at full strength with a bold label (today, for instance); the
  /// others are a touch softer.
  final bool emphasis;
}

/// The top of a chart's scale for a tallest value of [top]: a round number
/// with room above the tallest bar (for its figure), so the guide line never
/// runs along a bar's top. 0 when there is nothing to show.
int niceAxisMax(int top) {
  if (top <= 0) return 0;
  final target = top + math.max(1, (top * 0.15).ceil());
  const steps = [10, 15, 20, 25, 30, 40, 50, 60, 80];
  for (var magnitude = 1; ; magnitude *= 10) {
    for (final s in steps) {
      // Steps are tenths of the magnitude; below 10 only whole ones count.
      if ((s * magnitude) % 10 != 0) continue;
      final v = s * magnitude ~/ 10;
      if (v >= target) return v;
    }
  }
}

/// [color] as chart ink: as is on the dark theme, deeper on the light one so
/// bars and labels keep their contrast on pale glass.
Color chartInk(BuildContext context, Color color) =>
    context.glass.isDark ? color : Color.lerp(color, Colors.black, 0.3)!;

/// A column chart drawn from plain widgets: one bar per entry on a rounded
/// scale with guide lines, figures above the bars when there's room for them,
/// and the bar's description shown above it on hover.
///
/// The chart is one tab stop: Left and Right move between bars, Home and End
/// jump to the first and last, and the bar under the cursor is outlined and
/// described as on hover.
class BarChart extends StatefulWidget {
  const BarChart({
    super.key,
    required this.bars,
    this.color,
    this.height = 220,
    this.semanticLabel,
  });

  final List<ChartBar> bars;
  final Color? color;
  final double height;

  /// What the whole chart shows, for screen readers.
  final String? semanticLabel;

  @override
  State<BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<BarChart> {
  final _focus = FocusNode(debugLabel: 'BarChart');
  bool _focused = false;
  int? _hovered;

  /// The bar the keyboard is on (the last, today, until moved).
  int _cursor = -1;

  int get _last => widget.bars.length - 1;

  @override
  void didUpdateWidget(BarChart old) {
    super.didUpdateWidget(old);
    // Another period: back to the last bar.
    if (old.bars.length != widget.bars.length) {
      _cursor = _last;
      _hovered = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (widget.bars.isEmpty) return KeyEventResult.ignored;
    final at = _cursor.clamp(0, _last);
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => math.max(0, at - 1),
      LogicalKeyboardKey.arrowRight => math.min(_last, at + 1),
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => _last,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    setState(() {
      _cursor = next;
      _hovered = null;
    });
    // Screen readers hear the day the cursor moved to.
    SemanticsService.sendAnnouncement(
      View.of(context),
      widget.bars[next].tooltip,
      Directionality.of(context),
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final bars = widget.bars;
    final ink = chartInk(context, widget.color ?? g.accent);
    final scaler = MediaQuery.textScalerOf(context);
    final valueStyle = context.text.labelMedium?.copyWith(
      fontWeight: FontWeight.w800,
      color: g.textPrimary,
      height: 1.2,
    );
    final axisStyle = context.text.labelSmall?.copyWith(
      color: g.textSecondary,
      fontWeight: FontWeight.w600,
      height: 1.2,
    );
    // Room for the figures and the date labels grows with the text size.
    final valueHeight = scaler.scale(valueStyle?.fontSize ?? 12) * 1.2 + 6;
    final labelsHeight = scaler.scale(axisStyle?.fontSize ?? 11) * 1.2 + 6;
    final top = bars.fold<int>(0, (m, b) => math.max(m, b.value));
    final axisMax = niceAxisMax(top);
    final gutter = math.max(
      28.0,
      scaler.scale(axisStyle?.fontSize ?? 11) * 0.62 * '$axisMax'.length + 10,
    );
    final active =
        _hovered ??
        (_focused && bars.isNotEmpty ? _cursor.clamp(0, _last) : null);

    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      onFocusChange: (f) => setState(() {
        _focused = f;
        if (f && (_cursor < 0 || _cursor > _last)) _cursor = _last;
      }),
      child: Semantics(
        container: true,
        label: widget.semanticLabel,
        child: SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth - gutter;
              final slot = bars.isEmpty ? 0.0 : width / bars.length;
              final showValues = slot >= scaler.scale(20);
              final plot = math.max(
                24.0,
                widget.height - labelsHeight - valueHeight,
              );
              final gap = (slot * 0.28).clamp(1.0, 14.0);
              final barWidth = math.max(1.0, math.min(slot - gap, 56.0));
              double barHeight(int v) => axisMax == 0 ? 0 : plot * v / axisMax;
              // Where a value sits, from the top of the plot area.
              double y(int v) => valueHeight + plot - barHeight(v);
              return Column(
                children: [
                  SizedBox(
                    height: plot + valueHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Guides at the top of the scale and half-way.
                        for (final v in [
                          if (axisMax > 0) axisMax,
                          if (axisMax >= 2 && axisMax.isEven) axisMax ~/ 2,
                        ])
                          _Guide(
                            top: y(v),
                            gutter: gutter,
                            label: '$v',
                            style: axisStyle,
                            color: g.border,
                          ),
                        // The base line.
                        Positioned(
                          left: gutter,
                          right: 0,
                          bottom: 0,
                          height: 1,
                          child: ColoredBox(color: g.textSecondary),
                        ),
                        Positioned.fill(
                          left: gutter,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final (i, b) in bars.indexed)
                                Expanded(
                                  child: _Bar(
                                    bar: b,
                                    color: ink,
                                    width: barWidth,
                                    height: barHeight(b.value),
                                    showValue: showValues,
                                    valueStyle: valueStyle,
                                    focused: _focused && active == i,
                                    onHover: (inside) => setState(() {
                                      if (inside) {
                                        _hovered = i;
                                        // With the chart focused, the keyboard
                                        // carries on from the hovered bar.
                                        if (_focused) _cursor = i;
                                      } else if (_hovered == i) {
                                        _hovered = null;
                                      }
                                    }),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (active != null)
                          Positioned.fill(
                            left: gutter,
                            child: IgnorePointer(
                              child: CustomSingleChildLayout(
                                delegate: _TipLayout(
                                  anchorX: slot * (active + 0.5),
                                  // Above the bar's figure, if it has one.
                                  above:
                                      y(bars[active].value) -
                                      (showValues && bars[active].value > 0
                                          ? valueHeight
                                          : 0),
                                ),
                                child: _Tip(text: bars[active].tooltip),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: labelsHeight,
                    child: Padding(
                      padding: EdgeInsets.only(left: gutter, top: 4),
                      child: Row(
                        children: [
                          for (final (i, b) in bars.indexed)
                            Expanded(
                              child: b.label == null
                                  ? const SizedBox.shrink()
                                  // A label may be wider than a thin bar's
                                  // slot: it spills over its neighbours'
                                  // (unlabelled) slots, centred, except at
                                  // the ends of a dense chart, where it
                                  // stays inside the chart.
                                  : OverflowBox(
                                      minWidth: 0,
                                      maxWidth: 160,
                                      maxHeight: labelsHeight,
                                      alignment: slot >= 64
                                          ? Alignment.topCenter
                                          : i == 0
                                          ? Alignment.topLeft
                                          : i == _last
                                          ? Alignment.topRight
                                          : Alignment.topCenter,
                                      child: Text(
                                        b.label!,
                                        maxLines: 1,
                                        softWrap: false,
                                        textAlign: TextAlign.center,
                                        style: axisStyle?.copyWith(
                                          color: b.emphasis
                                              ? g.textPrimary
                                              : g.textSecondary,
                                          fontWeight: b.emphasis
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                        ),
                                      ),
                                    ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A horizontal guide line with its figure in the gutter.
class _Guide extends StatelessWidget {
  const _Guide({
    required this.top,
    required this.gutter,
    required this.label,
    required this.style,
    required this.color,
  });

  final double top;
  final double gutter;
  final String label;
  final TextStyle? style;
  final Color color;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    top: top,
    height: 1,
    child: OverflowBox(
      maxHeight: 40,
      alignment: Alignment.center,
      child: Row(
        children: [
          SizedBox(
            width: gutter - 6,
            child: Text(
              label,
              style: style,
              maxLines: 1,
              softWrap: false,
              textAlign: TextAlign.right,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: Container(height: 1, color: color)),
        ],
      ),
    ),
  );
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.bar,
    required this.color,
    required this.width,
    required this.height,
    required this.showValue,
    required this.valueStyle,
    required this.focused,
    required this.onHover,
  });

  final ChartBar bar;
  final Color color;
  final double width;
  final double height;
  final bool showValue;
  final TextStyle? valueStyle;
  final bool focused;
  final ValueChanged<bool> onHover;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final strength = bar.emphasis ? 1.0 : 0.9;
    final barHeight = bar.value == 0 ? 3.0 : math.max(height, 4.0);
    // The whole column answers the hover, not only the (maybe tiny) bar.
    return MouseRegion(
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: Semantics(
        label: bar.tooltip,
        excludeSemantics: true,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.bottomCenter,
          children: [
            // Fills the column so all of it takes the hover.
            const Positioned.fill(child: ColoredBox(color: Colors.transparent)),
            AnimatedContainer(
              duration: context.motion(Motion.medium),
              curve: Motion.curve,
              width: width,
              // Zero still shows a stub on the base line.
              height: barHeight,
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(Radii.sm / 2),
                ),
                color: bar.value == 0
                    ? g.textSecondary.withValues(alpha: 0.45)
                    : null,
                gradient: bar.value == 0
                    ? null
                    : LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          color.withValues(alpha: strength),
                          color.withValues(alpha: strength * 0.82),
                        ],
                      ),
              ),
            ),
            if (showValue && bar.value > 0)
              Positioned(
                left: -20,
                right: -20,
                bottom: barHeight + 4,
                child: Text(
                  '${bar.value}',
                  maxLines: 1,
                  softWrap: false,
                  textAlign: TextAlign.center,
                  style: valueStyle,
                ),
              ),
            // The keyboard cursor: an outline around the whole column.
            if (focused)
              Positioned.fill(
                key: const Key('bar-chart-cursor'),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(Radii.sm / 2),
                      border: Border.all(color: g.textPrimary, width: 2),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Places the description above its bar, kept inside the chart's width.
class _TipLayout extends SingleChildLayoutDelegate {
  const _TipLayout({required this.anchorX, required this.above});

  final double anchorX;

  /// The top of what the tip must not cover (the bar, or its figure).
  final double above;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.min(380, constraints.maxWidth));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = (anchorX - child.width / 2)
        .clamp(0.0, math.max(0.0, size.width - child.width))
        .toDouble();
    // Above the bar; on a full-height bar it may rise into the card's
    // header, never past it.
    final y = math.max(above - child.height - 6, -child.height);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_TipLayout old) =>
      old.anchorX != anchorX || old.above != above;
}

class _Tip extends StatelessWidget {
  const _Tip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Container(
      key: const Key('bar-chart-tip'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: g.solid,
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: g.textSecondary.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(
            color: g.shadow,
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Text(
        text,
        style: context.text.bodySmall?.copyWith(
          color: g.textPrimary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// One row of a [MeterList].
class MeterRow {
  const MeterRow({
    required this.label,
    required this.value,
    required this.fraction,
    required this.tooltip,
    this.id,
    this.detail,
    this.note,
    this.color,
    this.tag,
  });

  /// What the row stands for (a habit's or project's id): the keyboard
  /// cursor stays on it when the rows are re-ranked.
  final String? id;

  /// What the row is about (a habit's or a project's name).
  final String label;

  /// The figure, bold at the end of the first line ("86%", "12 of 20").
  final String value;

  /// How full the bar is, 0 to 1.
  final double fraction;

  /// Shown on hover, and read by screen readers and on keyboard moves.
  final String tooltip;

  /// A short line beside the bar ("26 of 30 days").
  final String? detail;

  /// A quiet line under the bar, for what the figure is measured on
  /// ("Last full week, 9–15 Mar") or a count beside it ("+2 done in 7
  /// days"), so the name keeps its room.
  final String? note;

  /// The bar's colour; the list's when null.
  final Color? color;

  /// A small label after the name ("Archived"); it shrinks with an
  /// ellipsis before the figure does.
  final String? tag;
}

/// A ranked list of rows, each a name and figure over a horizontal bar.
///
/// Like [BarChart], it is one tab stop: Up and Down move between rows, Home
/// and End jump to the first and last, the row under the cursor is
/// outlined, and each move is announced. The figures are written out, so
/// nothing depends on colour.
class MeterList extends StatefulWidget {
  const MeterList({
    super.key,
    required this.rows,
    this.color,
    this.semanticLabel,
  });

  final List<MeterRow> rows;
  final Color? color;

  /// What the whole list shows, for screen readers.
  final String? semanticLabel;

  @override
  State<MeterList> createState() => _MeterListState();
}

class _MeterListState extends State<MeterList> {
  final _focus = FocusNode(debugLabel: 'MeterList');
  bool _focused = false;
  int _cursor = 0;

  int get _last => widget.rows.length - 1;

  @override
  void didUpdateWidget(MeterList old) {
    super.didUpdateWidget(old);
    // The cursor stays on its row when the rows are re-ranked; when that
    // row is gone, it goes back to the first.
    final id = _cursor >= 0 && _cursor < old.rows.length
        ? old.rows[_cursor].id
        : null;
    if (id != null) {
      final at = widget.rows.indexWhere((r) => r.id == id);
      _cursor = at < 0 ? 0 : at;
    } else if (_cursor > _last) {
      _cursor = math.max(0, _last);
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (widget.rows.isEmpty) return KeyEventResult.ignored;
    final at = _cursor.clamp(0, _last);
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => math.max(0, at - 1),
      LogicalKeyboardKey.arrowDown => math.min(_last, at + 1),
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => _last,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    setState(() => _cursor = next);
    _announce(next);
    return KeyEventResult.handled;
  }

  void _announce(int i) => SemanticsService.sendAnnouncement(
    View.of(context),
    widget.rows[i].tooltip,
    Directionality.of(context),
  );

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      onFocusChange: (f) {
        setState(() {
          _focused = f;
          if (f) _cursor = _cursor.clamp(0, math.max(0, _last));
        });
        if (f && rows.isNotEmpty) _announce(_cursor);
      },
      child: Semantics(
        container: true,
        label: widget.semanticLabel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, r) in rows.indexed)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : Insets.xs),
                child: _Meter(
                  row: r,
                  color: chartInk(
                    context,
                    r.color ?? widget.color ?? context.glass.accent,
                  ),
                  focused: _focused && _cursor == i,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter({required this.row, required this.color, required this.focused});

  final MeterRow row;
  final Color color;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final fraction = row.fraction.clamp(0.0, 1.0);
    return Tooltip(
      message: row.tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        label: row.tooltip,
        excludeSemantics: true,
        child: DecoratedBox(
          key: focused ? const Key('meter-list-cursor') : null,
          // The keyboard cursor: an outline drawn over the row.
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.sm),
            border: focused ? Border.all(color: g.textPrimary, width: 2) : null,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Insets.sm,
              vertical: 6,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              row.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: g.textPrimary,
                              ),
                            ),
                          ),
                          if (row.tag != null) ...[
                            const SizedBox(width: Insets.sm),
                            Flexible(
                              child: Text(
                                row.tag!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.labelSmall?.copyWith(
                                  color: g.textSecondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: Insets.sm),
                    Text(
                      row.value,
                      maxLines: 1,
                      style: context.text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: g.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Radii.sm),
                        child: SizedBox(
                          height: 8,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(
                                color: g.textSecondary.withValues(alpha: 0.18),
                              ),
                              FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: fraction,
                                child: ColoredBox(color: color),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (row.detail != null) ...[
                      const SizedBox(width: Insets.md),
                      Flexible(
                        flex: 2,
                        child: Text(
                          row.detail!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: context.text.labelMedium?.copyWith(
                            color: g.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (row.note != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    row.note!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelSmall?.copyWith(
                      color: g.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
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
