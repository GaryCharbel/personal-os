import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart' show InboxItem;
import '../../../data/repositories/inbox_repository.dart';
import '../../../domain/models/enums.dart';
import '../../../domain/models/parsed_capture.dart';
import '../../../domain/services/category_suggester.dart';
import '../../inbox/application/inbox_actions.dart';
import '../../inbox/application/inbox_organise.dart';
import '../../notes/application/notes.dart';
import '../../tasks/application/task_list.dart';
import '../application/capture.dart';

/// Navigators currently showing the box: a second request (key held down,
/// the global shortcut while it's open) doesn't stack another one. Tied to
/// the navigator, so a torn-down app can't leave it stuck "open".
final _openIn = Expando<bool>('quick capture open');

/// Opens the quick capture box (Ctrl+Space in the app, Ctrl+Shift+Space
/// anywhere, the tray menu, the Overview's field). Does nothing if it's
/// already open. [initialText] pre-fills it (typed on the Overview).
///
/// Returns true when something was added (false when cancelled, or when a
/// box was already open).
Future<bool> showQuickCapture(
  BuildContext context, {
  String initialText = '',
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (_openIn[navigator] == true) return false;
  _openIn[navigator] = true;
  // An earlier plain toast doesn't stay up behind the box (one with
  // Undo or Open stays: what it offers would be lost).
  Toast.hidePlain(ScaffoldMessenger.maybeOf(context));
  try {
    final added = await showAppDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (_) => QuickCaptureDialog(initialText: initialText),
    );
    return added ?? false;
  } finally {
    _openIn[navigator] = null;
    // Closed (saved, or discarded on purpose): nothing left to keep on quit.
    if (navigator.mounted) {
      ProviderScope.containerOf(
        navigator.context,
        listen: false,
      ).read(unsavedCaptureProvider.notifier).set(null);
    }
  }
}

/// Opens the box to make Inbox [item] a task: its text filled in and read
/// as a task; Enter adds it and takes the item out of the Inbox. Like
/// [showQuickCapture], does nothing while a box is open (the global
/// shortcut or the tray can't stack another on it, nor this on theirs).
///
/// True when the item left the Inbox (made, or found already gone).
Future<bool> showOrganiseAsTask(BuildContext context, InboxItem item) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (_openIn[navigator] == true) return false;
  _openIn[navigator] = true;
  try {
    final left = await showAppDialog<bool>(
      context: navigator.context,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (_) =>
          QuickCaptureDialog(initialText: item.content, organising: item),
    );
    return left ?? false;
  } finally {
    _openIn[navigator] = null;
  }
}

/// Type a thought; see what it was understood as; Enter adds it. Nothing is
/// saved before that confirmation.
class QuickCaptureDialog extends ConsumerStatefulWidget {
  const QuickCaptureDialog({super.key, this.initialText = '', this.organising});

  /// What's already typed when it opens.
  final String initialText;

  /// The Inbox item being made into a task, when it's that (its text is
  /// [initialText]): then Enter makes it the task and takes it out of the
  /// Inbox, and there's no keeping it there (it already is).
  final InboxItem? organising;

  @override
  ConsumerState<QuickCaptureDialog> createState() => _QuickCaptureState();
}

