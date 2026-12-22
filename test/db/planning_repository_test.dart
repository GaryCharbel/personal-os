import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/planning_repository.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late PlanningRepository repo;

  setUp(() {
    db = newTestDatabase();
    repo = PlanningRepository(db);
  });
  tearDown(() => db.close());

  const day = '2026-03-31';

  test('a day with nothing saved has no row', () async {
    expect(await repo.getDay(day), isNull);
    expect(await repo.watchDay(day).first, isNull);
  });

  test('saving a plan creates the day, trimmed, with plannedAt', () async {
    await repo.savePlan(day, intention: '  Ship the release notes  ');
    final r = (await repo.getDay(day))!;
    expect(r.intention, 'Ship the release notes');
    expect(r.plannedAt, isNotNull);
    expect(r.reviewedAt, isNull);
  });

  test('a pasted line break in the intention becomes one space', () async {
    await repo.savePlan(day, intention: ' First\r\nSecond \n\n Third ');
    expect((await repo.getDay(day))!.intention, 'First Second Third');
  });

  test('editing the plan keeps the first plannedAt and the review', () async {
    await repo.savePlan(day, intention: 'First');
    await repo.saveReview(day, wins: 'A win', blockers: 'A blocker', rating: 4);
    final first = (await repo.getDay(day))!;
    await repo.savePlan(day, intention: 'Second');
    final r = (await repo.getDay(day))!;
    expect(r.intention, 'Second');
    expect(r.plannedAt, first.plannedAt);
    expect(r.wins, 'A win');
    expect(r.blockers, 'A blocker');
    expect(r.rating, 4);
    expect(r.reviewedAt, first.reviewedAt);
  });

  test('a review keeps the plan, and can be saved without one', () async {
    await repo.saveReview(day, wins: ' Wins ', blockers: '', rating: null);
    var r = (await repo.getDay(day))!;
    expect(r.wins, 'Wins');
    expect(r.reviewedAt, isNotNull);
    expect(r.plannedAt, isNull);
    expect(r.rating, isNull);

    await repo.savePlan(day, intention: 'Plan after all');
    await repo.saveReview(day, wins: 'More wins', blockers: 'None', rating: 2);
    r = (await repo.getDay(day))!;
    expect(r.intention, 'Plan after all');
    expect(r.plannedAt, isNotNull);
    expect(r.wins, 'More wins');
    expect(r.rating, 2);
  });

  test('one row per day: saving twice never adds a second', () async {
    await repo.savePlan(day, intention: 'A');
    await repo.savePlan(day, intention: 'B');
    await repo.saveReview(day, wins: '', blockers: '');
    await repo.savePlan('2026-04-01', intention: 'Tomorrow');
    final rows = await db.select(db.dailyReviews).get();
    expect(rows, hasLength(2));
    // The day is unique in the table itself, too.
    await expectLater(
      db.into(db.dailyReviews).insert(DailyReviewsCompanion.insert(day: day)),
      throwsA(anything),
    );
  });

  test('the watched day follows saves', () async {
    final seen = <String?>[];
    final sub = repo.watchDay(day).listen((r) => seen.add(r?.intention));
    await pumpEventQueue();
    await repo.savePlan(day, intention: 'Watched');
    await pumpEventQueue();
    await sub.cancel();
    expect(seen.first, isNull);
    expect(seen.last, 'Watched');
  });

  group('caps', () {
    test(
      'an intention over the limit is refused and says what to do',
      () async {
        final long = 'x' * (PlanningRepository.maxIntention + 1);
        expect(PlanningRepository.intentionProblem(long), contains('limit'));
        await expectLater(
          repo.savePlan(day, intention: long),
          throwsA(isA<PlanningInputException>()),
        );
        expect(await repo.getDay(day), isNull);
      },
    );

    test('spaces around it do not count toward the limit', () async {
      final fits = '  ${'x' * PlanningRepository.maxIntention}  ';
      expect(PlanningRepository.intentionProblem(fits), isNull);
      await repo.savePlan(day, intention: fits);
      expect(
        (await repo.getDay(day))!.intention.length,
        PlanningRepository.maxIntention,
      );
    });

    test(
      'wins or blockers over the limit are refused; nothing saved',
      () async {
        await repo.savePlan(day, intention: 'Kept');
        final long = 'y' * (PlanningRepository.maxNote + 1);
        expect(PlanningRepository.noteProblem('Wins', long), contains('Wins'));
        await expectLater(
          repo.saveReview(day, wins: long, blockers: ''),
          throwsA(isA<PlanningInputException>()),
        );
        await expectLater(
          repo.saveReview(day, wins: '', blockers: long),
          throwsA(isA<PlanningInputException>()),
        );
        final r = (await repo.getDay(day))!;
        expect(r.reviewedAt, isNull);
        expect(r.intention, 'Kept');
      },
    );

    test('an emoji counts as one character, as on screen', () async {
      // A family emoji is several code points and many UTF-16 units.
      const family = '\u{1F468}‍\u{1F469}‍\u{1F467}';
      final fits = family * PlanningRepository.maxIntention;
      expect(PlanningRepository.intentionProblem(fits), isNull);
      await repo.savePlan(day, intention: fits);
      expect(PlanningRepository.intentionProblem('$fits!'), contains('201'));
      final notes = family * PlanningRepository.maxNote;
      expect(PlanningRepository.noteProblem('Wins', notes), isNull);
    });

    test('a rating outside 1 to 5 is refused', () async {
      for (final bad in [0, 6, -1]) {
        await expectLater(
          repo.saveReview(day, wins: '', blockers: '', rating: bad),
          throwsA(isA<PlanningInputException>()),
        );
      }
      expect(await repo.getDay(day), isNull);
    });
  });

  test(
    'a row written by an older build without plannedAt still edits',
    () async {
      await db
          .into(db.dailyReviews)
          .insert(
            DailyReviewsCompanion.insert(day: day, wins: const Value('Old')),
          );
      await repo.savePlan(day, intention: 'New');
      final r = (await repo.getDay(day))!;
      expect(r.plannedAt, isNotNull);
      expect(r.wins, 'Old');
    },
  );
}
