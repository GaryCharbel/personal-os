import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';

class NotificationsSection extends ConsumerWidget {
  const NotificationsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    return SettingsGroup(
      title: 'Desktop notifications',
      info:
          'Reminders are delivered while Personal OS runs, including when it is minimised to the tray. '
          'Anything due while it was closed is shown at the next start.',
      children: [
        SettingSwitch(
          label: 'Show notifications',
          value: s.notificationsEnabled,
          onChanged: (v) {
            ctrl.update((x) => x.copyWith(notificationsEnabled: v));
            ref.read(reminderSchedulerProvider).enabled = v;
          },
        ),
        SettingRow(
          label: 'Test',
          help:
              'Sends a notification now so you can check that Windows shows it (Focus Assist can hide them).',
          control: OutlinedButton.icon(
            icon: const Icon(Icons.notifications_active_rounded, size: 18),
            label: const Text('Send test notification'),
            onPressed: () async {
              final service = ref.read(notificationServiceProvider);
              final allowed = await service.requestPermission();
              if (!allowed) {
                if (context.mounted) {
                  Toast.error(
                    context,
                    'Notifications are blocked. Allow them for Personal OS in your system settings, then try again.',
                  );
                }
                return;
              }
              await service.showInfo(
                osId: 2,
                title: 'Personal OS',
                body: 'Notifications are working.',
              );
              if (context.mounted) {
                Toast.success(context, 'Test notification sent.');
              }
            },
          ),
        ),
      ],
    );
  }
}
