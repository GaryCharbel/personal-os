import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../application/note_markdown.dart';

/// A note's text as formatted Markdown. Checklist lines can be ticked:
/// [onToggleTask] gets the line's number among the note's checklist lines.
class NoteMarkdown extends StatelessWidget {
  const NoteMarkdown({
    super.key,
    required this.body,
    this.onToggleTask,
    this.onOpenLink,
  });

  final String body;
  final ValueChanged<int>? onToggleTask;

  /// Opens a link's address. Null: links read as text.
  final ValueChanged<String>? onOpenLink;

  @override
  Widget build(BuildContext context) {
    final nodes = parseNote(body);
    // A tick is written back by line number: only when the lines found in
    // the text are the boxes shown (otherwise they're shown, not ticked).
    final tickable =
        onToggleTask != null && countTaskBoxes(nodes) == taskMarks(body).length;
    final r = _Renderer(
      context,
      onToggleTask: tickable ? onToggleTask : null,
      onOpenLink: onOpenLink,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: r.blocks(nodes),
    );
  }
}

const _blockTags = {
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'p',
  'ul',
  'ol',
  'blockquote',
  'pre',
  'hr',
};

class _Renderer {
  _Renderer(this.context, {this.onToggleTask, this.onOpenLink});

  final BuildContext context;
  final ValueChanged<int>? onToggleTask;
  final ValueChanged<String>? onOpenLink;

  /// The next checkbox's number, in reading order.
  int _box = 0;

  GlassTokens get g => context.glass;

  TextStyle get _base =>
      context.text.bodyLarge!.copyWith(color: g.textPrimary, height: 1.45);

