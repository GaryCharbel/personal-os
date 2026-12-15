import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/widgets/common.dart';

void main() {
  // Flutter keeps a SnackBar that has an action on screen until it is
  // dismissed. Toasts with Undo must still go away after their duration.
  Future<BuildContext> host(WidgetTester tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              ctx = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return ctx;
  }

  testWidgets('a toast with Undo disappears after its duration', (
    tester,
  ) async {
    final context = await host(tester);
    Toast.success(
      context,
      'Task completed.',
      action: SnackBarAction(label: 'Undo', onPressed: () {}),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Task completed.'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Task completed.'), findsNothing);
  });

  testWidgets('an undo toast reported through the messenger also goes away', (
    tester,
  ) async {
    final context = await host(tester);
    Toast.successOn(
      ScaffoldMessenger.of(context),
      'Deleted.',
      action: SnackBarAction(label: 'Undo', onPressed: () {}),
      undo: true,
    );
    // The duration counts from the end of the entrance animation.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Deleted.'), findsOneWidget, reason: 'stays 6 s');

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Deleted.'), findsNothing);
  });
}
