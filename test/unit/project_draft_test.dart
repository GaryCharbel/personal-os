import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/projects/application/project_draft.dart';

void main() {
  const fresh = ProjectDraft.fresh(LifeEnvironment.personal);

  test('a new project: active, no priority, no dates, the default colour', () {
    expect(fresh.environment, LifeEnvironment.personal);
    expect(fresh.status, ProjectStatus.active);
    expect(fresh.priority, Priority.none);
    expect(fresh.startDate, isNull);
    expect(fresh.deadline, isNull);
    expect(fresh.color, ProjectDraft.defaultColor);
  });

  test('of a project: its fields, dates as local days', () {
    final at = DateTime(2026, 12, 1);
    final d = ProjectDraft.of(
      Project(
        id: 'p',
        createdAt: at,
        updatedAt: at,
        name: 'Website',
        description: 'Relaunch',
        environment: LifeEnvironment.work,
        status: ProjectStatus.onHold,
        priority: Priority.high,
        color: 0xFF14B8A6,
        startDate: DateTime(2026, 12, 3, 15, 30).toUtc(),
        deadline: DateTime(2027, 1, 20).toUtc(),
        notes: '',
        sortOrder: 0,
      ),
    );
    expect(d.name, 'Website');
    expect(d.description, 'Relaunch');
    expect(d.status, ProjectStatus.onHold);
    expect(d.priority, Priority.high);
    expect(d.color, 0xFF14B8A6);
    expect(d.startDate, DateTime(2026, 12, 3));
    expect(d.deadline, DateTime(2027, 1, 20));
  });

  test('dates are set as days and can be cleared', () {
    final d = fresh.copyWith(
      startDate: () => DateTime(2026, 12, 3, 15, 30),
      deadline: () => DateTime(2026, 12, 9, 8),
    );
    expect(d.startDate, DateTime(2026, 12, 3));
    expect(d.deadline, DateTime(2026, 12, 9));
    final cleared = d.copyWith(deadline: () => null);
    expect(cleared.deadline, isNull);
    expect(cleared.startDate, DateTime(2026, 12, 3));
  });

  group('what stops a save, said plainly', () {
    test('no name (spaces do not count)', () {
      expect(fresh.problem, 'Give the project a name.');
      expect(fresh.copyWith(name: '   ').problem, isNotNull);
      expect(fresh.copyWith(name: ' Site ').problem, isNull);
    });

    test('a name longer than the database takes', () {
      expect(fresh.copyWith(name: 'a' * 200).problem, isNull);
      expect(fresh.copyWith(name: 'a' * 201).problem, contains('too long'));
    });

    test('a deadline before the start (the same day is fine)', () {
      final d = fresh.copyWith(
        name: 'Site',
        startDate: () => DateTime(2026, 12, 10),
      );
      expect(
        d.copyWith(deadline: () => DateTime(2026, 12, 9)).problem,
        contains('before the start date'),
      );
      expect(
        d.copyWith(deadline: () => DateTime(2026, 12, 10)).problem,
        isNull,
      );
      expect(d.problem, isNull);
    });
  });
}
