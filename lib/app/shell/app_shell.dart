import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/glass.dart';
import '../../features/capture/presentation/quick_capture_dialog.dart';
import '../../features/focus/application/focus.dart';
import '../../features/focus/application/focus_actions.dart';
import '../../features/focus/application/focus_block_end.dart';
import '../../features/focus/presentation/focus_recovery_dialog.dart';
import '../../features/palette/application/palette.dart';
import '../../features/palette/presentation/command_palette.dart';
import '../providers.dart';
import '../sections.dart';
import 'right_panel.dart';
import 'sidebar.dart';
import 'top_bar.dart';

class ToggleSidebarIntent extends Intent {
  const ToggleSidebarIntent();
}

class ToggleRightPanelIntent extends Intent {
  const ToggleRightPanelIntent();
}

class GoToSectionIntent extends Intent {
  const GoToSectionIntent(this.index);
  final int index;
}

/// A page's own key (Ctrl+J for JARVIS): go to [path].
class GoToPathIntent extends Intent {
  const GoToPathIntent(this.path);
  final String path;
}

class OpenSettingsIntent extends Intent {
  const OpenSettingsIntent();
}

/// Ctrl+Space: the quick capture box, from anywhere in the app.
class QuickCaptureIntent extends Intent {
  const QuickCaptureIntent();
}

/// Ctrl+Shift+F: start a focus session as set up, or stop the open one,
/// from any page.
class StartOrStopFocusIntent extends Intent {
  const StartOrStopFocusIntent();
}

/// Ctrl+K (Cmd+K on macOS): the command palette, to find a page and go
/// there.
class OpenPaletteIntent extends Intent {
  const OpenPaletteIntent();
}

