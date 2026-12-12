import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../application/task_list.dart';
import 'task_detail_panel.dart';

/// For screens that list tasks: shows the selected task's details in the
/// side panel (opening the panel, or the floating one on narrow windows),
/// and restores the normal panel when the screen goes away.
///
/// Call [initTaskDetails] from initState, [disposeTaskDetails] from dispose
/// and [listenTaskDetails] at the start of build.
mixin TaskDetailsHost<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  late final RightPanelOverride _panel;

  /// What this screen put in the side panel (cleared only by this screen).
  Widget? _shown;

  /// True when opening a task's details is what opened the floating panel
  /// (narrow windows): closing the details closes it again.
  bool _openedOverlay = false;

  void initTaskDetails() {
    _panel = ref.read(rightPanelOverrideProvider.notifier);
    // Reopening the screen keeps the task that was open.
    final open = ref.read(selectedTaskProvider);
    if (open != null) {
      _shown = TaskDetailPanel(taskId: open);
      scheduleMicrotask(() => _panel.show(_shown));
    }
  }

  void disposeTaskDetails() {
    // The details belong to this screen: leaving it restores the normal
    // panel. Providers can't change while the tree is being torn down.
    final shown = _shown;
    scheduleMicrotask(() => _panel.clearIf(shown));
  }

  void listenTaskDetails() {
    ref.listen(selectedTaskProvider, (_, id) => _showDetails(id));
    // Closed by hand (its own button, or the window got wide): it's no
    // longer ours to close.
    ref.listen(panelOverlayProvider, (_, open) {
      if (!open) _openedOverlay = false;
    });
  }

  void _showDetails(String? id) {
    _shown = id == null ? null : TaskDetailPanel(taskId: id);
    _panel.show(_shown);
    if (id == null) {
      if (_openedOverlay) {
        _openedOverlay = false;
        ref.read(panelOverlayProvider.notifier).close();
      }
      return;
    }
    // Make sure the panel is visible.
    final width = MediaQuery.sizeOf(context).width;
    if (width >= panelDockMinWidth) {
      if (!ref.read(settingsProvider).rightPanelOpen) {
        ref
            .read(settingsProvider.notifier)
            .update((s) => s.copyWith(rightPanelOpen: true));
      }
    } else if (!ref.read(panelOverlayProvider)) {
      ref.read(panelOverlayProvider.notifier).toggle();
      _openedOverlay = true;
    }
  }
}
