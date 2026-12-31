import 'package:material_ui/material_ui.dart';

import '../../domain/models/enums.dart';

/// Raw palette from the design brief.
abstract final class AppPalette {
  static const background = Color(0xFF090B12);
  static const backgroundAlt = Color(0xFF101521);
  static const blue = Color(0xFF4D8DFF);
  static const violet = Color(0xFF8B5CF6);
  static const cyan = Color(0xFF22D3EE);
  static const textPrimary = Color(0xFFF5F7FF);
  static const textSecondary = Color(0xFF929BB0);

  static const success = Color(0xFF34D399);
  static const warning = Color(0xFFFBBF24);
  static const danger = Color(0xFFF87171);

  /// [warning] as small text (a link, a note, a label on an amber pill):
  /// amber on the dark theme, darkened on the light one so it keeps 4.5:1
  /// on a card at any glass intensity, on the pill's tint, under the page's
  /// glows. Darkened within [warning]'s own hue (an ochre, not an olive), as
  /// a pill's label is, so plain amber text and amber pills match.
  static const warningTextLight = Color(0xFF7B5902);
  static Color warningText({required bool isDark}) =>
      isDark ? warning : warningTextLight;

  /// [danger] as text or an outline (a destructive button): darkened on the
  /// light theme so it keeps its contrast.
  static const dangerTextLight = Color(0xFFB42318);
  static Color dangerText({required bool isDark}) =>
      isDark ? danger : dangerTextLight;

  /// A destructive button's fill (dark enough for white text in both
  /// themes) and its text.
  static const dangerFill = dangerTextLight;
  static const onDanger = Color(0xFFFFFFFF);

  // Light mode counterparts.
  static const lightBackground = Color(0xFFEEF1F8);
  static const lightBackgroundAlt = Color(0xFFE2E7F2);
  static const lightTextPrimary = Color(0xFF0E1322);
  static const lightTextSecondary = Color(0xFF55607A);

  /// Accent choices offered in Settings → Appearance.
  static const accents = <Color>[
    blue,
    violet,
    cyan,
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFF43F5E),
  ];

  /// Colour swatches for projects, habits, events and tags.
  static const swatches = <Color>[
    blue,
    violet,
    cyan,
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFF43F5E),
    Color(0xFFEC4899),
    Color(0xFF64748B),
  ];

  /// Names for [swatches], in order (tooltips, screen readers).
  static const swatchNames = <String>[
    'Blue',
    'Violet',
    'Cyan',
    'Green',
    'Amber',
    'Red',
    'Pink',
    'Slate',
  ];

  static Color priority(Priority p) => switch (p) {
    Priority.critical => const Color(0xFFF43F5E),
    Priority.high => const Color(0xFFF59E0B),
    Priority.medium => blue,
    Priority.low => const Color(0xFF64748B),
    Priority.none => const Color(0x00000000),
  };

  static Color environment(LifeEnvironment e) => switch (e) {
    LifeEnvironment.work => blue,
    LifeEnvironment.personal => violet,
  };

  /// [environment] darkened for a pill on a light background, so its label
  /// stays readable there.
  static const workOnLight = Color(0xFF2E5599);
  static const personalOnLight = Color(0xFF533794);

  /// The colour of a Work/Personal pill in the current theme.
  static Color environmentPill(LifeEnvironment e, {required bool isDark}) =>
      isDark
      ? environment(e)
      : switch (e) {
          LifeEnvironment.work => workOnLight,
          LifeEnvironment.personal => personalOnLight,
        };
}

/// Theme-dependent tokens for glass surfaces, exposed as a ThemeExtension so
/// glass intensity / blur from Settings flow through the widget tree.
@immutable
class GlassTokens extends ThemeExtension<GlassTokens> {
  const GlassTokens({
    required this.surface,
    required this.surfaceStrong,
    required this.border,
    required this.highlight,
    required this.shadow,
    required this.blur,
    required this.textPrimary,
    required this.textSecondary,
    required this.background,
    required this.backgroundAlt,
    required this.accent,
    required this.isDark,
  });

  /// Translucent panel fill.
  final Color surface;

