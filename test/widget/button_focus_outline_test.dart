import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/app_settings.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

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

  ThemeData themeOf({bool dark = true, bool reduceMotion = false}) =>
      AppTheme.build(
        dark: dark,
        accent: AppPalette.blue,
        glassIntensity: 0.5,
        blurIntensity: 0.5,
        reduceMotion: reduceMotion,
      );

  /// What a [FocusRing] under [of] draws over its control.
  Decoration ringOver(WidgetTester tester, Finder of) => tester
      .widget<DecoratedBox>(
        find
            .descendant(
              of: find.descendant(of: of, matching: find.byType(FocusRing)),
              matching: find.byType(DecoratedBox),
            )
            .first,
      )
      .decoration;

  testWidgets('a glass icon button shows the focus outline round its shape '
      'when focused, not at rest or on hover, and nothing moves', (
    tester,
  ) async {
    final theme = themeOf();
    final g = theme.extension<GlassTokens>()!;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Row(
            children: [
              GlassIconButton(
                key: const Key('glass'),
                icon: Icons.add,
                tooltip: 'Add',
                onPressed: () {},
              ),
              const SizedBox(key: Key('neighbour'), width: 20, height: 20),
            ],
          ),
        ),
      ),
    );
    final glass = find.byKey(const Key('glass'));
    final neighbour = tester.getRect(find.byKey(const Key('neighbour')));
    final self = tester.getRect(glass);
    const atRest = BoxDecoration();
    expect(ringOver(tester, glass), atRest);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(glass));
    await tester.pumpAndSettle();
    expect(ringOver(tester, glass), atRest, reason: 'hover is not focus');

    Focus.of(
      tester.element(find.descendant(of: glass, matching: find.byType(Icon))),
    ).requestFocus();
    await tester.pumpAndSettle();
    expect(
      ringOver(tester, glass),
      ShapeDecoration(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: AppTheme.focusRingSide(g),
        ),
      ),
    );
    // Drawn outside the edge: no layout change.
    expect(tester.getRect(glass), self);
    expect(tester.getRect(find.byKey(const Key('neighbour'))), neighbour);
  });

  testWidgets('a focused button with its own border shows the outline, and '
      'its border at rest; nothing moves when it appears', (tester) async {
    final theme = themeOf(dark: false);
    final g = theme.extension<GlassTokens>()!;
    final own = BorderSide(color: g.accent);
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Row(
            children: [
              IconButton(
                key: const Key('own'),
                focusNode: node,
                tooltip: 'Show archived',
                // As the Habits "Show archived" toggle does when on.
                style: IconButton.styleFrom(
                  backgroundColor: g.accent.withValues(alpha: 0.22),
                ).copyWith(side: AppTheme.focusSide(g, own)),
                onPressed: () {},
                icon: const Icon(Icons.inventory_2_rounded),
              ),
              const SizedBox(key: Key('neighbour'), width: 20, height: 20),
            ],
          ),
        ),
      ),
    );
    final neighbour = tester.getRect(find.byKey(const Key('neighbour')));
    expect(side(tester, const Key('own')), own);
    node.requestFocus();
    await tester.pumpAndSettle();
    expect(side(tester, const Key('own')), AppTheme.focusRingSide(g));
    expect(tester.getRect(find.byKey(const Key('neighbour'))), neighbour);
  });

  testWidgets('Reduce motion: buttons switch state (and the outline) at once', (
    tester,
  ) async {
    for (final reduce in [false, true]) {
      final t = themeOf(reduceMotion: reduce);
      for (final style in [
        t.elevatedButtonTheme.style,
        t.filledButtonTheme.style,
        t.outlinedButtonTheme.style,
        t.textButtonTheme.style,
        t.iconButtonTheme.style,
      ]) {
        expect(style!.animationDuration, reduce ? Duration.zero : null);
      }
    }
  });

  group('in the app', () {
    late AppDatabase db;
    late Directory tmp;
    setUp(() async {
      db = newTestDatabase();
      tmp = await Directory.systemTemp.createTemp('pos_focus_test');
    });
    tearDown(() async {
      await db.close();
      await tmp.delete(recursive: true);
    });

    testWidgets('the top bar palette button shows the focus outline when '
        'focused only; Reduce motion reaches the button themes', (
      tester,
    ) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        settings: const AppSettings(reduceMotion: true),
      );
      final palette = find.byKey(const Key('open-palette'));
      final g = tester.element(palette).glass;
      expect(
        Theme.of(
          tester.element(palette),
        ).filledButtonTheme.style!.animationDuration,
        Duration.zero,
      );
      expect(ringOver(tester, palette), const BoxDecoration());
      Focus.of(
        tester.element(
          find.descendant(of: palette, matching: find.byType(Icon)).first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.pump();
      expect(
        ringOver(tester, palette),
        ShapeDecoration(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.md),
            side: AppTheme.focusRingSide(g),
          ),
        ),
      );
    });

    for (final (name, setting, os) in [
      ('neither', false, false),
      ('the OS setting', false, true),
      ('the in-app setting', true, false),
    ]) {
      testWidgets('Reduce motion from $name: theme changes and buttons '
          '${setting || os ? 'switch at once' : 'animate'}', (tester) async {
        if (os) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
        }
        await pumpPersonalOs(
          tester,
          db: db,
          dataDir: tmp,
          settings: AppSettings(reduceMotion: setting),
        );
        final reduce = setting || os;
        expect(
          tester
              .widget<MaterialApp>(find.byType(MaterialApp))
              .themeAnimationDuration,
          reduce ? Duration.zero : Motion.medium,
        );
        expect(
          Theme.of(
            tester.element(find.byKey(const Key('open-palette'))),
          ).filledButtonTheme.style!.animationDuration,
          reduce ? Duration.zero : null,
        );
      });
    }
  });

  testWidgets('a focused glass button paints the outline outside its bounds '
      '(a parent clipping to the button would hide it)', (tester) async {
    final theme = themeOf();
    final g = theme.extension<GlassTokens>()!;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Center(
            child: GlassIconButton(
              key: const Key('glass'),
              icon: Icons.add,
              tooltip: 'Add',
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    final glass = find.byKey(const Key('glass'));
    final ring = find.descendant(of: glass, matching: find.byType(FocusRing));
    final bounds = Offset.zero & tester.getSize(glass);
    expect(tester.getSize(ring), bounds.size);
    Focus.of(
      tester.element(find.descendant(of: glass, matching: find.byType(Icon))),
    ).requestFocus();
    await tester.pumpAndSettle();
    // The stroke's outer edge lies 2 px outside the button on every side.
    expect(
      tester.renderObject(ring),
      paints..something((method, args) {
        if (method != #drawDRRect) return false;
        final outer = args[0] as RRect;
        final paint = args[2] as Paint;
        return paint.color.toARGB32() == g.focusRing.toARGB32() &&
            outer.outerRect == bounds.inflate(2);
      }),
    );
  });
}
