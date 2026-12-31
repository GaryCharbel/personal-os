import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/services/focus_totals.dart';
import 'package:personal_os/features/analytics/application/analytics.dart';

import '../helpers/test_db.dart';

/// The Analytics page's "Time focused" figures: the finished focus
/// sessions that started in the chosen period, in the current
/// Work/Personal view, added up as the Focus history does.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  // A fixed Wednesday morning: the last 7 days are Thu 12 Mar 00:00 up to,
  // not including, Thu 19 Mar 00:00.
  final today = DateTime(2026, 3, 18, 10);
  // The focus repository's own clock: tests move it by hand.
  var clock = today;

  setUp(() {
    db = newTestDatabase();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        nowProvider.overrideWithValue(today),
        focusClockProvider.overrideWithValue(() => clock),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> session(
    DateTime start,
    int minutes, {
    String? taskId,
    LifeEnvironment env = LifeEnvironment.work,
  }) async {
    final focus = container.read(focusRepositoryProvider);
    clock = start;
    final id = await focus.start(
      mode: FocusMode.stopwatch,
      taskId: taskId,
      env: env,
    );
    clock = start.add(Duration(minutes: minutes));
    await focus.stop(id);
    clock = today;
  }

  /// Sessions around the edges of the last 7 days, and one still running.
  Future<void> seed() async {
    final project = await container
        .read(projectRepositoryProvider)
        .create(name: 'Website relaunch', environment: LifeEnvironment.work);
    final task = await container
        .read(taskRepositoryProvider)
        .create(
          title: 'Write the brief',
          environment: LifeEnvironment.work,
          projectId: project,
        );
    // Started a few minutes before the period and ran into it: it counts
    // for the day it started, so not in the last 7 days.
    await session(DateTime(2026, 3, 11, 23, 50), 30);
    // Right on the first midnight: in.
    await session(DateTime(2026, 3, 12), 20, taskId: task);
    // Across a midnight inside the period: whole, for the day it started.
    await session(
      DateTime(2026, 3, 15, 23, 30),
      75,
      env: LifeEnvironment.personal,
    );
    await session(DateTime(2026, 3, 18, 9), 15, taskId: task);
    // From the period's end on: out.
    await session(DateTime(2026, 3, 19), 5);
    // Still running: out until it stops.
    clock = DateTime(2026, 3, 18, 9, 30);
    await container
        .read(focusRepositoryProvider)
        .start(mode: FocusMode.stopwatch, env: LifeEnvironment.work);
    clock = today;
  }

  Future<FocusTotals> totals() async {
    final sub = container.listen(focusInPeriodProvider, (_, _) {});
    addTearDown(sub.close);
    return container.read(focusInPeriodProvider.future);
  }

  List<(FocusShareKind, String?, int)> rows(List<FocusShare> shares) => [
    for (final s in shares) (s.kind, s.name, s.focused.inMinutes),
  ];

  test('the last 7 days: sessions that started in them, whole', () async {
    await seed();
    final t = await totals();
    expect(t.total, const Duration(minutes: 110));
    expect(t.work, const Duration(minutes: 35));
    expect(t.personal, const Duration(minutes: 75));
    expect(rows(t.byTask), [
      (FocusShareKind.none, null, 75),
      (FocusShareKind.named, 'Write the brief', 35),
    ]);
    expect(rows(t.byProject), [
      (FocusShareKind.none, null, 75),
      (FocusShareKind.named, 'Website relaunch', 35),
    ]);
  });

  test('a longer period reaches the session before the 7 days', () async {
    await seed();
    container
        .read(analyticsPeriodProvider.notifier)
        .set(AnalyticsPeriod.days30);
    final t = await totals();
    expect(t.total, const Duration(minutes: 140));
    expect(t.work, const Duration(minutes: 65));
    expect(rows(t.byTask).first, (FocusShareKind.none, null, 105));
  });

  test('only the side in view; All shows both', () async {
    await seed();
    final view = container.read(environmentFilterProvider.notifier);

    view.set(EnvironmentFilter.work);
    var t = await totals();
    expect(t.total, const Duration(minutes: 35));
    expect(t.personal, Duration.zero);
    expect(rows(t.byTask), [(FocusShareKind.named, 'Write the brief', 35)]);

    view.set(EnvironmentFilter.personal);
    t = await totals();
    expect(t.total, const Duration(minutes: 75));
    expect(t.work, Duration.zero);
    expect(rows(t.byProject), [(FocusShareKind.none, null, 75)]);

    view.set(EnvironmentFilter.all);
    t = await totals();
    expect(t.total, const Duration(minutes: 110));
  });

  test('nothing in the period: empty', () async {
    await session(DateTime(2026, 3, 1, 9), 25);
    final t = await totals();
    expect(t.isEmpty, isTrue);
    expect(t.byTask, isEmpty);
  });
}
