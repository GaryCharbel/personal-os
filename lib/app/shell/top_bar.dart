import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../providers.dart';
import '../sections.dart';

/// Contextual bar above the workspace: sidebar toggle (when collapsed), the
/// environment toggle for sections that use it, and panel toggles.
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
          const Spacer(),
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
