import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/features/tasks/application/task_actions.dart';

/// The sentences a move to the other side adds about the linked events and
/// notes that came along and the blocked-by links that were removed.
void main() {
  String line(int events, int notes, int leftProject, [int links = 0]) =>
      movedAlongLine((
        events: events,
        notes: notes,
        leftProject: leftProject,
        links: links,
      ));

  test('nothing came along: nothing is added', () {
    expect(line(0, 0, 0), '');
  });

  test('one event', () {
    expect(line(1, 0, 0), ' 1 linked event came along.');
    expect(line(1, 0, 1), ' 1 linked event came along and left its project.');
  });

  test('several events', () {
    expect(line(2, 0, 0), ' 2 linked events came along.');
    expect(line(2, 0, 1), ' 2 linked events came along; 1 left its project.');
    expect(
      line(3, 0, 2),
      ' 3 linked events came along; 2 left their projects.',
    );
    expect(
      line(2, 0, 2),
      ' 2 linked events came along and left their projects.',
    );
  });

  test('notes, alone or with events', () {
    expect(line(0, 1, 0), ' 1 linked note came along.');
    expect(line(0, 2, 0), ' 2 linked notes came along.');
    expect(
      line(2, 1, 1),
      ' 2 linked events and 1 note came along; 1 left its project.',
    );
    expect(line(1, 3, 0), ' 1 linked event and 3 notes came along.');
  });

  test('blocked-by links removed: said only when there were some', () {
    expect(line(0, 0, 0, 0), '');
    expect(
      line(0, 0, 0, 1),
      ' 1 blocked-by link to the other side was removed.',
    );
    expect(
      line(0, 0, 0, 3),
      ' 3 blocked-by links to the other side were removed.',
    );
  });

  test('blocked-by links come after what came along', () {
    expect(
      line(1, 0, 0, 1),
      ' 1 linked event came along. 1 blocked-by link to the other side was '
      'removed.',
    );
    expect(
      line(2, 1, 3, 2),
      ' 2 linked events and 1 note came along and left their projects. '
      '2 blocked-by links to the other side were removed.',
    );
    expect(
      line(3, 1, 2, 2),
      ' 3 linked events and 1 note came along; 2 left their projects. '
      '2 blocked-by links to the other side were removed.',
    );
  });
}
