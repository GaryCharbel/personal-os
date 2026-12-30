import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/domain/models/enums.dart';

/// The segmented toggles ([SegmentToggle], [EnvironmentToggle]) are keyboard
/// controls: one Tab stop, the arrows (and Home / End) move and pick like a
/// radio group, Space or Enter picks, the shared focus outline shows on the
/// segment that has the keyboard, and a screen reader hears a group of
/// options with the picked one marked.
void main() {
  final theme = AppTheme.build(
    dark: true,
    accent: AppPalette.blue,
    glassIntensity: 1,
    blurIntensity: 1,
  );
  final g = theme.extension<GlassTokens>()!;

  /// A toggle between two buttons, holding its own value. [changes] records
  /// every value it was asked to switch to.
  Future<void> pumpToggle(
    WidgetTester tester, {
    required List<SegmentOption<int?>> options,
    int? initial = 1,
    List<int?>? changes,
    Map<ShortcutActivator, VoidCallback> pageKeys = const {},
  }) async {
    var value = initial;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: CallbackShortcuts(
            bindings: pageKeys,
            child: StatefulBuilder(
              builder: (context, setState) => Row(
                children: [
                  TextButton(
                    key: const Key('before'),
                    onPressed: () {},
                    child: const Text('Before'),
                  ),
                  SegmentToggle<int?>(
                    key: const Key('toggle'),
                    value: value,
                    options: options,
                    onChanged: (v) {
                      changes?.add(v);
                      setState(() => value = v);
                    },
                  ),
                  TextButton(
                    key: const Key('after'),
                    onPressed: () {},
                    child: const Text('After'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const views = [
    SegmentOption<int?>(0, 'List'),
    SegmentOption<int?>(1, 'Board'),
    SegmentOption<int?>(2, 'Calendar'),
    SegmentOption<int?>(3, 'Timeline'),
  ];

  /// Whether the widget with the keyboard holds [text].
  bool focusOn(String text) {
    final primary = FocusManager.instance.primaryFocus?.context;
    if (primary == null) return false;
    return find
        .descendant(
          of: find.byElementPredicate((e) => e == primary),
          matching: find.text(text),
        )
        .evaluate()
        .isNotEmpty;
  }

  bool hasFocus(Key key) {
    final primary = FocusManager.instance.primaryFocus?.context;
    if (primary == null) return false;
    return find
        .descendant(
          of: find.byKey(key),
          matching: find.byWidgetPredicate((_) => true),
        )
        .evaluate()
        .contains(primary);
  }

  Future<void> focusBefore(WidgetTester tester) async {
    Focus.of(tester.element(find.text('Before'))).requestFocus();
    await tester.pumpAndSettle();
  }

  testWidgets('the toggle is one Tab stop, landing on the picked segment', (
    tester,
  ) async {
    await pumpToggle(tester, options: views);
    await focusBefore(tester);
    expect(hasFocus(const Key('before')), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusOn('BOARD'), isTrue, reason: 'Tab lands on the picked one');

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(hasFocus(const Key('after')), isTrue, reason: 'one stop only');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(focusOn('BOARD'), isTrue, reason: 'Shift+Tab comes back to it');
  });

  testWidgets('Left / Right move and pick, wrapping round; Home / End go to '
      'the ends', (tester) async {
    final changes = <int?>[];
    await pumpToggle(tester, options: views, changes: changes);
    await focusBefore(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(changes.last, 2);
    expect(focusOn('CALENDAR'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(changes.last, 1);
    expect(focusOn('BOARD'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(changes.last, 3);
    expect(focusOn('TIMELINE'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(changes.last, 0, reason: 'past the end it wraps to the start');
    expect(focusOn('LIST'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(changes.last, 3, reason: 'before the start it wraps to the end');

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(changes.last, 0);
    expect(focusOn('LIST'), isTrue);

    // Still one Tab stop after moving: Tab leaves the toggle.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(hasFocus(const Key('after')), isTrue);
  });

  testWidgets('Space and Enter pick the segment with the keyboard', (
    tester,
  ) async {
    final changes = <int?>[];
    // Nothing picked yet: Tab lands on the first segment.
    await pumpToggle(tester, options: views, initial: null, changes: changes);
    await focusBefore(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusOn('LIST'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(changes, [0]);

    await tester.pumpWidget(const SizedBox());
    changes.clear();
    await pumpToggle(tester, options: views, initial: null, changes: changes);
    await focusBefore(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(changes, [0]);
  });

  testWidgets('a switched-off segment is skipped by the keys and does '
      'nothing when clicked', (tester) async {
    final changes = <int?>[];
    await pumpToggle(
      tester,
      initial: 0,
      changes: changes,
      options: const [
        SegmentOption<int?>(0, 'List'),
        SegmentOption<int?>(1, 'Board', enabled: false),
        SegmentOption<int?>(2, 'Calendar'),
        SegmentOption<int?>(3, 'Timeline', enabled: false),
      ],
    );
    await focusBefore(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusOn('LIST'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(changes.last, 2, reason: 'Board is skipped');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(changes.last, 0, reason: 'Timeline is skipped, wraps to List');

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(changes.last, 2, reason: 'End is the last one that can be picked');

    changes.clear();
    await tester.tap(find.text('BOARD'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
  });

  /// What the focus outline over the segment showing [text] draws.
  Decoration ringOver(WidgetTester tester, String text) => tester
      .widget<DecoratedBox>(
        find
            .descendant(
              of: find
                  .ancestor(
                    of: find.text(text),
                    matching: find.byType(FocusRing),
                  )
                  .first,
              matching: find.byType(DecoratedBox),
            )
            .first,
      )
      .decoration;

  testWidgets('the focus outline shows on the segment with the keyboard, '
      'not after a click, and nothing moves', (tester) async {
    await pumpToggle(tester, options: views);
    final before = tester.getRect(find.byKey(const Key('toggle')));
    expect(ringOver(tester, 'BOARD'), const BoxDecoration());

    // A click picks, but doesn't put the outline on.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('CALENDAR')));
    await mouse.down(tester.getCenter(find.text('CALENDAR')));
    await mouse.up();
    await tester.pumpAndSettle();
    for (final t in ['LIST', 'BOARD', 'CALENDAR', 'TIMELINE']) {
      expect(ringOver(tester, t), const BoxDecoration(), reason: t);
    }

    await focusBefore(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final ring = ShapeDecoration(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.sm),
        side: AppTheme.focusRingSide(g),
      ),
    );
    expect(ringOver(tester, 'CALENDAR'), ring);
    expect(ringOver(tester, 'BOARD'), const BoxDecoration());

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(ringOver(tester, 'BOARD'), ring, reason: 'it follows the keys');
    expect(ringOver(tester, 'CALENDAR'), const BoxDecoration());
    expect(tester.getRect(find.byKey(const Key('toggle'))), before);
  });

  testWidgets('a screen reader hears a group of options, the picked one '
      'marked, a switched-off one marked so', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpToggle(
      tester,
      options: const [
        SegmentOption<int?>(0, 'List'),
        SegmentOption<int?>(1, 'Board'),
        SegmentOption<int?>(2, 'Calendar', enabled: false),
      ],
    );
    expect(
      tester
          .getSemantics(find.byKey(const Key('toggle')))
          .getSemanticsData()
          .role,
      SemanticsRole.radioGroup,
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Board')),
      isSemantics(
        label: 'Board',
        isInMutuallyExclusiveGroup: true,
        hasCheckedState: true,
        isChecked: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('List')),
      isSemantics(
        isInMutuallyExclusiveGroup: true,
        hasCheckedState: true,
        isChecked: false,
        isEnabled: true,
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Calendar')),
      isSemantics(
        isInMutuallyExclusiveGroup: true,
        isChecked: false,
        hasEnabledState: true,
        isEnabled: false,
      ),
    );
    handle.dispose();
  });

  testWidgets("the page's own keys still work while the toggle has the "
      'keyboard', (tester) async {
    final changes = <int?>[];
    var digit = 0;
    var letter = 0;
    var save = 0;
    await pumpToggle(
      tester,
      options: views,
      changes: changes,
      pageKeys: {
        const SingleActivator(LogicalKeyboardKey.digit1): () => digit++,
        const SingleActivator(LogicalKeyboardKey.keyD): () => letter++,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            save++,
      },
    );
    await focusBefore(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusOn('BOARD'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect((digit, letter, save), (1, 1, 1));
    expect(changes, isEmpty, reason: 'none of those picked a segment');
    expect(focusOn('BOARD'), isTrue);
  });

  testWidgets('the Work / Personal toggle is a keyboard control too', (
    tester,
  ) async {
    var env = EnvironmentFilter.all;
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Row(
              children: [
                TextButton(onPressed: () {}, child: const Text('Before')),
                EnvironmentToggle(
                  key: const Key('env'),
                  value: env,
                  onChanged: (v) => setState(() => env = v),
                ),
                TextButton(
                  key: const Key('after'),
                  onPressed: () {},
                  child: const Text('After'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await focusBefore(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusOn('ALL'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(env, EnvironmentFilter.work);
    expect(focusOn('WORK'), isTrue);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Work')),
      isSemantics(isInMutuallyExclusiveGroup: true, isChecked: true),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(hasFocus(const Key('after')), isTrue);
    handle.dispose();
  });

  testWidgets('Reduce motion: the picked segment changes at once', (
    tester,
  ) async {
    var value = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(
          dark: true,
          accent: AppPalette.blue,
          glassIntensity: 1,
          blurIntensity: 1,
          reduceMotion: true,
        ),
        // Reduce motion in Settings switches animations off app-wide.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SegmentToggle<int>(
              value: value,
              options: const [
                SegmentOption(0, 'List'),
                SegmentOption(1, 'Board'),
              ],
              onChanged: (v) => setState(() => value = v),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('BOARD'));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });
}
