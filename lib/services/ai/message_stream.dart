/// What a streamed answer from the Messages API means, event by event.
///
/// The event shapes follow Anthropic's streaming guide
/// (platform.claude.com/docs/en/build-with-claude/streaming, read
/// 2026-12-31): `message_start` carries the message with its first usage,
/// each content block has a `content_block_start`, `content_block_delta`s
/// and a `content_block_stop`, one or more `message_delta`s carry the stop
/// reason and the usage (cumulative: the latest count is the total), and
/// `message_stop` ends it. `ping` events may come at any time, an `error`
/// event (for example `overloaded_error`) can end a stream that started
/// well, and new event types may be added, so unknown ones are ignored.
///
/// Pure: [SseEvent]s go in, [StreamUpdate]s come out. Only text deltas are
/// shown; thinking deltas (empty by default on current models) and
/// signatures aren't.
library;

import 'dart:convert';

import '../../domain/services/ai_errors.dart';
import 'sse_parser.dart';

/// Token counts Anthropic reported for one request: uncached input, output,
/// input read from the prompt cache, and input written to it.
class StreamUsage {
  const StreamUsage({
    this.input = 0,
    this.output = 0,
    this.cacheRead = 0,
    this.cacheWrite = 0,
  });

  final int input;
  final int output;
  final int cacheRead;
  final int cacheWrite;

