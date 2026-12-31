import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/glass.dart';
import '../providers.dart';
import '../sections.dart';

/// Floating, collapsible glass sidebar generated from [appSections].
class Sidebar extends ConsumerWidget {
  const Sidebar({super.key, required this.location, required this.collapsed});

  final String location;
  final bool collapsed;

  static const expandedWidth = 232.0;
  static const collapsedWidth = 72.0;

  /// Content switches to icons-only below this (inner) width.
  static const _compactBelow = 190.0;

  bool _isActive(AppSection s) =>
      location == s.path || location.startsWith('${s.path}/');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final groups = {
      for (final group in SectionGroup.values)
        group: appSections.where((s) => s.group == group).toList(),
    };
    var shortcutIndex = 0;

    Widget tile(AppSection s, bool compact) {
      final index = s.group == SectionGroup.system ? null : ++shortcutIndex;
      return _NavTile(
        section: s,
        active: _isActive(s),
        collapsed: compact,
        shortcut: index != null && index <= 9
            ? 'Ctrl+$index'
            : (s.id == 'settings'
                  ? 'Ctrl+,'
                  : s.shortcutLabel?.replaceAll(' ', '')),
        badge: s.badge == null ? null : ref.watch(s.badge!).value,
        onTap: () => context.go(s.path),
      );
    }

    return AnimatedContainer(
      duration: context.motion(Motion.medium),
      curve: Motion.curve,
      width: collapsed ? collapsedWidth : expandedWidth,
      // Docked over the static ambient background: a backdrop blur would
      // cost a GPU pass per repaint for no visible difference.
      child: GlassPanel(
        blur: false,
        padding: const EdgeInsets.symmetric(
          vertical: Insets.lg,
          horizontal: Insets.sm,
        ),
        // Lay out for the width the panel has *right now*, so the expanded
        // layout never renders squeezed while the width animates.
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < _compactBelow;
            shortcutIndex = 0;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Brand(collapsed: compact),
                const SizedBox(height: Insets.lg),
                Expanded(
                  child: _PageList(
                    activeId: appSections
                        .where(_isActive)
                        .map((s) => s.id)
                        .firstOrNull,
                    children: [
                      for (final s in groups[SectionGroup.main]!)
                        (s.id, tile(s, compact)),
                      if (groups[SectionGroup.spaces]!.isNotEmpty) ...[
                        (null, _GroupLabel('SPACES', collapsed: compact)),
                        for (final s in groups[SectionGroup.spaces]!)
                          (s.id, tile(s, compact)),
                      ],
                    ],
                  ),
                ),
                Divider(color: g.border, height: Insets.lg),
                ...groups[SectionGroup.system]!.map((s) => tile(s, compact)),
                const SizedBox(height: Insets.sm),
                _Profile(collapsed: compact),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Brand extends ConsumerWidget {
  const _Brand({required this.collapsed});
  final bool collapsed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    return Row(
      mainAxisAlignment: collapsed
          ? MainAxisAlignment.center
          : MainAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: collapsed ? 0 : Insets.sm),
          child: Image.asset(
            'assets/icons/mark.png',
            width: 30,
            height: 30,
            filterQuality: FilterQuality.medium,
          ),
        ),
        if (!collapsed) ...[
          const SizedBox(width: 10),
          Expanded(
            // The name is the logo: with very large text it shrinks to fit
            // instead of being cut to "Perso…".
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Personal '),
                    TextSpan(
                      text: 'OS',
                      style: TextStyle(color: g.accent),
                    ),
                  ],
                ),
                style: context.text.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Tooltip(
            message: 'Collapse sidebar (Ctrl+B)',
            child: IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.keyboard_double_arrow_left_rounded,
                size: 18,
              ),
              onPressed: () => ref
                  .read(settingsProvider.notifier)
                  .update((s) => s.copyWith(sidebarCollapsed: true)),
            ),
          ),
        ],
      ],
    );
  }
}

/// How tall the sidebar list's fade is at each edge: about half a row, so
/// a row that ends on the edge stays crisp down to its middle and fades in
/// its lower half, reading as going on rather than switched off.
const sidebarFadeExtent = Insets.xl;

/// How opaque the fade is halfway through it: low, so most of the fading
/// happens in the outer half, close to the edge.
const _fadeMidpoint = 0.35;

