import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/core/widgets/glass.dart';

export 'package:personal_os/core/theme/contrast.dart' show contrastRatio;

/// How the page's ambient glows are counted behind a widget.
enum Glows {
  /// Every glow at its full strength, on top of each other. No spot on the
  /// real page is that dark (the glows peak in different corners), so text
  /// that reads on it reads at any window size and position.
  peak,

  /// The glows as painted at the widget's place in the test's window.
  asPainted,
}

/// The lowest contrast of [text]'s colour against what is painted behind it,
/// sampled at the corners and centre of the text: the page, its glows, then
/// every box colour and gradient between the page and the text (a card's
/// fill and tint, a pill's tint). Borders and shadows are left out.
double contrastBehind(
  WidgetTester tester,
  Finder text, {
  Glows glows = Glows.peak,
}) {
  final paragraph = tester.renderObject<RenderParagraph>(text);
  final colour = paragraph.text.style!.color!;
  return _lowest(tester, text, colour, glows);
}

/// The same for an [Icon] found by [icon], against its own colour.
double iconContrastBehind(
  WidgetTester tester,
  Finder icon, {
  Glows glows = Glows.peak,
}) => _lowest(tester, icon, tester.widget<Icon>(icon).color!, glows);

double _lowest(WidgetTester tester, Finder target, Color fg, Glows glows) {
  final rect = tester.getRect(target);
  final points = [
    rect.topLeft,
    rect.topRight,
    rect.bottomLeft,
    rect.bottomRight,
    rect.center,
  ];
  return points
      .map((p) => contrastRatio(fg, paintedAt(tester, target, p, glows)))
      .reduce(math.min);
}

/// The opaque colour behind [target] at the global point [p].
Color paintedAt(WidgetTester tester, Finder target, Offset p, Glows glows) {
  final page = find.ancestor(
    of: target,
    matching: find.byType(AmbientBackground),
  );
  expect(page, findsOneWidget, reason: 'the page behind the widget');
  final g = tester.element(page).glass;
  final pageRect = tester.getRect(page);
  var behind = g.background;
  for (final glow in AmbientBackground.glows(g)) {
    var alpha = glow.color.a;
    if (glows == Glows.asPainted) {
      final centre = Offset(
        pageRect.left + pageRect.width * glow.center.dx,
        pageRect.top + pageRect.height * glow.center.dy,
      );
      final radius = pageRect.shortestSide * glow.radius;
      // A radial gradient from the colour to clear: the alpha falls in a
      // straight line to nothing at the radius.
      alpha *= (1 - (p - centre).distance / radius).clamp(0.0, 1.0);
    }
    behind = Color.alphaBlend(glow.color.withValues(alpha: alpha), behind);
  }
  // The boxes between the page and the target, nearest first. The last one
  // is the page's own background, already counted under its glows.
  final boxes = <Element>[];
  tester.element(target).visitAncestorElements((e) {
    if (e.widget is AmbientBackground) return false;
    if (e.widget is DecoratedBox || e.widget is ColoredBox) boxes.add(e);
    return true;
  });
  expect(
    ((boxes.removeLast().widget as DecoratedBox).decoration as BoxDecoration)
        .color,
    g.background,
    reason: "the page's own background",
  );
  for (final e in boxes.reversed) {
    final w = e.widget;
    if (w is ColoredBox) {
      behind = Color.alphaBlend(w.color, behind);
      continue;
    }
    final d = (w as DecoratedBox).decoration;
    if (d is! BoxDecoration || w.position != DecorationPosition.background) {
      continue;
    }
    if (d.color case final c?) behind = Color.alphaBlend(c, behind);
    if (d.gradient case final gradient?) {
      final box = e.renderObject! as RenderBox;
      final local = box.globalToLocal(p);
      behind = Color.alphaBlend(_gradientAt(gradient, box.size, local), behind);
    }
  }
  return behind;
}

/// A linear gradient's colour at [p] in a box of [size], interpolated with
/// premultiplied alpha.
Color _gradientAt(Gradient gradient, Size size, Offset p) {
  if (gradient is! LinearGradient) {
    throw UnsupportedError('Only linear gradients are measured: $gradient');
  }
  final rect = Offset.zero & size;
  final a = gradient.begin.resolve(TextDirection.ltr).withinRect(rect);
  final b = gradient.end.resolve(TextDirection.ltr).withinRect(rect);
  final ab = b - a;
  final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / ab.distanceSquared)
      .clamp(0.0, 1.0);
  final colours = gradient.colors;
  final stops =
      gradient.stops ??
      [for (var i = 0; i < colours.length; i++) i / (colours.length - 1)];
  var i = 0;
  while (i < stops.length - 2 && t > stops[i + 1]) {
    i++;
  }
  final span = stops[i + 1] - stops[i];
  final f = span == 0 ? 0.0 : ((t - stops[i]) / span).clamp(0.0, 1.0);
  final (c0, c1) = (colours[i], colours[i + 1]);
  final alpha = c0.a + (c1.a - c0.a) * f;
  if (alpha == 0) return const Color(0x00000000);
  double channel(double x0, double x1) =>
      ((x0 * c0.a) + (x1 * c1.a - x0 * c0.a) * f) / alpha;
  return Color.from(
    alpha: alpha,
    red: channel(c0.r, c1.r),
    green: channel(c0.g, c1.g),
    blue: channel(c0.b, c1.b),
  );
}

/// Expects the [Pill] labelled [label] (inside [within], if given) to read:
/// its text at 4.5:1 and its icon (if any) at 3:1 against what is painted
/// behind them.
void expectReadablePill(
  WidgetTester tester,
  String label, {
  Finder? within,
  Glows glows = Glows.peak,
}) {
  final text = within == null
      ? find.text(label)
      : find.descendant(of: within, matching: find.text(label));
  expect(text, findsOneWidget, reason: 'the "$label" pill');
  final ratio = contrastBehind(tester, text, glows: glows);
  expect(ratio, greaterThanOrEqualTo(4.5), reason: '"$label" text');
  final icon = find.descendant(
    of: find.ancestor(of: text, matching: find.byType(Pill)),
    matching: find.byType(Icon),
  );
  if (icon.evaluate().isEmpty) return;
  final iconRatio = iconContrastBehind(tester, icon, glows: glows);
  expect(iconRatio, greaterThanOrEqualTo(3), reason: '"$label" icon');
}

/// The contrast of [text]'s colour against what is painted behind it in
/// something that floats over the page (a dialog, a panel): its opaque fill
/// and every box colour between that and the text. Sheens are left out
/// (they only lighten a light panel and darken nothing).
double contrastOnPanel(WidgetTester tester, Finder text) {
  final colour = tester.renderObject<RenderParagraph>(text).text.style!.color!;
  final layers = <Color>[];
  tester.element(text).visitAncestorElements((e) {
    final w = e.widget;
    final c = switch (w) {
      ColoredBox(:final color) => color,
      DecoratedBox(:final BoxDecoration decoration)
          when w.position == DecorationPosition.background =>
        decoration.color,
      _ => null,
    };
    if (c == null || c.a == 0) return true;
    layers.add(c);
    return c.a < 1;
  });
  expect(layers, isNotEmpty, reason: 'a fill behind the text');
  expect(layers.last.a, 1.0, reason: 'an opaque panel behind the text');
  var behind = layers.last;
  for (final c in layers.reversed.skip(1)) {
    behind = Color.alphaBlend(c, behind);
  }
  return contrastRatio(colour, behind);
}
