import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/core/widgets/glass.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/enums.dart';

import '../helpers/contrast.dart';

/// Every colour the app gives a pill, by name.
final _tones = <String, Color>{
  for (final (i, c) in AppPalette.swatches.indexed)
    AppPalette.swatchNames[i]: c,
  'Success': AppPalette.success,
  'Warning': AppPalette.warning,
  'Danger': AppPalette.danger,
  for (final p in Priority.values.where((p) => p != Priority.none))
    'Priority ${p.name}': AppPalette.priority(p),
};

void main() {
  for (final glass in [const AppSettings().glassIntensity, 0.0]) {
    testWidgets('a pill of every colour reads on a light card '
        '(glass $glass)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            dark: false,
            accent: AppPalette.blue,
            glassIntensity: glass,
            blurIntensity: 0.5,
          ),
          home: AmbientBackground(
            child: Center(
              child: SizedBox(
                width: 900,
                child: GlassCard(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final MapEntry(key: name, value: c)
                          in _tones.entries)
                        Pill(label: name, color: c),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final ratios = {
        for (final name in _tones.keys)
          name: contrastBehind(tester, find.text(name)),
      };
      expect(
        {
          for (final MapEntry(key: name, value: r) in ratios.entries)
            if (r < 4.5) name: r.toStringAsFixed(2),
        },
        isEmpty,
        reason: 'labels under 4.5:1',
      );
      for (final name in _tones.keys) {
        // The pill still wears its colour: the tint and border are the
        // tone itself.
        final box = tester.widget<Container>(
          find
              .descendant(
                of: find.ancestor(
                  of: find.text(name),
                  matching: find.byType(Pill),
                ),
                matching: find.byType(Container),
              )
              .first,
        );
        final d = box.decoration! as BoxDecoration;
        expect(d.color, _tones[name]!.withValues(alpha: 0.14), reason: name);
        expect(
          d.border,
          Border.all(color: _tones[name]!.withValues(alpha: 0.25)),
          reason: name,
        );
      }
    });
  }
}
