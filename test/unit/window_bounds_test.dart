import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/services/desktop/window_service.dart';

void main() {
  const primary = Rect.fromLTWH(0, 0, 1920, 1040);
  const vertical = Rect.fromLTWH(1920, -400, 1080, 1880);

  test('keeps bounds that sit on a connected monitor', () {
    const saved = WindowBounds(Rect.fromLTWH(2000, 100, 1200, 900));
    expect(validateBounds(saved, [primary, vertical]), saved);
  });

  test('drops bounds on a monitor that was unplugged', () {
    const saved = WindowBounds(Rect.fromLTWH(2000, 100, 1200, 900));
    expect(validateBounds(saved, [primary]), isNull);
  });

  test('drops bounds whose title bar is out of reach', () {
    const offTop = WindowBounds(Rect.fromLTWH(100, -800, 1200, 900));
    expect(validateBounds(offTop, [primary]), isNull);
  });

  test('drops bounds smaller than the minimum window size', () {
    const tiny = WindowBounds(Rect.fromLTWH(10, 10, 300, 200));
    expect(validateBounds(tiny, [primary]), isNull);
  });

  test('json round trip tolerates garbage', () {
    const b = WindowBounds(Rect.fromLTWH(1, 2, 1300, 800), maximized: true);
    final back = WindowBounds.fromJson(b.toJson())!;
    expect(back.rect, b.rect);
    expect(back.maximized, isTrue);
    expect(WindowBounds.fromJson('nope'), isNull);
    expect(WindowBounds.fromJson({'x': 'a'}), isNull);
  });
}
