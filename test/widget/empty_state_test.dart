import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';

Widget _app(Widget child) => MaterialApp(
  theme: AppTheme.build(
    dark: true,
    accent: const Color(0xFF4D8DFF),
    glassIntensity: 1,
    blurIntensity: 1,
  ),
  home: Scaffold(
    body: Align(alignment: Alignment.topLeft, child: child),
  ),
);

EmptyState _empty() => EmptyState(
  key: const Key('empty'),
  compact: true,
  icon: Icons.repeat_rounded,
  title: 'No habits yet',
  message: 'Habits you keep are counted here, each against its own days.',
  action: FilledButton(onPressed: () {}, child: const Text('Open Habits')),
);

void main() {
  testWidgets('an empty state measures its true height, so cards beside it '
      'can match it', (tester) async {
    // Wider than the message's 360 px: its text must be measured at 360,
    // where it takes more lines, or IntrinsicHeight cuts the card short.
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(
          dark: true,
          accent: const Color(0xFF4D8DFF),
          glassIntensity: 1,
          blurIntensity: 1,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 556,
              child: IntrinsicHeight(
                child: EmptyState(
                  key: const Key('empty'),
                  compact: true,
                  icon: Icons.repeat_rounded,
                  title: 'No habits yet',
                  message:
                      'Habits you keep are counted here, each against its '
                      'own days.',
                  action: FilledButton(
                    onPressed: () {},
                    child: const Text('Open Habits'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Open Habits'), findsOneWidget);
  });

  testWidgets('in a space shorter than it is, it scrolls instead of '
      'overflowing', (tester) async {
    await tester.pumpWidget(
      _app(SizedBox(width: 400, height: 90, child: _empty())),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final scroll = find.descendant(
      of: find.byKey(const Key('empty')),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scroll).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(scroll, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(position.pixels, position.maxScrollExtent);
    expect(tester.takeException(), isNull);
  });

  testWidgets('asked for its height ahead of layout, it answers with its '
      'message at the capped width', (tester) async {
    await tester.pumpWidget(_app(SizedBox(width: 556, child: _empty())));
    await tester.pumpAndSettle();
    final empty = tester.renderObject<RenderBox>(
      find.byKey(const Key('empty')),
    );
    // Laid out in unbounded height... (the Align gives it loose height:
    // the content's own height is the Column's plus its padding)
    final column = tester.renderObject<RenderBox>(
      find
          .descendant(
            of: find.byKey(const Key('empty')),
            matching: find.byType(Column),
          )
          .first,
    );
    // Compact padding is 16 on each side.
    expect(empty.getMaxIntrinsicHeight(556), column.size.height + 32);
  });
}
