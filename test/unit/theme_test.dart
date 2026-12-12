import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/glass.dart';

void main() {
  test('what floats over content is solid, whatever the glass setting', () {
    for (final dark in [true, false]) {
      for (final glass in [0.0, 0.5, 1.0]) {
        final t = AppTheme.build(
          dark: dark,
          accent: AppPalette.blue,
          glassIntensity: glass,
          blurIntensity: 0.5,
        );
        final why = 'dark=$dark glass=$glass';
        expect(t.dialogTheme.backgroundColor!.a, 1.0, reason: why);
        expect(t.datePickerTheme.backgroundColor!.a, 1.0, reason: why);
        expect(t.timePickerTheme.backgroundColor!.a, 1.0, reason: why);
        expect(t.popupMenuTheme.color!.a, 1.0, reason: why);
        expect(
          t.menuTheme.style!.backgroundColor!.resolve({})!.a,
          1.0,
          reason: why,
        );
        final tip = t.tooltipTheme.decoration! as BoxDecoration;
        expect(tip.color!.a, 1.0, reason: why);
      }
    }
  });

  testWidgets('a strong glass panel (quick capture, floating panel) is solid', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(
          dark: true,
          accent: AppPalette.blue,
          glassIntensity: 0,
          blurIntensity: 1,
        ),
        home: const GlassPanel(
          strong: true,
          child: SizedBox(width: 50, height: 50),
        ),
      ),
    );
    final fills = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(GlassPanel),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((d) => (d.decoration as BoxDecoration).color)
        .whereType<Color>();
    expect(fills.first.a, 1.0);
    expect(find.byType(BackdropFilter), findsNothing, reason: 'no blur needed');
  });
}