  static const _mono = TextStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: ['Menlo', 'DejaVu Sans Mono', 'monospace'],
  );

  /// [nodes] as widgets, with space between them.
  List<Widget> blocks(List<md.Node> nodes, {double gap = Insets.md}) {
    final out = <Widget>[];
    void add(Widget w) {
      if (out.isNotEmpty) out.add(SizedBox(height: gap));
      out.add(w);
    }

    // Text sitting directly among blocks (a tight list item) is a paragraph.
    var inline = <md.Node>[];
    void flush() {
      if (inline.isEmpty) return;
      add(_text(inline, _base));
      inline = [];
    }

    for (final n in nodes) {
      if (n is md.Element && _blockTags.contains(n.tag)) {
        flush();
        add(_block(n));
      } else {
        inline.add(n);
      }
    }
    flush();
    return out;
  }

  Widget _block(md.Element e) {
    final kids = e.children ?? const <md.Node>[];
    switch (e.tag) {
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final style = switch (e.tag) {
          'h1' => context.text.headlineSmall,
          'h2' => context.text.titleLarge,
          'h3' => context.text.titleMedium,
          _ => context.text.titleSmall,
        };
        return Semantics(
          header: true,
          child: _text(
            kids,
            style!.copyWith(fontWeight: FontWeight.w800, color: g.textPrimary),
          ),
        );
      case 'p':
        return _text(kids, _base);
      case 'ul':
      case 'ol':
        return _list(e, kids);
      case 'blockquote':
        return Container(
          padding: const EdgeInsets.only(left: Insets.md),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: g.accent.withValues(alpha: 0.6),
                width: 3,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: blocks(kids, gap: Insets.sm),
          ),
        );
      case 'pre':
        return Container(
          padding: const EdgeInsets.all(Insets.md),
          decoration: BoxDecoration(
            color: g.textSecondary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              e.textContent.replaceFirst(RegExp(r'\n$'), ''),
              style: context.text.bodyMedium!
                  .copyWith(color: g.textPrimary, height: 1.4)
                  .merge(_mono),
            ),
          ),
        );
      case 'hr':
        return Divider(height: Insets.md, color: g.border);
      default:
        return _text(kids, _base);
    }
  }

  Widget _list(md.Element list, List<md.Node> items) {
    final ordered = list.tag == 'ol';
    var number = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    final rows = <Widget>[];
    for (final item in items) {
      if (item is! md.Element || item.tag != 'li') continue;
      var kids = item.children ?? const <md.Node>[];
      // A checklist line's box is its first node, or the first node of its
      // first paragraph.
      md.Element? box;
      if (kids.isNotEmpty && isTaskBox(kids.first)) {
        box = kids.first as md.Element;
        kids = kids.sublist(1);
      } else if (kids.firstOrNull case final md.Element p
          when p.tag == 'p' &&
              (p.children?.isNotEmpty ?? false) &&
              isTaskBox(p.children!.first)) {
        box = p.children!.first as md.Element;
        kids = [md.Element('p', p.children!.sublist(1)), ...kids.sublist(1)];
      }
      final Widget mark;
      if (box != null) {
        final index = _box++;
        final checked = box.attributes.containsKey('checked');
        final toggle = onToggleTask;
        final label = item.textContent.trim();
        mark = Padding(
          padding: const EdgeInsets.only(top: 2, right: Insets.sm),
          child: toggle == null
              ? Icon(
                  checked
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                  color: checked ? g.accent : g.textSecondary,
                  semanticLabel: checked ? 'Done' : 'Not done',
                )
              : AnimatedCheck(
                  key: ValueKey('note-task-$index'),
                  checked: checked,
                  size: 20,
                  focusable: true,
                  semanticLabel: label,
                  onChanged: (_) => toggle(index),
                ),
        );
      } else {
        mark = SizedBox(
          width: ordered ? 30 : 20,
          child: Text(
            ordered ? '${number++}.' : '•',
            style: _base.copyWith(
              color: g.textSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      }
      final done = box != null && box.attributes.containsKey('checked');
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              mark,
              Expanded(
                child: Opacity(
                  opacity: done ? 0.6 : 1,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: blocks(kids, gap: Insets.xs),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  Widget _text(List<md.Node> nodes, TextStyle style) =>
      Text.rich(TextSpan(style: style, children: _spans(nodes, style)));

  List<InlineSpan> _spans(List<md.Node> nodes, TextStyle style) => [
    for (final n in nodes) _span(n, style),
  ];

  InlineSpan _span(md.Node n, TextStyle style) {
    if (n is! md.Element) return TextSpan(text: n.textContent);
    final kids = n.children ?? const <md.Node>[];
    switch (n.tag) {
      case 'strong':
        final s = style.copyWith(fontWeight: FontWeight.w800);
        return TextSpan(style: s, children: _spans(kids, s));
      case 'em':
        final s = style.copyWith(fontStyle: FontStyle.italic);
        return TextSpan(style: s, children: _spans(kids, s));
      case 'del':
        final s = style.copyWith(
          decoration: TextDecoration.lineThrough,
          color: g.textSecondary,
        );
        return TextSpan(style: s, children: _spans(kids, s));
      case 'code':
        return TextSpan(
          text: n.textContent,
          style: style
              .copyWith(
                backgroundColor: g.textSecondary.withValues(alpha: 0.14),
              )
              .merge(_mono),
        );
      case 'br':
        return const TextSpan(text: '\n');
      case 'a':
        final href = n.attributes['href'] ?? '';
        final open = onOpenLink;
        final s = style.copyWith(
          color: g.accent,
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.underline,
          decorationColor: g.accent,
        );
        if (open == null || href.isEmpty) {
          return TextSpan(style: s, children: _spans(kids, s));
        }
        // A widget, so the link is a tab stop with a tooltip of where it
        // goes.
        return WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Tooltip(
            message: href,
            child: Semantics(
              link: true,
              child: InkWell(
                onTap: () => open(href),
                child: Text.rich(TextSpan(style: s, children: _spans(kids, s))),
              ),
            ),
          ),
        );
      default:
        return TextSpan(children: _spans(kids, style));
    }
  }
}
