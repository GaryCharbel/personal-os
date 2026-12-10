import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/startup/startup_failed_app.dart';

void main() {
  testWidgets('a failed start explains what happened and what to do', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const StartupFailedApp(error: 'FileSystemException: settings locked'),
    );
    await tester.pump();

    expect(find.text("Personal OS couldn't start"), findsOneWidget);
    expect(find.textContaining('settings locked'), findsOneWidget);
    expect(
      find.textContaining('Your data has not been changed'),
      findsOneWidget,
    );
    expect(find.text('Quit'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'no overflow at 1100x700');
  });
}
