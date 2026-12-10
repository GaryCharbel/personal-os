import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// A floating frosted-glass panel. Uses a real backdrop blur, so reserve it
/// for a handful of large surfaces (sidebar, side panel, dialogs, palette).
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

  /// Use the more opaque surface (menus, dialogs).
  final bool strong;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final shape = BorderRadius.circular(radius);
    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        color: strong ? g.surfaceStrong : g.surface,
        border: Border.all(color: g.border),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: [
            g.highlight,
            (strong ? g.surfaceStrong : g.surface).withValues(alpha: 0),
          ],
        ),
      ),
      child: Padding(padding: padding, child: child),
    );
    if (blur && g.blur > 0.5) {
      content = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: g.blur, sigmaY: g.blur),
        child: content,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          BoxShadow(
            color: g.shadow,
            blurRadius: 40,
            spreadRadius: -8,
            offset: const Offset(0, 18),
          ),
        ],
      ),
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

  @override
  State<GlassCard> createState() => _GlassCardState();
}

class _GlassCardState extends State<GlassCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final interactive = widget.onTap != null;
    final lifted = interactive && _hover;
    final borderColor = widget.selected
        ? g.accent.withValues(alpha: 0.7)
        : lifted
        ? g.border.withValues(alpha: (g.border.a * 2).clamp(0, 1))
        : g.border;

    return MouseRegion(
      cursor: interactive ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: context.motion(Motion.fast),
          curve: Motion.curve,
          transform: Matrix4.translationValues(0, lifted ? -2 : 0, 0),
          padding: widget.padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            color: lifted || widget.selected ? g.surfaceStrong : g.surface,
            border: Border.all(color: borderColor),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                (widget.accent ?? g.highlight).withValues(
                  alpha: widget.accent != null ? 0.10 : g.highlight.a,
                ),
                g.surface.withValues(alpha: 0),
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: g.shadow.withValues(
                  alpha: g.shadow.a * (lifted ? 1 : 0.6),
                ),
                blurRadius: lifted ? 28 : 18,
                spreadRadius: -6,
                offset: Offset(0, lifted ? 14 : 8),
              ),
            ],
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Static ambient lighting behind the whole app: two soft colour fields on
/// the base background. Painted once; no continuous animation.
class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final strength = g.isDark ? 0.22 : 0.16;
    return DecoratedBox(
      decoration: BoxDecoration(color: g.background),
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _AmbientPainter(
                  a: g.accent.withValues(alpha: strength),
                  b: AppPalette.violet.withValues(alpha: strength * 0.9),
                  c: AppPalette.cyan.withValues(alpha: strength * 0.35),
                ),
              ),
            ),
          ),
          Positioned.fill(child: child),
        ],
      ),
    );
  }
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter({required this.a, required this.b, required this.c});
  final Color a;
  final Color b;
  final Color c;

  @override
  void paint(Canvas canvas, Size size) {
    void glow(Offset center, double radius, Color color) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    final m = size.shortestSide;
    glow(Offset(size.width * 0.15, size.height * 0.05), m * 0.9, a);
    glow(Offset(size.width * 0.95, size.height * 0.95), m * 0.85, b);
    glow(Offset(size.width * 0.75, size.height * 0.15), m * 0.45, c);
  }

  @override
  bool shouldRepaint(_AmbientPainter old) =>
      old.a != a || old.b != b || old.c != c;
}