  /// These counts with any that [usage] (an API `usage` object) holds put
  /// in their place.
  StreamUsage merge(Map<Object?, Object?> usage) {
    int pick(String field, int was) => switch (usage[field]) {
      final int n when n >= 0 => n,
      _ => was,
    };
    return StreamUsage(
      input: pick('input_tokens', input),
      output: pick('output_tokens', output),
      cacheRead: pick('cache_read_input_tokens', cacheRead),
      cacheWrite: pick('cache_creation_input_tokens', cacheWrite),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StreamUsage &&
      other.input == input &&
      other.output == output &&
      other.cacheRead == cacheRead &&
      other.cacheWrite == cacheWrite;

  @override
  int get hashCode => Object.hash(input, output, cacheRead, cacheWrite);

  @override
  String toString() =>
      'StreamUsage(in $input, out $output, cache read $cacheRead, '
      'cache write $cacheWrite)';
}

/// How a finished answer ended, as the person sees it.
enum AnswerEnd {
  /// It said everything it meant to.
  complete,

  /// It reached the longest answer allowed and stopped mid-way.
  lengthLimit,

  /// It declined to answer.
  refused,
}

/// The [AnswerEnd] for an API stop reason. A reason this app doesn't ask
/// for (tools, pauses) or doesn't know yet leaves the text as the answer.
AnswerEnd answerEndOf(String stopReason) => switch (stopReason) {
  'max_tokens' || 'model_context_window_exceeded' => AnswerEnd.lengthLimit,
  'refusal' => AnswerEnd.refused,
  _ => AnswerEnd.complete,
};

/// One step of a streamed answer.
sealed class StreamUpdate {
  const StreamUpdate();
}

/// More of the answer's text.
class StreamText extends StreamUpdate {
  const StreamText(this.text);
  final String text;
}

/// The answer is complete: why it stopped, the usage (null when no input
/// count was reported) and the model that answered. [usageFinal] says
/// whether both an input count and the final output count (from a
/// `message_delta`) came; without them [usage] isn't what the answer cost
/// (`message_start` gives an output of about one token). Always the last
/// update.
class StreamDone extends StreamUpdate {
  const StreamDone({
    required this.stopReason,
    this.usage,
    this.model,
    this.usageFinal = false,
  });

  final String stopReason;
  final StreamUsage? usage;
  final String? model;

  /// Whether [usage] is the final count Anthropic reports at the end, with
  /// its input count.
  final bool usageFinal;

  AnswerEnd get end => answerEndOf(stopReason);
}

/// The answer failed part way or before it began. [usage] is what was
/// reported before it failed, or null when no input count was; [reach] how far
/// the request got. Always the last update.
class StreamFailed extends StreamUpdate {
  const StreamFailed(
    this.failure, {
    this.usage,
    this.reach = RequestReach.maybeProcessed,
  });

  final AiFailure failure;
  final StreamUsage? usage;

  /// How far the request got, which says whether it can have been billed.
  /// The safe default: it may have been.
  final RequestReach reach;
}

/// How far a failed request got.
enum RequestReach {
  /// It never left this computer: the host wasn't found, the connection
  /// was refused, or the secure connection couldn't be set up.
  notSent,

  /// An error status came back (Anthropic's, or a redirect) with no
  /// answer stream.
  refused,

  /// It was sent and may have been worked on: lost after it may have gone
  /// out, timed out, cut off, an error in the stream, or a 200 that wasn't
  /// an answer stream.
  maybeProcessed,
}

/// The person stopped the answer. [usage] as for [StreamFailed]. Always
/// the last update.
class StreamCancelled extends StreamUpdate {
  const StreamCancelled({this.usage});
  final StreamUsage? usage;
}

/// Turns a stream's events into [StreamUpdate]s. Once it has given a last
/// update ([finished]) it ignores anything else.
class MessageStreamDecoder {
  StreamUsage? _usage;
  String? _model;
  String? _stopReason;
  bool _inputSeen = false;
  bool _outputFinal = false;
  bool _finished = false;

  /// The usage reported so far, or null until an input count was: without
  /// one, an input of 0 would be counted as what was sent.
  StreamUsage? get usage => _inputSeen ? _usage : null;

  /// Whether a last update ([StreamDone] or [StreamFailed]) was given.
  bool get finished => _finished;

  static const _known = {
    'message_start',
    'content_block_start',
    'content_block_delta',
    'content_block_stop',
    'message_delta',
    'message_stop',
    'error',
  };

  /// The updates [event] brings (none, some text, or a last update).
  List<StreamUpdate> add(SseEvent event) {
    if (_finished || !_known.contains(event.event)) return const [];
    final Map<Object?, Object?> data;
    try {
      final json = jsonDecode(event.data);
      if (json is! Map) return [_fail(classifyAiFailure())];
      data = json;
    } on FormatException {
      return [_fail(classifyAiFailure())];
    }
    switch (event.event) {
      case 'message_start':
        if (data['message'] case final Map<Object?, Object?> message) {
          if (message['model'] case final String model) _model = model;
          if (message['usage'] case final Map<Object?, Object?> usage) {
            _merge(usage);
          }
        }
      case 'content_block_start':
        if (data['content_block'] case {
          'type': 'text',
          'text': final String text,
        } when text.isNotEmpty) {
          return [StreamText(text)];
        }
      case 'content_block_delta':
        if (data['delta'] case {
          'type': 'text_delta',
          'text': final String text,
        } when text.isNotEmpty) {
          return [StreamText(text)];
        }
      case 'message_delta':
        if (data['delta'] case {'stop_reason': final String reason}) {
          _stopReason = reason;
        }
        if (data['usage'] case final Map<Object?, Object?> usage) {
          _merge(usage);
          // The output count here is the real one (message_start's is a
          // placeholder of about one).
          if (usage['output_tokens'] case final int n when n > 0) {
            _outputFinal = true;
          }
        }
      case 'message_stop':
        _finished = true;
        return [
          StreamDone(
            stopReason: _stopReason ?? 'end_turn',
            usage: usage,
            model: _model,
            usageFinal: _outputFinal && _inputSeen,
          ),
        ];
      case 'error':
        final error = data['error'];
        final type = error is Map ? error['type'] : null;
        final message = error is Map ? error['message'] : null;
        return [
          _fail(
            classifyAiFailure(
              errorType: type is String ? type : null,
              // Only matched against the spend-limit wording, never kept.
              limitReached: message is String && namesSpendLimit(message),
            ),
          ),
        ];
    }
    return const [];
  }

  /// The stream ended: null when a last update was already given,
  /// otherwise a cut-off failure.
  StreamUpdate? end() {
    if (_finished) return null;
    return _fail(classifyAiFailure(cutOff: true));
  }

  /// Puts the counts [usage] holds in place, noting an input count.
  void _merge(Map<Object?, Object?> usage) {
    _usage = (_usage ?? const StreamUsage()).merge(usage);
    // A real reply always has some input (the system prompt at least): a
    // count of zero is no count, so the cost falls back to the worst case.
    if (usage['input_tokens'] case final int n when n > 0) _inputSeen = true;
  }

  StreamFailed _fail(AiFailure failure) {
    _finished = true;
    return StreamFailed(failure, usage: usage);
  }
}
