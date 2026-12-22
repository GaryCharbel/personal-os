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
import '../application/palette_records.dart';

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
///
/// Pages are matched at once. Tasks, projects, notes and habits are
/// searched in the database a moment after typing stops
/// ([CommandPalette.searchDelay]), and listed after the pages, each kind
/// under a small heading. Until the next search returns, the last one's
/// finds are re-ranked against what is typed now, so the list never shows
/// something that no longer matches.
class CommandPalette extends ConsumerStatefulWidget {
  const CommandPalette({super.key});

  /// Height of one result row at normal text size; it grows with the text.
  static const rowHeight = 56.0;

  /// Height of a group's heading at normal text size.
  static const headerHeight = 30.0;

  /// How long typing must pause before the database is searched.
  static const searchDelay = Duration(milliseconds: 120);

  @override
  ConsumerState<CommandPalette> createState() => _CommandPaletteState();
}

/// Space above the palette.
const _top = 72.0;

/// One line of the result list: a group's heading, a result, or how the
/// search of records is going.
sealed class _Entry {
  const _Entry();
}

class _Heading extends _Entry {
  const _Heading(this.kind);
  final PaletteKind kind;
}

class _Result extends _Entry {
  const _Result(this.item, this.index);
  final PaletteItem item;

  /// Its place among the results (headings and status lines not counted).
  final int index;
}

/// Records are being searched.
class _Searching extends _Entry {
  const _Searching();
}

/// Searching records failed.
class _SearchFailed extends _Entry {
  const _SearchFailed();
}

/// What the list shows for the current text.
typedef _View = ({List<_Entry> entries, List<PaletteItem> results});

