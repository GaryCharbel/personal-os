import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/core/widgets/charts.dart';

void main() {
  group('niceAxisMax', () {
    test('nothing to show: zero', () {
      expect(niceAxisMax(0), 0);
      expect(niceAxisMax(-3), 0);
    });

    test('always leaves room above the tallest bar', () {
      for (var top = 1; top <= 500; top++) {
        expect(niceAxisMax(top), greaterThan(top), reason: 'top $top');
      }
    });

    test('lands on a round number', () {
      expect(niceAxisMax(1), 2);
      expect(niceAxisMax(3), 4);
      expect(niceAxisMax(5), 6);
      expect(niceAxisMax(6), 8);
      expect(niceAxisMax(9), 15);
      expect(niceAxisMax(12), 15);
      expect(niceAxisMax(20), 25);
      expect(niceAxisMax(100), 150);
    });

    test('never much more than the tallest bar needs', () {
      for (var top = 1; top <= 500; top++) {
        expect(niceAxisMax(top), lessThanOrEqualTo(top * 2), reason: '$top');
      }
    });
  });
}
