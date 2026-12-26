import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/focus_repository.dart';
import 'package:personal_os/features/focus/application/focus.dart';

import '../helpers/test_db.dart';

/// A repository where something else acts on the session at the very
/// moment it is being held: a Stop (and maybe a new Start) lands first.
class _RacingRepository extends FocusRepository {
  _RacingRepository(super.db, {super.clock, required this.startAnother});

  final bool startAnother;
  String? other;

  @override
  Future<bool> hold(String id, DateTime at) async {
    await stop(id);
    if (startAnother) {
      other = await start(mode: FocusMode.stopwatch, env: LifeEnvironment.work);
    }
    return super.hold(id, at);
  }
}

void main() {
  late AppDatabase db;
  var now = DateTime(2026, 5, 4, 9);

  setUp(() {
    db = newTestDatabase();
    now = DateTime(2026, 5, 4, 9);
  });
  tearDown(() => db.close());

  for (final startAnother in [false, true]) {
    test('a session stopped while it is being held raises no question '
        '${startAnother ? '(and a new one started)' : ''}', () async {
      final repo = _RacingRepository(
        db,
        clock: () => now,
        startAnother: startAnother,
      );
      final id = await repo.start(
        mode: FocusMode.pomodoro,
        plannedMinutes: 25,
        env: LifeEnvironment.work,
      );
      now = now.add(const Duration(minutes: 5));
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          focusRepositoryProvider.overrideWithValue(repo),
          focusClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
      // At launch: it's found open, then stopped while being held.
      expect(await container.read(focusRecoveryProvider.future), isNull);
      final saved = await (db.select(
        db.focusSessions,
      )..where((f) => f.id.equals(id))).getSingle();
      expect(saved.endedAt, isNotNull, reason: 'the stop stands');
      if (startAnother) {
        expect((await repo.running())!.session.id, repo.other);
        expect(
          (await repo.running())!.paused,
          isFalse,
          reason: 'the new session is not held',
        );
      }
    });
  }
}
