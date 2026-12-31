import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Paints [shadows] only OUTSIDE a rounded rectangle.
///
/// Regular BoxShadows are drawn underneath the box, so with translucent
/// glass they show through as a muddy inner rectangle. This clips the shadow
/// to the area outside the shape, keeping the glass clean.
class OuterShadow extends StatelessWidget {
  const OuterShadow({
    super.key,
    required this.shadows,
    required this.borderRadius,
    required this.child,
  });

  final List<BoxShadow> shadows;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _OuterShadowPainter(shadows, borderRadius),
    child: child,
  );
}

class _OuterShadowPainter extends CustomPainter {
  _OuterShadowPainter(this.shadows, this.borderRadius);

  final List<BoxShadow> shadows;
  final BorderRadius borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (shadows.isEmpty) return;
    final rect = Offset.zero & size;
    final shape = borderRadius.toRRect(rect);
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect.inflate(160))
          ..addRRect(shape),
      );
    for (final s in shadows) {
      canvas.drawRRect(
        shape.shift(s.offset).inflate(s.spreadRadius),
        s.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterShadowPainter old) =>
      old.shadows != shadows || old.borderRadius != borderRadius;
}

/// The card shadow of [GlassSurface] and [GlassDecoration], at [strength]
/// times the theme's shadow opacity: one definition, so they can't drift.
BoxShadow glassShadow(BuildContext context, double strength) {
  final g = context.glass;
  return BoxShadow(
    color: g.shadow.withValues(alpha: g.shadow.a * strength),
    blurRadius: 20,
    spreadRadius: -7,
    offset: const Offset(0, 9),
  );
}

/// Translucent rounded surface: fill, optional tint sheen, border and an
/// outside-only shadow. The building block for cards and tiles.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = Radii.lg,
    this.tint,
    this.shadowStrength = 0.6,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Top-left sheen colour (already with its alpha), e.g. a KPI's colour.
  final Color? tint;

  /// Multiplier on the theme shadow opacity (0 = no shadow).
  final double shadowStrength;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final shape = BorderRadius.circular(radius);
    Widget body = Padding(padding: padding, child: child);
    if (tint != null) {
      body = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: shape,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tint!, tint!.withValues(alpha: 0)],
          ),
        ),
        child: body,
      );
    }
    return OuterShadow(
      borderRadius: shape,
      shadows: [if (shadowStrength > 0) glassShadow(context, shadowStrength)],
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: g.surface,
          borderRadius: shape,
          border: Border.all(color: g.border),
        ),
        child: body,
      ),
    );
  }
}

/// The [GlassSurface] look as a [Decoration]: fill, border and the
/// outside-only shadow. For a card around a lazily built list
/// (`DecoratedSliver`), where a [GlassSurface] can't go.
class GlassDecoration extends Decoration {
  const GlassDecoration({
    required this.fill,
    required this.border,
    required this.shadow,
    this.radius = Radii.lg,
  });

  /// The theme's card look, with the shadow at [shadowStrength] (as
  /// [GlassSurface.shadowStrength]).
  factory GlassDecoration.of(
    BuildContext context, {
    double shadowStrength = 0.6,
    double radius = Radii.lg,
  }) {
    final g = context.glass;
    return GlassDecoration(
      fill: g.surface,
      border: g.border,
      radius: radius,
      shadow: glassShadow(context, shadowStrength),
    );
  }

  final Color fill;
  final Color border;
  final BoxShadow shadow;
  final double radius;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _GlassDecorationPainter(this);

  @override
  bool operator ==(Object other) =>
      other is GlassDecoration &&
      other.fill == fill &&
      other.border == border &&
      other.shadow == shadow &&
      other.radius == radius;

  @override
  int get hashCode => Object.hash(fill, border, shadow, radius);
}

class _GlassDecorationPainter extends BoxPainter {
  _GlassDecorationPainter(this._d);

