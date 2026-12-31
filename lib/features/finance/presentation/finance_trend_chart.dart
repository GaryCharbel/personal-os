import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/charts.dart';
import '../application/finance_summary.dart';

/// One currency's months on one side: an income bar and an expense bar
/// per month, and the net as a line with a dot on each month. Drawn from
/// plain widgets and one small painter, like the app's [BarChart] (the
/// same scale steps and chart ink), with figures in whole units of the
/// currency on the scale.
///
/// Nothing depends on colour: income bars are solid, expense bars are
/// outlined, the net is a line, and the legend names all three. It is one
/// tab stop: Left and Right move between months, Home and End go to the
/// first and last; the month under the keyboard or the pointer is
/// outlined, its figures are written out under the chart and announced.
/// A screen reader hears [semanticLabel], every month and figure.
class FinanceTrendChart extends StatefulWidget {
  const FinanceTrendChart({
    super.key,
    required this.months,
    required this.currency,
    required this.semanticLabel,
    this.height = 190,
  });

  final List<MonthFigures> months;
  final String currency;

  /// The chart's text alternative (see [trendDescription]).
  final String semanticLabel;

  /// The bars' area and the month labels under them.
  final double height;

  @override
  State<FinanceTrendChart> createState() => _FinanceTrendChartState();
}

class _FinanceTrendChartState extends State<FinanceTrendChart> {
  final _focus = FocusNode(debugLabel: 'FinanceTrendChart');
  bool _focused = false;
  int? _hovered;

  /// The month the keyboard is on (the last, this month, until moved).
  int _cursor = -1;

  int get _last => widget.months.length - 1;

