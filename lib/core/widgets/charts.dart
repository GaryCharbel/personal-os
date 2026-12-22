import 'dart:math' as math;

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

  /// Shown on hover and read by screen readers ("Tue 17 Mar: 3 completed").
  final String tooltip;

  /// Text under the bar; null leaves it unlabelled (long ranges label only
  /// some bars so the labels never crowd).
  final String? label;

  /// Drawn at full strength with a bold label (today, for instance); the
  /// others are a touch softer.
  final bool emphasis;
}

/// A column chart drawn from plain widgets: one bar per entry, the highest
/// figure marked on a guide line, figures above the bars when there's room
/// for them, and a tooltip on each bar.
class BarChart extends StatelessWidget {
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

  static const _gutter = 32.0;
  static const _labelsHeight = 20.0;
  static const _valueHeight = 22.0;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final c = color ?? g.accent;
    final top = bars.fold<int>(0, (m, b) => math.max(m, b.value));
    final figure = context.text.labelSmall?.copyWith(
      color: g.textSecondary,
      fontWeight: FontWeight.w600,
    );
    return Semantics(
      container: true,
      label: semanticLabel,
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slot = bars.isEmpty
                ? 0.0
                : (constraints.maxWidth - _gutter) / bars.length;
            final showValues = slot >= 22;
            final plot = height - _labelsHeight - _valueHeight;
            final gap = (slot * 0.28).clamp(1.0, 14.0);
            final barWidth = math.min(slot - gap, 56.0);
            return Column(
              children: [
                SizedBox(
                  height: plot + _valueHeight,
                  child: Stack(
                    children: [
                      // The base line, and a guide at the highest figure.
                      Positioned(
                        left: _gutter,
                        right: 0,
                        bottom: 0,
                        height: 1,
                        child: ColoredBox(color: g.border),
                      ),
                      if (top > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          top: _valueHeight - 8,
                          height: 16,
                          child: Row(
                            children: [
                              SizedBox(
                                width: _gutter - 6,
                                child: Text(
                                  '$top',
                                  style: figure,
                                  maxLines: 1,
                                  textAlign: TextAlign.right,
                                  overflow: TextOverflow.clip,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Container(
                                  height: 1,
                                  color: g.border.withValues(alpha: 0.9),
                                ),
                              ),
                            ],
                          ),
                        ),
                      Positioned.fill(
                        left: _gutter,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final b in bars)
                              Expanded(
                                child: _Bar(
                                  bar: b,
                                  color: c,
                                  width: barWidth,
                                  height: top == 0 ? 0 : plot * b.value / top,
                                  showValue: showValues,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: _labelsHeight,
                  child: Padding(
                    padding: const EdgeInsets.only(left: _gutter, top: 4),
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
                                    maxWidth: 120,
                                    alignment: slot >= 64
                                        ? Alignment.center
                                        : i == 0
                                        ? Alignment.centerLeft
                                        : i == bars.length - 1
                                        ? Alignment.centerRight
                                        : Alignment.center,
                                    child: Text(
                                      b.label!,
                                      maxLines: 1,
                                      softWrap: false,
                                      textAlign: TextAlign.center,
                                      style: figure?.copyWith(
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
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.bar,
    required this.color,
    required this.width,
    required this.height,
    required this.showValue,
  });

  final ChartBar bar;
  final Color color;
  final double width;
  final double height;
  final bool showValue;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final strength = bar.emphasis ? 1.0 : 0.9;
    // The whole column answers the hover, not only the (maybe tiny) bar.
    return Tooltip(
      message: bar.tooltip,
      child: Semantics(
        label: bar.tooltip,
        excludeSemantics: true,
        child: SizedBox.expand(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (showValue && bar.value > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${bar.value}',
                    maxLines: 1,
                    style: context.text.labelMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: g.textPrimary,
                      height: 1.1,
                    ),
                  ),
                ),
              AnimatedContainer(
                duration: context.motion(Motion.medium),
                curve: Motion.curve,
                width: width,
                // Zero still shows a stub on the base line.
                height: bar.value == 0 ? 3 : math.max(height, 4),
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(Radii.sm / 2),
                  ),
                  color: bar.value == 0 ? g.border : null,
                  gradient: bar.value == 0
                      ? null
                      : LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            color.withValues(alpha: strength),
                            color.withValues(alpha: strength * 0.8),
                          ],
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
