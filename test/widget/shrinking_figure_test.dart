import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/widgets/common.dart';

void main() {
  const long = '1,234,567,890,123.45 USD';
  const style = TextStyle(fontSize: 20);

  Future<void> pumpIn(WidgetTester tester, double width, String value) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: width,
              // Intrinsic sizes are asked for here: the figure must
              // answer them (a LayoutBuilder would throw).
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: ShrinkingFigure(value, style: style)),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  RenderParagraph text(WidgetTester tester, String value) =>
      tester.renderObject<RenderParagraph>(find.text(value));

  RenderBox box(WidgetTester tester) =>
      tester.renderObject<RenderBox>(find.byType(ShrinkingFigure));

  testWidgets('too long for its row: cut with an ellipsis, no overflow', (
    tester,
  ) async {
    await pumpIn(tester, 120, long);
    expect(tester.takeException(), isNull);
    expect(text(tester, long).didExceedMaxLines, isTrue);
    expect(box(tester).size.width, lessThanOrEqualTo(112));
  });

  testWidgets('a little too long: shrunk, whole', (tester) async {
    await pumpIn(tester, 1000, long);
    final natural = box(tester).size.width;
    await pumpIn(tester, natural * 0.9 + 8, long);
    expect(tester.takeException(), isNull);
    expect(text(tester, long).didExceedMaxLines, isFalse);
    expect(box(tester).size.width, lessThanOrEqualTo(natural * 0.9 + 0.5));
  });

  testWidgets('dry layout matches the real layout; intrinsics agree', (
    tester,
  ) async {
    for (final width in [60.0, 200.0, 1000.0]) {
      await pumpIn(tester, width, long);
      final b = box(tester);
      final c = b.constraints;
      expect(b.getDryLayout(c), b.size, reason: 'width $width');
      final dry = b.getDryBaseline(c, TextBaseline.alphabetic)!;
      expect(dry, greaterThan(0), reason: 'width $width');
      expect(dry, lessThanOrEqualTo(b.size.height), reason: 'width $width');
      final min = b.getMinIntrinsicWidth(double.infinity);
      expect(min, greaterThan(0));
      expect(b.getMaxIntrinsicWidth(double.infinity), greaterThan(min));
    }
  });

  testWidgets('lines up on its baseline beside other text', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 140,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                const Text('Net', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 8),
                Expanded(child: ShrinkingFigure(long, style: style)),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(text(tester, long).didExceedMaxLines, isTrue);
  });
}
