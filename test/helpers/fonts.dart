import 'dart:io';

import 'package:flutter/services.dart';

/// Loads the app's own font (Inter, every weight it ships) for a test.
///
/// The test font draws every letter a full square wide, so a test that
/// decides what fits beside what (a day number and its "+N", a label and
/// its column) needs the real letter widths. Call it from `setUpAll`.
Future<void> loadAppFonts() async {
  final loader = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}
