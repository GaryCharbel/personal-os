import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/project_repository.dart';
import 'package:personal_os/features/projects/application/projects.dart';

Project _project(
  String name, {
  ProjectStatus status = ProjectStatus.active,
  DateTime? deadline,
  DateTime? deletedAt,
}) {
  final at = DateTime(2026, 12, 1);
  return Project(
    id: name,
    createdAt: at,
    updatedAt: at,
    deletedAt: deletedAt,
    name: name,
    description: '',
    environment: LifeEnvironment.work,
    status: status,
    priority: Priority.none,
    color: 0xFF4D8DFF,
    deadline: deadline,
    notes: '',
    sortOrder: 0,
  );
}

void main() {
  final today = DateTime(2026, 12, 15);

  group('projectsPageOf', () {
    test('groups by status, what is being worked on first', () {
      final page = projectsPageOf(
        [
          _project('Done', status: ProjectStatus.completed),
          _project('Paused', status: ProjectStatus.onHold),
          _project('Idea', status: ProjectStatus.planning),
          _project('Running'),
        ],
        const {},
        showArchived: false,
      );
      expect(page.groups.map((g) => g.status), [
        ProjectStatus.active,
        ProjectStatus.planning,
        ProjectStatus.onHold,
        ProjectStatus.completed,
      ]);
      expect(page.archivedHidden, 0);
    });

    test('archived ones are left out and counted, until shown', () {
      final projects = [
        _project('Old', status: ProjectStatus.archived),
        _project('Older', status: ProjectStatus.archived),
        _project('Running'),
      ];
      final hidden = projectsPageOf(projects, const {}, showArchived: false);
      expect(hidden.groups.map((g) => g.status), [ProjectStatus.active]);
      expect(hidden.archivedHidden, 2);
      final shown = projectsPageOf(projects, const {}, showArchived: true);
      expect(shown.groups.last.status, ProjectStatus.archived);
      expect(shown.groups.last.projects, hasLength(2));
      expect(shown.archivedHidden, 0);
    });

    test('in a group: soonest deadline first, none last, then by name', () {
      final page = projectsPageOf(
        [
          _project('zeta'),
          _project('Alpha'),
          _project('Later', deadline: DateTime(2027, 2, 1)),
          _project('Sooner', deadline: DateTime(2027, 1, 1)),
        ],
        const {},
        showArchived: false,
      );
      expect(page.groups.single.projects.map((e) => e.project.name), [
        'Sooner',
        'Later',
        'Alpha',
        'zeta',
      ]);
    });

    test('a project carries its task numbers; none means empty', () {
      final page = projectsPageOf(
        [_project('A'), _project('B')],
        const {'A': ProjectProgress(total: 4, completed: 1, overdue: 2)},
        showArchived: false,
      );
      final [a, b] = page.groups.single.projects;
      expect(a.progress.remaining, 3);
      expect(a.progress.ratio, 0.25);
      expect(b.progress.total, 0);
      expect(b.progress.ratio, 0);
    });

    test('deleted projects are not listed', () {
      final page = projectsPageOf(
        [_project('Gone', deletedAt: DateTime(2026, 12, 2))],
        const {},
        showArchived: true,
      );
      expect(page.groups, isEmpty);
    });
  });

  group('isPastDeadline', () {
    test('only once the deadline day is over', () {
      expect(
        isPastDeadline(_project('A', deadline: DateTime(2026, 12, 14)), today),
        isTrue,
      );
      expect(
        isPastDeadline(
          _project('A', deadline: DateTime(2026, 12, 15, 9)),
          DateTime(2026, 12, 15, 18),
        ),
        isFalse,
      );
      expect(isPastDeadline(_project('A'), today), isFalse);
    });

    test('never for a completed or archived project', () {
      for (final s in [ProjectStatus.completed, ProjectStatus.archived]) {
        expect(
          isPastDeadline(
            _project('A', status: s, deadline: DateTime(2026, 12, 1)),
            today,
          ),
          isFalse,
        );
      }
    });
  });
}
