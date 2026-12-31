import 'dart:math' as math;

import 'package:flutter/foundation.dart' show LicenseEntry;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../application/licences.dart';

/// Opens the licences of the app and of everything it includes. For reading
/// only: there is nothing to accept.
Future<void> showLicences(BuildContext context) => showAppDialog<void>(
  context: context,
  builder: (_) => const LicencesDialog(),
);

/// Packages on the left, the chosen one's licences on the right. Type to
/// find a package, Up and Down choose, Page Up and Page Down read, Esc
/// closes; the field keeps the keyboard meanwhile. A click in the licence
/// text takes the keyboard there, to select and copy: the text is outlined,
/// the same keys still work, and Tab or a click goes back to the field.
class LicencesDialog extends ConsumerStatefulWidget {
  const LicencesDialog({super.key});

  /// Height of one package row at normal text size; it grows with the text.
  static const rowHeight = 56.0;

  @override
  ConsumerState<LicencesDialog> createState() => _LicencesDialogState();
}

class _LicencesDialogState extends ConsumerState<LicencesDialog> {
  final _controller = TextEditingController();
  final _focus = FocusNode(debugLabel: 'licences search');
  final _listScroll = ScrollController();
  final _textScroll = ScrollController();
  String _query = '';
  int _selected = 0;

  /// [LicencesDialog.rowHeight] at the current text size.
  double _rowHeight = LicencesDialog.rowHeight;

  /// The text and window size last laid out for.
  (double, Size)? _laidOutFor;

  /// Set once it has been asked to close: a second Esc during the closing
  /// animation must not close the page underneath.
  bool _closing = false;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    _listScroll.dispose();
    _textScroll.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  void _search(String query) {
    setState(() {
      _query = query;
      _selected = 0;
    });
    if (_listScroll.hasClients) _listScroll.jumpTo(0);
    if (_textScroll.hasClients) _textScroll.jumpTo(0);
  }

  void _select(int index) {
    if (index == _selected) return;
    setState(() => _selected = index);
    if (_textScroll.hasClients) _textScroll.jumpTo(0);
  }

