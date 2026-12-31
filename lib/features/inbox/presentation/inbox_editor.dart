import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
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
  // An earlier plain toast doesn't stay up behind the box (one with
  // Undo or Open stays: what it offers would be lost).
  Toast.hidePlain(ScaffoldMessenger.maybeOf(context));
  final kept = await showAppDialog<bool>(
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

/// The length from which the editor shows how much room is left.
const inboxCounterFrom = 3600;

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

  /// Why the last add failed (nothing was kept; the text is still here).
  String? _problem;

  bool get _dirty => _text.text.trim().isNotEmpty;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_dirty) return;
    setState(() {
      _saving = true;
      _problem = null;
    });
    // (too long: the repository refuses, saying so, and the text stays)
    final id = await widget.actions.keep(
      _text.text,
      kind: _kind,
      env: widget.environment,
      // Said here, under the field: a toast sits behind the backdrop.
      onFailed: (message) {
        if (mounted) setState(() => _problem = message);
      },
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

  /// Shift+Enter: a new line where the cursor is (Enter adds).
  void _newLine() {
    final v = _text.value;
    final sel = v.selection.isValid
        ? v.selection
        : TextSelection.collapsed(offset: v.text.length);
    final text = v.text.replaceRange(sel.start, sel.end, '\n');
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: sel.start + 1),
    );
    setState(() {});
  }

  /// Closes without keeping; asks first when something typed would be lost.
  Future<void> _leave() async {
    if (_saving) return;
    if (_dirty) {
      final discard = await confirmDiscard(
        context,
        title: 'Discard this?',
        message: 'What you typed hasn’t been kept.',
      );
      if (!mounted) return;
      if (!discard) {
        _focus.requestFocus();
        return;
      }
    }
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final side = widget.environment;
    final length = InboxRepository.lengthOf(_text.text);
    const max = InboxRepository.maxLength;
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
                  color: g.textSecondary,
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
                  CallbackShortcuts(
                    bindings: {
                      const SingleActivator(
                        LogicalKeyboardKey.enter,
                        shift: true,
                      ): _newLine,
                    },
                    child: TextField(
                      key: const Key('inbox-text'),
                      controller: _text,
                      focusNode: _focus,
                      autofocus: true,
                      enabled: !_saving,
                      minLines: 3,
                      maxLines: 8,
                      // Nothing pasted is cut: past the limit, the counter
                      // says so and adding says what to do.
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.done,
                      // Enter keeps it (the default would drop the keyboard).
                      onEditingComplete: _save,
                      onChanged: (_) => setState(() => _problem = null),
                      decoration: const InputDecoration(
                        hintText: 'What’s on your mind?',
                      ),
                    ),
                  ),
                  const SizedBox(height: Insets.sm),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Enter adds · Shift+Enter for a new line',
                          key: const Key('inbox-hint'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(
                            color: g.textSecondary,
                          ),
                        ),
                      ),
                      if (length >= inboxCounterFrom)
                        Text(
                          length > max
                              ? '$length / $max: too long'
                              : '$length / $max',
                          key: const Key('inbox-counter'),
                          style: context.text.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: length > max
                                ? AppPalette.danger
                                : g.textSecondary,
                          ),
                        ),
                    ],
                  ),
                  if (_problem != null) ...[
                    const SizedBox(height: Insets.sm),
                    Row(
                      key: const Key('inbox-problem'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 18,
                          color: AppPalette.danger,
                        ),
                        const SizedBox(width: Insets.sm),
                        Expanded(
                          child: Text(
                            _problem!,
                            style: context.text.bodySmall?.copyWith(
                              color: AppPalette.danger,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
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
