import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/features/projects/application/project_dashboard.dart';

ActivityLog _log(EntityType type, String action, [String details = '']) {
  final at = DateTime(2026, 12, 1);
  return ActivityLog(
    id: 'a',
    createdAt: at,
    updatedAt: at,
    entityType: type,
    entityId: 'x',
    action: action,
    details: details,
    projectId: 'p',
  );
}

void main() {
  test('a history entry reads as a sentence', () {
    expect(
      activityLine(_log(EntityType.note, 'linked', 'Plan')),
      'Note “Plan”: linked',
    );
    // (a note with no title: still clearly a note, not the project)
    expect(activityLine(_log(EntityType.note, 'created')), 'A note: created');
    expect(
      activityLine(_log(EntityType.project, 'created', 'Website')),
      'Project created',
    );
    expect(activityLine(_log(EntityType.project, 'edited')), 'Project edited');
    expect(
      activityLine(_log(EntityType.project, 'restored')),
      'Project restored',
    );
    expect(
      activityLine(_log(EntityType.project, 'status → On Hold')),
      'Status → On Hold',
    );
    expect(
      activityLine(_log(EntityType.project, 'moved to Personal')),
      'Moved to Personal',
    );
    expect(
      activityLine(_log(EntityType.project, 'milestone added', 'Beta')),
      'Milestone added: Beta',
    );
    expect(
      activityLine(_log(EntityType.task, 'completed', 'Copy')),
      'Task “Copy”: completed',
    );
    expect(
      activityLine(_log(EntityType.task, 'deleted', 'Copy')),
      'Task “Copy”: deleted',
    );
    expect(activityLine(_log(EntityType.task, 'deleted')), 'A task: deleted');
    // (a task moved off the project, to the other side)
    expect(
      activityLine(_log(EntityType.task, 'moved to Personal', 'Copy')),
      'Task “Copy”: moved to Personal',
    );
    // (an event that left the project when its task changed side)
    expect(
      activityLine(_log(EntityType.event, 'unlinked', 'Kickoff')),
      'Event “Kickoff”: unlinked',
    );
    expect(
      activityLine(_log(EntityType.event, 'unlinked')),
      'An event: unlinked',
    );
  });
}