  /// Chooses the package [by] rows away, stopping at both ends.
  void _move(int by) {
    final packages = ref.read(licencesProvider).value ?? const [];
    final count = filterLicences(packages, _query).length;
    if (count == 0) return;
    _select((_selected + by).clamp(0, count - 1));
    // After the frame: keys can arrive before the list they move in does.
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  /// Scrolls just enough to show the chosen row.
  void _reveal() {
    if (!mounted || !_listScroll.hasClients) return;
    final position = _listScroll.position;
    final top = _selected * _rowHeight;
    final bottom = top + _rowHeight;
    if (top < position.pixels) {
      _listScroll.jumpTo(top);
    } else if (bottom > position.pixels + position.viewportDimension) {
      _listScroll.jumpTo(bottom - position.viewportDimension);
    }
  }

  /// Scrolls the licence text by most of a page, up (-1) or down (1).
  void _read(int direction) {
    if (!_textScroll.hasClients) return;
    final position = _textScroll.position;
    _textScroll.jumpTo(
      (position.pixels + direction * position.viewportDimension * 0.85).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  void _retry() {
    ref.invalidate(licencesProvider);
    // The button goes away: the keyboard stays somewhere useful.
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    // Grows by what two lines of text grow by (36 px at normal size).
    _rowHeight =
        LicencesDialog.rowHeight +
        math.max(0, MediaQuery.textScalerOf(context).scale(36) - 36);
    // Another text or window size moves the rows: keep the chosen one in
    // view.
    final layout = (_rowHeight, MediaQuery.sizeOf(context));
    if (_laidOutFor != null && _laidOutFor != layout) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
    _laidOutFor = layout;
    final licences = ref.watch(licencesProvider);
    final canChoose =
        !licences.isLoading &&
        !licences.hasError &&
        filterLicences(licences.value ?? const [], _query).isNotEmpty;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(Insets.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040, maxHeight: 800),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
            const SingleActivator(LogicalKeyboardKey.pageDown): () => _read(1),
            const SingleActivator(LogicalKeyboardKey.pageUp): () => _read(-1),
            const SingleActivator(LogicalKeyboardKey.escape): _close,
          },
          child: GlassPanel(
            strong: true,
            padding: const EdgeInsets.all(Insets.xl),
            // Ink (the rows' hover) must paint above the panel's fill.
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Header(onClose: _close),
                  const SizedBox(height: Insets.lg),
                  TextField(
                    key: const Key('licences-search'),
                    controller: _controller,
                    focusNode: _focus,
                    autofocus: true,
                    onChanged: _search,
                    // A click on a package keeps the keyboard here, so the
                    // arrows go on from it.
                    onTapOutside: (_) {},
                    // Enter has nothing to do, and must not drop the focus.
                    onEditingComplete: () {},
                    decoration: InputDecoration(
                      hintText: 'Find a package, e.g. sqlite',
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: g.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: Insets.lg),
                  Expanded(
                    child: licences.when(
                      // 'Try again' shows that it is trying.
                      skipLoadingOnRefresh: false,
                      loading: () => _Centred(
                        Column(
                          children: [
                            const LoadingState(),
                            const SizedBox(height: Insets.md),
                            Text(
                              'Loading licences',
                              style: context.text.titleSmall,
                            ),
                          ],
                        ),
                      ),
                      error: (_, _) => _Centred(
                        EmptyState(
                          key: const Key('licences-error'),
                          icon: Icons.error_outline_rounded,
                          title: "Couldn't read the licences",
                          message:
                              'The list that comes with the app is '
                              'missing or damaged. Try again; if it keeps '
                              'failing, install Personal OS again. Your '
                              'data is not affected.',
                          action: OutlinedButton.icon(
                            onPressed: _retry,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Try again'),
                          ),
                        ),
                      ),
                      data: _packages,
                    ),
                  ),
                  const SizedBox(height: Insets.md),
                  _KeyHints(canChoose: canChoose),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _packages(List<PackageLicences> packages) {
    final found = filterLicences(packages, _query);
    if (found.isEmpty) {
      return _Centred(
        packages.isEmpty
            ? const EmptyState(
                key: Key('licences-none'),
                icon: Icons.description_outlined,
                title: 'No licences in this copy',
                message:
                    'They come with the app. Install Personal OS again to '
                    'get them back.',
              )
            : EmptyState(
                key: const Key('licences-no-match'),
                icon: Icons.search_off_rounded,
                title: 'No package matches “${_query.trim()}”',
                message: 'Check the spelling or type fewer letters.',
              ),
      );
    }
    final selected = _selected.clamp(0, found.length - 1);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 300,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  found.length == 1 ? '1 package' : '${found.length} packages',
                  key: const Key('licences-count'),
                  style: context.text.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: Insets.sm),
              const _ScrollEdge(),
              const SizedBox(height: Insets.xs),
              Expanded(
                child: Scrollbar(
                  controller: _listScroll,
                  thumbVisibility: true,
                  child: ListView.builder(
                    key: const Key('licences-list'),
                    controller: _listScroll,
                    // Room for the scrollbar beside the rows.
                    padding: const EdgeInsets.only(right: Insets.md),
                    itemExtent: _rowHeight,
                    itemCount: found.length,
                    itemBuilder: (context, i) => _PackageRow(
                      package: found[i],
                      selected: i == selected,
                      onTap: () => _select(i),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: Insets.lg),
        Expanded(
          child: _LicenceText(package: found[selected], scroll: _textScroll),
        ),
      ],
    );
  }
}

/// Centred while it fits, scrolling when it doesn't (large text).
class _Centred extends StatelessWidget {
  const _Centred(this.child);
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Center(child: SingleChildScrollView(child: child));
}

class _Header extends StatelessWidget {
  const _Header({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      // The title gets all the room up to the button.
      Expanded(
        child: Row(
          children: [
            Flexible(
              child: Semantics(
                header: true,
                child: Text(
                  'Licences',
                  style: context.text.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: Insets.sm),
            Tooltip(
              message:
                  'Personal OS is under the MIT License. The packages and '
                  'fonts it includes or is built with have their own '
                  'licences. This is for reading: there is nothing to accept.',
              child: Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: context.glass.textSecondary,
              ),
            ),
          ],
        ),
      ),
      GlassIconButton(
        key: const Key('licences-close'),
        icon: Icons.close_rounded,
        tooltip: 'Close (Esc)',
        onPressed: onClose,
      ),
    ],
  );
}

/// One package: its name and how many licences it comes under. The chosen
/// one has an outline, not just a tint.
class _PackageRow extends StatelessWidget {
  const _PackageRow({
    required this.package,
    required this.selected,
    required this.onTap,
  });

  final PackageLicences package;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final radius = BorderRadius.circular(Radii.md);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          key: ValueKey('licences-package-${package.name}'),
          // The arrows choose; the keyboard stays in the field.
          canRequestFocus: false,
          borderRadius: radius,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: Insets.md),
            decoration: BoxDecoration(
              color: selected ? g.accent.withValues(alpha: 0.18) : null,
              borderRadius: radius,
              border: Border.all(
                color: selected ? g.textPrimary : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  package.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: g.textPrimary,
                  ),
                ),
                Text(
                  package.countLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The licences of one package, to read and to copy from. Each is laid out
/// only when scrolled to: some packages have hundreds.
class _LicenceText extends StatefulWidget {
  const _LicenceText({required this.package, required this.scroll});
  final PackageLicences package;
  final ScrollController scroll;

  @override
  State<_LicenceText> createState() => _LicenceTextState();
}

class _LicenceTextState extends State<_LicenceText> {
  /// Taken by a click, to select and copy; Tab passes it by.
  final _focus = FocusNode(debugLabel: 'licence text', skipTraversal: true);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _focus,
    builder: (context, child) => Container(
      key: const Key('licences-text-outline'),
      foregroundDecoration: _focus.hasFocus
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.lg),
              border: Border.all(color: context.glass.textPrimary, width: 2),
            )
          : null,
      child: child,
    ),
    child: _surface(context),
  );

  Widget _surface(BuildContext context) {
    final package = widget.package;
    final scroll = widget.scroll;
    final count = package.entries.length;
    return GlassSurface(
      shadowStrength: 0.5,
      padding: const EdgeInsets.fromLTRB(
        Insets.lg,
        Insets.lg,
        Insets.xs,
        Insets.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            header: true,
            child: Text(
              package.label,
              key: const Key('licences-title'),
              style: context.text.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: Insets.sm),
          const Padding(
            padding: EdgeInsets.only(right: Insets.md),
            child: _ScrollEdge(),
          ),
          Expanded(
            child: SelectionArea(
              focusNode: _focus,
              child: Scrollbar(
                controller: scroll,
                thumbVisibility: true,
                child: ListView.builder(
                  key: const Key('licences-text'),
                  controller: scroll,
                  padding: const EdgeInsets.only(
                    top: Insets.md,
                    right: Insets.lg,
                    bottom: Insets.lg,
                  ),
                  itemCount: count,
                  itemBuilder: (context, i) => _Licence(
                    entry: package.entries[i],
                    heading: count == 1 ? null : 'Licence ${i + 1} of $count',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The line that what scrolls disappears behind.
class _ScrollEdge extends StatelessWidget {
  const _ScrollEdge();

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, thickness: 1, color: context.glass.border);
}

/// One licence's text, under [heading] when there are several.
class _Licence extends StatelessWidget {
  const _Licence({required this.entry, this.heading});
  final LicenseEntry entry;
  final String? heading;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (heading != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Insets.sm),
            child: Text(
              heading!,
              style: context.text.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        Text(
          licenceText(entry),
          style: context.text.bodyMedium?.copyWith(
            color: context.glass.textPrimary,
            height: 1.5,
          ),
        ),
        if (heading != null) const SizedBox(height: Insets.md),
      ],
    );
  }
}

/// The keys that work now: choosing and reading only when there are
/// packages to choose from.
class _KeyHints extends StatelessWidget {
  const _KeyHints({required this.canChoose});
  final bool canChoose;

  @override
  Widget build(BuildContext context) {
    Widget hint(String keys, String what) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        KeyCaps(keys: keys),
        const SizedBox(width: 6),
        Text(
          what,
          style: context.text.bodySmall?.copyWith(
            color: context.glass.textSecondary,
          ),
        ),
      ],
    );
    return Wrap(
      spacing: Insets.md,
      runSpacing: Insets.xs,
      children: [
        if (canChoose) ...[
          hint('↑ + ↓', 'choose'),
          hint('PgUp + PgDn', 'read'),
        ],
        hint('Esc', 'close'),
      ],
    );
  }
}
