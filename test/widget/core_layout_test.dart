import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';

/// Shared widgets at normal text size keep their one-line layout: the
/// large-text fixes (wrapping, scrolling) only kick in when things don't fit.
void main() {
  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(
          dark: true,
          accent: AppPalette.blue,
          glassIntensity: 1,
          blurIntensity: 1,
        ),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a long title leaves the header actions on one line', (
    tester,
  ) async {
    await pump(
      tester,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title:
                'Website relaunch: a project with a very long name that '
                'goes on and on',
            info: 'About this page',
            actions: [
              IconButton(
                key: const Key('a1'),
                tooltip: 'One',
                onPressed: () {},
                icon: const Icon(Icons.add_rounded),
              ),
              IconButton(
                key: const Key('a2'),
                tooltip: 'Two',
                onPressed: () {},
                icon: const Icon(Icons.edit_rounded),
              ),
              SegmentToggle<int>(
                key: const Key('a3'),
                value: 0,
                onChanged: (_) {},
                options: const [
                  SegmentOption(0, 'List'),
                  SegmentOption(1, 'Board'),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    expect(tester.takeException(), isNull);
    final tops = [
      for (final k in ['a1', 'a2', 'a3']) tester.getRect(find.byKey(Key(k))),
    ];
    // Centred on one line: the same middle, the buttons the same top.
    expect(tops[0].top, tops[1].top);
    expect(tops[2].center.dy, closeTo(tops[0].center.dy, 0.5));
    expect(tops[1].left, greaterThan(tops[0].right));
    expect(tops[2].left, greaterThan(tops[1].right));
    // The title shortened (ellipsis) rather than the actions wrapping.
    expect(tops[2].right, lessThanOrEqualTo(1100));
  });

  testWidgets('an empty state in a tall space sits in the middle', (
    tester,
  ) async {
    await pump(
      tester,
      const EmptyState(
        key: Key('empty'),
        icon: Icons.task_alt_rounded,
        title: 'Nothing to do yet',
        message: 'Type a task in the bar above and press Enter.',
      ),
    );
    expect(tester.takeException(), isNull);
    final body = tester.getRect(find.byType(Scaffold));
    final content = tester.getRect(
      find
          .ancestor(
            of: find.text('Nothing to do yet'),
            matching: find.byType(Column),
          )
          .first,
    );
    expect(content.height, lessThan(body.height / 2));
    expect(content.center.dy, closeTo(body.center.dy, 1));
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('at text size x$scale a stat tile as wide as '
        'StatTile.minWidthFor shows its label whole, and no narrower', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const labels = ['Overdue', 'Completed today'];
      late double width;

      /// Whether "Completed today" is cut short in a tile [shrink] px
      /// narrower than the measured width.
      Future<bool> cutWhen(double shrink) async {
        await pump(
          tester,
          Builder(
            builder: (context) {
              width = StatTile.minWidthFor(context, labels);
              return Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width - shrink,
                  child: const StatTile(
                    label: 'Completed today',
                    value: '3',
                    icon: Icons.check_circle_rounded,
                  ),
                ),
              );
            },
          ),
        );
        expect(tester.takeException(), isNull);
        return tester
            .renderObject<RenderParagraph>(find.text('Completed today'))
            .didExceedMaxLines;
      }

      expect(await cutWhen(0), isFalse, reason: 'whole at $width px');
      expect(await cutWhen(2), isTrue, reason: 'the width is the least');
    });
  }
}
