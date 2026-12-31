import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/event_repository.dart';
import 'package:personal_os/data/repositories/reminder_repository.dart';
import 'package:personal_os/features/capture/presentation/quick_capture_dialog.dart';
import 'package:personal_os/features/reminders/presentation/reminders_screen.dart';
import 'package:personal_os/services/notification_service.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// A dialog keeps the keyboard while the app goes to another page under
/// it (a notification's Open), and the page it went to waits behind it.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late ReminderRepository reminders;

  setUp(() async {
    db = newTestDatabase();
    reminders = ReminderRepository(db, ActivityRepository(db));
    tmp = await Directory.systemTemp.createTemp('pos_dialog_keyboard_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// A reminder about an event, a long way off (its Open opens the event).
  Future<String> eventReminder() async {
    final events = EventRepository(
      db,
      ActivityRepository(db),
      reminders: reminders,
    );
    final eventId = await events.create(
      title: 'Design review',
      environment: LifeEnvironment.work,
      startAt: DateTime(2030, 5, 6, 15),
      endAt: DateTime(2030, 5, 6, 16),
      reminderMinutesBefore: 30,
    );
    return (await (db.select(
      db.reminders,
    )..where((r) => r.eventId.equals(eventId))).get()).single.id;
  }

  /// The quick capture box (it adds a task), opened on Tasks, with
  /// [typed] in it.
  Future<void> openCapture(WidgetTester tester, String typed) async {
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await tester.tap(find.byKey(const Key('open-quick-capture')));
    await settleApp(tester);
    await tester.enterText(find.byKey(const Key('capture-field')), typed);
    await settleApp(tester);
  }

  /// What a notification's Open does: the app goes to Reminders.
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

  /// Whether the keyboard is inside the widget keyed [key].
  bool focusIn(Key key) {
    final at = FocusManager.instance.primaryFocus?.context;
    if (at == null) return false;
    if (at.widget.key == key) return true;
    var found = false;
    at.visitAncestorElements((e) {
      found = e.widget.key == key;
      return !found;
    });
    return found;
  }

  bool focusInCapture() =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<QuickCaptureDialog>() !=
      null;

  Future<void> tabs(WidgetTester tester, bool Function() stays) async {
    for (final shift in [false, true]) {
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settleApp(tester);
        expect(stays(), isTrue, reason: '${shift ? 'Shift+' : ''}Tab left');
      }
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }
  }

  testWidgets('a page opened under the box: the box keeps the keyboard and '
      'what was typed; the page waits behind it', (tester) async {
    final id = await reminders.create(
      title: 'Call Sam',
      environment: LifeEnvironment.personal,
      remindAt: DateTime(2030, 5, 6, 9),
    );
    await openCapture(tester, 'Book the venue');
    expect(focusIn(const Key('capture-field')), isTrue);

    await openFromNotification(tester, id);
    expect(find.byType(RemindersScreen), findsOneWidget);
    expect(find.byType(QuickCaptureDialog), findsOneWidget);
    // Still in the box's field, with what was typed.
    expect(
      focusIn(const Key('capture-field')),
      isTrue,
      reason: 'the page underneath took the keyboard',
    );
    final field = find.byKey(const Key('capture-field'));
    expect(tester.widget<TextField>(field).controller!.text, 'Book the venue');
    // Typing goes on in the field.
    tester.testTextInput.enterText('Book the venue for Friday');
    await settleApp(tester);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'Book the venue for Friday',
    );
    // The page's N does nothing behind it.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-editor')), findsNothing);
    // Tab goes round the box only.
    await tabs(tester, focusInCapture);
    expect(find.byKey(const Key('reminder-editor')), findsNothing);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'Book the venue for Friday',
    );
  });

  testWidgets('a dialog on top of the box keeps the keyboard too; closing '
      'both gives it back to the page', (tester) async {
    final id = await reminders.create(
      title: 'Call Sam',
      environment: LifeEnvironment.personal,
      remindAt: DateTime(2030, 5, 6, 9),
    );
    await openCapture(tester, 'Book the venue');
    await openFromNotification(tester, id);
    expect(find.byType(RemindersScreen), findsOneWidget);

    // Esc with something typed asks first: a second dialog on top.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(find.byKey(const Key('discard-prompt')), findsOneWidget);
    expect(focusIn(const Key('discard-keep')), isTrue);
    // The box below doesn't pull the keyboard back, nor the page.
    await tabs(tester, () => focusIn(const Key('discard-prompt')));
    // Keep editing: back in the box, the text kept.
    await tester.tap(find.byKey(const Key('discard-keep')));
    await settleApp(tester);
    expect(find.byKey(const Key('discard-prompt')), findsNothing);
    expect(focusInCapture(), isTrue);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('capture-field')))
          .controller!
          .text,
      'Book the venue',
    );

    // Closed for good: the page has the keyboard, and N works again.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await settleApp(tester);
    expect(find.byType(QuickCaptureDialog), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<RemindersScreen>(),
      isNotNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await settleApp(tester);
    expect(find.byKey(const Key('reminder-editor')), findsOneWidget);
  });

  testWidgets("an event's reminder opened under the box: the event isn't "
      'put over it', (tester) async {
    final id = await eventReminder();
    await openCapture(tester, 'Book the venue');
    await openFromNotification(tester, id);
    expect(find.byType(RemindersScreen), findsOneWidget);
    expect(find.byType(QuickCaptureDialog), findsOneWidget);
    expect(find.byKey(const Key('event-editor')), findsNothing);
    expect(focusIn(const Key('capture-field')), isTrue);
  });
}
