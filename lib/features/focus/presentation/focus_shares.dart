import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/common.dart';
import '../../../domain/services/focus_totals.dart';

/// How many tasks or projects show before "N more".
const focusSharesTop = 6;

/// The tasks or projects focus time went to, most first: the top
/// [focusSharesTop], and the others behind "N more". Shared by the Focus
/// history and the Analytics page.
class FocusSharesList extends StatefulWidget {
  const FocusSharesList({
    super.key,
    required this.title,
    required this.icon,
    required this.none,
    required this.deleted,
    required this.shares,
  });

  final String title;
  final IconData icon;

  /// What time without one is listed as, and time with a deleted one that
  /// has no name.
  final String none;
  final String deleted;
  final List<FocusShare> shares;

  @override
  State<FocusSharesList> createState() => _FocusSharesListState();
}

class _FocusSharesListState extends State<FocusSharesList> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final shares = widget.shares;
    final more = shares.length - focusSharesTop;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.title,
          style: context.text.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: g.textPrimary,
          ),
        ),
        const SizedBox(height: Insets.xs),
        for (final s in _all ? shares : shares.take(focusSharesTop))
          _row(context, s),
        if (more > 0)
          TextButton(
            onPressed: () => setState(() => _all = !_all),
            child: Text(_all ? 'Show less' : '$more more'),
          ),
      ],
    );
  }

  Widget _row(BuildContext context, FocusShare s) {
    final g = context.glass;
    final named = s.kind == FocusShareKind.named;
    final stored = s.name?.trim() ?? '';
    final name = switch (s.kind) {
      FocusShareKind.named => stored,
      FocusShareKind.deleted => stored.isEmpty ? widget.deleted : stored,
      FocusShareKind.none => widget.none,
    };
    final style = context.text.bodyLarge!.copyWith(
      fontWeight: FontWeight.w700,
      color: named ? g.textPrimary : g.textSecondary,
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            IconChip(
              icon: widget.icon,
              color: named ? g.accent : g.textSecondary,
              size: 28,
            ),
            const SizedBox(width: Insets.md),
            Expanded(
              child: Row(
                children: [
                  Flexible(child: _Name(name, style: style)),
                  // On its own, so a long name never cuts the mark off.
                  if (s.kind == FocusShareKind.deleted && stored.isNotEmpty)
                    Text(' (deleted)', maxLines: 1, style: style),
                ],
              ),
            ),
            const SizedBox(width: Insets.md),
            Text(
              formatMinutes(s.focused.inMinutes),
              style: context.text.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: g.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A name on one line; where it's cut off, the whole of it in a tooltip.
class _Name extends StatelessWidget {
  const _Name(this.name, {required this.style});

  final String name;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(
          text: name,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      // Too wide, or with a line break in it.
      final cut = painter.width > box.maxWidth || painter.didExceedMaxLines;
      painter.dispose();
      final text = Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
      if (!cut) return text;
      // Screen readers read the whole name from the text itself.
      return Tooltip(message: name, excludeFromSemantics: true, child: text);
    },
  );
}
