import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/activity_repository.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/data/repositories/task_repository.dart';
import 'package:personal_os/features/tasks/presentation/task_detail_panel.dart';

import '../helpers/app_harness.dart';
import '../helpers/test_db.dart';

/// Things that used to need the mouse: the round checkbox where nothing
/// else ticks it, and a tag's remove pill.
void main() {
  late AppDatabase db;
  late Directory tmp;
  late ProjectRepository projects;
  late TaskRepository tasks;

  setUp(() async {
    db = newTestDatabase();
    final activity = ActivityRepository(db);
    projects = ProjectRepository(db, activity);
    tasks = TaskRepository(db, activity);
    tmp = await Directory.systemTemp.createTemp('pos_keys_test');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// Presses Tab until the keyboard is on (or inside) [target].
  Future<void> tabTo(WidgetTester tester, Finder target) async {
    bool there() {
      final focused = FocusManager.instance.primaryFocus?.context;
      // (scrolled out of the list: it isn't built, so it isn't focused)
      if (focused == null || target.evaluate().isEmpty) return false;
      final wanted = tester.element(target);
      if (focused == wanted) return true;
      var found = false;
      focused.visitAncestorElements((e) {
        found = e == wanted;
        return !found;
      });
      return found;
    }

    for (var i = 0; i < 120 && !there(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(there(), isTrue, reason: 'Tab never reached $target');
  }

  testWidgets('a project’s tag is removed with Tab and Enter', (tester) async {
    final id = await projects.create(
      name: 'Website',
      environment: LifeEnvironment.work,
    );
    await projects.addTag(id, 'client');
    final tag = (await db.select(db.tags).get()).single;
    await pumpPersonalOs(
      tester,
      db: db,
      dataDir: tmp,
      location: '/projects?id=$id',
    );
    final pill = find.byKey(ValueKey('project-tag-${tag.id}'));
    await tester.scrollUntilVisible(
      pill,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('project-dashboard')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await settleApp(tester);
    await tabTo(tester, pill);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(pill, findsNothing);
    expect(
      await tester.runAsync(() => projects.watchProjectTags(id).first),
      isEmpty,
    );
  });

  testWidgets('a task is completed from its details with Tab and Space', (
    tester,
  ) async {
    final id = await tasks.create(
      title: 'Send invoice',
      environment: LifeEnvironment.work,
    );
    await pumpPersonalOs(tester, db: db, dataDir: tmp, location: '/tasks');
    await tester.tap(find.text('Send invoice'));
    await settleApp(tester);
    final check = find.descendant(
      of: find.byType(TaskDetailPanel),
      matching: find.byWidgetPredicate(
        (w) => w is AnimatedCheck && w.semanticLabel == 'Complete',
      ),
    );
    await tabTo(tester, check);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settleApp(tester);
    final task = await tester.runAsync(() => tasks.getTask(id));
    expect(task!.status, TaskStatus.completed);
  });
}
