import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../domain/models/enums.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';

class GeneralSection extends ConsumerStatefulWidget {
  const GeneralSection({super.key});

  @override
  ConsumerState<GeneralSection> createState() => _GeneralSectionState();
}

class _GeneralSectionState extends ConsumerState<GeneralSection> {
  late final _name = TextEditingController(
    text: ref.read(settingsProvider).userName,
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    return Column(
      children: [
        SettingsGroup(
          title: 'Profile',
          children: [
            SettingRow(
              label: 'Your name',
              help: 'Used in greetings.',
              control: SizedBox(
                width: 260,
                child: TextField(
                  controller: _name,
                  maxLength: 40,
                  decoration: const InputDecoration(counterText: ''),
                  onChanged: (v) {
                    final name = v.trim();
                    if (name.isNotEmpty) {
                      ctrl.update((x) => x.copyWith(userName: name));
                    }
                  },
                ),
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Work & personal',
          children: [
            SettingChoice<EnvironmentFilter>(
              label: 'Default view',
              help:
                  'Which environment the ALL | WORK | PERSONAL toggle starts on.',
              value: s.defaultEnvironment,
              options: {for (final e in EnvironmentFilter.values) e: e.label},
              onChanged: (v) {
                ctrl.update((x) => x.copyWith(defaultEnvironment: v));
                ref.read(environmentFilterProvider.notifier).set(v);
              },
            ),
            SettingChoice<LifeEnvironment>(
              label: 'New items go to',
              help:
                  'Used when nothing in what you type points to work or personal.',
              value: s.defaultCaptureEnvironment,
              options: {for (final e in LifeEnvironment.values) e: e.label},
              onChanged: (v) =>
                  ctrl.update((x) => x.copyWith(defaultCaptureEnvironment: v)),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Date & time',
          children: [
            SettingChoice<int>(
              label: 'Week starts on',
              value: s.weekStart,
              options: const {
                DateTime.monday: 'Monday',
                DateTime.sunday: 'Sunday',
                DateTime.saturday: 'Saturday',
              },
              onChanged: (v) => ctrl.update((x) => x.copyWith(weekStart: v)),
            ),
            SettingChoice<bool>(
              label: 'Time format',
              value: s.use24h,
              options: const {false: '1:30 PM', true: '13:30'},
              onChanged: (v) => ctrl.update((x) => x.copyWith(use24h: v)),
            ),
            SettingChoice<bool>(
              label: 'Date format',
              help:
                  'Also decides how numeric dates like 05/06 are read in quick capture.',
              value: s.dayFirst,
              options: const {true: '31 Dec', false: 'Dec 31'},
              onChanged: (v) => ctrl.update((x) => x.copyWith(dayFirst: v)),
            ),
          ],
        ),
      ],
    );
  }
}
