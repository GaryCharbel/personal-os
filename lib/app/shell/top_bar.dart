import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../features/focus/presentation/focus_bar_chip.dart';
import '../../features/palette/application/palette.dart';
import '../../features/palette/presentation/command_palette.dart';
import '../providers.dart';
import '../sections.dart';

/// Contextual bar above the workspace: sidebar toggle (when collapsed), the
/// environment toggle for sections that use it, the focus timer while a
/// session is open, and panel toggles.
class TopBar extends ConsumerWidget {
  const TopBar({super.key, required this.section});
  final AppSection? section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    final env = ref.watch(environmentFilterProvider);

    // 44 tall at normal text size; taller when large text needs it, so the
    // environment toggle is never clipped.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          if (settings.sidebarCollapsed) ...[
            GlassIconButton(
              icon: Icons.keyboard_double_arrow_right_rounded,
              tooltip: 'Expand sidebar (Ctrl+B)',
              onPressed: () =>
                  ctrl.update((s) => s.copyWith(sidebarCollapsed: false)),
            ),
            const SizedBox(width: Insets.sm),
          ],
          if (section?.usesEnvironment ?? false)
            Tooltip(
              message: 'Show work, personal, or everything',
              child: EnvironmentToggle(
                value: env,
                onChanged: ref.read(environmentFilterProvider.notifier).set,
              ),
            )
          else
            // Pages without the toggle keep its height (it grows with large
            // text), so the page doesn't jump when switching sections. Not
            // shown, clickable, focusable or read out.
            SizedBox(
              width: 0,
              child: UnconstrainedBox(
                constrainedAxis: Axis.vertical,
                alignment: Alignment.centerLeft,
                clipBehavior: Clip.hardEdge,
                child: ExcludeFocus(
                  child: Visibility(
                    visible: false,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: EnvironmentToggle(value: env, onChanged: (_) {}),
                  ),
                ),
              ),
            ),
          // The focus timer, while a session is open, at the right end of
          // the room left over (empty, this is just a gap): nothing else in
          // the bar moves when it comes or goes.
          const Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FocusBarChip(),
            ),
          ),
          const _PaletteButton(),
          const SizedBox(width: Insets.sm),
          Builder(
            builder: (context) {
              final width = MediaQuery.sizeOf(context).width;
              final open = width >= panelDockMinWidth
                  ? settings.rightPanelOpen
                  : ref.watch(panelOverlayProvider);
              return GlassIconButton(
                icon: Icons.view_sidebar_rounded,
                tooltip: open
                    ? 'Hide side panel (Ctrl+.)'
                    : 'Show side panel (Ctrl+.)',
                selected: open,
                onPressed: () => toggleRightPanel(ref, width),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Opens the command palette. Where the bar has room it shows its key
/// (Ctrl K) beside the magnifier, so it doesn't read as "search this page".
class _PaletteButton extends StatelessWidget {
  const _PaletteButton();

  /// Below this window width only the magnifier shows.
  static const _keysMinWidth = 1280.0;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final keys = paletteShortcutLabel(defaultTargetPlatform);
    final showKeys = MediaQuery.sizeOf(context).width >= _keysMinWidth;
    return Tooltip(
      message:
          'Find a page, task, project, note or habit (${keys.replaceAll(' + ', '+')})',
      child: Material(
        color: g.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: BorderSide(color: g.border),
        ),
        child: InkWell(
          key: const Key('open-palette'),
          borderRadius: BorderRadius.circular(Radii.md),
          onTap: () => showCommandPalette(context),
          child: FocusRing(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: showKeys ? 8 : 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: g.textSecondary,
                    ),
                    if (showKeys) ...[
                      const SizedBox(width: 2),
                      KeyCaps(key: const Key('open-palette-keys'), keys: keys),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
