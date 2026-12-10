import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'sections/about_section.dart';
import 'sections/appearance_section.dart';
import 'sections/data_section.dart';
import 'sections/general_section.dart';
import 'sections/notifications_section.dart';
import 'sections/shortcuts_section.dart';
import 'sections/system_section.dart';

class SettingsTab {
  const SettingsTab(this.id, this.label, this.icon, this.builder);
  final String id;
  final String label;
  final IconData icon;
  final WidgetBuilder builder;
}

/// Settings tabs. Modules append their own tab (e.g. AI) when they land.
final settingsTabs = <SettingsTab>[
  SettingsTab(
    'general',
    'General',
    Icons.person_rounded,
    (_) => const GeneralSection(),
  ),
  SettingsTab(
    'appearance',
    'Appearance',
    Icons.palette_rounded,
    (_) => const AppearanceSection(),
  ),
  SettingsTab(
    'notifications',
    'Notifications',
    Icons.notifications_rounded,
    (_) => const NotificationsSection(),
  ),
  SettingsTab(
    'system',
    'Startup & system',
    Icons.desktop_windows_rounded,
    (_) => const SystemSection(),
  ),
  SettingsTab(
    'data',
    'Data & backups',
    Icons.storage_rounded,
    (_) => const DataSection(),
  ),
  SettingsTab(
    'shortcuts',
    'Keyboard shortcuts',
    Icons.keyboard_rounded,
    (_) => const ShortcutsSection(),
  ),
  SettingsTab(
    'about',
    'About',
    Icons.info_rounded,
    (_) => const AboutSection(),
  ),
];

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.initialTab});
  final String? initialTab;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late String _tab = settingsTabs.any((t) => t.id == widget.initialTab)
      ? widget.initialTab!
      : settingsTabs.first.id;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final tab = settingsTabs.firstWhere((t) => t.id == _tab);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeader(
          title: 'Settings',
          info: 'Everything is saved instantly and stays on this computer.',
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Insets.xxl,
              0,
              Insets.xxl,
              Insets.xl,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 220,
                  child: Column(
                    children: [
                      for (final t in settingsTabs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: ListTile(
                            dense: true,
                            selected: t.id == _tab,
                            selectedTileColor: g.accent.withValues(alpha: 0.14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Radii.md),
                            ),
                            leading: Icon(
                              t.icon,
                              size: 20,
                              color: t.id == _tab ? g.accent : g.textSecondary,
                            ),
                            title: Text(
                              t.label,
                              style: TextStyle(
                                fontWeight: t.id == _tab
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: t.id == _tab
                                    ? g.textPrimary
                                    : g.textSecondary,
                              ),
                            ),
                            onTap: () => setState(() => _tab = t.id),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: Insets.xl),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: context.motion(Motion.fast),
                    child: SingleChildScrollView(
                      key: ValueKey(_tab),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 820),
                        child: tab.builder(context),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Card that groups settings.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    required this.title,
    required this.children,
    this.info,
  });
  final String title;
  final String? info;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Insets.lg),
    child: SectionCard(
      title: title,
      info: info,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}