/// The mask over the sidebar's list of pages, for a list [height] tall:
/// opaque, fading out at the top by [top] and at the bottom by [bottom]
/// (each 0 for none to 1 for fully clear at the edge). Only its opacity
/// counts; it is drawn with [BlendMode.dstIn].
LinearGradient sidebarEdgeFade({
  required double height,
  required double top,
  required double bottom,
}) {
  final edge = height <= 0 ? 0.0 : (sidebarFadeExtent / height).clamp(0.0, 0.5);
  const solid = Color(0xFF000000);
  Color at(double fade, double opacity) =>
      solid.withValues(alpha: 1 - fade * (1 - opacity));
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      at(top, 0),
      at(top, _fadeMidpoint),
      solid,
      solid,
      at(bottom, _fadeMidpoint),
      at(bottom, 0),
    ],
    stops: [0, edge / 2, edge, 1 - edge, 1 - edge / 2, 1],
  );
}

/// The scrolling list of pages. The open page is scrolled into view when the
/// route changes or the window gets shorter, and a soft fade at the top or
/// bottom edge shows there is more to scroll to that way.
class _PageList extends StatefulWidget {
  const _PageList({required this.activeId, required this.children});

  /// The id of the open page's section, or null when none is open.
  final String? activeId;

  /// The rows in order, each with its section id (null for a label).
  final List<(String?, Widget)> children;

  @override
  State<_PageList> createState() => _PageListState();
}

class _PageListState extends State<_PageList> {
  /// A page revealed next to an edge is kept clear of its fade.
  static const _fadeExtent = sidebarFadeExtent;

  final _controller = ScrollController();
  final _keys = <String, GlobalKey>{};
  bool _moreAbove = false;
  bool _moreBelow = false;
  double? _viewport;

  @override
  void initState() {
    super.initState();
    _scheduleReveal();
  }

  @override
  void didUpdateWidget(_PageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeId != widget.activeId) _scheduleReveal();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _scheduleReveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    // A shorter window is noticed in a microtask after its frame, when
    // nothing may ask for another one: ask, or the scroll waits for the
    // next frame from any cause. During a build this asks for nothing:
    // that frame already runs the callback.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Scrolls as little as needed to show the open page whole, clear of the
  /// fades where the list goes on past it.
  void _reveal() {
    if (!mounted || !_controller.hasClients) return;
    final position = _controller.position;
    _onMetrics(position);
    final box = _keys[widget.activeId]?.currentContext?.findRenderObject();
    final viewport = box == null ? null : RenderAbstractViewport.maybeOf(box);
    if (box == null || viewport == null) return;
    final atTop = viewport.getOffsetToReveal(box, 0).offset - _fadeExtent;
    final atBottom = viewport.getOffsetToReveal(box, 1).offset + _fadeExtent;
    var target = position.pixels;
    if (target < atBottom) target = atBottom;
    // When the row and both fades don't fit, its top wins.
    if (target > atTop) target = atTop;
    target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((target - position.pixels).abs() < 0.5) return;
    if (context.reduceMotion) {
      position.jumpTo(target);
    } else {
      position.animateTo(target, duration: Motion.medium, curve: Motion.curve);
    }
  }

  /// Updates the fades and, when the list got shorter, reveals the open page.
  void _onMetrics(ScrollMetrics metrics) {
    final above = metrics.extentBefore > 0.5;
    final below = metrics.extentAfter > 0.5;
    if (above != _moreAbove || below != _moreBelow) {
      setState(() {
        _moreAbove = above;
        _moreBelow = below;
      });
    }
    final shrank =
        _viewport != null && metrics.viewportDimension < _viewport! - 0.5;
    _viewport = metrics.viewportDimension;
    if (shrank) _scheduleReveal();
  }

  @override
  Widget build(BuildContext context) {
    final list = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        if (n.depth == 0) _onMetrics(n.metrics);
        return false;
      },
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          if (n.depth == 0) _onMetrics(n.metrics);
          return false;
        },
        child: SingleChildScrollView(
          controller: _controller,
          // Every row is built (there are a dozen), so the open one can be
          // found and scrolled to even when it is far below the fold.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (id, row) in widget.children)
                id == null
                    ? row
                    : KeyedSubtree(
                        key: _keys.putIfAbsent(id, GlobalKey.new),
                        child: row,
                      ),
            ],
          ),
        ),
      ),
    );

    // The rows themselves fade out at an edge, into whatever the panel
    // shows behind them, so the hint follows the theme. Painting only: it
    // never takes a click.
    final duration = context.motion(Motion.fast);
    return TweenAnimationBuilder<double>(
      key: const ValueKey('sidebar-fade-top'),
      tween: Tween(end: _moreAbove ? 1 : 0),
      duration: duration,
      curve: Motion.curve,
      child: list,
      builder: (context, top, child) => TweenAnimationBuilder<double>(
        key: const ValueKey('sidebar-fade-bottom'),
        tween: Tween(end: _moreBelow ? 1 : 0),
        duration: duration,
        curve: Motion.curve,
        child: child,
        builder: (context, bottom, child) => ShaderMask(
          key: const ValueKey('sidebar-fade-mask'),
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => sidebarEdgeFade(
            height: bounds.height,
            top: top,
            bottom: bottom,
          ).createShader(bounds),
          child: child,
        ),
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.label, {required this.collapsed});
  final String label;
  final bool collapsed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      Insets.md,
      Insets.lg,
      Insets.md,
      Insets.xs,
    ),
    child: collapsed
        ? Divider(color: context.glass.border, height: 1)
        : Text(label, style: context.text.labelSmall),
  );
}

