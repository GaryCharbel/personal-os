import 'package:material_ui/material_ui.dart';

import '../../../app/sections.dart';
import '../../../core/theme/app_theme.dart';
import '../settings_screen.dart';

/// Reference list of shortcuts that are actually registered.
class ShortcutsSection extends StatelessWidget {
  const ShortcutsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final main = appSections
        .where((s) => s.group != SectionGroup.system)
        .toList();
    final rows = <(String, String)>[
      ('Toggle sidebar', 'Ctrl + B'),
      ('Toggle side panel', 'Ctrl + .'),
      ('Open settings', 'Ctrl + ,'),
      ('Quick capture', 'Ctrl + Space'),
      for (var i = 0; i < main.length && i < 9; i++)
        ('Go to ${main[i].label}', 'Ctrl + ${i + 1}'),
    ];
    return SettingsGroup(
      title: 'Keyboard shortcuts',
      children: [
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
