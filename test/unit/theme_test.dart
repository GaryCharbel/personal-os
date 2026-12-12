import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/theme/app_theme.dart';

void main() {
  test('dialogs and pickers are solid, whatever the glass setting', () {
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
      }
    }
  });
}
