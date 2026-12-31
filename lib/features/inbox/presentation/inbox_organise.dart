import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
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

/// Where an organise editor's text came from (its title's ⓘ).
const fromInbox =
    'From your Inbox; it stays there until you save. Undo afterwards '
    'puts it back.';

/// The keys that organise a focused row, as the button and the row say
/// them.
const organiseKeysHint = 'T task, N note, R reminder, E event';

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
    return showOrganiseAsTask(navigator.context, item);
  }

  final now = container.read(nowProvider);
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
      await showAppDialog<void>(
        context: navigator.context,
        // A click outside doesn't throw away what was typed.
        barrierDismissible: false,
        builder: (_) => NoteEditor(
          initial: organiseNoteDraft(c, projectSides: projectSides),
          actions: actions,
          heading: 'Make it a note',
          headingInfo: fromInbox,
          onSave: (d) => track(inbox.organiseAsNote(item, d)),
        ),
      );
    case OrganiseKind.reminder:
      final actions = ReminderActions.of(context);
      await showAppDialog<void>(
        context: navigator.context,
        // A click outside doesn't throw away what was changed (it asks).
        barrierDismissible: false,
        builder: (_) => ReminderEditor(
          askBeforeDiscard: true,
          initial: organiseReminderDraft(c, now, whole: item.content),
          actions: actions,
          heading: 'Make it a reminder',
          headingInfo: fromInbox,
          onSave: (d, at) => track(inbox.organiseAsReminder(item, d, at)),
        ),
      );
    case OrganiseKind.event:
      await showAppDialog<void>(
        context: navigator.context,
        barrierDismissible: false,
        builder: (_) => EventEditor(
          askBeforeDiscard: true,
          initial: organiseEventDraft(
            c,
            now,
            whole: item.content,
            defaultReminder: container
                .read(settingsProvider)
                .defaultEventReminder,
            projectSides: projectSides,
          ),
          heading: 'Make it an event',
          headingInfo: fromInbox,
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
  const OrganiseMenu({
    super.key,
    required this.item,
    required this.rowFocus,
    required this.onPick,
  });

  final InboxItem item;

  /// The row's focus, noted when the menu opens.
  final FocusNode rowFocus;

  /// Called with the kind picked, and whether the keyboard was in the row
  /// (on it or one of its buttons) when the menu opened. By the time a kind
  /// is picked the menu still holds the keyboard, so it can't be asked then.
  final void Function(OrganiseKind kind, bool hadFocus) onPick;

  /// Opens the menu under the button.
  Future<void> _open(BuildContext context) async {
    final hadFocus = rowFocus.hasFocus;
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
    if (kind != null) onPick(kind, hadFocus);
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Organise ($organiseKeysHint)',
    child: OutlinedButton.icon(
      key: ValueKey('inbox-organise-${item.id}'),
      onPressed: () => _open(context),
      icon: const Icon(Icons.drive_file_move_outline, size: 18),
      label: const Text('Organise'),
    ),
  );
}
