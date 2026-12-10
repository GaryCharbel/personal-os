import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';

class SystemSection extends ConsumerWidget {
  const SystemSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    return SettingsGroup(
      title: 'Startup & system',
      children: [
        SettingSwitch(
          label: 'Launch when I sign in',
          value: s.launchAtStartup,
          onChanged: (v) async {
            final ok = await ref.read(autostartServiceProvider).setEnabled(v);
            if (ok) {
              await ctrl.update((x) => x.copyWith(launchAtStartup: v));
              if (context.mounted) {
                Toast.success(
                  context,
                  v
                      ? 'Personal OS will start when you sign in.'
                      : 'Autostart turned off.',
                );
              }
            } else if (context.mounted) {
              Toast.error(
                context,
                'Your system refused the change. Check that you can edit startup apps, then try again.',
              );
            }
          },
        ),
        SettingSwitch(
          label: 'Start minimised',
          help:
              'When launched at sign-in, start in the tray instead of opening the window.',
          value: s.startMinimized,
          onChanged: s.launchAtStartup
              ? (v) => ctrl.update((x) => x.copyWith(startMinimized: v))
              : null,
        ),
        SettingSwitch(
          label: 'Keep running in the tray when closed',
          help:
              'Closing the window hides it so reminders keep firing. Quit from the tray menu.',
          value: s.minimizeToTray,
          onChanged: (v) => ctrl.update((x) => x.copyWith(minimizeToTray: v)),
        ),
      ],
    );
  }
}
