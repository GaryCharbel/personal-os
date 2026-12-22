import 'package:markdown/markdown.dart' as md;

/// The Markdown a note understands: headings, lists and checklists, quotes,
/// code, bold, italic, strikethrough and links. No HTML: what's typed
/// between angle brackets stays text.
final _extensions = md.ExtensionSet(
  List<md.BlockSyntax>.unmodifiable(const <md.BlockSyntax>[
    md.FencedCodeBlockSyntax(),
    md.SetextHeaderSyntax(),
    md.UnorderedListWithCheckboxSyntax(),
    md.OrderedListWithCheckboxSyntax(),
  ]),
  List<md.InlineSyntax>.unmodifiable(<md.InlineSyntax>[
    md.StrikethroughSyntax(),
    md.AutolinkExtensionSyntax(),
  ]),
);

/// [body] as Markdown blocks.
List<md.Node> parseNote(String body) =>
    md.Document(extensionSet: _extensions, encodeHtml: false).parse(body);

/// A checkbox in a list item (`<input type="checkbox">` in the parsed text).
bool isTaskBox(md.Node n) =>
    n is md.Element && n.tag == 'input' && n.attributes['type'] == 'checkbox';

/// What a checklist line says, for telling lines apart: its letters and
/// digits only (so `**Milk**` and "Milk" are the same).
String _gist(String text) =>
    text.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').toLowerCase();

/// A checklist item as the parser shows it: whether it's ticked and its
/// own text (not its sub-items').
typedef TaskItem = ({bool checked, String text});

String _ownText(List<md.Node> nodes) => nodes
    .where((n) => !(n is md.Element && (n.tag == 'ul' || n.tag == 'ol')))
    .map((n) => n.textContent)
    .join()
    .split('\n')
    .first
    .trim();

/// The checklist item [li] is, or null when it's a plain list item. Its
/// box is its first node, or the first node of its first paragraph.
({TaskItem item, List<md.Node> rest})? taskItemOf(md.Element li) {
  final kids = li.children ?? const <md.Node>[];
  if (kids.isEmpty) return null;
  final first = kids.first;
  if (isTaskBox(first)) {
    final rest = kids.sublist(1);
    return (
      item: (
        checked: (first as md.Element).attributes.containsKey('checked'),
        text: _ownText(rest),
      ),
      rest: rest,
    );
  }
  if (first is md.Element &&
      first.tag == 'p' &&
      (first.children?.isNotEmpty ?? false) &&
      isTaskBox(first.children!.first)) {
    final box = first.children!.first as md.Element;
    final words = first.children!.sublist(1);
    return (
      item: (
        checked: box.attributes.containsKey('checked'),
        text: _ownText(words),
      ),
      rest: [md.Element('p', words), ...kids.sublist(1)],
    );
  }
  return null;
}

/// Every checklist item in [nodes], in reading order.
List<TaskItem> taskItems(List<md.Node> nodes) {
  final out = <TaskItem>[];
  void walk(List<md.Node> nodes) {
    for (final n in nodes) {
      if (n is! md.Element) continue;
      if (n.tag == 'li') {
        final t = taskItemOf(n);
        if (t != null) out.add(t.item);
      }
      walk(n.children ?? const []);
    }
  }

  walk(nodes);
  return out;
}

/// Whether the boxes the parser shows for [body] are, one for one, the
/// checklist lines found in its text (same order, same tick, same words).
/// Only then can a box be ticked by its number: otherwise a tick could
/// rewrite another line.
bool tasksLineUp(List<md.Node> nodes, String body) {
  final items = taskItems(nodes);
  final marks = taskMarks(body);
  if (items.length != marks.length) return false;
  for (var i = 0; i < items.length; i++) {
    if (items[i].checked != marks[i].checked) return false;
    final a = _gist(items[i].text), b = _gist(marks[i].text);
    if (!(a.startsWith(b) || b.startsWith(a))) return false;
  }
  return true;
}

final _fenceOpen = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
final _taskLine = RegExp(
  r'^(\s*(?:>\s*)*(?:[-*+]|\d{1,9}[.)])\s+)\[([ xX])\][ \t]+(\S.*)$',
);

/// A checklist line in a note's text: where its mark (the character
/// between the brackets) is, whether it's ticked, and what it says.
typedef TaskMark = ({int offset, bool checked, String text});

/// Every checklist line of [body], in order. Lines inside a fenced code
/// block aren't checklists.
List<TaskMark> taskMarks(String body) {
  final marks = <TaskMark>[];
  var offset = 0;
  // The open code block's fence, when inside one.
  String? fence;
  for (final raw in body.split('\n')) {
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    final f = _fenceOpen.firstMatch(line);
    if (fence != null) {
      // Closed by the same character, at least as long, with nothing after.
      if (f != null &&
          f.group(1)![0] == fence[0] &&
          f.group(1)!.length >= fence.length &&
          f.group(2)!.trim().isEmpty) {
        fence = null;
      }
    } else if (f != null &&
        !(f.group(1)!.startsWith('`') && f.group(2)!.contains('`'))) {
      // (backticks later on the line: inline code, not a block)
      fence = f.group(1);
    } else {
      final m = _taskLine.firstMatch(line);
      if (m != null) {
        marks.add((
          offset: offset + m.group(1)!.length + 1,
          checked: m.group(2) != ' ',
          text: m.group(3)!.trim(),
        ));
      }
    }
    offset += raw.length + 1;
  }
  return marks;
}

/// How far a note's checklist is: ticked of all, or null when it has none.
({int done, int total})? taskProgress(String body) {
  final marks = taskMarks(body);
  if (marks.isEmpty) return null;
  return (done: marks.where((m) => m.checked).length, total: marks.length);
}

/// [body] with its checklist line number [index] (from 0) ticked, or
/// unticked when it was. Unchanged when there is no such line.
String toggleTask(String body, int index) {
  final marks = taskMarks(body);
  if (index < 0 || index >= marks.length) return body;
  final m = marks[index];
  return body.replaceRange(m.offset, m.offset + 1, m.checked ? ' ' : 'x');
}
