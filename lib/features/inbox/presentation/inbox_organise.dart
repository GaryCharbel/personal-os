import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../calendar/presentation/event_editor.dart';
import '../../capture/application/capture.dart';
import '../../capture/presentation/quick_capture_dialog.dart';
import '../../notes/application/note_actions.dart';
import '../../notes/presentation/note_editor.dart';
import '../../reminders/application/reminder_actions.dart';
import '../../reminders/presentation/reminder_editor.dart';
import '../../tasks/application/task_list.dart';
import '../application/inbox_actions.dart';
import '../application/inbox_organise.dart';

/// The key that makes a focused Inbox row [kind] (T, N, R, E).
LogicalKeyboardKey organiseKey(OrganiseKind kind) => switch (kind) {
  OrganiseKind.task => LogicalKeyboardKey.keyT,
  OrganiseKind.note => LogicalKeyboardKey.keyN,
  OrganiseKind.reminder => LogicalKeyboardKey.keyR,
  OrganiseKind.event => LogicalKeyboardKey.keyE,
};

/// [kind]'s icon, as its own page shows it.
IconData organiseIcon(OrganiseKind kind) => switch (kind) {
  OrganiseKind.task => Icons.add_task_rounded,
  OrganiseKind.note => Icons.sticky_note_2_outlined,
  OrganiseKind.reminder => Icons.notifications_active_outlined,
  OrganiseKind.event => Icons.event_rounded,
};

/// Opens [kind]'s editor filled in from [item] (its text read as quick
/// capture reads it, on the item's side): confirming makes it that and
/// takes the item out of the Inbox, together. True when the item left the
/// Inbox (made, or found already gone); false when cancelled or it failed.
Future<bool> showOrganise(
  BuildContext context,
  InboxItem item,
  OrganiseKind kind,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final inbox = InboxActions.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  // An earlier plain toast doesn't stay up behind the box.
  Toast.hidePlain(ScaffoldMessenger.maybeOf(context));
  var made = false;
  Future<bool> track(Future<bool> saving) async {
    final ok = await saving;
    if (ok) made = true;
    return ok;
  }

  if (kind == OrganiseKind.task) {
    // (the box closes with true only once the item has left the Inbox)
    final left = await showDialog<bool>(
      context: navigator.context,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (_) =>
          QuickCaptureDialog(initialText: item.content, organising: item),
    );
    return left ?? false;
  }

  final now = DateTime.now();
  final c = organiseParse(
    container.read(captureParserProvider),
    item.content,
    kind,
    side: item.environment,
    now: now,
  );
  final projectSides = {
    for (final p
        in (container.read(projectsByIdProvider).value ?? const {}).values)
      p.id: p.environment,
  };
  switch (kind) {
    case OrganiseKind.note:
      final actions = NoteActions.of(context);
      await showDialog<void>(
        context: navigator.context,
        // A click outside doesn't throw away what was typed.
        barrierDismissible: false,
        builder: (_) => NoteEditor(
          initial: organiseNoteDraft(c, projectSides: projectSides),
          actions: actions,
          heading: 'Make it a note',
          onSave: (d) => track(inbox.organiseAsNote(item, d)),
        ),
      );
    case OrganiseKind.reminder:
      final actions = ReminderActions.of(context);
      await showDialog<void>(
        context: navigator.context,
        builder: (_) => ReminderEditor(
          initial: organiseReminderDraft(c, now),
          actions: actions,
          heading: 'Make it a reminder',
          onSave: (d, at) => track(inbox.organiseAsReminder(item, d, at)),
        ),
      );
    case OrganiseKind.event:
      await showDialog<void>(
        context: navigator.context,
        builder: (_) => EventEditor(
          initial: organiseEventDraft(
            c,
            now,
            defaultReminder: container
                .read(settingsProvider)
                .defaultEventReminder,
            projectSides: projectSides,
          ),
          heading: 'Make it an event',
          onSave: (d) => track(inbox.organiseAsEvent(item, d)),
        ),
      );
    case OrganiseKind.task:
      break;
  }
  return made;
}

/// The row's Organise button: a menu of what the item can become, each
/// with its key.
class OrganiseMenu extends StatelessWidget {
  const OrganiseMenu({super.key, required this.item, required this.onPick});

  final InboxItem item;
  final ValueChanged<OrganiseKind> onPick;

  /// Opens the menu under the button.
  Future<void> _open(BuildContext context) async {
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(
          button.size.bottomLeft(Offset.zero),
          ancestor: overlay,
        ),
        button.localToGlobal(
          button.size.bottomRight(Offset.zero),
          ancestor: overlay,
        ),
      ),
      Offset.zero & overlay.size,
    );
    final kind = await showMenu<OrganiseKind>(
      context: context,
      position: position,
      items: [
        for (final kind in OrganiseKind.values)
          PopupMenuItem(
            key: ValueKey('inbox-organise-${kind.name}-${item.id}'),
            value: kind,
            child: Row(
              children: [
                Icon(organiseIcon(kind), size: 18),
                const SizedBox(width: Insets.md),
                Expanded(child: Text(kind.label)),
                const SizedBox(width: Insets.lg),
                KeyCaps(keys: organiseKey(kind).keyLabel),
              ],
            ),
          ),
      ],
    );
    if (kind != null) onPick(kind);
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Make it a task, note, reminder or event (T, N, R, E)',
    child: FilledButton.tonalIcon(
      key: ValueKey('inbox-organise-${item.id}'),
      onPressed: () => _open(context),
      icon: const Icon(Icons.drive_file_move_outline, size: 18),
      label: const Text('Organise'),
    ),
  );
}
