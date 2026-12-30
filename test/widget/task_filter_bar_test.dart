import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/focus_ring.dart';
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

  for (final mode in [AppThemeMode.dark, AppThemeMode.light]) {
    testWidgets('an active filter menu keeps its label in the text colour and '
        'shows a dot (${mode.name} theme)', (tester) async {
      await pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        settings: AppSettings(themeMode: mode),
        location: '/tasks',
      );
      final g = tester.element(completed).glass;
      Finder menu(String label) =>
          find.widgetWithText(PopupMenuButton<Object>, label);
      Color? menuLabel(String label) => tester
          .renderObject<RenderParagraph>(
            find.descendant(of: menu(label), matching: find.text(label)),
          )
          .text
          .style
          ?.color;
      Finder dot(String label) => find.descendant(
        of: menu(label),
        matching: find.byKey(const Key('filter-active-dot')),
      );

      // Off: the field's name, no dot; its icons muted.
      expect(menuLabel('Priority'), g.textPrimary);
      expect(dot('Priority'), findsNothing);
      for (final i in [Icons.flag_rounded, Icons.expand_more_rounded]) {
        expect(
          tester
              .widget<Icon>(
                find.descendant(of: menu('Priority'), matching: find.byIcon(i)),
              )
              .color,
          g.textSecondary,
          reason: 'off: $i',
        );
      }

      await tester.tap(menu('Priority'));
      await settleApp(tester);
      await tester.tap(find.text('High').last);
      await settleApp(tester);

      // On: the label shows the chosen value and a dot sits before the
      // chevron; label, icons and dot are in the text colour (accent on the
      // accent tint is hard to read), the tint and border add to that.
      final box = pill(tester, menu('High'));
      expect(box.color, g.accent.withValues(alpha: 0.14));
      expect(
        (box.border! as Border).top.color,
        g.accent.withValues(alpha: 0.4),
      );
      expect(menuLabel('High'), g.textPrimary);
      expect(dot('High'), findsOneWidget);
      expect(
        (tester.widget<Container>(dot('High')).decoration! as BoxDecoration)
            .color,
        g.textPrimary,
      );
      for (final i in [Icons.flag_rounded, Icons.expand_more_rounded]) {
        expect(
          tester
              .widget<Icon>(
                find.descendant(of: menu('High'), matching: find.byIcon(i)),
              )
              .color,
          g.textPrimary,
          reason: '$i',
        );
      }

      // The Sort menu is never a filter, and Completed has its tick: no dot.
      final sort = find.widgetWithText(
        PopupMenuButton<TaskSort>,
        'Sort: Manual',
      );
      expect(
        find.descendant(
          of: sort,
          matching: find.byKey(const Key('filter-active-dot')),
        ),
        findsNothing,
      );
      await tester.tap(completed);
      await settleApp(tester);
      expect(icon(Icons.check_circle_rounded), findsOneWidget);
      expect(
        tester.widget<Icon>(icon(Icons.check_circle_rounded)).color,
        g.textPrimary,
        reason: 'the tick is in the label colour',
      );
      expect(
        find.descendant(
          of: completed,
          matching: find.byKey(const Key('filter-active-dot')),
        ),
        findsNothing,
      );
    });
  }

  testWidgets('a focused filter pill shows the focus outline round its '
      'rounded shape', (tester) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    final g = tester.element(completed).glass;
    final priority = find.widgetWithText(PopupMenuButton<Object>, 'Priority');
    final pills = {
      'Completed': find.descendant(
        of: completed,
        matching: find.byType(InkWell),
      ),
      'Priority': find.descendant(of: priority, matching: find.byType(InkWell)),
    };
    // What the pill's shared FocusRing draws over it.
    Decoration ring(Finder inkWell) => tester
        .widget<DecoratedBox>(
          find
              .descendant(
                of: find.descendant(
                  of: inkWell,
                  matching: find.byType(FocusRing),
                ),
                matching: find.byType(DecoratedBox),
              )
              .first,
        )
        .decoration;
    const atRest = BoxDecoration();

    for (final MapEntry(key: name, value: inkWell) in pills.entries) {
      // The highlight follows the pill's corners, not a square.
      expect(
        tester.widget<InkWell>(inkWell).borderRadius,
        BorderRadius.circular(Radii.sm),
        reason: name,
      );
      expect(ring(inkWell), atRest, reason: '$name at rest');
      Focus.of(
        tester.element(
          find.descendant(of: inkWell, matching: find.byType(Container)).first,
        ),
      ).requestFocus();
      // Focus moves in a microtask after this frame; the pill redraws in
      // the next.
      await tester.pump();
      await tester.pump();
      expect(
        ring(inkWell),
        ShapeDecoration(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.sm),
            side: AppTheme.focusRingSide(g),
          ),
        ),
        reason: '$name focused',
      );
    }
    // Focus moved on: the first pill is back at rest.
    expect(ring(pills['Completed']!), atRest);
  });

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
