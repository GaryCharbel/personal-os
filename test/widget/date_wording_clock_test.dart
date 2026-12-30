import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/app/shell/right_panel.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// A year ahead of the real one, so reminders set on the app's clock are
/// still to come by the system clock.
final _year = DateTime.now().year + 1;

/// The app's clock, moved by the test.
class _FakeClock extends Notifier<DateTime> {
  @override
  DateTime build() => DateTime(_year, 3, 17, 23, 58);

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
  final tomorrow = DateTime(_year, 3, 18);

  setUp(() async {
    db = newTestDatabase();
    repo = TaskRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_date_wording_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> pumpApp(WidgetTester tester, {String? location = '/tasks'}) =>
      pumpPersonalOs(
        tester,
        db: db,
        dataDir: tmp,
        location: location,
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

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppShell)));

  Future<void> setClock(WidgetTester tester, DateTime at) async {
    container(tester).read(_fakeClockProvider.notifier).set(at);
    await settleApp(tester);
  }

  Future<void> passMidnight(WidgetTester tester) =>
      setClock(tester, DateTime(_year, 3, 18, 0, 1));

  /// Picks [day] by hand in the side panel's mini calendar.
  Future<void> pickDay(WidgetTester tester, DateTime day) async {
    await tester.tap(
      find.descendant(
        of: find.byType(MiniCalendar),
        matching: find.bySemanticsLabel(
          RegExp('^${RegExp.escape(DateFormat.yMMMMd().format(day))}'),
        ),
      ),
    );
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

  testWidgets('day card: an untouched selection follows to the new day', (
    tester,
  ) async {
    await seed(tester);
    await pumpApp(tester);
    final card = find.byKey(const Key('day-tasks'));
    Finder inCard(String text) =>
        find.descendant(of: card, matching: find.text(text));
    expect(inCard('Today'), findsOneWidget);
    expect(inCard('Pay invoice'), findsNothing, reason: 'due tomorrow');

    await passMidnight(tester);
    expect(container(tester).read(selectedDayProvider), tomorrow);
    expect(inCard('Today'), findsOneWidget);
    expect(inCard('Yesterday'), findsNothing);
    expect(inCard('Pay invoice'), findsOneWidget, reason: 'due on the new day');
  });

  testWidgets('day card: a day picked by hand stays at midnight', (
    tester,
  ) async {
    await pumpApp(tester);
    final picked = DateTime(_year, 3, 20);
    await pickDay(tester, picked);
    expect(container(tester).read(selectedDayProvider), picked);

    await passMidnight(tester);
    expect(container(tester).read(selectedDayProvider), picked);
    expect(
      find.descendant(
        of: find.byKey(const Key('day-tasks')),
        matching: find.text('Today'),
      ),
      findsNothing,
    );
  });

  testWidgets('day card: picking today again makes it follow again', (
    tester,
  ) async {
    await pumpApp(tester);
    await pickDay(tester, DateTime(_year, 3, 20));
    await pickDay(tester, DateTime(_year, 3, 17));

    await passMidnight(tester);
    expect(container(tester).read(selectedDayProvider), tomorrow);
    expect(
      find.descendant(
        of: find.byKey(const Key('day-tasks')),
        matching: find.text('Today'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('mini calendar: turns to the new month at midnight', (
    tester,
  ) async {
    await pumpApp(tester);
    await setClock(tester, DateTime(_year, 3, 31, 23, 58));
    Finder header(String month) => find.descendant(
      of: find.byType(MiniCalendar),
      matching: find.text('$month $_year'),
    );
    expect(header('March'), findsOneWidget);

    await setClock(tester, DateTime(_year, 4, 1, 0, 1));
    expect(container(tester).read(selectedDayProvider), DateTime(_year, 4));
    expect(header('April'), findsOneWidget);
    expect(header('March'), findsNothing);
  });

  testWidgets('mini calendar: keeps the month of a day picked by hand', (
    tester,
  ) async {
    await pumpApp(tester);
    await setClock(tester, DateTime(_year, 3, 31, 23, 58));
    final picked = DateTime(_year, 3, 20);
    await pickDay(tester, picked);

    await setClock(tester, DateTime(_year, 4, 1, 0, 1));
    expect(container(tester).read(selectedDayProvider), picked);
    expect(
      find.descendant(
        of: find.byType(MiniCalendar),
        matching: find.text('March $_year'),
      ),
      findsOneWidget,
      reason: 'the picked day stays on the grid',
    );
  });

  testWidgets('the PC slept over a weekend into the next month', (
    tester,
  ) async {
    await pumpApp(tester);
    await setClock(tester, DateTime(_year, 1, 29, 23, 58));
    await setClock(tester, DateTime(_year, 2, 1, 9));
    expect(container(tester).read(selectedDayProvider), DateTime(_year, 2));
    expect(
      find.descendant(
        of: find.byType(MiniCalendar),
        matching: find.text('February $_year'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('day-tasks')),
        matching: find.text('Today'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('mini calendar: a month turned to by hand stays at midnight', (
    tester,
  ) async {
    await pumpApp(tester);
    await setClock(tester, DateTime(_year, 3, 31, 23, 58));
    await tester.tap(
      find.descendant(
        of: find.byType(MiniCalendar),
        matching: find.byTooltip('Next month'),
      ),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(MiniCalendar),
        matching: find.byTooltip('Next month'),
      ),
    );
    await settleApp(tester);
    Finder header(String month) => find.descendant(
      of: find.byType(MiniCalendar),
      matching: find.text('$month $_year'),
    );
    expect(header('May'), findsOneWidget);

    await setClock(tester, DateTime(_year, 4, 1, 0, 1));
    expect(header('May'), findsOneWidget);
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

  testWidgets('task details: a reminder line follows the app clock', (
    tester,
  ) async {
    final id = (await tester.runAsync(
      () =>
          repo.create(title: 'Pay invoice', environment: LifeEnvironment.work),
    ))!;
    await tester.runAsync(
      () => ReminderRepository(db, ActivityRepository(db)).create(
        title: 'Pay invoice',
        environment: LifeEnvironment.work,
        remindAt: DateTime(_year, 3, 18, 9),
        taskId: id,
      ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Pay invoice').first);
    await settleApp(tester);
    final panel = find.descendant(
      of: find.byType(RightPanel),
      matching: find.byType(Scrollable),
    );
    Finder line(String day) => find.descendant(
      of: find.byType(RightPanel),
      matching: find.textContaining(RegExp('^$day ')),
    );
    await tester.scrollUntilVisible(
      line('Tomorrow'),
      200,
      scrollable: panel.first,
    );
    expect(line('Tomorrow'), findsOneWidget);

    await passMidnight(tester);
    expect(line('Today'), findsOneWidget);
    expect(line('Tomorrow'), findsNothing);
  });

  testWidgets('overview: the due pills and next reminder use the app clock', (
    tester,
  ) async {
    final today = DateTime(_year, 3, 17);
    final once = (await tester.runAsync(
      () => repo.create(
        title: 'Ship the build',
        environment: LifeEnvironment.work,
        dueAt: today,
      ),
    ))!;
    final repeating = (await tester.runAsync(
      () => repo.create(
        title: 'Daily standup',
        environment: LifeEnvironment.work,
        dueAt: today,
        recurrence: RecurrenceRule.daily,
      ),
    ))!;
    await tester.runAsync(
      () => ReminderRepository(db, ActivityRepository(db)).create(
        title: 'Call the bank',
        environment: LifeEnvironment.work,
        remindAt: DateTime(_year, 3, 18, 9),
      ),
    );
    await pumpApp(tester, location: null);

    Finder pill(String id, String text) => find.descendant(
      of: find.byKey(ValueKey('priority-due-$id')),
      matching: find.text(text),
    );
    Finder nextReminder(String day) => find.descendant(
      of: find.byKey(const Key('tile-next-reminder')),
      matching: find.textContaining(RegExp('^$day ')),
    );
    expect(pill(once, 'Today'), findsOneWidget);
    expect(pill(repeating, 'Today'), findsOneWidget);
    expect(nextReminder('Tomorrow'), findsOneWidget);

    await passMidnight(tester);
    expect(nextReminder('Today'), findsOneWidget);
  });

  testWidgets('calendar page: a month on today turns to the new month', (
    tester,
  ) async {
    await pumpApp(tester, location: '/calendar');
    await setClock(tester, DateTime(_year, 3, 31, 23, 58));
    final label = find.byKey(const Key('calendar-month'));
    expect(tester.widget<Text>(label).data, 'March $_year');

    await setClock(tester, DateTime(_year, 4, 1, 0, 1));
    expect(tester.widget<Text>(label).data, 'April $_year');
  });
}
