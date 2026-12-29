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
            : (s.id == 'settings' ? 'Ctrl+,' : null),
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
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      ...groups[SectionGroup.main]!.map(
                        (s) => tile(s, compact),
                      ),
                      if (groups[SectionGroup.spaces]!.isNotEmpty) ...[
                        _GroupLabel('SPACES', collapsed: compact),
                        ...groups[SectionGroup.spaces]!.map(
                          (s) => tile(s, compact),
                        ),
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
