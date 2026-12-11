import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/sections.dart';
import '../../../core/theme/app_theme.dart';
import '../../../services/desktop/hotkey_service.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';

/// Reference list of shortcuts that are actually registered.
class ShortcutsSection extends ConsumerWidget {
  const ShortcutsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      settingsProvider.select((s) => s.globalHotkeyEnabled),
    );
    final supported = ref.watch(globalHotkeysProvider) != null;
    final status = ref.watch(globalHotkeyProvider);
    final main = appSections
        .where((s) => s.group != SectionGroup.system)
        .toList();
    final rows = <(String, String)>[
      ('Toggle sidebar', 'Ctrl + B'),
      ('Toggle side panel', 'Ctrl + .'),
      ('Open settings', 'Ctrl + ,'),
      ('Quick capture', 'Ctrl + Space'),
      if (supported && status == HotkeyStatus.active)
        ('Quick capture from any app', GlobalHotkeys.label),
      for (var i = 0; i < main.length && i < 9; i++)
        ('Go to ${main[i].label}', 'Ctrl + ${i + 1}'),
    ];
    return SettingsGroup(
      title: 'Keyboard shortcuts',
      children: [
        SettingSwitch(
          key: const Key('global-hotkey-switch'),
          label: 'Quick capture from any app (${GlobalHotkeys.label})',
          help: supported
              ? 'Opens quick capture even when Personal OS is in the '
                    'background or hidden in the tray.'
              : 'Not available on this system.',
          value: supported && enabled,
          onChanged: supported
              ? (v) => ref
                    .read(settingsProvider.notifier)
                    .update((x) => x.copyWith(globalHotkeyEnabled: v))
              : null,
        ),
        if (supported && enabled && status == HotkeyStatus.unavailable)
          Padding(
            key: const Key('global-hotkey-unavailable'),
            padding: const EdgeInsets.only(bottom: Insets.sm),
            child: Text(
              '${GlobalHotkeys.label} is already used by another app, so it '
              'can’t open quick capture. Close or change that app’s shortcut, '
              'then turn this off and on again. Ctrl + Space still works '
              'inside Personal OS.',
              style: context.text.bodySmall?.copyWith(
                color: AppPalette.danger,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        for (final (label, keys) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(child: Text(label, style: context.text.bodyMedium)),
                for (final k in keys.split(' + ')) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: context.glass.surfaceStrong,
                      borderRadius: BorderRadius.circular(Radii.sm),
                      border: Border.all(color: context.glass.border),
                    ),
                    child: Text(
                      k,
                      style: context.text.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
