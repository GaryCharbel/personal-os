import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../application/note_markdown.dart';

/// A note's text as formatted Markdown. Checklist lines can be ticked:
/// [onToggleTask] gets the line's number among the note's checklist lines.
class NoteMarkdown extends StatefulWidget {
  const NoteMarkdown({
    super.key,
    required this.body,
    this.onToggleTask,
    this.onOpenLink,
  });

  final String body;
  final ValueChanged<int>? onToggleTask;

  /// Opens a link's address. Null: links read as plain text, with the
  /// address after them.
  final ValueChanged<String>? onOpenLink;

  @override
  State<NoteMarkdown> createState() => _NoteMarkdownState();
}

class _NoteMarkdownState extends State<NoteMarkdown> {
  // Parsed once per text, not on every rebuild.
  late List<md.Node> _nodes = parseNote(widget.body);
  late bool _linedUp = tasksLineUp(_nodes, widget.body);

  @override
  void didUpdateWidget(NoteMarkdown old) {
    super.didUpdateWidget(old);
    if (old.body != widget.body) {
      _nodes = parseNote(widget.body);
      _linedUp = tasksLineUp(_nodes, widget.body);
    }
  }

  @override
  Widget build(BuildContext context) {
    // A tick is written back by line number: only when the boxes shown
    // are, one for one, the lines found in the text (otherwise they're
    // shown, not ticked).
    final r = _Renderer(
      context,
      onToggleTask: _linedUp ? widget.onToggleTask : null,
      onOpenLink: widget.onOpenLink,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: r.blocks(_nodes),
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
      final task = taskItemOf(item);
      final kids = task?.rest ?? item.children ?? const <md.Node>[];
      final Widget mark;
      if (task != null) {
        final index = _box++;
        final checked = task.item.checked;
        final toggle = onToggleTask;
        mark = Padding(
          padding: const EdgeInsets.only(top: 2, right: Insets.sm),
          child: toggle == null
              ? Tooltip(
                  message:
                      'This checklist can’t be ticked here. Switch to '
                      'Write and change it in the text.',
                  child: Icon(
                    checked
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    key: ValueKey('note-task-fixed-$index'),
                    size: 20,
                    color: checked ? g.accent : g.textSecondary,
                    semanticLabel: checked ? 'Done' : 'Not done',
                  ),
                )
              : AnimatedCheck(
                  key: ValueKey('note-task-$index'),
                  checked: checked,
                  size: 20,
                  focusable: true,
                  semanticLabel: task.item.text,
                  onChanged: (_) => toggle(index),
                ),
        );
      } else {
        mark = ConstrainedBox(
          // (wide enough for two digits; a longer number takes its room)
          constraints: BoxConstraints(minWidth: ordered ? 30 : 20),
          child: Padding(
            padding: const EdgeInsets.only(right: Insets.xs),
            child: Text(
              ordered ? '${number++}.' : '•',
              style: _base.copyWith(
                color: g.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
      final done = task?.item.checked ?? false;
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
      case 'img':
        // (a picture isn't shown: it reads as a link to it)
        final image = n.tag == 'img';
        final href = n.attributes[image ? 'src' : 'href'] ?? '';
        final words = image
            ? <md.Node>[
                md.Text(
                  (n.attributes['alt'] ?? '').trim().isEmpty
                      ? 'image'
                      : n.attributes['alt']!,
                ),
              ]
            : kids;
        final open = onOpenLink;
        if (open == null || href.isEmpty) {
          // Not something to click: plain text, with the address after
          // the words (unless they are the address) so it can be read and
          // copied.
          final label = words.map((w) => w.textContent).join();
          final showHref = href.isNotEmpty && label.trim() != href;
          return TextSpan(
            style: style,
            children: [
              ..._spans(words, style),
              if (showHref) TextSpan(text: ' ($href)'),
            ],
          );
        }
        final s = style.copyWith(
          color: g.accent,
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.underline,
          decorationColor: g.accent,
        );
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
                child: Text.rich(
                  TextSpan(style: s, children: _spans(words, s)),
                ),
              ),
            ),
          ),
        );
      default:
        return TextSpan(children: _spans(kids, style));
    }
  }
}
