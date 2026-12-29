import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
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

  /// The pill (fill and border) inside a filter control.
  BoxDecoration pill(WidgetTester tester, Finder control) =>
      tester
              .widget<Container>(
                find
                    .descendant(of: control, matching: find.byType(Container))
                    .first,
              )
              .decoration!
          as BoxDecoration;

  Color? labelColor(WidgetTester tester) => tester
      .renderObject<RenderParagraph>(
        find.descendant(of: completed, matching: find.text('Completed')),
      )
      .text
      .style
      ?.color;

  Finder icon(IconData data) =>
      find.descendant(of: completed, matching: find.byIcon(data));

  for (final mode in [AppThemeMode.dark, AppThemeMode.light]) {
    testWidgets('the Completed filter is the same pill as the filters beside '
        'it (${mode.name} theme)', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        settings: AppSettings(themeMode: mode),
        location: '/tasks',
      );
      final g = tester.element(completed).glass;

      // Lined up with the Sort menu pill: same height, same top and bottom.
      final sort = find.widgetWithText(
        PopupMenuButton<TaskSort>,
        'Sort: Manual',
      );
      final sortPill = find
          .descendant(of: sort, matching: find.byType(Container))
          .first;
      final pillBox = find
          .descendant(of: completed, matching: find.byType(Container))
          .first;
      expect(tester.getSize(pillBox).height, 36);
      expect(tester.getRect(pillBox).top, tester.getRect(sortPill).top);
      expect(tester.getRect(pillBox).bottom, tester.getRect(sortPill).bottom);

      // Off: the glass fill and hairline border of an inactive menu pill.
      var box = pill(tester, completed);
      expect(box.color, g.surface);
      expect(box.color, pill(tester, sort).color);
      expect((box.border! as Border).top.color, g.border);
      expect(box.borderRadius, BorderRadius.circular(Radii.sm));
      expect(labelColor(tester), g.textPrimary);
      expect(icon(Icons.check_circle_rounded), findsNothing);
      expect(
        tester.getSemantics(
          find.descendant(of: completed, matching: find.byType(InkWell)),
        ),
        isSemantics(
          label: 'Completed',
          isButton: true,
          hasToggledState: true,
          isToggled: false,
          isFocusable: true,
          hasTapAction: true,
        ),
      );

      // On: the accent tint and border of an active menu pill, and a tick;
      // the label stays in the text colour so it reads on the tint.
      await tester.tap(completed);
      await settleApp(tester);
      box = pill(tester, completed);
      expect(box.color, g.accent.withValues(alpha: 0.14));
      expect(
        (box.border! as Border).top.color,
        g.accent.withValues(alpha: 0.4),
      );
      expect(labelColor(tester), g.textPrimary);
      expect(icon(Icons.check_circle_rounded), findsOneWidget);
      expect(
        tester.getSemantics(
          find.descendant(of: completed, matching: find.byType(InkWell)),
        ),
        isSemantics(
          label: 'Completed',
          isButton: true,
          hasToggledState: true,
          isToggled: true,
          isFocusable: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });
  }

  testWidgets('Space and Enter toggle the focused Completed filter', (
    tester,
  ) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    final g = tester.element(completed).glass;
    Focus.of(
      tester.element(
        find.descendant(of: completed, matching: find.byType(Container)).first,
      ),
    ).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settleApp(tester);
    expect(pill(tester, completed).color, g.accent.withValues(alpha: 0.14));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(pill(tester, completed).color, g.surface);
  });
}