class _QuickCaptureState extends ConsumerState<QuickCaptureDialog> {
  // The cursor starts after the pre-filled text, ready to keep typing.
  late final _controller = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initialText,
      selection: TextSelection.collapsed(offset: widget.initialText.length),
    ),
  );
  final _focus = FocusNode();
  late String _text = widget.initialText;

  /// The category picked in the preview, and the environment it was picked
  /// in: a pick only counts there (categories never cross environments, so
  /// typing #personal after picking a work category drops the pick).
  ({String? category, LifeEnvironment env})? _pick;

  /// The current reading; follows the parser, so projects that finish
  /// loading after typing still link. Of the text's start only, when it's
  /// long (see [captureParseInput]): keeping it uses the whole text.
  ParsedCapture? get _parsed {
    if (_text.trim().isEmpty) return null;
    final parser = ref.read(captureParserProvider);
    final item = widget.organising;
    return item == null
        ? parser.parse(captureParseInput(_text))
        : organiseParse(
            parser,
            _text,
            OrganiseKind.task,
            side: item.environment,
          );
  }

  bool _saving = false;

  /// Why the last save failed (nothing was saved; the text is still here).
  String? _problem;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _interpret(String text) {
    setState(() {
      _text = text;
      _problem = null;
    });
    // What quitting now would keep (see keepUnsavedCapture); an Inbox
    // item being organised is kept already.
    if (widget.organising == null) {
      ref.read(unsavedCaptureProvider.notifier).set(_dirty ? text : null);
    }
  }

  void _failed(String message) {
    if (mounted) setState(() => _problem = message);
  }

  LifeEnvironment _envOf(
    ParsedCapture c,
    T Function<T>(ProviderListenable<T>) get,
  ) => c.environment ?? get(captureEnvironmentProvider);

  /// What will be saved for [c], and whether it's the suggestion. One place,
  /// used by the preview (watching) and by saving (reading).
  ({String? category, bool suggested, List<CategoryUsage> usage}) _categoryFor(
    ParsedCapture c,
    T Function<T>(ProviderListenable<T>) get,
  ) {
    final env = _envOf(c, get);
    final usage =
        get(categoryUsageProvider(env)).value ?? const <CategoryUsage>[];
    final pick = _pick;
    if (pick != null && pick.env == env) {
      return (category: pick.category, suggested: false, usage: usage);
    }
    final suggested = suggestCategory(
      title: captureTitle(c),
      projectId: c.projectId,
      usage: usage,
    );
    return (category: suggested, suggested: suggested != null, usage: usage);
  }

  Future<void> _confirm() async {
    final c = _parsed;
    if (c == null || _saving) return;
    if (captureTitle(c).isEmpty || tooLongToAdd(_text, c)) return;
    final item = widget.organising;
    if (item != null) {
      final inbox = InboxActions.of(context);
      await _save(
        () => inbox.organiseAsTask(
          item,
          c,
          category: _categoryFor(c, ref.read).category,
          onFailed: _failed,
        ),
      );
      return;
    }
    final actions = CaptureActions.of(context);
    await _save(
      () => c.kind == CaptureKind.note
          ? actions.saveAsNote(c, onFailed: _failed)
          : actions.saveAsTask(
              c,
              category: _categoryFor(c, ref.read).category,
              onFailed: _failed,
            ),
    );
  }

  /// Alt+Enter: keeps the text as typed in the Inbox, to organise later,
  /// whatever it reads as ("note: …" included).
  Future<void> _keep() async {
    final c = _parsed;
    if (c == null || _saving || widget.organising != null) return;
    await _save(
      () => CaptureActions.of(
        context,
      ).keepInInbox(c, raw: _text, onFailed: _failed),
    );
  }

  /// Runs [save]; closes when it saved, otherwise (it said why) gives the
  /// box back with the text as it was.
  Future<void> _save(Future<bool> Function() save) async {
    setState(() {
      _saving = true;
      _problem = null;
    });
    // Being saved: a quit now mustn't keep a second copy in the Inbox.
    final organising = widget.organising != null;
    final unsaved = ref.read(unsavedCaptureProvider.notifier);
    if (!organising) unsaved.set(null);
    final saved = await save();
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop(true);
    } else {
      // Not saved, the box stays open: quitting keeps the text again.
      if (!organising) unsaved.set(_dirty ? _text : null);
      setState(() => _saving = false);
      // The field was disabled while saving: give it the keyboard back.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  /// Whether closing now would lose typing: text that isn't just what it
  /// opened with (the Overview keeps that in its own field).
  bool get _dirty => _text.trim().isNotEmpty && _text != widget.initialText;

  /// Closes without saving; asks first when something typed would be
  /// lost. Not while saving (the box closes itself once saved).
  Future<void> _leave() async {
    if (_saving) return;
    if (_dirty) {
      final discard = await confirmDiscard(context);
      if (!mounted || _saving) return;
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
    ref.watch(captureParserProvider);
    final c = _parsed;
    final category = c == null ? null : _categoryFor(c, ref.watch);
    final title = c == null ? '' : captureTitle(c);
    final canAdd = title.isNotEmpty && !tooLongToAdd(_text, c!) && !_saving;
    final canKeep = c != null && !_saving;
    final isNote = c?.kind == CaptureKind.note;
    final organising = widget.organising != null;
    // Esc, a click outside and Cancel go through [_leave].
    return PopScope(
      canPop: !_saving && !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          if (!organising) ...{
            const SingleActivator(LogicalKeyboardKey.enter, alt: true): _keep,
            const SingleActivator(LogicalKeyboardKey.numpadEnter, alt: true):
                _keep,
          },
        },
        child: Dialog(
          key: organising ? const Key('organise-task') : null,
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(Insets.xl),
          alignment: const Alignment(0, -0.45),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: GlassPanel(
              strong: true,
              padding: const EdgeInsets.all(Insets.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        organising
                            ? Icons.add_task_rounded
                            : Icons.bolt_rounded,
                        color: g.accent,
                      ),
                      const SizedBox(width: Insets.sm),
                      Text(
                        organising ? 'Make it a task' : 'Quick capture',
                        style: context.text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: Insets.sm),
                      Tooltip(
                        message: organising
                            ? 'The Inbox item, read as a task: its date, time, '
                                  'tags (#design), priority (!!) and project. '
                                  'Change the text to change what it reads. '
                                  'Enter adds the task and takes the item out '
                                  'of your Inbox; Undo puts it back.'
                            : 'Write it as you would say it: "Finish Acme landing '
                                  'page tomorrow at 3 PM #design !!", "call mum every '
                                  'sunday", "gym in 2 hours for 1h". Start with "note:" '
                                  'for a note. Enter adds it.',
                        child: Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: g.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Insets.md),
                  TextField(
                    key: const Key('capture-field'),
                    controller: _controller,
                    focusNode: _focus,
                    autofocus: true,
                    // Nothing typed or pasted is cut: text too long for a
                    // task can still be kept in the Inbox (up to its limit).
                    maxLength: InboxRepository.maxLength,
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    enabled: !_saving,
                    style: context.text.titleMedium,
                    textInputAction: TextInputAction.done,
                    onChanged: _interpret,
                    // Not onSubmitted: that drops focus, leaving the box dead
                    // when Enter can't add yet (e.g. only a date typed).
                    onEditingComplete: _confirm,
                    decoration: const InputDecoration(
                      hintText:
                          'e.g. Finish Acme landing page tomorrow at 3 PM',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: Insets.md),
                  AnimatedSize(
                    duration: context.motion(Motion.fast),
                    alignment: Alignment.topCenter,
                    child: c == null
                        ? const SizedBox(width: double.infinity)
                        : _Interpretation(
                            capture: c,
                            text: _text,
                            category: category!.category,
                            suggested: category.suggested,
                            categories: {
                              for (final u in category.usage) u.category,
                            }.toList()..sort(),
                            organising: organising,
                            onCategory: (v) {
                              setState(
                                () => _pick = (
                                  category: v,
                                  env: _envOf(c, ref.read),
                                ),
                              );
                              // Back to typing: Enter adds, not reopens the menu.
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) _focus.requestFocus();
                              });
                            },
                          ),
                  ),
                  if (_problem != null) ...[
                    const SizedBox(height: Insets.md),
                    Row(
                      key: const Key('capture-problem'),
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
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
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
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          organising
                              ? 'Esc cancels; it stays in your Inbox'
                              : 'Alt+Enter keeps it in Inbox',
                          key: const Key('capture-hint'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(
                            color: g.textSecondary,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const Key('capture-cancel'),
                        onPressed: _saving ? null : _leave,
                        child: const Text('Cancel'),
                      ),
                      if (!organising) ...[
                        const SizedBox(width: Insets.sm),
                        Tooltip(
                          message:
                              'Keep the text as typed in your Inbox, to organise '
                              'later (Alt+Enter)',
                          child: OutlinedButton.icon(
                            key: const Key('capture-keep'),
                            onPressed: canKeep ? _keep : null,
                            icon: const Icon(Icons.inbox_rounded, size: 18),
                            label: const Text('Keep in Inbox'),
                          ),
                        ),
                      ],
                      const SizedBox(width: Insets.sm),
                      Tooltip(
                        message:
                            'Add it as a ${isNote ? 'note' : 'task'} (Enter). '
                            'Esc cancels.',
                        child: FilledButton.icon(
                          key: const Key('capture-add'),
                          onPressed: canAdd ? _confirm : null,
                          icon: Icon(
                            isNote
                                ? Icons.sticky_note_2_outlined
                                : Icons.add_task_rounded,
                            size: 18,
                          ),
                          label: Text(isNote ? 'Add note' : 'Add task'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the text was understood as, one labelled line each.
class _Interpretation extends ConsumerWidget {
  const _Interpretation({
    required this.capture,
    required this.text,
    required this.category,
    required this.suggested,
    required this.categories,
    required this.onCategory,
    this.organising = false,
  });
  final ParsedCapture capture;

  /// An Inbox item is being made into a task: there's no keeping it in the
  /// Inbox from here (it already is).
  final bool organising;

  /// The whole text as typed ([capture] may be of its start only).
  final String text;

  /// What will be saved (null = none), and whether it's the suggestion.
  final String? category;
  final bool suggested;
  final List<String> categories;
  final ValueChanged<String?> onCategory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = context.glass;
    final formats = ref.watch(dateFormatsProvider);
    final LifeEnvironment env =
        capture.environment ?? ref.watch(captureEnvironmentProvider);
    final projects = ref.watch(projectsByIdProvider).value ?? const {};
    final project = capture.projectId == null
        ? null
        : projects[capture.projectId];
    final now = DateTime.now();
    final reminder = reminderTimeFor(capture, now);
    final when = reminder.at ?? capture.dateTime(now);
    final isNote = capture.kind == CaptureKind.note;
    final note = isNote ? captureNote(capture) : null;
    // (a note with no title is known by its first line)
    final title = note == null
        ? captureTitle(capture)
        : note.title.isNotEmpty
        ? note.title
        : plainLine(note.body.split('\n').first);
    final length = InboxRepository.lengthOf(text);

    final rows = <(String, Widget)>[
      (
        isNote ? 'Note' : 'Task',
        Text(
          title.isEmpty ? 'Add a few words to say what it is' : title,
          key: const Key('capture-title'),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodyMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: title.isEmpty ? g.textSecondary : g.textPrimary,
          ),
        ),
      ),
      if (length > InboxRepository.maxLength)
        (
          'Too long',
          Text(
            isNote
                ? '$length characters: too long for a note added here '
                      '($capturePreviewMax) or the Inbox '
                      '(${InboxRepository.maxLength}). Shorten it, or write '
                      'it on the Notes page.'
                : '$length characters: too long for a task '
                      '($captureTitleMax) or the Inbox '
                      '(${InboxRepository.maxLength}). Shorten it, or write '
                      'it as a note.',
            key: const Key('capture-too-long'),
            style: context.text.bodySmall?.copyWith(
              color: AppPalette.danger,
              fontWeight: FontWeight.w600,
            ),
          ),
        )
      else if (isNote && tooLongToAdd(text, capture))
        (
          'Too long',
          Text(
            '$length characters: a note added here holds up to '
            '$capturePreviewMax. Alt+Enter keeps it all in your Inbox, or '
            'write it on the Notes page.',
            key: const Key('capture-too-long'),
            style: context.text.bodySmall?.copyWith(
              color: AppPalette.warningText(isDark: g.isDark),
              fontWeight: FontWeight.w600,
            ),
          ),
        )
      else if (tooLongToAdd(text, capture))
        (
          'Too long',
          Text(
            '${length > capturePreviewMax ? length : title.length} '
            'characters: a task title holds up to '
            '$captureTitleMax. '
            '${organising ? 'Shorten it here, or press Esc and make it a note (N).' : 'Alt+Enter keeps it all in your Inbox.'}',
            key: const Key('capture-too-long'),
            style: context.text.bodySmall?.copyWith(
              color: AppPalette.warningText(isDark: g.isDark),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      if (when != null)
        (
          'When',
          Text(
            formats.due(when, hasTime: capture.hasTime),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      if (capture.recurrence != null)
        (
          'Repeats',
          Text(
            capture.recurrence!.describe(),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      if (capture.kind == CaptureKind.reminder)
        (
          'Reminder',
          reminder.at != null
              ? Row(
                  key: const Key('capture-reminder'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Tooltip(
                      message: capture.recurrence == null
                          ? 'You’ll get a notification at this time'
                          : 'Reminds you for this occurrence; the next one '
                                'gets its reminder when you complete this one',
                      child: Icon(
                        Icons.notifications_active_rounded,
                        size: 16,
                        color: g.accent,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        formats.due(reminder.at!, hasTime: true),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                )
              : Text(
                  reminder.problem!,
                  key: const Key('capture-reminder-problem'),
                  style: context.text.bodySmall?.copyWith(
                    color: AppPalette.warningText(isDark: g.isDark),
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      if (capture.priority != null && capture.priority != Priority.none)
        (
          'Priority',
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PriorityDot(priority: capture.priority!),
              const SizedBox(width: 6),
              Text(
                capture.priority!.label,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      if (capture.durationMinutes != null)
        (
          'Estimate',
          Text(
            formatMinutes(capture.durationMinutes!),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      if (note != null && note.title.isNotEmpty && note.body.isNotEmpty)
        (
          'Text',
          Text(
            note.body,
            key: const Key('capture-note-text'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      if (!isNote && (category != null || categories.isNotEmpty))
        (
          'Category',
          _CategoryPicker(
            category: category,
            suggested: suggested,
            categories: categories,
            onChanged: onCategory,
          ),
        ),
      (
        'In',
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            Pill(label: env.label, color: AppPalette.environment(env)),
            if (project != null && project.environment == env)
              Pill(
                icon: Icons.folder_rounded,
                label: project.name,
                color: Color(project.color),
              ),
            for (final t in capture.tags) Pill(label: '#$t'),
          ],
        ),
      ),
    ];

    return Container(
      key: const Key('capture-preview'),
      width: double.infinity,
      padding: const EdgeInsets.all(Insets.md),
      decoration: BoxDecoration(
        color: g.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: g.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 72,
                    child: Text(
                      label,
                      style: context.text.labelMedium?.copyWith(
                        color: g.textSecondary,
                      ),
                    ),
                  ),
                  Expanded(child: value),
                ],
              ),
            ),
          if (capture.kind == CaptureKind.event)
            Padding(
              padding: const EdgeInsets.only(top: Insets.sm),
              child: Text(
                'Sounds like a ${capture.kind.label.toLowerCase()}: it’s added '
                'as a task for now.',
                style: context.text.bodySmall?.copyWith(color: g.textSecondary),
              ),
            ),
        ],
      ),
    );
  }
}

/// The category to save, as a chip; click to pick another or none.
class _CategoryPicker extends StatelessWidget {
  const _CategoryPicker({
    required this.category,
    required this.suggested,
    required this.categories,
    required this.onChanged,
  });

  final String? category;
  final bool suggested;
  final List<String> categories;
  final ValueChanged<String?> onChanged;

  // Menus treat a null value as "dismissed": use a sentinel for "none".
  static const _none = '\u0000none';

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        label: 'Category',
        button: true,
        child: PopupMenuButton<String>(
          key: const Key('capture-category'),
          tooltip: suggested
              ? 'Suggested from your categories; click to change'
              : 'Change the category',
          initialValue: category ?? _none,
          onSelected: (v) => onChanged(v == _none ? null : v),
          itemBuilder: (_) => [
            for (final c in categories) PopupMenuItem(value: c, child: Text(c)),
            if (categories.isNotEmpty) const PopupMenuDivider(),
            const PopupMenuItem(value: _none, child: Text('No category')),
          ],
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  category ?? 'None',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: category == null ? g.textSecondary : g.textPrimary,
                  ),
                ),
              ),
              if (suggested) ...[
                const SizedBox(width: 6),
                Text(
                  'suggested',
                  style: context.text.labelSmall?.copyWith(
                    color: g.textSecondary,
                  ),
                ),
              ],
              Icon(Icons.arrow_drop_down_rounded, color: g.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
