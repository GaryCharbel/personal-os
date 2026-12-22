import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../application/palette.dart';

/// Navigators currently showing the palette: a second Ctrl+K (key held
/// down) doesn't stack another one. Tied to the navigator, so a torn-down
/// app can't leave it stuck "open".
final _openIn = Expando<bool>('command palette open');

/// Opens the command palette (Ctrl+K, or the search button in the top bar).
/// Does nothing if it's already open or another dialog is on top. What is
/// picked runs after the palette has closed, from [context].
Future<void> showCommandPalette(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (_openIn[navigator] == true) return;
  if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
  _openIn[navigator] = true;
  PaletteItem? picked;
  try {
    picked = await showDialog<PaletteItem>(
      context: context,
      // A strong scrim: the page behind stays visible but not readable
      // enough to distract.
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => const CommandPalette(),
    );
  } finally {
    _openIn[navigator] = null;
  }
  if (picked == null || !context.mounted) return;
  picked.run(PaletteContext(context: context, router: GoRouter.of(context)));
}

/// Type to find; Up and Down move, Enter opens, Esc closes. The field keeps
/// the keyboard the whole time.
class CommandPalette extends ConsumerStatefulWidget {
  const CommandPalette({super.key});

  /// Height of one result row at normal text size; it grows with the text.
  static const rowHeight = 56.0;

  @override
  ConsumerState<CommandPalette> createState() => _CommandPaletteState();
}

/// Space above the palette.
const _top = 72.0;

class _CommandPaletteState extends ConsumerState<CommandPalette> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  String _query = '';
  int _selected = 0;

  /// The row under the mouse: shown, but weaker than the keyboard's choice,
  /// which the mouse never moves.
  int? _hovered;

  /// [CommandPalette.rowHeight] at the current text size.
  double _rowHeight = CommandPalette.rowHeight;

  /// Set once it has been asked to close: a second Enter or Esc during the
  /// closing animation must not close the page underneath.
  bool _closing = false;

  /// The result count last said to a screen reader: it hears the count
  /// when it changes, not on every keystroke.
  int? _saidCount;

  @override
  void initState() {
    super.initState();
    // The count once on opening, when the view is there to speak through.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _announceCount();
    });
  }

  /// Says how many results there are, if that changed since last said.
  void _announceCount() {
    final count = _results().length;
    if (count == _saidCount) return;
    _saidCount = count;
    _announce(resultsAnnouncement(count, _query));
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The results for what is typed now. Keys can arrive before the next
  /// frame, so they rank the current text, never the last frame's list.
  List<PaletteItem> _results() =>
      rankItems(_query, ref.read(paletteItemsProvider));

  void _move(int by) {
    final count = _results().length;
    if (count == 0) return;
    final from = _selected.clamp(0, count - 1);
    setState(() => _selected = (from + by) % count);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    final results = _results();
    _announce(selectionAnnouncement(results[_selected], _selected, count));
  }

  /// Tells a screen reader what changed: the keyboard stays in the field,
  /// so it would otherwise hear nothing.
  void _announce(String message) {
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        message,
        Directionality.of(context),
      ),
    );
  }

  /// Scrolls just enough to show the selected row.
  void _reveal() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final top = _selected * _rowHeight;
    final bottom = top + _rowHeight;
    if (top < position.pixels) {
      _scroll.jumpTo(top);
    } else if (bottom > position.pixels + position.viewportDimension) {
      _scroll.jumpTo(bottom - position.viewportDimension);
    }
  }

  void _open() {
    final results = _results();
    if (results.isEmpty) return;
    _close(results[_selected.clamp(0, results.length - 1)]);
  }

  /// Closes the palette, running [item] (none: just closes). Only once.
  void _close([PaletteItem? item]) {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop(item);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final items = ref.watch(paletteItemsProvider);
    final results = rankItems(_query, items);
    final selected = results.isEmpty
        ? -1
        : _selected.clamp(0, results.length - 1);
    // Grows by what two lines of text grow by (36 px at normal size).
    _rowHeight =
        CommandPalette.rowHeight +
        (MediaQuery.textScalerOf(context).scale(36) - 36).clamp(0, 80);
    // At most this tall; with large text the list takes what is left below
    // the field and above the key hints, and scrolls.
    final listHeight = math.max(
      _rowHeight * 2,
      math.min(400.0, MediaQuery.sizeOf(context).height - 300),
    );
    return Dialog(
      backgroundColor: Colors.transparent,
      // The top stays put while the list grows and shrinks with typing.
      insetPadding: const EdgeInsets.fromLTRB(
        Insets.xl,
        _top,
        Insets.xl,
        Insets.xl,
      ),
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: GlassPanel(
          strong: true,
          padding: const EdgeInsets.all(Insets.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                      _move(1),
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                      _move(-1),
                  const SingleActivator(LogicalKeyboardKey.enter): () =>
                      _open(),
                  const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
                      _open(),
                  const SingleActivator(LogicalKeyboardKey.escape): _close,
                },
                child: TextField(
                  key: const Key('palette-field'),
                  controller: _controller,
                  focusNode: _focus,
                  autofocus: true,
                  maxLength: 200,
                  style: context.text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  textInputAction: TextInputAction.go,
                  onChanged: (v) {
                    setState(() {
                      _query = v;
                      _selected = 0;
                      // A row filtered away is removed without being told
                      // the mouse left it: forget the hover.
                      _hovered = null;
                      if (_scroll.hasClients) _scroll.jumpTo(0);
                    });
                    _announceCount();
                  },
                  // Not onSubmitted: that drops focus.
                  onEditingComplete: _open,
                  decoration: InputDecoration(
                    hintText: 'Type a page name, e.g. cal for Calendar',
                    counterText: '',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: g.textSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: Insets.md),
              if (results.isEmpty)
                Flexible(
                  child: SingleChildScrollView(
                    child: EmptyState(
                      key: const Key('palette-empty'),
                      compact: true,
                      icon: Icons.search_off_rounded,
                      title: items.isEmpty
                          ? 'Nothing to search yet'
                          : 'No page matches “${_query.trim()}”',
                      message:
                          'Check the spelling or type fewer letters: “cal” '
                          'finds Calendar.',
                    ),
                  ),
                )
              else
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: listHeight),
                    // Always shown, so a longer list says there is more.
                    child: Scrollbar(
                      controller: _scroll,
                      thumbVisibility: true,
                      child: ListView.builder(
                        key: const Key('palette-results'),
                        controller: _scroll,
                        shrinkWrap: true,
                        // Room for the scrollbar beside the rows.
                        padding: const EdgeInsets.only(right: Insets.md),
                        itemExtent: _rowHeight,
                        itemCount: results.length,
                        itemBuilder: (context, i) => _ResultRow(
                          item: results[i],
                          selected: i == selected,
                          hovered: i == _hovered && i != selected,
                          onHover: (inside) {
                            if (inside) {
                              setState(() => _hovered = i);
                            } else if (_hovered == i) {
                              setState(() => _hovered = null);
                            }
                          },
                          onTap: () => _close(results[i]),
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: Insets.md),
              _KeyHints(canOpen: results.isNotEmpty),
            ],
          ),
        ),
      ),
    );
  }
}

