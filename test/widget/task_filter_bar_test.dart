import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/app_settings.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_filter_bar_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  final completed = find.byKey(const Key('show-completed'));

  /// The chip's own fill and border, as painted.
  ShapeDecoration chipFill(WidgetTester tester) =>
      tester
              .widget<Ink>(
                find.descendant(of: completed, matching: find.byType(Ink)),
              )
              .decoration!
          as ShapeDecoration;

  Color? labelColor(WidgetTester tester) => tester
      .renderObject<RenderParagraph>(
        find.descendant(of: completed, matching: find.text('Completed')),
      )
      .text
      .style
      ?.color;

  for (final mode in [AppThemeMode.dark, AppThemeMode.light]) {
    testWidgets('the Completed chip looks like the other filters '
        '(${mode.name} theme)', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        settings: AppSettings(themeMode: mode),
        location: '/tasks',
      );
      final g = tester.element(completed).glass;

      // Off: the glass fill and hairline border of the filter menus beside
      // it, not the page background with no visible edge.
      var fill = chipFill(tester);
      expect(fill.color, g.surface);
      expect((fill.shape as OutlinedBorder).side.color, g.border);
      expect(labelColor(tester), g.textPrimary);

      // On: the accent tint, border and label of an active filter menu
      // (plus a tick, so it isn't told apart by colour alone).
      await tester.tap(completed);
      await settleApp(tester);
      fill = chipFill(tester);
      expect(fill.color, g.accent.withValues(alpha: 0.14));
      expect(
        (fill.shape as OutlinedBorder).side.color,
        g.accent.withValues(alpha: 0.4),
      );
      expect(labelColor(tester), g.accent);
      expect(tester.widget<FilterChip>(completed).selected, isTrue);
    });
  }
}
