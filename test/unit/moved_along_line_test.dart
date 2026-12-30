import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/features/tasks/application/task_actions.dart';

/// The sentence a move to the other side adds about the linked events and
/// notes that came along.
void main() {
  String line(int events, int notes, int leftProject) =>
      movedAlongLine((events: events, notes: notes, leftProject: leftProject));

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
}
