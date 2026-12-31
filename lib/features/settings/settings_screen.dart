import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'sections/about_section.dart';
import 'sections/ai_section.dart';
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
  SettingsTab('ai', 'AI', Icons.auto_awesome_rounded, (_) => const AiSection()),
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

  /// The tab column's width at normal text size.
  static const _tabsWidth = 220.0;

  /// What a tab puts around its label, at most: a list tile's start and end
  /// padding (16 + 24), its leading slot (24, wider than the 20 px icon) and
  /// the gap to the title (16). (Compact desktop density makes it 76.)
  static const _tabChrome = 80.0;

  /// The narrowest the settings may get beside the tabs. Card titles don't
  /// wrap (SectionCard), and at x1.5 the longest ("Desktop notifications",
  /// "Startup & system") needs about this much in the widest font tested.
  static const _minPane = 480.0;

  /// Carried by the selected tab, to scroll it into view on opening.
  final _selectedTab = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Opened on a tab further down (a link to ?tab=about), with large text
    // that tab may start below the fold of the list.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tab = _selectedTab.currentContext;
      if (mounted && tab != null) Scrollable.ensureVisible(tab);
    });
  }

  static bool _enlarged(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1) > 1;

  /// 220, or with enlarged text wide enough for the longest word of any tab
  /// label (in the bold of the selected tab), so it never breaks mid-word.
  double _tabsWidthFor(BuildContext context) {
    if (!_enlarged(context)) return _tabsWidth;
    var widest = 0.0;
    for (final t in settingsTabs) {
      final painter = TextPainter(
        text: TextSpan(
          text: t.label,
          // (a dense list tile's title)
          style: context.text.bodyLarge?.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      widest = math.max(widest, painter.minIntrinsicWidth);
      painter.dispose();
    }
    return math.max(_tabsWidth, widest.ceilToDouble() + _tabChrome);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final tab = settingsTabs.firstWhere((t) => t.id == _tab);
    final tabsWidth = _tabsWidthFor(context);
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
            child: LayoutBuilder(
              builder: (context, box) {
                // Only with enlarged text, when the settings would get too
                // narrow beside the tabs, do the tabs go above them (as
                // chips, which wrap); the page then scrolls as one.
                if (_enlarged(context) &&
                    box.maxWidth - tabsWidth - Insets.xl < _minPane) {
                  return SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          key: const Key('settings-tabs'),
                          spacing: Insets.sm,
                          runSpacing: Insets.sm,
                          children: [
                            for (final t in settingsTabs)
                              ChoiceChip(
                                key: t.id == _tab ? _selectedTab : null,
                                selected: t.id == _tab,
                                showCheckmark: false,
                                selectedColor: g.accent.withValues(alpha: 0.14),
                                avatar: Icon(
                                  t.icon,
                                  size: 20,
                                  color: t.id == _tab
                                      ? g.accent
                                      : g.textSecondary,
                                ),
                                label: Text(t.label),
                                onSelected: (_) => setState(() => _tab = t.id),
                              ),
                          ],
                        ),
                        const SizedBox(height: Insets.lg),
                        KeyedSubtree(
                          key: ValueKey(_tab),
                          child: tab.builder(context),
                        ),
                      ],
                    ),
                  );
                }
                return _sideBySide(context, g, tab, tabsWidth);
              },
            ),
          ),
        ),
      ],
    );
  }

  /// The tabs in a column (it scrolls when they don't all fit), the
  /// settings beside them.
  Widget _sideBySide(
    BuildContext context,
    GlassTokens g,
    SettingsTab tab,
    double tabsWidth,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: tabsWidth,
        // (so the selected tab's colour scrolls and clips with the list)
        child: Material(
          type: MaterialType.transparency,
          child: ListView(
            key: const Key('settings-tabs'),
            padding: EdgeInsets.zero,
            children: [
              for (final t in settingsTabs)
                Padding(
                  key: t.id == _tab ? _selectedTab : null,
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
                        color: t.id == _tab ? g.textPrimary : g.textSecondary,
                      ),
                    ),
                    onTap: () => setState(() => _tab = t.id),
                  ),
                ),
            ],
          ),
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
  );
}

/// Card that groups settings.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    required this.title,
    required this.children,
    this.info,
    this.trailing,
  });
  final String title;
  final String? info;
  final List<Widget> children;

  /// A control at the right of the title (such as Show / Hide).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Insets.lg),
    child: SectionCard(
      title: title,
      info: info,
      trailing: trailing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}
