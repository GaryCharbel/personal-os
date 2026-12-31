import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/core/theme/app_theme.dart';
import 'package:personal_os/core/utils/dates.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/core/widgets/glass.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/models/recurrence_rule.dart';
import 'package:personal_os/features/reminders/presentation/reminders_screen.dart';
import 'package:personal_os/features/tasks/presentation/task_detail_panel.dart';
import 'package:personal_os/services/notification_service.dart';

import '../helpers/app_harness.dart';
import '../helpers/contrast.dart';
import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late ReminderRepository reminders;
  late TaskRepository tasks;

  setUp(() async {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    reminders = ReminderRepository(db, activity);
    tasks = TaskRepository(db, activity);
    tmp = await Directory.systemTemp.createTemp('pos_reminders_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  final today = DateTime.now().startOfDay;

  Future<void> open(
    WidgetTester tester, {
    Size? size,
    AppSettings settings = const AppSettings(),
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    location: '/reminders',
    size: size ?? const Size(1440, 900),
    settings: settings,
  );

  Future<Reminder> get(WidgetTester tester, String id) async =>
      (await tester.runAsync<Reminder?>(() => reminders.getReminder(id)))!;

  testWidgets('nothing yet: says how to add one', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('reminders-empty')), findsOneWidget);
  });

  testWidgets('grouped: what went off needs attention; the rest is coming', (
    tester,
  ) async {
    await reminders.create(
      title: 'Call the bank',
      environment: LifeEnvironment.personal,
      remindAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    await reminders.create(
      title: 'Book the dentist',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(3).add(const Duration(hours: 9)),
    );
    await open(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reminders-group-attention')),
        matching: find.text('Call the bank'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reminders-group-upcoming')),
        matching: find.text('Book the dentist'),
      ),
      findsOneWidget,
    );
  });

  // The default glass and none at all (the palest card).
  for (final glass in [const AppSettings().glassIntensity, 0.0]) {
    testWidgets('the count on the amber attention card reads on its tint '
        '(light theme, glass $glass)', (tester) async {
      await reminders.create(
        title: 'Call the bank',
        environment: LifeEnvironment.personal,
        remindAt: DateTime.now().subtract(const Duration(hours: 1)),
      );
      await open(
        tester,
        settings: AppSettings(
          themeMode: AppThemeMode.light,
          glassIntensity: glass,
        ),
      );
      final card = find.byKey(const ValueKey('reminders-group-attention'));
      expect(tester.widget<GlassCard>(card).accent, AppPalette.warning);
      // Against the card's amber tint as painted there, the card and the
      // pill's own tint under every page glow at once.
      expectReadablePill(
        tester,
        '1',
        within: find.descendant(of: card, matching: find.byType(Pill)),
      );
    });
  }

  testWidgets('done, with Undo; snooze; dismiss; delete with Undo', (
    tester,
  ) async {
    final a = await reminders.create(
      title: 'Water plants',
      environment: LifeEnvironment.personal,
      remindAt: DateTime.now().subtract(const Duration(minutes: 30)),
    );
    final b = await reminders.create(
      title: 'Stretch',
      environment: LifeEnvironment.personal,
      remindAt: DateTime.now().subtract(const Duration(minutes: 10)),
    );
    await open(tester);

    await tester.tap(find.byKey(ValueKey('reminder-done-$a')));
    await settleApp(tester);
    expect((await get(tester, a)).status, ReminderStatus.completed);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect((await get(tester, a)).status, ReminderStatus.active);

    await tester.tap(find.byKey(ValueKey('reminder-snooze-$b')));
    await settleApp(tester);
    await tester.tap(find.text('15 minutes').last);
    await settleApp(tester);
    expect((await get(tester, b)).snoozedUntil, isNotNull);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reminders-group-snoozed')),
        matching: find.text('Stretch'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(ValueKey('reminder-dismiss-$a')));
    await settleApp(tester);
    expect((await get(tester, a)).status, ReminderStatus.dismissed);

    await tester.tap(find.byKey(ValueKey('reminder-delete-$b')));
    await settleApp(tester);
    expect((await get(tester, b)).deletedAt, isNotNull);
    expect(find.text('Stretch'), findsNothing);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    expect(find.text('Stretch'), findsOneWidget);
  });

  testWidgets('a task moved to the other side: its reminder shows on that '
      'side', (tester) async {
    final task = await tasks.create(
      title: 'Website relaunch',
      environment: LifeEnvironment.work,
    );
    await reminders.create(
      title: 'Send the brief',
      environment: LifeEnvironment.work,
      remindAt: today.addDays(2).add(const Duration(hours: 9)),
      taskId: task,
    );
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );
    void view(EnvironmentFilter f) =>
        container.read(environmentFilterProvider.notifier).set(f);
    view(EnvironmentFilter.work);
    await settleApp(tester);
    expect(find.text('Send the brief'), findsOneWidget);

    await tester.runAsync(
      () => container.read(taskRepositoryProvider).moveToEnvironment([
        task,
      ], LifeEnvironment.personal),
    );
    await settleApp(tester);
    expect(find.text('Send the brief'), findsNothing);
    view(EnvironmentFilter.personal);
    await settleApp(tester);
    expect(find.text('Send the brief'), findsOneWidget);
  });

  testWidgets('deleted just before its time, Undo just after: it still goes '
      'off', (tester) async {
    // The reminders' own clock: 9:59:58 at the delete, 10:00:02 at Undo.
    var clock = DateTime(2030, 3, 4, 9, 59, 58);
    final timed = ReminderRepository(
      db,
      ActivityRepository(db),
      clock: () => clock,
    );
    final due = DateTime(2030, 3, 4, 10);
    final id = await timed.create(
      title: 'Join the call',
      environment: LifeEnvironment.work,
      remindAt: due,
    );
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/reminders',
      overrides: [reminderRepositoryProvider.overrideWithValue(timed)],
    );
    await tester.tap(find.byKey(ValueKey('reminder-delete-$id')));
    await settleApp(tester);
    expect((await get(tester, id)).deletedAt, isNotNull);
    clock = DateTime(2030, 3, 4, 10, 0, 2);
    await tester.tap(find.text('Undo'));
    await settleApp(tester);
    final back = await get(tester, id);
    expect(back.deletedAt, isNull);
    expect(ReminderRepository.nextFireTime(back), due);
  });

  testWidgets('each kind gets the actions that make sense for it', (
    tester,
  ) async {
    final events = EventRepository(
      db,
      ActivityRepository(db),
      reminders: reminders,
    );
    final coming = await reminders.create(
      title: 'Book the dentist',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(3).add(const Duration(hours: 9)),
    );
    final repeating = await reminders.create(
      title: 'Water plants',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(1).add(const Duration(hours: 8)),
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
    );
    final eventId = await events.create(
      title: 'Design review',
      environment: LifeEnvironment.work,
      startAt: today.addDays(2).add(const Duration(hours: 15)),
      endAt: today.addDays(2).add(const Duration(hours: 16)),
      reminderMinutesBefore: 30,
    );
    final ofEvent = (await (db.select(
      db.reminders,
    )..where((r) => r.eventId.equals(eventId))).get()).single.id;
    await open(tester);
    Finder key(String what, String id) =>
        find.byKey(ValueKey('reminder-$what-$id'));

    // Still coming: nothing to snooze yet (it would go off twice).
    expect(key('snooze', coming), findsNothing);
    expect(key('dismiss', coming), findsOneWidget);
    expect(key('delete', coming), findsOneWidget);
    // An event's reminder is removed in the event, not deleted here.
    expect(key('delete', ofEvent).hitTestable(), findsNothing);
    expect(key('open', ofEvent), findsOneWidget);
    // A repeating one is skipped, not dismissed: it really moves on.
    expect(key('dismiss', repeating), findsNothing);
    await tester.tap(key('skip', repeating));
    await settleApp(tester);
    expect(
      (await get(tester, repeating)).remindAt.toLocal(),
      today.addDays(2).add(const Duration(hours: 8)),
    );
    expect(find.textContaining('Skipped.'), findsOneWidget);

    // Done ones can be brought back.
    await tester.tap(key('done', coming));
    await settleApp(tester);
    expect(key('done', coming), findsNothing);
    await tester.tap(key('restore', coming));
    await settleApp(tester);
    expect((await get(tester, coming)).status, ReminderStatus.active);
    expect(key('done', coming), findsOneWidget);
  });

  testWidgets('a new reminder: the button or N; it needs a name', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('reminders-new')));
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-editor')), findsOneWidget);
    // No name: says so, stays open, saves nothing.
    await tester.tap(find.byKey(const Key('reminder-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-problem')), findsOneWidget);
    expect(
      await tester.runAsync(() => reminders.watchManageable().first),
      isEmpty,
    );
    // The problem clears as it's fixed.
    await tester.enterText(find.byKey(const Key('reminder-title')), 'Call Sam');
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-problem')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('reminder-notes')),
      'About Friday',
    );
    await tester.tap(find.byKey(const Key('reminder-save')));
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-editor')), findsNothing);
    final saved = (await tester.runAsync(
      () => reminders.watchManageable().first,
    ))!.single;
    expect(saved.title, 'Call Sam');
    expect(saved.notes, 'About Friday');
    expect(saved.type, ReminderType.oneTime);
    // The next full hour, on the side being viewed (All: Personal).
    final now = DateTime.now();
    expect(
      saved.remindAt.toLocal(),
      DateTime(now.year, now.month, now.day, now.hour + 1),
    );
    expect(saved.environment, LifeEnvironment.personal);
    expect(find.text('Call Sam'), findsOneWidget);
    expect(find.textContaining('Reminder set'), findsOneWidget);

    // N opens it too; Escape leaves without saving.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(find.text('New reminder'), findsWidgets);
    expect(find.byKey(const Key('reminder-editor')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-editor')), findsNothing);
  });

  testWidgets('click one to change it: what it says, without moving it', (
    tester,
  ) async {
    final id = await reminders.create(
      title: 'Call the bank',
      environment: LifeEnvironment.personal,
      remindAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    final before = await get(tester, id);
    await open(tester);
    await tester.tap(find.byKey(ValueKey('reminder-edit-$id')));
    await settleApp(tester);
    expect(find.text('Edit reminder'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('reminder-title')),
      'Call the bank about the card',
    );
    // Ctrl+Enter saves.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-editor')), findsNothing);
    final after = await get(tester, id);
    expect(after.title, 'Call the bank about the card');
    // Its time passed, and that's fine: it's still waiting where it was.
    expect(after.remindAt, before.remindAt);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reminders-group-attention')),
        matching: find.text('Call the bank about the card'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("an event's reminder opens its event to change it", (
    tester,
  ) async {
    final events = EventRepository(
      db,
      ActivityRepository(db),
      reminders: reminders,
    );
    final eventId = await events.create(
      title: 'Design review',
      environment: LifeEnvironment.work,
      startAt: today.addDays(2).add(const Duration(hours: 15)),
      endAt: today.addDays(2).add(const Duration(hours: 16)),
      reminderMinutesBefore: 30,
    );
    final ofEvent = (await (db.select(
      db.reminders,
    )..where((r) => r.eventId.equals(eventId))).get()).single.id;
    await open(tester);
    await tester.tap(find.byKey(ValueKey('reminder-edit-$ofEvent')));
    await settleApp(tester);
    expect(find.byKey(const Key('event-editor')), findsOneWidget);
    expect(find.byKey(const Key('reminder-editor')), findsNothing);
  });

  testWidgets("a task's reminder: no repeat to set; Enter in the name saves", (
    tester,
  ) async {
    final taskId = await tasks.create(
      title: 'Renew passport',
      environment: LifeEnvironment.personal,
    );
    final ofTask = await reminders.create(
      title: 'Renew passport',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(2).add(const Duration(hours: 9)),
      taskId: taskId,
    );
    final plain = await reminders.create(
      title: 'Call mum',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(1).add(const Duration(hours: 19)),
    );
    await open(tester);
    await tester.tap(find.byKey(ValueKey('reminder-edit-$ofTask')));
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-repeat')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await settleApp(tester);

    await tester.tap(find.byKey(ValueKey('reminder-edit-$plain')));
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-repeat')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('reminder-title')),
      'Call mum back',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-editor')), findsNothing);
    expect((await get(tester, plain)).title, 'Call mum back');
  });

  testWidgets('the editor fits 1100x700', (tester) async {
    await open(tester, size: const Size(1100, 700));
    await tester.tap(find.byKey(const Key('reminders-new')));
    await settleApp(tester);
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const Key('reminder-save')).hitTestable(),
      findsOneWidget,
    );
  });

  group("a notification's Open", () {
    // What the notification does: its action reaches the scheduler.
    Future<void> openFromNotification(WidgetTester tester, String id) async {
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      );
      unawaited(
        container
            .read(reminderSchedulerProvider)
            .handleAction(NotificationAction(NotificationActionKind.open, id)),
      );
      await settleApp(tester);
    }

    testWidgets("from another page: the Reminders page, at the reminder's "
        'task', (tester) async {
      final taskId = await tasks.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
      );
      final id = await reminders.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
        remindAt: today.addDays(2).add(const Duration(hours: 9)),
        taskId: taskId,
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/overview');
      expect(find.byType(RemindersScreen), findsNothing);
      await openFromNotification(tester, id);
      expect(find.byType(RemindersScreen), findsOneWidget);
      expect(find.byType(TaskDetailPanel), findsOneWidget);
    });

    testWidgets("an event's reminder opens its event", (tester) async {
      final events = EventRepository(
        db,
        ActivityRepository(db),
        reminders: reminders,
      );
      final eventId = await events.create(
        title: 'Design review',
        environment: LifeEnvironment.work,
        startAt: today.addDays(2).add(const Duration(hours: 15)),
        endAt: today.addDays(2).add(const Duration(hours: 16)),
        reminderMinutesBefore: 30,
      );
      final id = (await (db.select(
        db.reminders,
      )..where((r) => r.eventId.equals(eventId))).get()).single.id;
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
      await openFromNotification(tester, id);
      expect(find.byType(RemindersScreen), findsOneWidget);
      expect(find.byKey(const Key('event-editor')), findsOneWidget);
    });

    testWidgets('a plain one, already on the page: it is right there, and '
        'nothing else opens; the next one still works', (tester) async {
      final plain = await reminders.create(
        title: 'Call mum',
        environment: LifeEnvironment.personal,
        remindAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      final taskId = await tasks.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
      );
      final ofTask = await reminders.create(
        title: 'Renew passport',
        environment: LifeEnvironment.personal,
        remindAt: today.addDays(2).add(const Duration(hours: 9)),
        taskId: taskId,
      );
      await open(tester);
      await openFromNotification(tester, plain);
      expect(find.byType(RemindersScreen), findsOneWidget);
      expect(find.text('Call mum'), findsOneWidget);
      expect(find.byType(TaskDetailPanel), findsNothing);
      expect(find.byKey(const Key('reminder-editor')), findsNothing);
      await openFromNotification(tester, ofTask);
      expect(find.byType(TaskDetailPanel), findsOneWidget);
    });

    testWidgets('hidden by the Work/Personal view: the view shows '
        'everything, so it is there', (tester) async {
      final id = await reminders.create(
        title: 'Call mum',
        environment: LifeEnvironment.personal,
        remindAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/overview');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      );
      container
          .read(environmentFilterProvider.notifier)
          .set(EnvironmentFilter.work);
      await settleApp(tester);
      await openFromNotification(tester, id);
      expect(container.read(environmentFilterProvider), EnvironmentFilter.all);
      expect(find.text('Call mum'), findsOneWidget);
      // One on the side being viewed leaves the view alone.
      final work = await tester.runAsync(
        () => reminders.create(
          title: 'Weekly update',
          environment: LifeEnvironment.work,
          remindAt: DateTime.now().subtract(const Duration(minutes: 2)),
        ),
      );
      container
          .read(environmentFilterProvider.notifier)
          .set(EnvironmentFilter.work);
      await settleApp(tester);
      await openFromNotification(tester, work!);
      expect(container.read(environmentFilterProvider), EnvironmentFilter.work);
    });

    testWidgets('the missed-reminders summary opens the page; a test '
        "notification doesn't move you", (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/overview');
      await openFromNotification(tester, 'info:');
      expect(find.byType(RemindersScreen), findsNothing);
      await openFromNotification(tester, 'info:reminders');
      expect(find.byType(RemindersScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a request nobody took in time is dropped, not opened out '
        'of nowhere later', (tester) async {
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/overview');
      final requests = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
      ).read(reminderOpenRequestsProvider.notifier);
      unawaited(requests.requestFromOutside('some-reminder'));
      await tester.pump();
      expect(
        requests.take(
          now: DateTime.now().add(
            ReminderOpenRequests.keepFor + const Duration(seconds: 1),
          ),
        ),
        isNull,
      );
      // Handed over once.
      unawaited(requests.requestFromOutside('another'));
      await tester.pump();
      expect(requests.take(), 'another');
      expect(requests.take(), isNull);
      await settleApp(tester);
    });

    testWidgets("one that's been deleted since: the page, and it says so", (
      tester,
    ) async {
      final id = await reminders.create(
        title: 'Gone',
        environment: LifeEnvironment.personal,
        remindAt: today.addDays(1).add(const Duration(hours: 9)),
      );
      await reminders.softDelete(id);
      await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/overview');
      await openFromNotification(tester, id);
      expect(find.byType(RemindersScreen), findsOneWidget);
      expect(find.textContaining('no longer exists'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets("a finished task's reminder isn't listed", (tester) async {
    final taskId = await tasks.create(
      title: 'Renew passport',
      environment: LifeEnvironment.personal,
    );
    await reminders.create(
      title: 'Renew passport',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(2).add(const Duration(hours: 9)),
      taskId: taskId,
    );
    await tasks.setStatus(taskId, TaskStatus.completed);
    await open(tester);
    expect(find.byKey(const Key('reminders-empty')), findsOneWidget);
  });

  testWidgets("a task's reminder opens its task; fits 1100x700", (
    tester,
  ) async {
    final taskId = await tasks.create(
      title: 'Renew passport',
      environment: LifeEnvironment.personal,
    );
    final r = await reminders.create(
      title: 'Renew passport with a long reminder title that must fit',
      environment: LifeEnvironment.personal,
      remindAt: today.addDays(2).add(const Duration(hours: 9)),
      taskId: taskId,
    );
    await open(tester, size: const Size(1100, 700));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(ValueKey('reminder-open-$r')));
    await settleApp(tester);
    expect(find.byType(TaskDetailPanel), findsOneWidget);
  });
}