  final GlassDecoration _d;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null || size.isEmpty) return;
    final rect = offset & size;
    final shape = BorderRadius.circular(_d.radius).toRRect(rect);
    final s = _d.shadow;
    if (s.color.a > 0) {
      // Outside the shape only (see [OuterShadow]).
      canvas
        ..save()
        ..clipPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(rect.inflate(160))
            ..addRRect(shape),
        )
        ..drawRRect(shape.shift(s.offset).inflate(s.spreadRadius), s.toPaint())
        ..restore();
    }
    canvas
      ..drawRRect(shape, Paint()..color = _d.fill)
      ..drawRRect(
        shape.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = _d.border,
      );
  }
}

/// A floating frosted-glass panel. With [blur] it applies a real backdrop
/// blur, so reserve that for surfaces floating over changing content.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = Radii.xl,
    this.strong = false,
    this.blur = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Solid, for what floats over content (quick capture, the floating
  /// details panel): nothing behind reads through, so no blur either.
  final bool strong;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final shape = BorderRadius.circular(radius);
    final fill = strong ? g.solid : g.surface;
    // Fill and sheen are separate layers: a BoxDecoration ignores its color
    // when a gradient is set.
    Widget content = DecoratedBox(
      decoration: BoxDecoration(color: fill),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: shape,
          border: Border.all(color: g.border),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.center,
            colors: [g.highlight, g.highlight.withValues(alpha: 0)],
          ),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
    if (blur && !strong && g.blur > 0.5) {
      content = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: g.blur, sigmaY: g.blur),
        child: content,
      );
    }
    return OuterShadow(
      borderRadius: shape,
      shadows: [
        BoxShadow(
          color: g.shadow,
          blurRadius: 40,
          spreadRadius: -8,
          offset: const Offset(0, 18),
        ),
      ],
      child: ClipRRect(borderRadius: shape, child: content),
    );
  }
}

/// Elevated translucent card with hover lift. No backdrop blur (cheap enough
/// to render dozens of them in a scrolling list).
class GlassCard extends StatefulWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTapDown,
    this.padding = const EdgeInsets.all(Insets.lg),
    this.radius = Radii.lg,
    this.accent,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Optional coloured edge glow (e.g. environment or project colour).
  final Color? accent;
  final bool selected;

  /// How strongly [accent] tints the card: this at the top-left corner,
  /// fading to nothing at the bottom-right.
  static const accentStrength = 0.10;

  /// The [accent] of the nearest tinted card around [context], or null when
  /// it isn't on one: what sits on the card (a pill) reads against that
  /// tint too.
  static Color? accentOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CardAccent>()?.accent;

  @override
  State<GlassCard> createState() => _GlassCardState();
}

/// Hands a tinted [GlassCard]'s accent down to what sits on it.
class _CardAccent extends InheritedWidget {
  const _CardAccent({required this.accent, required super.child});

  final Color accent;

  @override
  bool updateShouldNotify(_CardAccent old) => accent != old.accent;
}

/// Opens a card's context menu from the keyboard (Shift+F10 / Menu key).
class _ContextMenuIntent extends Intent {
  const _ContextMenuIntent();
}

class _GlassCardState extends State<GlassCard> {
  bool _hover = false;
  bool _focused = false;

