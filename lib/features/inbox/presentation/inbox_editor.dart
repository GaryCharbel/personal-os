import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/inbox_repository.dart';
import '../application/inbox_actions.dart';

/// Opens the box for putting something in the Inbox by hand. True when
/// something was kept.
Future<bool> showInboxEditor(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // The actions report through the app's messenger, which outlives the
  // dialog.
  final actions = InboxActions.of(context);
  final kept = await showDialog<bool>(
    context: context,
    // A click outside doesn't throw away what was typed.
    barrierDismissible: false,
    builder: (_) => InboxEditor(
      actions: actions,
      environment: container.read(environmentFilterProvider).environment,
    ),
  );
  return kept ?? false;
}

/// A text field and a kind: what to keep in the Inbox.
class InboxEditor extends StatefulWidget {
  const InboxEditor({super.key, required this.actions, this.environment});

  final InboxActions actions;

  /// The side it's kept on (the current view); null for both.
  final LifeEnvironment? environment;

  @override
  State<InboxEditor> createState() => _InboxEditorState();
}

class _InboxEditorState extends State<InboxEditor> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  InboxKind _kind = InboxKind.task;
  bool _saving = false;

  bool get _dirty => _text.text.trim().isNotEmpty;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_dirty) return;
    setState(() => _saving = true);
    final id = await widget.actions.keep(
      _text.text,
      kind: _kind,
      env: widget.environment,
    );
    if (!mounted) return;
    if (id != null) {
      Navigator.of(context).pop(true);
    } else {
      // It said why; the text stays, and the field gets the keyboard back.
      setState(() => _saving = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  /// Closes without keeping; asks first when something typed would be lost.
  Future<void> _leave() async {
    if (_saving) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('inbox-discard'),
          title: const Text('Discard this?'),
          content: const Text('What you typed hasn’t been kept.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              key: const Key('inbox-discard-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) {
        if (mounted) _focus.requestFocus();
        return;
      }
    }
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final side = widget.environment;
    return PopScope(
      // Escape and Cancel go through [_leave].
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
          // (a dialog that a click outside doesn't close ignores Escape)
          const SingleActivator(LogicalKeyboardKey.escape): _leave,
        },
        child: AlertDialog(
          key: const Key('inbox-editor'),
          title: Row(
            children: [
              const Flexible(
                child: Text('Add to Inbox', overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: Insets.sm),
              Tooltip(
                message: side == null
                    ? 'Kept for both Work and Personal. Organise it later.'
                    : 'Kept on the ${side.label} side (the current view). '
                          'Organise it later.',
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: context.glass.textSecondary,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('inbox-text'),
                    controller: _text,
                    focusNode: _focus,
                    autofocus: true,
                    enabled: !_saving,
                    minLines: 3,
                    maxLines: 8,
                    maxLength: InboxRepository.maxLength,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.done,
                    // Enter keeps it (the default would drop the keyboard).
                    onEditingComplete: _save,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: 'What’s on your mind?',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: Insets.md),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Tooltip(
                      message: 'What it will probably become',
                      child: SegmentToggle<InboxKind>(
                        key: const Key('inbox-kind'),
                        value: _kind,
                        options: [
                          for (final k in InboxKind.values)
                            SegmentOption(k, k.label.toUpperCase()),
                        ],
                        onChanged: (k) => setState(() => _kind = k),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const Key('inbox-cancel'),
              onPressed: _leave,
              child: const Text('Cancel'),
            ),
            Tooltip(
              message: 'Add (Enter)',
              child: FilledButton(
                key: const Key('inbox-save'),
                onPressed: _saving || !_dirty ? null : _save,
                child: const Text('Add'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
