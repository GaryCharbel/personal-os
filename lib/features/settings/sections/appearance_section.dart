import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../domain/models/app_settings.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';

class AppearanceSection extends ConsumerWidget {
  const AppearanceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    return Column(
      children: [
        SettingsGroup(
          title: 'Theme',
          children: [
            SettingChoice<AppThemeMode>(
              label: 'Mode',
              value: s.themeMode,
              options: const {
                AppThemeMode.dark: 'Dark',
                AppThemeMode.light: 'Light',
                AppThemeMode.system: 'System',
              },
              onChanged: (v) => ctrl.update((x) => x.copyWith(themeMode: v)),
            ),
            SettingRow(
              label: 'Accent colour',
              control: SwatchPicker(
                value: s.accentColor,
                onChanged: (v) =>
                    ctrl.update((x) => x.copyWith(accentColor: v)),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Glass',
          info:
              'Lower blur is faster on older GPUs. At 0% blur is switched off entirely.',
          children: [
            SettingSlider(
              label: 'Glass intensity',
              help: 'How opaque panels and cards are.',
              value: s.glassIntensity,
              onChanged: (v) =>
                  ctrl.update((x) => x.copyWith(glassIntensity: v)),
            ),
            SettingSlider(
              label: 'Blur intensity',
              value: s.blurIntensity,
              onChanged: (v) =>
                  ctrl.update((x) => x.copyWith(blurIntensity: v)),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Layout & motion',
          children: [
            SettingSwitch(
              label: 'Collapse sidebar',
              help: 'Toggle any time with Ctrl+B.',
              value: s.sidebarCollapsed,
              onChanged: (v) =>
                  ctrl.update((x) => x.copyWith(sidebarCollapsed: v)),
            ),
            SettingSwitch(
              label: 'Show side panel',
              help: 'Toggle any time with Ctrl+.',
              value: s.rightPanelOpen,
              onChanged: (v) =>
                  ctrl.update((x) => x.copyWith(rightPanelOpen: v)),
            ),
            SettingSwitch(
              label: 'Reduce motion',
              help: 'Turns off transitions and decorative animation.',
              value: s.reduceMotion,
              onChanged: (v) => ctrl.update((x) => x.copyWith(reduceMotion: v)),
            ),
          ],
        ),
      ],
    );
  }
}