  /// More opaque fill for elevated cards, menus and dialogs.
  final Color surfaceStrong;
  final Color border;

  /// Top-edge gradient sheen.
  final Color highlight;
  final Color shadow;

  /// Backdrop blur sigma (0 disables blur entirely for performance).
  final double blur;
  final Color textPrimary;
  final Color textSecondary;
  final Color background;
  final Color backgroundAlt;
  final Color accent;

  /// [surfaceStrong] made solid (blended onto [background]): for what floats
  /// over content (dialogs, menus, tooltips, floating panels), so nothing
  /// behind reads through.
  Color get solid => Color.alphaBlend(surfaceStrong, background);

  /// The keyboard focus outline round buttons, pills and glass buttons: the
  /// text colour, 16 to 18:1 on the page in both themes. Not the accent: the
  /// user picks it (blue, violet, cyan, green, amber, rose), and several of
  /// those fall to 1.5 to 3:1 on the light page and vanish round a button
  /// filled in the accent.
  Color get focusRing => textPrimary;
  final bool isDark;

  factory GlassTokens.build({
    required bool dark,
    required Color accent,
    required double glassIntensity,
    required double blurIntensity,
  }) {
    // glassIntensity 0..1 → how opaque surfaces are.
    final g = glassIntensity.clamp(0.0, 1.0);
    if (dark) {
      return GlassTokens(
        surface: const Color(0xFF141B2D).withValues(alpha: 0.45 + 0.35 * g),
        surfaceStrong: const Color(
          0xFF161E33,
        ).withValues(alpha: 0.78 + 0.18 * g),
        border: Colors.white.withValues(alpha: 0.07 + 0.05 * g),
        highlight: Colors.white.withValues(alpha: 0.06),
        shadow: Colors.black.withValues(alpha: 0.45),
        blur: 24 * blurIntensity.clamp(0.0, 1.0),
        textPrimary: AppPalette.textPrimary,
        textSecondary: AppPalette.textSecondary,
        background: AppPalette.background,
        backgroundAlt: AppPalette.backgroundAlt,
        accent: accent,
        isDark: true,
      );
    }
    return GlassTokens(
      surface: Colors.white.withValues(alpha: 0.55 + 0.3 * g),
      surfaceStrong: Colors.white.withValues(alpha: 0.88 + 0.1 * g),
      border: const Color(0xFF0E1322).withValues(alpha: 0.08 + 0.04 * g),
      highlight: Colors.white.withValues(alpha: 0.7),
      shadow: const Color(0xFF1B2440).withValues(alpha: 0.12),
      blur: 24 * blurIntensity.clamp(0.0, 1.0),
      textPrimary: AppPalette.lightTextPrimary,
      textSecondary: AppPalette.lightTextSecondary,
      background: AppPalette.lightBackground,
      backgroundAlt: AppPalette.lightBackgroundAlt,
      accent: accent,
      isDark: false,
    );
  }

  @override
  GlassTokens copyWith({double? blur, Color? accent}) => GlassTokens(
    surface: surface,
    surfaceStrong: surfaceStrong,
    border: border,
    highlight: highlight,
    shadow: shadow,
    blur: blur ?? this.blur,
    textPrimary: textPrimary,
    textSecondary: textSecondary,
    background: background,
    backgroundAlt: backgroundAlt,
    accent: accent ?? this.accent,
    isDark: isDark,
  );

  @override
  GlassTokens lerp(covariant GlassTokens? other, double t) {
    if (other == null) return this;
    return GlassTokens(
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceStrong: Color.lerp(surfaceStrong, other.surfaceStrong, t)!,
      border: Color.lerp(border, other.border, t)!,
      highlight: Color.lerp(highlight, other.highlight, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      blur: blur + (other.blur - blur) * t,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      background: Color.lerp(background, other.background, t)!,
      backgroundAlt: Color.lerp(backgroundAlt, other.backgroundAlt, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      isDark: t < 0.5 ? isDark : other.isDark,
    );
  }
}

extension GlassContext on BuildContext {
  GlassTokens get glass => Theme.of(this).extension<GlassTokens>()!;
  TextTheme get text => Theme.of(this).textTheme;
}