  /// The right-click menu, opened from the keyboard at the card's centre.
  void _openMenuFromKeyboard() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || widget.onSecondaryTapDown == null) return;
    widget.onSecondaryTapDown!(
      TapDownDetails(
        globalPosition: box.localToGlobal(box.size.center(Offset.zero)),
        kind: PointerDeviceKind.mouse,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final interactive = widget.onTap != null;
    final lifted = interactive && _hover;
    final shape = BorderRadius.circular(widget.radius);
    final borderColor = widget.selected || _focused
        ? g.accent.withValues(alpha: 0.7)
        : lifted
        ? g.border.withValues(alpha: (g.border.a * 2).clamp(0, 1))
        : g.border;

    // Clickable cards are reachable with Tab: Enter/Space opens, Shift+F10
    // or the Menu key shows the right-click menu.
    return FocusableActionDetector(
      enabled: interactive,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.f10, shift: true):
            _ContextMenuIntent(),
        SingleActivator(LogicalKeyboardKey.contextMenu): _ContextMenuIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onTap?.call(),
        ),
        _ContextMenuIntent: CallbackAction<_ContextMenuIntent>(
          onInvoke: (_) => _openMenuFromKeyboard(),
        ),
      },
      child: MouseRegion(
        cursor: interactive ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          onSecondaryTapDown: widget.onSecondaryTapDown,
          behavior: HitTestBehavior.opaque,
          child: TweenAnimationBuilder<double>(
            // A fixed 2 px lift, whatever the card's height.
            tween: Tween(end: lifted ? -2 : 0),
            duration: context.motion(Motion.fast),
            curve: Motion.curve,
            builder: (context, dy, child) =>
                Transform.translate(offset: Offset(0, dy), child: child),
            child: OuterShadow(
              borderRadius: shape,
              shadows: [
                BoxShadow(
                  color: g.shadow.withValues(
                    alpha: g.shadow.a * (lifted ? 1 : 0.6),
                  ),
                  blurRadius: lifted ? 28 : 18,
                  spreadRadius: -6,
                  offset: Offset(0, lifted ? 14 : 8),
                ),
              ],
              child: AnimatedContainer(
                duration: context.motion(Motion.fast),
                curve: Motion.curve,
                decoration: BoxDecoration(
                  borderRadius: shape,
                  color: lifted || widget.selected
                      ? g.surfaceStrong
                      : g.surface,
                  border: Border.all(color: borderColor),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: shape,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        (widget.accent ?? g.highlight).withValues(
                          alpha: widget.accent != null
                              ? GlassCard.accentStrength
                              : g.highlight.a,
                        ),
                        g.highlight.withValues(alpha: 0),
                      ],
                    ),
                  ),
                  child: Padding(
                    padding: widget.padding,
                    child: widget.accent == null
                        ? widget.child
                        : _CardAccent(
                            accent: widget.accent!,
                            child: widget.child,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One soft colour field of [AmbientBackground]: its centre as a fraction of
/// the background's width and height, its radius as a fraction of the
/// shorter side, and its colour at the centre (it fades to clear at the
/// edge).
typedef AmbientGlow = ({Offset center, double radius, Color color});

/// Static ambient lighting behind the whole app: three soft colour fields on
/// the base background. Painted once; no continuous animation.
class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key, required this.child});
  final Widget child;

  /// The glows painted over [GlassTokens.background], in painting order.
  /// Contrast tests composite them to measure what is on screen.
  static List<AmbientGlow> glows(GlassTokens g) {
    final strength = g.isDark ? 0.22 : 0.16;
    return [
      (
        center: const Offset(0.15, 0.05),
        radius: 0.9,
        color: g.accent.withValues(alpha: strength),
      ),
      (
        center: const Offset(0.95, 0.95),
        radius: 0.85,
        color: AppPalette.violet.withValues(alpha: strength * 0.9),
      ),
      (
        center: const Offset(0.75, 0.15),
        radius: 0.45,
        color: AppPalette.cyan.withValues(alpha: strength * 0.35),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return DecoratedBox(
      decoration: BoxDecoration(color: g.background),
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: _AmbientPainter(glows(g))),
            ),
          ),
          Positioned.fill(child: child),
        ],
      ),
    );
  }
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter(this.glows);
  final List<AmbientGlow> glows;

  @override
  void paint(Canvas canvas, Size size) {
    final m = size.shortestSide;
    for (final glow in glows) {
      final center = Offset(
        size.width * glow.center.dx,
        size.height * glow.center.dy,
      );
      final radius = m * glow.radius;
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [glow.color, glow.color.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_AmbientPainter old) => !listEquals(old.glows, glows);
}