/// Three-area desktop layout: floating sidebar · workspace · right panel.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  /// The shortcuts for the platform running: the palette's key depends on
  /// it. Built once per platform, not on every build.
  static Map<ShortcutActivator, Intent> get shortcuts =>
      _shortcutsByPlatform.putIfAbsent(
        defaultTargetPlatform,
        () => _shortcutsFor(defaultTargetPlatform),
      );

  static final _shortcutsByPlatform =
      <TargetPlatform, Map<ShortcutActivator, Intent>>{};

  static Map<ShortcutActivator, Intent> _shortcutsFor(
    TargetPlatform platform,
  ) => {
    const SingleActivator(LogicalKeyboardKey.keyB, control: true):
        const ToggleSidebarIntent(),
    const SingleActivator(LogicalKeyboardKey.period, control: true):
        const ToggleRightPanelIntent(),
    const SingleActivator(LogicalKeyboardKey.comma, control: true):
        const OpenSettingsIntent(),
    const SingleActivator(LogicalKeyboardKey.space, control: true):
        const QuickCaptureIntent(),
    // A held key mustn't start and stop over and over.
    const SingleActivator(
      LogicalKeyboardKey.keyF,
      control: true,
      shift: true,
      includeRepeats: false,
    ): const StartOrStopFocusIntent(),
    paletteActivator(platform): const OpenPaletteIntent(),
    for (final s in appSections) ?s.shortcut: GoToPathIntent(s.path),
    for (var i = 0; i < 9; i++)
      SingleActivator(
        LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
        control: true,
      ): GoToSectionIntent(
        i,
      ),
  };

  AppSection? get current {
    for (final s in appSections) {
      if (location == s.path || location.startsWith('${s.path}/')) return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keeps the global shortcut registered while the app runs.
    ref.listen(globalHotkeyProvider, (_, _) {});
    // The global shortcut and the tray menu ask for quick capture here.
    ref.listen(quickCaptureRequestsProvider, (_, _) {
      showQuickCapture(context);
    });
    // A notification's Open: go to the Reminders page, which opens what
    // the reminder is about.
    ref.listen(reminderOpenRequestsProvider, (_, _) {
      GoRouter.of(context).go('/reminders');
    });
    // Stamps a running focus session as alive, on every page and while the
    // window is in the tray.
    ref.listen(focusHeartbeatProvider, (_, _) {});
    // A focus block reaching its length: a notification (from the
    // provider) and, here, the same words as a toast, once.
    ref.listen(focusBlockEndProvider, (_, _) {});
    ref.listen(focusBlockAnnouncementsProvider, (_, done) {
      if (done == null) return;
      // Set off by a timer, not by the user: it never takes down a toast
      // whose Undo is still in reach, it waits behind it.
      Toast.successQueued(
        ScaffoldMessenger.of(context),
        done.message,
        long: true,
      );
    });
    // A click on that notification: the Focus page.
    ref.listen(focusOpenRequestsProvider, (_, _) {
      GoRouter.of(context).go('/focus');
    });
    // A focus session left open by a quit or a crash: ask what to do with
    // it (read once, at launch).
    ref.listen(focusRecoveryProvider, (_, next) {
      if (next.value case final open?) showFocusRecovery(context, open);
    });
    final settings = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    final width = MediaQuery.sizeOf(context).width;
    // Below 1280px the right panel would squeeze the workspace; it can still
    // be opened, but then it overlays instead of docking.
    final dockPanel = width >= panelDockMinWidth;
    final overlayOpen = ref.watch(panelOverlayProvider);

    return Shortcuts(
      shortcuts: shortcuts,
      child: Actions(
        actions: {
          ToggleSidebarIntent: CallbackAction<ToggleSidebarIntent>(
            onInvoke: (_) => ctrl.update(
              (s) => s.copyWith(sidebarCollapsed: !s.sidebarCollapsed),
            ),
          ),
          ToggleRightPanelIntent: CallbackAction<ToggleRightPanelIntent>(
            onInvoke: (_) {
              toggleRightPanel(ref, width);
              return null;
            },
          ),
          OpenSettingsIntent: CallbackAction<OpenSettingsIntent>(
            onInvoke: (_) => context.go('/settings'),
          ),
          QuickCaptureIntent: CallbackAction<QuickCaptureIntent>(
            onInvoke: (_) => showQuickCapture(context),
          ),
          StartOrStopFocusIntent: CallbackAction<StartOrStopFocusIntent>(
            onInvoke: (_) {
              FocusActions.of(context).startOrStop().then((started) {
                // Show the timer that just started.
                if (started && context.mounted) context.go('/focus');
              });
              return null;
            },
          ),
          OpenPaletteIntent: CallbackAction<OpenPaletteIntent>(
            onInvoke: (_) => showCommandPalette(context),
          ),
          GoToPathIntent: CallbackAction<GoToPathIntent>(
            onInvoke: (i) => context.go(i.path),
          ),
          GoToSectionIntent: CallbackAction<GoToSectionIntent>(
            onInvoke: (i) {
              final main = appSections
                  .where((s) => s.group != SectionGroup.system)
                  .toList();
              if (i.index < main.length) context.go(main[i.index].path);
              return null;
            },
          ),
        },
        child: FocusScope(
          autofocus: true,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: AmbientBackground(
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(Insets.md),
                  child: Stack(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Sidebar(
                            location: location,
                            collapsed: settings.sidebarCollapsed,
                          ),
                          const SizedBox(width: Insets.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TopBar(section: current),
                                const SizedBox(height: Insets.sm),
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(
                                      Radii.xl,
                                    ),
                                    // Transparent Material so list tiles and ink
                                    // effects paint above the glass, not under it.
                                    child: Material(
                                      type: MaterialType.transparency,
                                      child: child,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (dockPanel)
                            AnimatedSize(
                              duration: context.motion(Motion.medium),
                              curve: Motion.curve,
                              child: settings.rightPanelOpen
                                  ? const Padding(
                                      padding: EdgeInsets.only(left: Insets.md),
                                      child: SizedBox(
                                        width: RightPanel.width,
                                        child: RightPanel(),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                        ],
                      ),
                      if (!dockPanel && overlayOpen) ...[
                        Positioned.fill(
                          child: GestureDetector(
                            onTap: ref
                                .read(panelOverlayProvider.notifier)
                                .close,
                            child: ColoredBox(
                              color: Colors.black.withValues(alpha: 0.35),
                            ),
                          ),
                        ),
                        const Positioned(
                          top: 0,
                          right: 0,
                          bottom: 0,
                          width: RightPanel.width,
                          child: RightPanel(floating: true),
                        ),
                      ],
                    ],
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
