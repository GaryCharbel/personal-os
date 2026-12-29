import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/widgets/common.dart';

void main() {
  // Flutter 3.50 keeps a SnackBar that has an action on screen until it is
  // dismissed. Toasts with Undo must still go away after their duration,
  // except for screen-reader and switch users.
  Future<BuildContext> host(
    WidgetTester tester, {
    bool accessibleNavigation = false,
  }) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(accessibleNavigation: accessibleNavigation),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                ctx = context;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    return ctx;
  }

  SnackBarAction undo() => SnackBarAction(label: 'Undo', onPressed: () {});

  // The duration counts from the end of the entrance animation, so the first
  // second is pumped on its own.
  Future<void> wait(WidgetTester tester, int seconds) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    if (seconds > 1) await tester.pump(Duration(seconds: seconds - 1));
  }

  Future<void> leave(WidgetTester tester, int seconds) async {
    await tester.pump(Duration(seconds: seconds));
    await tester.pumpAndSettle();
  }

  testWidgets('a toast with Undo stays 6 s, then disappears', (tester) async {
    final context = await host(tester);
    Toast.success(context, 'Task completed.', action: undo());
    await wait(tester, 5);
    expect(find.text('Task completed.'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    await leave(tester, 3);
    expect(find.text('Task completed.'), findsNothing);
  });

  testWidgets('an undo toast reported through the messenger also goes away', (
    tester,
  ) async {
    final context = await host(tester);
    Toast.successOn(ScaffoldMessenger.of(context), 'Deleted.', action: undo());
    await wait(tester, 5);
    expect(find.text('Deleted.'), findsOneWidget, reason: 'at least 6 s');

    await leave(tester, 3);
    expect(find.text('Deleted.'), findsNothing);
  });

  testWidgets('a toast without an action leaves after 3 s', (tester) async {
    final context = await host(tester);
    Toast.success(context, 'Saved.');
    await wait(tester, 2);
    expect(find.text('Saved.'), findsOneWidget);

    await leave(tester, 2);
    expect(find.text('Saved.'), findsNothing);
  });

  testWidgets('with accessible navigation, Undo stays until it is used', (
    tester,
  ) async {
    final context = await host(tester, accessibleNavigation: true);
    Toast.success(context, 'Task completed.', action: undo());
    await wait(tester, 10);
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('a box opening takes down a plain toast, never one with an '
      'action', (tester) async {
    final context = await host(tester);
    final messenger = ScaffoldMessenger.of(context);
    Toast.successOn(messenger, 'Saved.');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    Toast.hidePlain(messenger);
    await tester.pumpAndSettle();
    expect(find.text('Saved.'), findsNothing);

    Toast.successOn(messenger, 'Deleted.', action: undo());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    Toast.hidePlain(messenger);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Deleted.'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
  });
}
