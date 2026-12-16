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

/// How many checkboxes [nodes] hold, in the whole tree.
int countTaskBoxes(List<md.Node> nodes) {
  var n = 0;
  for (final node in nodes) {
    if (isTaskBox(node)) {
      n++;
    } else if (node is md.Element) {
      n += countTaskBoxes(node.children ?? const []);
    }
  }
  return n;
}

final _fence = RegExp(r'^\s{0,3}(```|~~~)');
final _taskLine = RegExp(
  r'^(\s*(?:>\s*)*(?:[-*+]|\d{1,9}[.)])\s+)\[([ xX])\](?=\s|$)',
);

/// A checklist line in a note's text: where its mark (the character
/// between the brackets) is, and whether it's ticked.
typedef TaskMark = ({int offset, bool checked});

/// Every checklist line of [body], in order. Lines inside a fenced code
/// block aren't checklists.
List<TaskMark> taskMarks(String body) {
  final marks = <TaskMark>[];
  var offset = 0;
  String? fence;
  for (final line in body.split('\n')) {
    final f = _fence.firstMatch(line)?.group(1);
    if (f != null) {
      if (fence == null) {
        fence = f;
      } else if (fence == f) {
        fence = null;
      }
    } else if (fence == null) {
      final m = _taskLine.firstMatch(line);
      if (m != null) {
        marks.add((
          offset: offset + m.group(1)!.length + 1,
          checked: m.group(2) != ' ',
        ));
      }
    }
    offset += line.length + 1;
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
