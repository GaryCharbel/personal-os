import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/core/widgets/glass.dart';
import 'package:personal_os/domain/models/enums.dart';

/// Every colour the app gives a pill: the accents, the status colours, the
/// priorities, the swatches and the plain grey.
final _tones = <String, Color>{
  for (final (i, c) in AppPalette.accents.indexed) 'accent $i': c,
  for (final (i, c) in AppPalette.swatches.indexed)
    AppPalette.swatchNames[i]: c,
  'blue': AppPalette.blue,
  'violet': AppPalette.violet,
  'cyan': AppPalette.cyan,
  'success': AppPalette.success,
  'warning': AppPalette.warning,
  'danger': AppPalette.danger,
  for (final p in Priority.values.where((p) => p != Priority.none))
    'priority ${p.name}': AppPalette.priority(p),
  'light grey text': AppPalette.lightTextSecondary,
  'warning text': AppPalette.warningTextLight,
};

GlassTokens _tokens({
  required bool dark,
  required double glass,
  Color? accent,
}) => GlassTokens.build(
  dark: dark,
  accent: accent ?? AppPalette.blue,
  glassIntensity: glass,
  blurIntensity: 0.5,
);

/// A pill's own tint over a card over the page with every glow at full
/// strength: darker than anywhere a card sits on screen.
Color _behindPill(Color tint, GlassTokens g) {
  var c = g.background;
  for (final glow in AmbientBackground.glows(g)) {
    c = Color.alphaBlend(glow.color, c);
  }
  c = Color.alphaBlend(g.surface, c);
  return Color.alphaBlend(tint.withValues(alpha: 0.14), c);
}

void main() {
  group('readableOn', () {
    const white = Color(0xFFFFFFFF);
    const ink = Color(0xFF0E1322);

    test('leaves a colour that already reads alone', () {
      expect(readableOn(ink, white, toward: ink), ink);
      expect(
        readableOn(AppPalette.workOnLight, white, toward: ink),
        AppPalette.workOnLight,
      );
    });

    test('moves a pale colour just far enough to reach the ratio', () {
      final out = readableOn(AppPalette.warning, white, toward: ink);
      expect(contrastRatio(out, white), greaterThanOrEqualTo(4.5));
      // Not much further: a step back toward the amber falls short.
      final t = _lerpAmount(AppPalette.warning, ink, out);
      final less = Color.lerp(AppPalette.warning, ink, t - 0.01)!;
      expect(contrastRatio(less, white), lessThan(4.5));
    });

    test('takes another ratio', () {
      final out = readableOn(AppPalette.cyan, white, toward: ink, ratio: 3);
      expect(contrastRatio(out, white), greaterThanOrEqualTo(3));
      expect(contrastRatio(out, white), lessThan(3.1));
    });

    test('stops at the target colour when even that cannot reach it', () {
      const grey = Color(0xFF808080);
      expect(readableOn(white, grey, toward: grey), grey);
    });
  });

  group('Pill.labelColor', () {
    for (final glass in [0.5, 0.0]) {
      for (final (ai, accent) in AppPalette.accents.indexed) {
        test('every tone reads at 4.5:1 on its tint over a light card '
            '(glass $glass, accent $ai)', () {
          final g = _tokens(dark: false, glass: glass, accent: accent);
          for (final MapEntry(key: name, value: tone) in _tones.entries) {
            final label = Pill.labelColor(tone, tint: tone, g: g);
            expect(
              contrastRatio(label, _behindPill(tone, g)),
              greaterThanOrEqualTo(4.5),
              reason: name,
            );
          }
        });
      }
    }

    test('an amber label passed for the text is still checked on the '
        "amber pill's tint", () {
      for (final glass in [0.5, 0.0]) {
        final g = _tokens(dark: false, glass: glass);
        final label = Pill.labelColor(
          AppPalette.warningTextLight,
          tint: AppPalette.warning,
          g: g,
        );
        expect(
          contrastRatio(label, _behindPill(AppPalette.warning, g)),
          greaterThanOrEqualTo(4.5),
          reason: 'glass $glass',
        );
      }
    });

    test('is unchanged in the dark theme: lightened toward white', () {
      for (final glass in [0.5, 0.0]) {
        final g = _tokens(dark: true, glass: glass);
        for (final tone in _tones.values) {
          expect(
            Pill.labelColor(tone, tint: tone, g: g),
            Color.lerp(tone, Colors.white, 0.35),
          );
        }
      }
    });
  });
}

/// How far along the line from [from] to [to] the colour [c] lies (by its
/// red channel, or green if red does not move).
double _lerpAmount(Color from, Color to, Color c) {
  final dr = to.r - from.r;
  if (dr.abs() > 0.01) return (c.r - from.r) / dr;
  return (c.g - from.g) / (to.g - from.g);
}
