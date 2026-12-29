import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/sections.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/app/shell/sidebar.dart';
import 'package:personal_os/data/db/app_database.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// The sidebar's list of pages at small windows and large text: the page
/// that is open is scrolled into view, and a fade at an edge shows there is
/// more to scroll to.
void main() {
  late AppDatabase db;
  late Directory tmp;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_sidebar_fold');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1100, 700),
    String location = '/tasks',
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    size: size,
    location: location,
  );

  Finder list() => find
      .descendant(of: find.byType(Sidebar), matching: find.byType(Scrollable))
      .first;
  ScrollPosition position(WidgetTester tester) =>
      tester.state<ScrollableState>(list()).position;
  Finder item(String label) =>
      find.descendant(of: find.byType(Sidebar), matching: find.text(label));

  /// How strong the fade at that edge is aiming to be (0 none, 1 full).
  double fade(WidgetTester tester, String edge) => tester
      .widget<TweenAnimationBuilder<double>>(
        find.byKey(ValueKey('sidebar-fade-$edge')),
      )
      .tween
      .end!;

  /// Whether the whole of [label]'s row is inside the visible list.
  bool inView(WidgetTester tester, String label) {
    final f = item(label);
    if (f.evaluate().isEmpty) return false;
    final view = tester.getRect(list());
    final row = tester.getRect(f);
    return row.top >= view.top - 0.5 && row.bottom <= view.bottom + 0.5;
  }

  void go(WidgetTester tester, String path) =>
      GoRouter.of(tester.element(find.byType(AppShell))).go(path);

  String location(WidgetTester tester) => GoRouter.of(
    tester.element(find.byType(AppShell)),
  ).routerDelegate.currentConfiguration.uri.path;

  testWidgets('at 1100x700 Archive is reached by scrolling, with a fade '
      'at the bottom until the end', (tester) async {
    await pump(tester);
    expect(tester.takeException(), isNull);
    expect(position(tester).maxScrollExtent, greaterThan(0));
    expect(inView(tester, 'Archive'), isFalse);
    expect(fade(tester, 'bottom'), 1);
    expect(fade(tester, 'top'), 0);

    // Scroll down a bit at a time: the bottom fade stays until the end.
    while (position(tester).extentAfter > 0) {
      await tester.drag(list(), const Offset(0, -30));
      await tester.pumpAndSettle();
      if (position(tester).extentAfter > 0.5) {
        expect(fade(tester, 'bottom'), 1);
      }
    }
    expect(fade(tester, 'bottom'), 0);
    expect(fade(tester, 'top'), 1);
    expect(inView(tester, 'Archive'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('going to Archive scrolls it into view, and back up for a '
      'page at the top', (tester) async {
    await pump(tester);
    expect(inView(tester, 'Archive'), isFalse);
    go(tester, '/archive');
    await settleApp(tester);
    expect(inView(tester, 'Archive'), isTrue);

    go(tester, '/overview');
    await settleApp(tester);
    expect(inView(tester, 'Overview'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening the app on Archive shows it', (tester) async {
    await pump(tester, location: '/archive');
    expect(inView(tester, 'Archive'), isTrue);
  });

  testWidgets('when the window gets shorter the open page stays in view', (
    tester,
  ) async {
    await pump(tester, size: const Size(1100, 1000), location: '/archive');
    expect(inView(tester, 'Archive'), isTrue);
    tester.view.physicalSize = const Size(1100, 700);
    await settleApp(tester);
    expect(inView(tester, 'Archive'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('at 1600x1000 no fade shows', (tester) async {
    await pump(tester, size: const Size(1600, 1000));
    expect(position(tester).maxScrollExtent, 0);
    expect(fade(tester, 'bottom'), 0);
    expect(fade(tester, 'top'), 0);
  });

  testWidgets('at double text size the open page is in view', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, location: '/archive');
    expect(inView(tester, 'Archive'), isTrue);
    go(tester, '/focus');
    await settleApp(tester);
    expect(inView(tester, 'Focus'), isTrue);
    go(tester, '/overview');
    await settleApp(tester);
    expect(inView(tester, 'Overview'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a click on a page under the fade still opens it', (
    tester,
  ) async {
    await pump(tester);
    expect(fade(tester, 'bottom'), 1);
    // A point inside the faded strip at the bottom of the list.
    final view = tester.getRect(list());
    final point = Offset(view.center.dx, view.bottom - 6);
    // The page rows in the list: each label inside a tap area.
    final under = find
        .descendant(of: list(), matching: find.byType(GestureDetector))
        .evaluate()
        .where(
          (row) => tester.getRect(find.byWidget(row.widget)).contains(point),
        )
        .map(
          (row) => find
              .descendant(
                of: find.byWidget(row.widget),
                matching: find.byType(Text),
              )
              .evaluate()
              .map((e) => (e.widget as Text).data)
              .firstWhere((t) => appSections.any((s) => s.label == t))!,
        )
        .toSet()
        .toList();
    expect(under, hasLength(1), reason: 'one page row is under the fade');
    await tester.tapAt(point);
    await settleApp(tester);
    expect(location(tester), isNot('/tasks'));
    expect(
      tester
          .widget<Text>(item(under.single))
          .style
          ?.fontWeight, // the open page's label is bold
      FontWeight.w700,
    );
  });
}
