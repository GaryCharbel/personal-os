import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';

void main() {
  /// The border the button's Material paints round its shape.
  BorderSide side(WidgetTester tester, Key key) =>
      (tester
                  .widget<Material>(
                    find
                        .descendant(
                          of: find.byKey(key),
                          matching: find.byType(Material),
                        )
                        .first,
                  )
                  .shape!
              as OutlinedBorder)
          .side;

  const kinds = ['elevated', 'filled', 'red', 'outlined', 'text', 'icon'];

  for (final dark in [true, false]) {
    testWidgets('a keyboard-focused button of each kind is outlined in the '
        'focus ring token, an unfocused one is not '
        '(${dark ? 'dark' : 'light'} theme)', (tester) async {
      final theme = AppTheme.build(
        dark: dark,
        accent: AppPalette.blue,
        glassIntensity: 0.5,
        blurIntensity: 0.5,
      );
      final g = theme.extension<GlassTokens>()!;
      final nodes = {for (final k in kinds) k: FocusNode()};
      addTearDown(() {
        for (final n in nodes.values) {
          n.dispose();
        }
      });
      void tap() {}
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                ElevatedButton(
                  key: const Key('elevated'),
                  focusNode: nodes['elevated'],
                  onPressed: tap,
                  child: const Text('Elevated'),
                ),
                FilledButton(
                  key: const Key('filled'),
                  focusNode: nodes['filled'],
                  onPressed: tap,
                  child: const Text('Filled'),
                ),
                // A red button sets its own colours, not its border.
                FilledButton(
                  key: const Key('red'),
                  focusNode: nodes['red'],
                  style: FilledButton.styleFrom(
                    backgroundColor: AppPalette.danger,
                  ),
                  onPressed: tap,
                  child: const Text('Delete'),
                ),
                OutlinedButton(
                  key: const Key('outlined'),
                  focusNode: nodes['outlined'],
                  onPressed: tap,
                  child: const Text('Outlined'),
                ),
                TextButton(
                  key: const Key('text'),
                  focusNode: nodes['text'],
                  onPressed: tap,
                  child: const Text('Text'),
                ),
                IconButton(
                  key: const Key('icon'),
                  focusNode: nodes['icon'],
                  tooltip: 'Icon',
                  onPressed: tap,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ),
        ),
      );

      final ring = BorderSide(
        color: g.focusRing,
        width: 2,
        strokeAlign: BorderSide.strokeAlignOutside,
      );
      // At rest: no outline (the outlined button keeps its hairline).
      for (final k in kinds) {
        expect(
          side(tester, Key(k)),
          k == 'outlined' ? BorderSide(color: g.border) : BorderSide.none,
          reason: '$k at rest',
        );
      }

      for (final k in kinds) {
        nodes[k]!.requestFocus();
        await tester.pumpAndSettle();
        for (final other in kinds) {
          expect(
            side(tester, Key(other)),
            other == k
                ? ring
                : other == 'outlined'
                ? BorderSide(color: g.border)
                : BorderSide.none,
            reason: '$other while $k is focused',
          );
        }
      }

      // Hovering is not focus: no outline.
      nodes['filled']!.unfocus();
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const Key('filled'))));
      await tester.pumpAndSettle();
      expect(side(tester, const Key('filled')), BorderSide.none);
    });
  }
}
