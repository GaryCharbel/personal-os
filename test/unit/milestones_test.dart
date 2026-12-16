import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/projects/application/milestones.dart';

Milestone _m(String title, {DateTime? due, DateTime? reached}) {
  final at = DateTime(2026, 12, 1);
  return Milestone(
    id: title,
    createdAt: at,
    updatedAt: at,
    projectId: 'p',
    title: title,
    dueDate: due,
    completedAt: reached,
    sortOrder: 0,
  );
}

void main() {
  final today = DateTime(2026, 12, 15);

  test('to reach first (soonest, undated last, then by name), then the '
      'reached ones, most recent first', () {
    final order = milestonesInOrder([
      _m('Reached early', reached: DateTime(2026, 12, 2)),
      _m('zeta'),
      _m('Later', due: DateTime(2027, 1, 20)),
      _m('Reached late', reached: DateTime(2026, 12, 10)),
      _m('Alpha'),
      _m('Sooner', due: DateTime(2026, 12, 20)),
    ]);
    expect(order.map((m) => m.title), [
      'Sooner',
      'Later',
      'Alpha',
      'zeta',
      'Reached late',
      'Reached early',
    ]);
  });

  test('late only once its day is over, and never once reached', () {
    expect(
      isMilestoneLate(_m('A', due: DateTime(2026, 12, 14)), today),
      isTrue,
    );
    expect(
      isMilestoneLate(
        _m('A', due: DateTime(2026, 12, 15)),
        DateTime(2026, 12, 15, 23),
      ),
      isFalse,
    );
    expect(isMilestoneLate(_m('A'), today), isFalse);
    expect(
      isMilestoneLate(
        _m('A', due: DateTime(2026, 12, 1), reached: DateTime(2026, 12, 5)),
        today,
      ),
      isFalse,
    );
  });

  test('what stops a save, said plainly', () {
    expect(milestoneProblem('  '), 'Give the milestone a name.');
    expect(milestoneProblem(' Beta '), isNull);
    expect(milestoneProblem('a' * 200), isNull);
    expect(milestoneProblem('a' * 201), contains('too long'));
  });
}
