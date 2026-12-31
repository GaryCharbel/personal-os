import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

export 'app_colors.dart';
export 'contrast.dart';

/// Spacing, radii and motion constants.
abstract final class Insets {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// Fixed widths that line things up across rows (scaled with the text).
abstract final class Widths {
  /// A column that holds a Work or Personal pill, so pills of either side
  /// line up.
  static const sidePill = 72.0;
}

abstract final class Radii {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 18.0;
  static const xl = 24.0;
}

abstract final class Motion {
  static const fast = Duration(milliseconds: 140);
  static const medium = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 380);
  static const curve = Curves.easeOutCubic;
  static const emphasized = Curves.easeInOutCubicEmphasized;
}

/// Animation durations that honour "Reduce motion" (Settings) and the OS
/// accessibility setting: both arrive as MediaQuery.disableAnimations.
extension MotionContext on BuildContext {
  Duration motion(Duration d) =>
      (MediaQuery.maybeDisableAnimationsOf(this) ?? false) ? Duration.zero : d;

  bool get reduceMotion => MediaQuery.maybeDisableAnimationsOf(this) ?? false;
}

abstract final class AppTheme {
  /// The keyboard focus outline: 2 px in the [GlassTokens.focusRing] colour,
  /// just outside the edge of whatever it outlines, so it never covers a
  /// fill or shifts the layout. Buttons get it from [focusSide]; hand-made
  /// controls (an InkWell in a Material) from `FocusRing`.
  static BorderSide focusRingSide(GlassTokens tokens) => BorderSide(
    color: tokens.focusRing,
    width: 2,
    strokeAlign: BorderSide.strokeAlignOutside,
  );

  /// A button's border: the focus outline while it has keyboard focus,
  /// otherwise [rest] (null: the button's default). A button that sets its
  /// own `side` uses this so its border doesn't replace the outline.
  static WidgetStateProperty<BorderSide?> focusSide(
    GlassTokens tokens, [
    BorderSide? rest,
  ]) => WidgetStateProperty.resolveWith(
    (states) =>
        states.contains(WidgetState.focused) ? focusRingSide(tokens) : rest,
  );

  static ThemeData build({
    required bool dark,
    required Color accent,
    required double glassIntensity,
    required double blurIntensity,

    /// Reduce motion: buttons change state (the focus outline included)
    /// at once instead of over Material's 200 ms.
    bool reduceMotion = false,
  }) {
    final tokens = GlassTokens.build(
      dark: dark,
      accent: accent,
      glassIntensity: glassIntensity,
      blurIntensity: blurIntensity,
    );
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: dark ? Brightness.dark : Brightness.light,
        ).copyWith(
          primary: accent,
          secondary: AppPalette.violet,
          tertiary: AppPalette.cyan,
          surface: tokens.backgroundAlt,
          onSurface: tokens.textPrimary,
          onSurfaceVariant: tokens.textSecondary,
          error: AppPalette.danger,
          outline: tokens.border,
          outlineVariant: tokens.border,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: scheme,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: tokens.background,
      canvasColor: tokens.background,
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.compact,
      extensions: [tokens],
    );

    final t = base.textTheme.apply(
      bodyColor: tokens.textPrimary,
      displayColor: tokens.textPrimary,
      fontFamily: 'Inter',
    );
    final textTheme = t.copyWith(
      displaySmall: t.displaySmall?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -1.2,
      ),
      headlineMedium: t.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
      ),
      headlineSmall: t.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      titleLarge: t.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: t.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      bodyMedium: t.bodyMedium?.copyWith(height: 1.4),
      bodySmall: t.bodySmall?.copyWith(color: tokens.textSecondary),
      labelSmall: t.labelSmall?.copyWith(
        color: tokens.textSecondary,
        letterSpacing: 0.6,
        fontWeight: FontWeight.w600,
      ),
    );

    // Every button outlines its own shape while it has keyboard focus (the
    // default is a faint fill, hardest to see on filled and red buttons).
    final buttonMotion = reduceMotion ? Duration.zero : null;
    ButtonStyle focusStyle([BorderSide? rest]) => ButtonStyle(
      side: focusSide(tokens, rest),
      animationDuration: buttonMotion,
    );

    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Radii.md),
      borderSide: BorderSide(color: tokens.border),
    );

    return base.copyWith(
      textTheme: textTheme,
      iconTheme: IconThemeData(color: tokens.textSecondary, size: 20),
      dividerTheme: DividerThemeData(color: tokens.border, thickness: 1),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        decoration: BoxDecoration(
          color: tokens.solid,
          borderRadius: BorderRadius.circular(Radii.sm),
          border: Border.all(color: tokens.border),
        ),
        textStyle: textTheme.bodySmall?.copyWith(color: tokens.textPrimary),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.isDark
            ? Colors.white.withValues(alpha: 0.04)
            : Colors.white.withValues(alpha: 0.7),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: Insets.md,
          vertical: Insets.md,
        ),
        hintStyle: TextStyle(color: tokens.textSecondary),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: accent, width: 1.4),
        ),
        errorBorder: inputBorder.copyWith(
          borderSide: const BorderSide(color: AppPalette.danger),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(style: focusStyle()),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontWeight: FontWeight.w600,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.md),
          ),
        ).merge(focusStyle()),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.textPrimary,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.md),
          ),
        ).merge(focusStyle(BorderSide(color: tokens.border))),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
        ).merge(focusStyle()),
      ),
      iconButtonTheme: IconButtonThemeData(style: focusStyle()),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        side: BorderSide(color: tokens.textSecondary, width: 1.4),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.solid,
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: BorderSide(color: tokens.border),
        ),
        textStyle: textTheme.bodyMedium,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(tokens.solid),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.md),
              side: BorderSide(color: tokens.border),
            ),
          ),
        ),
      ),
      // What floats over content (dialogs, pickers, menus, tooltips) is
      // solid: what's behind mustn't read through it.
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.solid,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.xl),
          side: BorderSide(color: tokens.border),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: tokens.surfaceStrong,
        contentTextStyle: textTheme.bodyMedium,
        // A toast's action (Undo, Open) in the accent, not a dim tint.
        actionTextColor: accent,
        width: 420,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: BorderSide(color: tokens.border),
        ),
      ),
      // Chips (repeat dialog days, Notes tags, note editor tags): a glass
      // fill with a hairline border off, an accent tint and border on.
      // Without this a chip has no fill of its own and shows only its
      // Material's canvasColor (the page background): a near-black box
      // whose border barely shows. That canvas still lies under these
      // translucent fills, so a chip reads a little darker than a glass
      // pill over the page's glow. Fills are background/selected colours,
      // not `color`, so a chip's own selectedColor still wins.
      chipTheme: ChipThemeData(
        backgroundColor: tokens.surface,
        disabledColor: tokens.surface,
        selectedColor: accent.withValues(alpha: 0.14),
        checkmarkColor: accent,
        side: WidgetStateBorderSide.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.selected)
                ? accent.withValues(alpha: 0.4)
                : tokens.border,
          ),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        labelStyle: textTheme.labelLarge?.copyWith(
          color: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? tokens.textSecondary
                : tokens.textPrimary,
          ),
          fontWeight: FontWeight.w600,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: accent.withValues(alpha: 0.18),
          selectedForegroundColor: tokens.textPrimary,
          foregroundColor: tokens.textSecondary,
          side: BorderSide(color: tokens.border),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(6),
        thumbColor: WidgetStatePropertyAll(
          tokens.textSecondary.withValues(alpha: 0.35),
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: tokens.solid,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.xl),
        ),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: tokens.solid,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.xl),
        ),
      ),
    );
  }
}