class _CommandPaletteState extends ConsumerState<CommandPalette> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  String _query = '';

  /// The id of the row the keyboard chose; null for the first row. Kept
  /// by id, not place: new results arriving can move the row, and Enter
  /// must open the one that is highlighted.
  String? _selectedId;

  /// The text the records were last asked for ('' for none).
  String _searched = '';
  Timer? _debounce;

  /// The records the last finished search found, ranked again as the text
  /// changes; null until one has finished for this text.
  List<PaletteItem>? _found;

  /// The last search failed.
  bool _failed = false;

  /// The row under the mouse: shown, but weaker than the keyboard's choice,
  /// which the mouse never moves.
  int? _hovered;

  /// [CommandPalette.rowHeight] at the current text size.
  double _rowHeight = CommandPalette.rowHeight;

  /// [CommandPalette.headerHeight] at the current text size.
  double _headerHeight = CommandPalette.headerHeight;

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
  /// While records are still being searched, "nothing" isn't said yet.
  void _announceCount() {
    final results = _view().results;
    final count = results.length;
    if (count == _saidCount) return;
    if (count == 0 && _isSearching) return;
    _saidCount = count;
    _announce(
      resultsAnnouncement(
        count,
        _query,
        pagesOnly: results.every((r) => r.kind == PaletteKind.section),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Records are asked for and not back yet (or typing hasn't paused).
  bool get _isSearching =>
      _query.trim().isNotEmpty && _found == null && !_failed;

  /// The list for what is typed now. Keys can arrive before the next frame,
  /// so they use the current text, never the last frame's list.
  _View _view() {
    final groups = paletteGroups(
      _query,
      ref.read(paletteItemsProvider),
      _failed ? const [] : _found ?? const [],
    );
    final headed = _query.trim().isNotEmpty;
    final entries = <_Entry>[];
    final results = <PaletteItem>[];
    for (final g in groups) {
      if (headed) entries.add(_Heading(g.kind));
      for (final item in g.items) {
        entries.add(_Result(item, results.length));
        results.add(item);
      }
    }
    if (_isSearching) entries.add(const _Searching());
    if (_failed && headed) entries.add(const _SearchFailed());
    return (entries: entries, results: results);
  }

  /// Takes in what the search for [_searched] has come back with.
  void _takeRecords(AsyncValue<List<PaletteItem>> records) {
    if (records.isLoading && !records.hasValue) return;
    final failed = records.hasError;
    final found = failed ? null : records.value;
    if (failed == _failed && identical(found, _found)) return;
    _failed = failed;
    _found = found;
    // More (or fewer) results now: said once the frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _announceCount();
    });
  }

  void _onChanged(String text) {
    final blank = text.trim().isEmpty;
    final wasBlank = _query.trim().isEmpty;
    setState(() {
      _query = text;
      _selectedId = null;
      // A row filtered away is removed without being told the mouse left
      // it: forget the hover.
      _hovered = null;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      if (blank) {
        // No search for nothing: drop what was found.
        _searched = '';
        _found = null;
        _failed = false;
      } else if (wasBlank) {
        _found = null;
        _failed = false;
      }
    });
    _debounce?.cancel();
    if (!blank) {
      _debounce = Timer(CommandPalette.searchDelay, () {
        if (mounted && _searched != _query) {
          setState(() => _searched = _query);
        }
      });
    }
    _announceCount();
  }

  void _move(int by) {
    final results = _view().results;
    final count = results.length;
    if (count == 0) return;
    final to = (_selectedIn(results) + by) % count;
    setState(() => _selectedId = results[to].id);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    _announce(selectionAnnouncement(results[to], to, count));
  }

  /// Where the chosen row is among [results]: the first when none was
  /// chosen, or the one chosen is gone.
  int _selectedIn(List<PaletteItem> results) {
    final at = _selectedId == null
        ? -1
        : results.indexWhere((r) => r.id == _selectedId);
    return at == -1 ? 0 : at;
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

  double _extentOf(_Entry e) => e is _Heading ? _headerHeight : _rowHeight;

  /// Scrolls just enough to show the selected row, and its group's heading
  /// when that is right above it.
  void _reveal() {
    if (!mounted || !_scroll.hasClients) return;
    final view = _view();
    final entries = view.entries;
    final selected = _selectedIn(view.results);
    var top = 0.0;
    var at = -1;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      if (e is _Result && e.index == selected) {
        at = i;
        break;
      }
      top += _extentOf(e);
    }
    if (at == -1) return;
    final bottom = top + _rowHeight;
    if (at > 0 && entries[at - 1] is _Heading) top -= _headerHeight;
    final position = _scroll.position;
    if (top < position.pixels) {
      _scroll.jumpTo(top);
    } else if (bottom > position.pixels + position.viewportDimension) {
      _scroll.jumpTo(bottom - position.viewportDimension);
    }
  }

  void _open() {
    final results = _view().results;
    if (results.isEmpty) return;
    _close(results[_selectedIn(results)]);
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
    if (_searched.trim().isNotEmpty) {
      _takeRecords(ref.watch(paletteRecordsProvider(_searched)));
    }
    final view = _view();
    final entries = view.entries;
    final results = view.results;
    final selected = results.isEmpty ? -1 : _selectedIn(results);
    final scaler = MediaQuery.textScalerOf(context);
    // Grows by what two lines of text grow by (36 px at normal size).
    _rowHeight =
        CommandPalette.rowHeight + (scaler.scale(36) - 36).clamp(0, 80);
    _headerHeight =
        CommandPalette.headerHeight + (scaler.scale(16) - 16).clamp(0, 40);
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
                  onChanged: _onChanged,
                  // Not onSubmitted: that drops focus.
                  onEditingComplete: _open,
                  decoration: InputDecoration(
                    hintText: 'Find a page, task, project, note or habit',
                    counterText: '',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: g.textSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: Insets.md),
              if (entries.isEmpty)
                Flexible(
                  child: SingleChildScrollView(
                    child: EmptyState(
                      key: const Key('palette-empty'),
                      compact: true,
                      icon: Icons.search_off_rounded,
                      title: items.isEmpty && _query.trim().isEmpty
                          ? 'Nothing to search yet'
                          : 'Nothing matches “${_query.trim()}”',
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
                        itemExtentBuilder: (i, _) =>
                            i < entries.length ? _extentOf(entries[i]) : null,
                        itemCount: entries.length,
                        itemBuilder: (context, i) => switch (entries[i]) {
                          _Heading(:final kind) => _GroupHeading(kind: kind),
                          _Searching() => const _SearchStatus(failed: false),
                          _SearchFailed() => const _SearchStatus(failed: true),
                          _Result(:final item, :final index) => _ResultRow(
                            item: item,
                            selected: index == selected,
                            hovered: index == _hovered && index != selected,
                            onHover: (inside) {
                              if (inside) {
                                setState(() => _hovered = index);
                              } else if (_hovered == index) {
                                setState(() => _hovered = null);
                              }
                            },
                            onTap: () => _close(item),
                          ),
                        },
                      ),
                    ),
                  ),
                ),
              // A rule under the list: a row cut off by its bottom edge
              // reads as scrolled, not as clipped.
              if (entries.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Insets.xs),
                  child: Divider(height: 1, thickness: 1, color: g.border),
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

/// A group's heading: its kind, in small capitals.
class _GroupHeading extends StatelessWidget {
  const _GroupHeading({required this.kind});
  final PaletteKind kind;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Container(
      key: ValueKey('palette-group-${kind.name}'),
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.fromLTRB(Insets.md, 0, Insets.md, Insets.xs),
      child: Text(
        kind.plural.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.text.labelSmall?.copyWith(
          color: context.glass.textSecondary,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.1,
        ),
      ),
    ),
  );
}

/// How the search of tasks, projects, notes and habits is going: under
/// way, or failed (with what to do). Pages are listed either way.
class _SearchStatus extends StatelessWidget {
  const _SearchStatus({required this.failed});
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: Key(failed ? 'palette-search-failed' : 'palette-searching'),
        padding: const EdgeInsets.symmetric(horizontal: Insets.md),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              child: Center(
                child: failed
                    ? const Icon(
                        Icons.error_outline_rounded,
                        color: AppPalette.danger,
                      )
                    : SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: g.accent,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: Insets.md),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    failed
                        ? 'Couldn’t search tasks, projects, notes and habits'
                        : 'Searching tasks, projects, notes and habits…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: g.textPrimary,
                    ),
                  ),
                  if (failed)
                    Text(
                      'Pages still work. Type again to retry; if it keeps '
                      'failing, restart the app.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall,
                    ),
                ],
              ),
            ),
          ],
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
                  if (item.side case final side?) ...[
                    const SizedBox(width: Insets.sm),
                    // A column as wide as the widest pill, right-aligned,
                    // so the pills line up whatever the side.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: MediaQuery.textScalerOf(context).scale(72),
                      ),
                      child: Align(
                        widthFactor: 1,
                        alignment: Alignment.centerRight,
                        child: Pill(
                          label: side.label,
                          // Darker on a light background, to stay readable.
                          color: g.isDark
                              ? AppPalette.environment(side)
                              : Color.lerp(
                                  AppPalette.environment(side),
                                  Colors.black,
                                  0.4,
                                ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: Insets.sm),
                  // As wide as the longest kind, so the side pills line up.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: item.side == null
                          ? 0
                          : MediaQuery.textScalerOf(context).scale(48),
                    ),
                    child: Text(
                      item.kind.label,
                      style: context.text.labelMedium?.copyWith(
                        color: g.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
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