  @override
  void didUpdateWidget(FinanceTrendChart old) {
    super.didUpdateWidget(old);
    // Another period: back to this month.
    if (old.months.length != widget.months.length) {
      _cursor = _last;
      _hovered = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  String _readout(MonthFigures f) {
    final code = widget.currency;
    return '${DateFormat('MMMM yyyy').format(f.month)}: '
        'income ${formatAmount(f.income, code)}, '
        'expenses ${formatAmount(f.expenses, code)}, '
        'net ${formatAmount(f.net, code)}';
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (widget.months.isEmpty) return KeyEventResult.ignored;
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
    SemanticsService.sendAnnouncement(
      View.of(context),
      _readout(widget.months[next]),
      Directionality.of(context),
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final months = widget.months;
    final code = widget.currency;
    final scaler = MediaQuery.textScalerOf(context);
    final incomeInk = chartInk(context, AppPalette.success);
    final expenseInk = chartInk(context, AppPalette.danger);
    final netInk = g.textPrimary;
    final axisStyle = context.text.labelSmall?.copyWith(
      color: g.textSecondary,
      fontWeight: FontWeight.w600,
      height: 1.2,
    );
    final labelsHeight = scaler.scale(axisStyle?.fontSize ?? 11) * 1.2 + 8;

    // The scale runs from zero (or the lowest net, below zero) to a round
    // figure above the tallest bar.
    var high = 0, low = 0;
    for (final f in months) {
      high = math.max(high, math.max(f.income, math.max(f.expenses, f.net)));
      low = math.min(low, f.net);
    }
    final top = niceAxisMax(high);
    final bottom = low < 0 ? -niceAxisMax(-low) : 0;
    final span = top - bottom == 0 ? 1 : top - bottom;
    final topLabel = compactAmount(top, code);
    final bottomLabel = compactAmount(bottom, code);
    final gutter = math.max(
      32.0,
      scaler.scale(axisStyle?.fontSize ?? 11) *
              0.62 *
              math.max(topLabel.length, bottomLabel.length) +
          10,
    );
    final active =
        _hovered ??
        (_focused && months.isNotEmpty ? _cursor.clamp(0, _last) : null);
    final shown = months.isEmpty ? null : months[active ?? _last];

    return Semantics(
      container: true,
      label: widget.semanticLabel,
      focusable: true,
      focused: _focused,
      excludeSemantics: true,
      child: Focus(
        focusNode: _focus,
        includeSemantics: false,
        onKeyEvent: _onKey,
        onFocusChange: (f) => setState(() {
          _focused = f;
          if (f && (_cursor < 0 || _cursor > _last)) _cursor = _last;
        }),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Insets.lg,
              runSpacing: Insets.xs,
              children: [
                _LegendItem(
                  swatch: _BarSwatch(color: incomeInk, solid: true),
                  label: 'Income',
                ),
                _LegendItem(
                  swatch: _BarSwatch(color: expenseInk, solid: false),
                  label: 'Expenses',
                ),
                _LegendItem(
                  swatch: _LineSwatch(color: netInk),
                  label: 'Net',
                ),
              ],
            ),
            const SizedBox(height: Insets.md),
            SizedBox(
              height: widget.height,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final plot = math.max(40.0, widget.height - labelsHeight);
                  final width = constraints.maxWidth - gutter;
                  final slot = months.isEmpty ? 0.0 : width / months.length;
                  final barWidth = (slot * 0.3).clamp(2.0, 22.0);
                  double y(int v) => plot * (top - v) / span;
                  final zero = y(0);
                  Widget bar(int v, Color ink, {required bool solid}) {
                    final h = v <= 0 ? 3.0 : math.max(3.0, zero - y(v));
                    return Container(
                      width: barWidth,
                      height: h,
                      decoration: BoxDecoration(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(Radii.sm / 2),
                        ),
                        color: v <= 0
                            ? g.textSecondary.withValues(alpha: 0.45)
                            : solid
                            ? ink
                            : ink.withValues(alpha: 0.22),
                        border: v > 0 && !solid
                            ? Border.all(color: ink, width: 2)
                            : null,
                      ),
                    );
                  }

                  return Column(
                    children: [
                      SizedBox(
                        height: plot,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (final (v, label) in [
                              (top, topLabel),
                              if (bottom < 0) (bottom, bottomLabel),
                            ])
                              _Guide(
                                top: y(v),
                                gutter: gutter,
                                label: label,
                                style: axisStyle,
                                color: g.border,
                              ),
                            // The zero line, firmer than the guides.
                            _Guide(
                              top: zero,
                              gutter: gutter,
                              label: '0',
                              style: axisStyle,
                              color: g.textSecondary,
                            ),
                            Positioned(
                              left: gutter,
                              right: 0,
                              top: 0,
                              height: zero,
                              child: Row(
                                children: [
                                  for (final (i, f) in months.indexed)
                                    Expanded(
                                      child: MouseRegion(
                                        onEnter: (_) => setState(() {
                                          _hovered = i;
                                          if (_focused) _cursor = i;
                                        }),
                                        onExit: (_) => setState(() {
                                          if (_hovered == i) _hovered = null;
                                        }),
                                        child: Container(
                                          color: Colors.transparent,
                                          alignment: Alignment.bottomCenter,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: [
                                              bar(
                                                f.income,
                                                incomeInk,
                                                solid: true,
                                              ),
                                              SizedBox(
                                                width: math.min(3, slot * 0.05),
                                              ),
                                              bar(
                                                f.expenses,
                                                expenseInk,
                                                solid: false,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Positioned.fill(
                              left: gutter,
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: _NetLine(
                                    points: [
                                      for (final (i, f) in months.indexed)
                                        Offset(slot * (i + 0.5), y(f.net)),
                                    ],
                                    color: netInk,
                                    halo: g.solid,
                                  ),
                                ),
                              ),
                            ),
                            // The keyboard cursor: an outline around the
                            // month.
                            if (_focused && active != null)
                              Positioned(
                                key: const Key('summary-trend-cursor'),
                                left: gutter + slot * active,
                                width: slot,
                                top: 0,
                                bottom: 0,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    position: DecorationPosition.foreground,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(
                                        Radii.sm / 2,
                                      ),
                                      border: Border.all(
                                        color: g.textPrimary,
                                        width: 2,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: labelsHeight,
                        child: Padding(
                          padding: EdgeInsets.only(left: gutter, top: 6),
                          child: Row(
                            children: [
                              for (final (i, f) in months.indexed)
                                Expanded(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      DateFormat('MMM').format(f.month),
                                      maxLines: 1,
                                      style: axisStyle?.copyWith(
                                        color: i == (active ?? _last)
                                            ? g.textPrimary
                                            : g.textSecondary,
                                        fontWeight: i == (active ?? _last)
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
            if (shown != null) ...[
              const SizedBox(height: Insets.sm),
              Text(
                _readout(shown),
                key: const Key('summary-trend-readout'),
                // The only place the exact figures are on screen: never
                // cut, it wraps as far as it needs.
                style: context.text.labelLarge?.copyWith(
                  color: g.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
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

/// The net through the months: a line with a dot on each month, ringed
/// in the card's colour so it stays clear over the bars.
class _NetLine extends CustomPainter {
  const _NetLine({
    required this.points,
    required this.color,
    required this.halo,
  });

  final List<Offset> points;
  final Color color;
  final Color halo;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final line = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path, line);
    final ring = Paint()..color = halo;
    final dot = Paint()..color = color;
    for (final p in points) {
      canvas.drawCircle(p, 5, ring);
      canvas.drawCircle(p, 3.5, dot);
    }
  }

  @override
  bool shouldRepaint(_NetLine old) =>
      old.color != color || old.halo != halo || !_same(old.points, points);

  static bool _same(List<Offset> a, List<Offset> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.swatch, required this.label});

  final Widget swatch;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      swatch,
      const SizedBox(width: 6),
      Text(
        label,
        style: context.text.labelMedium?.copyWith(
          color: context.glass.textPrimary,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

/// A bar's look in the legend: solid (income) or outlined (expenses).
class _BarSwatch extends StatelessWidget {
  const _BarSwatch({required this.color, required this.solid});

  final Color color;
  final bool solid;

  @override
  Widget build(BuildContext context) => Container(
    width: 12,
    height: 12,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(2),
      color: solid ? color : color.withValues(alpha: 0.22),
      border: solid ? null : Border.all(color: color, width: 2),
    ),
  );
}

/// The net's look in the legend: a line through a dot.
class _LineSwatch extends StatelessWidget {
  const _LineSwatch({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 18,
    height: 12,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Container(height: 2, color: color),
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      ],
    ),
  );
}
