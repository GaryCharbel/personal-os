import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/app/shell/right_panel.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// The app's clock, moved by the test.
class _FakeClock extends Notifier<DateTime> {
  @override
  DateTime build() => DateTime(2026, 3, 17, 23, 58);

  void set(DateTime at) => state = at;
}

final _fakeClockProvider = NotifierProvider<_FakeClock, DateTime>(
  _FakeClock.new,
);

/// Date wording ("Today", "Tomorrow") follows the app's clock and changes
/// at midnight while the page stays open.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late TaskRepository repo;

  // Just before midnight on the 17th; the task is due on the 18th.
  final tomorrow = DateTime(2026, 3, 18);

  setUp(() async {
    db = newTestDatabase();
    repo = TaskRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_date_wording_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> pumpApp(WidgetTester tester) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/tasks',
    overrides: [
      nowProvider.overrideWith((ref) => ref.watch(_fakeClockProvider)),
    ],
  );

  Future<void> seed(WidgetTester tester) async => tester.runAsync(
    () => repo.create(
      title: 'Pay invoice',
      environment: LifeEnvironment.work,
      startDate: tomorrow,
      dueAt: tomorrow,
    ),
  );

  Future<void> passMidnight(WidgetTester tester) async {
    ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    ).read(_fakeClockProvider.notifier).set(DateTime(2026, 3, 18, 0, 1));
    await settleApp(tester);
  }

  testWidgets('task details: "Tomorrow" becomes "Today" at midnight', (
    tester,
  ) async {
    await seed(tester);
    await pumpApp(tester);
    await tester.tap(find.text('Pay invoice').first);
    await settleApp(tester);

    final due = find.byKey(const Key('due-date'));
    Finder inPanel(String text) =>
        find.descendant(of: find.byType(RightPanel), matching: find.text(text));
    expect(
      find.descendant(of: due, matching: find.text('Tomorrow')),
      findsOneWidget,
    );
    // The start date reads "Tomorrow" too.
    expect(inPanel('Tomorrow'), findsNWidgets(2));

    await passMidnight(tester);
    expect(
      find.descendant(of: due, matching: find.text('Today')),
      findsOneWidget,
    );
    expect(inPanel('Today'), findsNWidgets(2));
    expect(inPanel('Tomorrow'), findsNothing);
  });

  testWidgets('day card: "Today" becomes "Yesterday" at midnight', (
    tester,
  ) async {
    await pumpApp(tester);
    final card = find.byKey(const Key('day-tasks'));
    expect(
      find.descendant(of: card, matching: find.text('Today')),
      findsOneWidget,
    );

    await passMidnight(tester);
    expect(
      find.descendant(of: card, matching: find.text('Yesterday')),
      findsOneWidget,
    );
  });

  testWidgets('timeline: the start date follows the app clock', (tester) async {
    await seed(tester);
    await pumpApp(tester);
    await tester.tap(find.bySemanticsLabel('Timeline'));
    await settleApp(tester);
    expect(
      find.bySemanticsLabel(RegExp('starts Tomorrow, due Tomorrow')),
      findsOneWidget,
    );

    await passMidnight(tester);
    expect(
      find.bySemanticsLabel(RegExp('starts Today, due Today')),
      findsOneWidget,
    );
  });
}
