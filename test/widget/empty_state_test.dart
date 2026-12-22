import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/widgets/common.dart';

void main() {
  testWidgets('an empty state measures its true height, so cards beside it '
      'can match it', (tester) async {
    // Wider than the message's 360 px: its text must be measured at 360,
    // where it takes more lines, or IntrinsicHeight cuts the card short.
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(
          dark: true,
          accent: const Color(0xFF4D8DFF),
          glassIntensity: 1,
          blurIntensity: 1,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 556,
              child: IntrinsicHeight(
                child: EmptyState(
                  key: const Key('empty'),
                  compact: true,
                  icon: Icons.repeat_rounded,
                  title: 'No habits yet',
                  message:
                      'Habits you keep are counted here, each against its '
                      'own days.',
                  action: FilledButton(
                    onPressed: () {},
                    child: const Text('Open Habits'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Open Habits'), findsOneWidget);
  });
}