class _NavTile extends StatefulWidget {
  const _NavTile({
    required this.section,
    required this.active,
    required this.collapsed,
    required this.onTap,
    this.shortcut,
    this.badge,
  });

  final AppSection section;
  final bool active;
  final bool collapsed;
  final VoidCallback onTap;
  final String? shortcut;

  /// A count next to the label (none at 0 or while unknown).
  final int? badge;

  @override
  State<_NavTile> createState() => _NavTileState();
}

class _NavTileState extends State<_NavTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final active = widget.active;
    final color = active
        ? g.textPrimary
        : (_hover ? g.textPrimary : g.textSecondary);
    final badge = widget.badge ?? 0;
    final label = badge > 0
        ? '${widget.section.label} ($badge)'
        : widget.section.label;
    final tooltip = widget.shortcut == null
        ? label
        : '$label  ·  ${widget.shortcut}';
    final count = badge > 99 ? '99+' : '$badge';

    final content = AnimatedContainer(
      duration: context.motion(Motion.fast),
      curve: Motion.curve,
      // 40 tall at normal text size; taller when large text needs it.
      constraints: const BoxConstraints(minHeight: 40),
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: EdgeInsets.symmetric(
        horizontal: widget.collapsed ? 0 : Insets.md,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.md),
        color: active
            ? g.accent.withValues(alpha: 0.16)
            : _hover
            ? g.textPrimary.withValues(alpha: 0.05)
            : Colors.transparent,
        border: Border.all(
          color: active ? g.accent.withValues(alpha: 0.35) : Colors.transparent,
        ),
      ),
      child: Row(
        mainAxisAlignment: widget.collapsed
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        children: [
          // Collapsed, the count sits on the icon's corner.
          Badge(
            key: ValueKey('nav-badge-${widget.section.id}'),
            isLabelVisible: widget.collapsed && badge > 0,
            // Out past the icon's corner, so it doesn't cover the icon.
            alignment: AlignmentDirectional.topEnd,
            offset: const Offset(7, -9),
            label: Text(count),
            backgroundColor: g.accent,
            textColor: Colors.white,
            child: Icon(
              widget.section.icon,
              size: 20,
              color: active ? g.accent : color,
            ),
          ),
          if (!widget.collapsed) ...[
            const SizedBox(width: Insets.md),
            Expanded(
              child: Text(
                widget.section.label,
                style: context.text.bodyMedium?.copyWith(
                  color: color,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (badge > 0) ...[
              const SizedBox(width: Insets.sm),
              Container(
                key: ValueKey('nav-count-${widget.section.id}'),
                constraints: const BoxConstraints(minWidth: 22),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: g.accent.withValues(alpha: active ? 0.3 : 0.18),
                  borderRadius: BorderRadius.circular(Radii.md),
                ),
                child: Text(
                  count,
                  textAlign: TextAlign.center,
                  style: context.text.labelSmall?.copyWith(
                    color: g.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );

    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: Tooltip(
        message: tooltip,
        waitDuration: Duration(milliseconds: widget.collapsed ? 200 : 900),
        preferBelow: false,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(onTap: widget.onTap, child: content),
        ),
      ),
    );
  }
}

/// Profile + application status at the bottom of the sidebar.
class _Profile extends ConsumerWidget {
  const _Profile({required this.collapsed});
  final bool collapsed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final name = ref.watch(settingsProvider.select((s) => s.userName));
    final status = ref.watch(appStatusProvider);
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();

    final avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: 16,
          backgroundColor: g.accent.withValues(alpha: 0.2),
          child: Text(
            initial,
            style: TextStyle(color: g.textPrimary, fontWeight: FontWeight.w800),
          ),
        ),
        Positioned(
          right: -1,
          bottom: -1,
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: status.healthy ? AppPalette.success : AppPalette.warning,
              shape: BoxShape.circle,
              border: Border.all(color: g.backgroundAlt, width: 2),
            ),
          ),
        ),
      ],
    );

    return Tooltip(
      // The label too: with large text it can still be cut.
      message: '${status.label}\n${status.detail}',
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : Insets.sm),
        child: Row(
          mainAxisAlignment: collapsed
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          children: [
            avatar,
            if (!collapsed) ...[
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: context.text.titleSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      status.label,
                      style: context.text.bodySmall,
                      // One line at normal size; two with large text.
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
