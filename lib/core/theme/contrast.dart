import 'package:material_ui/material_ui.dart';

/// The WCAG contrast ratio of [a] against [b] (both opaque): 1 for the same
/// colour, 21 for black on white.
double contrastRatio(Color a, Color b) {
  final (la, lb) = (a.computeLuminance(), b.computeLuminance());
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

/// [fg] moved toward [toward] just far enough to read at [ratio] against
/// the opaque [bg], so it keeps as much of its own colour as it can. A
/// colour that already reads comes back as it is; when even [toward] falls
/// short, [toward] comes back. Pure.
Color readableOn(
  Color fg,
  Color bg, {
  required Color toward,
  double ratio = 4.5,
}) {
  if (contrastRatio(fg, bg) >= ratio) return fg;
  if (contrastRatio(toward, bg) < ratio) return toward;
  // The smallest step that reaches the ratio, found by halving.
  var (low, high) = (0.0, 1.0);
  for (var i = 0; i < 16; i++) {
    final mid = (low + high) / 2;
    if (contrastRatio(Color.lerp(fg, toward, mid)!, bg) >= ratio) {
      high = mid;
    } else {
      low = mid;
    }
  }
  return Color.lerp(fg, toward, high)!;
}