/// The keys that work, as key caps like the rows' shortcuts. Enter is left
/// out when there is nothing to open.
class _KeyHints extends StatelessWidget {
  const _KeyHints({required this.canOpen});
  final bool canOpen;

  @override
  Widget build(BuildContext context) {
    final style = context.text.bodySmall?.copyWith(
      color: context.glass.textSecondary,
    );
    Widget hint(String keys, String what) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        KeyCaps(keys: keys),
        const SizedBox(width: 6),
        Text(what, style: style),
      ],
    );
    return Wrap(
      key: const Key('palette-hints'),
      spacing: Insets.md,
      runSpacing: Insets.xs,
      children: [
        if (canOpen) ...[hint('↑ + ↓', 'move'), hint('Enter', 'open')],
        hint('Esc', 'close'),
      ],
    );
  }
}

/// One result: icon, name, what it is and its shortcut. The selected row
/// has an outline and an Enter mark, not just a tint; a row under the mouse
/// only gets a faint fill.
class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.item,
    required this.selected,
    required this.hovered,
    required this.onHover,
    required this.onTap,
  });

  final PaletteItem item;
  final bool selected;
  final bool hovered;

  /// The mouse came in (true) or left (false).
  final ValueChanged<bool> onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Semantics(
      button: true,
      selected: selected,
      label: rowLabel(item),
      excludeSemantics: true,
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => onHover(true),
        onExit: (_) => onHover(false),
        child: GestureDetector(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Container(
              key: ValueKey('palette-item-${item.id}'),
              padding: const EdgeInsets.symmetric(horizontal: Insets.md),
              decoration: BoxDecoration(
                color: selected
                    ? g.accent.withValues(alpha: 0.18)
                    : hovered
                    ? g.textPrimary.withValues(alpha: 0.05)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(
                  color: selected ? g.textPrimary : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: Row(
                children: [
                  IconChip(icon: item.icon, color: g.accent),
                  const SizedBox(width: Insets.md),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: g.textPrimary,
                          ),
                        ),
                        if (item.detail != null)
                          Text(
                            item.detail!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Insets.sm),
                  Text(
                    item.kind.label,
                    style: context.text.labelMedium?.copyWith(
                      color: g.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (item.shortcut != null) ...[
                    const SizedBox(width: Insets.sm),
                    KeyCaps(keys: item.shortcut!),
                  ],
                  const SizedBox(width: Insets.sm),
                  // Always takes its room, so the row doesn't shift.
                  SizedBox(
                    width: 20,
                    child: selected
                        ? Tooltip(
                            message: 'Enter opens it',
                            child: Icon(
                              Icons.keyboard_return_rounded,
                              key: const Key('palette-selected-mark'),
                              size: 18,
                              color: g.textPrimary,
                            ),
                          )
                        : null,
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
