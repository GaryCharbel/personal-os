import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/core/widgets/glass.dart';
import 'package:personal_os/domain/models/app_settings.dart';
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

/// The glass settings checked: the default, half and none.
final _glasses = {const AppSettings().glassIntensity, 0.5, 0.0};

/// A pill's own tint over a card (or straight over the page, when not
/// [onCard]) over the page with every glow at full strength: darker than
/// anywhere it sits on screen. A card tinted [cardAccent] adds that tint as
/// strong as the card paints it (its top-left corner).
Color _behindPill(
  Color tint,
  GlassTokens g, {
  bool onCard = true,
  Color? cardAccent,
}) {
  var c = g.background;
  for (final glow in AmbientBackground.glows(g)) {
    c = Color.alphaBlend(glow.color, c);
  }
  if (onCard) c = Color.alphaBlend(g.surface, c);
  if (cardAccent != null) {
    c = Color.alphaBlend(
      cardAccent.withValues(alpha: GlassCard.accentStrength),
      c,
    );
  }
  return Color.alphaBlend(tint.withValues(alpha: 0.14), c);
}

/// The colours a card is tinted with: Work, Personal and the amber of
/// what needs attention.
final _cardAccents = <String, Color>{
  'work': AppPalette.environment(LifeEnvironment.work),
  'personal': AppPalette.environment(LifeEnvironment.personal),
  'warning': AppPalette.warning,
};

void main() {
  group('darkenedToRead', () {
    const white = Color(0xFFFFFFFF);

    test('leaves a colour that already reads alone', () {
      const ink = Color(0xFF0E1322);
      expect(darkenedToRead(ink, white), ink);
      expect(
        darkenedToRead(AppPalette.workOnLight, white),
        AppPalette.workOnLight,
      );
    });

    test('darkens a pale colour within its hue and saturation, just far '
        'enough to reach the ratio', () {
      for (final tone in [
        AppPalette.warning,
        AppPalette.danger,
        AppPalette.blue,
      ]) {
        final out = darkenedToRead(tone, white);
        expect(contrastRatio(out, white), greaterThanOrEqualTo(4.5));
        final (a, b) = (HSLColor.fromColor(tone), HSLColor.fromColor(out));
        expect(b.hue, closeTo(a.hue, 1.5));
        expect(b.saturation, closeTo(a.saturation, 0.02));
        // Not much further: a shade lighter falls short.
        final lighter = b.withLightness(b.lightness + 0.01).toColor();
        expect(contrastRatio(lighter, white), lessThan(4.5));
      }
    });

    test('takes another ratio', () {
      final out = darkenedToRead(AppPalette.cyan, white, ratio: 3);
      expect(contrastRatio(out, white), greaterThanOrEqualTo(3));
      expect(contrastRatio(out, white), lessThan(3.1));
    });

    test('stops at the darkest lightness when even that cannot reach it', () {
      const grey = Color(0xFF808080);
      final out = darkenedToRead(AppPalette.blue, grey, darkest: 0.3);
      expect(HSLColor.fromColor(out).lightness, closeTo(0.3, 0.005));
    });
  });

  group('Pill.labelColor', () {
    for (final glass in _glasses) {
      for (final (ai, accent) in AppPalette.accents.indexed) {
        test('every tone reads at 4.5:1 on its tint over a light card '
            'and straight over the page (glass $glass, accent $ai)', () {
          final g = _tokens(dark: false, glass: glass, accent: accent);
          for (final MapEntry(key: name, value: tone) in _tones.entries) {
            final label = Pill.labelColor(tone, tint: tone, g: g);
            expect(
              contrastRatio(label, _behindPill(tone, g)),
              greaterThanOrEqualTo(4.5),
              reason: '$name on a card',
            );
            final onPage = Pill.labelColor(
              tone,
              tint: tone,
              g: g,
              onCard: false,
            );
            expect(
              contrastRatio(onPage, _behindPill(tone, g, onCard: false)),
              greaterThanOrEqualTo(4.5),
              reason: '$name on the page',
            );
          }
        });
      }
    }

    for (final glass in _glasses) {
      test('every tone reads at 4.5:1 on a tinted light card, counting the '
          "card's tint at its strongest (glass $glass)", () {
        final g = _tokens(dark: false, glass: glass);
        for (final MapEntry(key: card, value: accent) in _cardAccents.entries) {
          for (final MapEntry(key: name, value: tone) in _tones.entries) {
            final label = Pill.labelColor(
              tone,
              tint: tone,
              g: g,
              cardAccent: accent,
            );
            expect(
              contrastRatio(label, _behindPill(tone, g, cardAccent: accent)),
              greaterThanOrEqualTo(4.5),
              reason: '$name on a $card card',
            );
          }
        }
      });
    }

    test('a plain card leaves the label as it was', () {
      final g = _tokens(dark: false, glass: 0);
      for (final tone in _tones.values) {
        expect(
          Pill.labelColor(tone, tint: tone, g: g, cardAccent: null),
          Pill.labelColor(tone, tint: tone, g: g),
        );
      }
    });

    test('every tone has room to darken: its darkest shade reads with '
        'room to spare straight over the page', () {
      for (final glass in _glasses) {
        for (final accent in AppPalette.accents) {
          final g = _tokens(dark: false, glass: glass, accent: accent);
          for (final MapEntry(key: name, value: tone) in _tones.entries) {
            final darkest = HSLColor.fromColor(tone).withLightness(0.15);
            expect(
              contrastRatio(
                darkest.toColor(),
                _behindPill(tone, g, onCard: false),
              ),
              greaterThan(5),
              reason: '$name, glass $glass',
            );
          }
        }
      }
    });

    test('a coloured label stays its own colour: same hue, still '
        'saturated, not greyed toward the text colour', () {
      for (final glass in _glasses) {
        final g = _tokens(dark: false, glass: glass);
        for (final MapEntry(key: name, value: tone) in _tones.entries) {
          final before = HSLColor.fromColor(tone);
          if (before.saturation < 0.5) continue;
          final after = HSLColor.fromColor(
            Pill.labelColor(tone, tint: tone, g: g),
          );
          final turn = (after.hue - before.hue).abs() % 360;
          expect(math.min(turn, 360 - turn), lessThan(2), reason: name);
          expect(
            after.saturation,
            closeTo(before.saturation, 0.03),
            reason: name,
          );
        }
      }
    });

    test('a grey label stays grey', () {
      final g = _tokens(dark: false, glass: 0);
      for (final tone in [
        AppPalette.lightTextSecondary,
        AppPalette.priority(Priority.low),
      ]) {
        final label = HSLColor.fromColor(
          Pill.labelColor(tone, tint: tone, g: g),
        );
        expect(label.saturation, lessThan(0.25));
      }
    });

    test('a label is only as dark as it needs to be', () {
      final g = _tokens(dark: false, glass: 0.5);
      for (final MapEntry(key: name, value: tone) in _tones.entries) {
        final label = Pill.labelColor(tone, tint: tone, g: g);
        if (label == tone) continue;
        expect(
          contrastRatio(label, _behindPill(tone, g)),
          lessThan(4.6),
          reason: name,
        );
      }
    });

    test('an amber label passed for the text is still checked on the '
        "amber pill's tint", () {
      for (final glass in _glasses) {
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
      for (final glass in _glasses) {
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
