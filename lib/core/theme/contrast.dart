import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The WCAG contrast ratio of [a] against [b] (both opaque): 1 for the same
/// colour, 21 for black on white.
double contrastRatio(Color a, Color b) {
  final (la, lb) = (a.computeLuminance(), b.computeLuminance());
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

/// [fg] darkened, keeping its hue and saturation, just far enough to read
/// at [ratio] against the opaque [bg], so a red stays red rather than
/// turning brown or grey. A colour that already reads comes back as it is;
/// it never goes darker than [darkest] lightness (comes back at that when
/// even that falls short). Pure.
Color darkenedToRead(
  Color fg,
  Color bg, {
  double ratio = 4.5,
  double darkest = 0.15,
}) {
  if (contrastRatio(fg, bg) >= ratio) return fg;
  final hsl = HSLColor.fromColor(fg);
  Color at(double lightness) => hsl.withLightness(lightness).toColor();
  if (hsl.lightness <= darkest || contrastRatio(at(darkest), bg) < ratio) {
    return at(math.min(hsl.lightness, darkest));
  }
  // The lightest shade that reaches the ratio, found by halving.
  var (reads, short) = (darkest, hsl.lightness);
  for (var i = 0; i < 16; i++) {
    final mid = (reads + short) / 2;
    if (contrastRatio(at(mid), bg) >= ratio) {
      reads = mid;
    } else {
      short = mid;
    }
  }
  return at(reads);
}
