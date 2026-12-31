/// Reads server-sent events (the `text/event-stream` format a streamed
/// answer from Anthropic arrives in) a piece at a time.
///
/// It follows the WHATWG event-stream rules: lines end with CRLF, LF or a
/// lone CR (and a CRLF may be split between two pieces); `event:` names the
/// event, each `data:` line adds a line to its data, a line starting with a
/// colon is a comment, other fields (`id:`, `retry:`, unknown ones) are
/// ignored, and a blank line delivers the event. An event without any data
/// line is never delivered. What comes in is text: the caller decodes UTF-8
/// (with a decoder that keeps a character split between pieces whole).
library;

/// One delivered event: its name ('message' when none was given) and its
/// data, the data lines joined with line breaks.
class SseEvent {
  const SseEvent(this.event, this.data);

  final String event;
  final String data;

  @override
  bool operator ==(Object other) =>
      other is SseEvent && other.event == event && other.data == data;

  @override
  int get hashCode => Object.hash(event, data);

  @override
  String toString() => 'SseEvent($event, ${data.length} chars)';
}

/// An incremental parser: [add] each piece as it arrives and use the events
/// it returns; [close] at the end of the stream.
class SseParser {
  /// The current line, until its line end arrives.
  final _line = StringBuffer();
  final _data = StringBuffer();
  String _event = '';
  bool _hasData = false;

  /// The last piece ended with a CR: an LF starting the next piece belongs
  /// to that line end.
  bool _afterCr = false;
  bool _started = false;
  bool _partialAtClose = false;

  /// Whether the stream ended in the middle of an event (a line or data not
  /// yet followed by its blank line). Only meaningful after [close].
  bool get hasPartialEvent => _partialAtClose;

  /// Reads [chunk] and returns the events it completed, in order.
  List<SseEvent> add(String chunk) {
    final out = <SseEvent>[];
    var start = 0;
    if (!_started && chunk.isNotEmpty) {
      _started = true;
      if (chunk.codeUnitAt(0) == 0xFEFF) start = 1;
    }
    if (_afterCr && start < chunk.length) {
      if (chunk.codeUnitAt(start) == 0x0A) start++;
      _afterCr = false;
    }
    var lineStart = start;
    for (var i = start; i < chunk.length; i++) {
      final c = chunk.codeUnitAt(i);
      if (c != 0x0A && c != 0x0D) continue;
      _line.write(chunk.substring(lineStart, i));
      _endLine(out);
      if (c == 0x0D) {
        if (i + 1 < chunk.length) {
          if (chunk.codeUnitAt(i + 1) == 0x0A) i++;
        } else {
          _afterCr = true;
        }
      }
      lineStart = i + 1;
    }
    if (lineStart < chunk.length) _line.write(chunk.substring(lineStart));
    return out;
  }

  /// Ends the stream. An event that wasn't finished by a blank line is
  /// dropped, as the format says; [hasPartialEvent] tells whether there
  /// was one. Returns no events (it exists so callers don't have to know).
  List<SseEvent> close() {
    _partialAtClose = _line.isNotEmpty || _hasData || _event.isNotEmpty;
    _line.clear();
    _resetEvent();
    return const [];
  }

  void _endLine(List<SseEvent> out) {
    final line = _line.toString();
    _line.clear();
    if (line.isEmpty) {
      if (_hasData) {
        var data = _data.toString();
        if (data.endsWith('\n')) data = data.substring(0, data.length - 1);
        out.add(SseEvent(_event.isEmpty ? 'message' : _event, data));
      }
      _resetEvent();
      return;
    }
    if (line.startsWith(':')) return;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'event':
        _event = value;
      case 'data':
        _data
          ..write(value)
          ..write('\n');
        _hasData = true;
    }
  }

  void _resetEvent() {
    _data.clear();
    _event = '';
    _hasData = false;
  }
}
