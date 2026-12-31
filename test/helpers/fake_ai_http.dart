import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personal_os/services/ai/secret_store.dart';

/// One answer the fake gives to the next request.
class _Answer {
  _Answer({
    this.status = 200,
    this.body = '',
    this.error,
    this.hang = false,
    this.sse,
    this.brokenBody,
  });
  final int status;
  final String body;
  final Object? error;
  final bool hang;
  final FakeSse? sse;

  /// How the body fails: 'drops' (the connection resets) or 'hangs'.
  final String? brokenBody;
}

/// A streamed answer the test writes event by event, the way Anthropic
/// sends one (platform.claude.com/docs/en/build-with-claude/streaming).
/// When the app aborts the request (Stop), the stream ends with the error
/// package:http gives an aborted request and [aborted] turns true.
class FakeSse {
  final _bytes = StreamController<List<int>>();

  /// Whether the app aborted the request (closed the connection).
  bool aborted = false;

  bool get closed => _bytes.isClosed;

  /// Writes [text] as it is, in UTF-8.
  void raw(String text) {
    if (!_bytes.isClosed) _bytes.add(utf8.encode(text));
  }

  /// Writes [bytes] as they are (part of a character, for example).
  void bytes(List<int> bytes) {
    if (!_bytes.isClosed) _bytes.add(bytes);
  }

  /// Writes one event named [name] with [data] (its `type` added).
  void event(String name, Map<String, Object?> data) =>
      raw('event: $name\ndata: ${jsonEncode({'type': name, ...data})}\n\n');

  /// The message starts, with its first usage.
  void start({
    int input = 25,
    int cacheRead = 0,
    int cacheWrite = 0,
    String model = 'sample-model',
  }) {
    event('message_start', {
      'message': {
        'id': 'msg_sample',
        'type': 'message',
        'role': 'assistant',
        'content': <Object>[],
        'model': model,
        'stop_reason': null,
        'stop_sequence': null,
        'usage': {
          'input_tokens': input,
          'cache_creation_input_tokens': cacheWrite,
          'cache_read_input_tokens': cacheRead,
          'output_tokens': 1,
        },
      },
    });
    event('content_block_start', {
      'index': 0,
      'content_block': {'type': 'text', 'text': ''},
    });
  }

  /// More of the answer's text.
  void text(String text) => event('content_block_delta', {
    'index': 0,
    'delta': {'type': 'text_delta', 'text': text},
  });

  /// A ping, which means nothing.
  void ping() => raw('event: ping\ndata: {"type": "ping"}\n\n');

  /// The answer ends with [stop] after [output] tokens, and the stream
  /// closes.
  void finish({String stop = 'end_turn', int output = 12}) {
    event('content_block_stop', {'index': 0});
    event('message_delta', {
      'delta': {'stop_reason': stop, 'stop_sequence': null},
      'usage': {'output_tokens': output},
    });
    event('message_stop', {});
    close();
  }

  /// An error event of [type] arrives mid-stream, and the stream closes.
  void error(String type) {
    event('error', {
      'error': {'type': type, 'message': 'Sample error message.'},
    });
    close();
  }

  /// The connection drops: the stream fails the way package:http reports
  /// it.
  void drop() {
    if (_bytes.isClosed) return;
    _bytes.addError(http.ClientException('Connection reset (sample)'));
    _bytes.close();
  }

  /// The stream ends where it is.
  void close() {
    if (!_bytes.isClosed) _bytes.close();
  }

  void _abort(Uri url) {
    aborted = true;
    if (_bytes.isClosed) return;
    _bytes.addError(http.RequestAbortedException(url));
    _bytes.close();
  }
}

/// A stand-in for Anthropic's API, on package:http's MockClient. Each
/// request takes the next queued answer; a request with nothing queued
/// fails the test (in its tear-down too, in case the app swallowed the
/// error), so a test can never reach the network by accident.
class FakeAiHttp {
  FakeAiHttp() {
    addTearDown(() {
      expect(
        unexpected,
        isEmpty,
        reason: 'requests nobody expected reached the fake Anthropic API',
      );
    });
  }

  final _answers = Queue<_Answer>();

  /// Every request that arrived, in order.
  final requests = <http.Request>[];

  /// Requests that arrived with no answer queued.
  final unexpected = <String>[];

  /// Runs as each request arrives, before it's answered: a test looks at
  /// what the app had done by then.
  Future<void> Function(http.Request request)? onRequest;

  /// The next request gets [status] with [body].
  void answer(int status, [String body = '']) =>
      _answers.add(_Answer(status: status, body: body));

  /// The next request gets a list of models, as a working key does.
  void modelsOk() => answer(
    200,
    jsonEncode({
      'data': [
        {'type': 'model', 'id': 'sample-model', 'display_name': 'Sample'},
      ],
      'has_more': false,
      'first_id': 'sample-model',
      'last_id': 'sample-model',
    }),
  );

  /// The next request gets an Anthropic error body.
  void error(int status, String type, {String? code}) => answer(
    status,
    jsonEncode({
      'type': 'error',
      'error': {
        'type': type,
        'message': 'Sample error message.',
        'details': ?(code == null ? null : {'error_code': code}),
      },
      'request_id': 'req_sample',
    }),
  );

  /// The next request gets [status], but its body can't be read: the
  /// connection drops while it's read, or, when [hangs], it never comes.
  void brokenBody(int status, {bool hangs = false}) => _answers.add(
    _Answer(status: status, brokenBody: hangs ? 'hangs' : 'drops'),
  );

  /// The next request fails before any answer: the host can't be found
  /// (no network), so it never left the computer.
  void offline() => _answers.add(
    _Answer(
      error: const SocketException("Failed host lookup: 'sample.invalid'"),
    ),
  );

  /// The next request fails with [error] before any answer, as the
  /// connection reports it (a socket or TLS failure, a reset).
  void failWith(Object error) => _answers.add(_Answer(error: error));

  /// The next request fails with an error the client doesn't expect (a
  /// bug, not a network failure).
  void crash() => _answers.add(_Answer(error: StateError('sample crash')));

  /// The next request never gets an answer.
  void hang() => _answers.add(_Answer(hang: true));

  /// The next request gets a streamed answer, which the test then writes
  /// through the returned [FakeSse].
  FakeSse stream() {
    final sse = FakeSse();
    _answers.add(_Answer(sse: sse));
    return sse;
  }

  late final http.Client client = MockClient.streaming((
    base,
    bodyStream,
  ) async {
    final body = await bodyStream.toBytes();
    final request = http.Request(base.method, base.url)
      ..followRedirects = base.followRedirects
      ..headers.addAll(base.headers)
      ..bodyBytes = body;
    requests.add(request);
    await onRequest?.call(request);
    if (_answers.isEmpty) {
      unexpected.add('${request.method} ${request.url}');
      fail('Unexpected request to the fake Anthropic API: ${request.url}');
    }
    final a = _answers.removeFirst();
    final trigger = base is http.Abortable ? base.abortTrigger : null;
    if (a.error != null) throw a.error!;
    if (a.hang) {
      final never = Completer<http.StreamedResponse>();
      unawaited(
        trigger?.whenComplete(() {
          if (!never.isCompleted) {
            never.completeError(http.RequestAbortedException(base.url));
          }
        }),
      );
      return never.future;
    }
    if (a.sse case final sse?) {
      unawaited(trigger?.whenComplete(() => sse._abort(base.url)));
      return http.StreamedResponse(
        sse._bytes.stream,
        200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'},
      );
    }
    if (a.brokenBody case final broken?) {
      final bytes = StreamController<List<int>>();
      if (broken == 'drops') {
        bytes.addError(http.ClientException('Connection reset (sample)'));
        unawaited(bytes.close());
      }
      return http.StreamedResponse(
        bytes.stream,
        a.status,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.StreamedResponse(
      http.ByteStream.fromBytes(utf8.encode(a.body)),
      a.status,
      headers: {'content-type': 'application/json'},
    );
  });
}

/// An in-memory [SecretStore]. [failing] makes every call throw, as a
/// locked keyring does; [failingRead] makes only reads throw (and, for a
/// failure that clears the entry, forgets the key first, as Windows does
/// with a file it can't decrypt). A write waits for [writeGate] and a
/// read for [readGate] when one is set.
class FakeSecretStore extends SecretStore {
  FakeSecretStore([this.value]);

  String? value;
  Object? failing;
  Object? failingRead;
  Completer<void>? writeGate;

  /// A read waits for this when one is set.
  Completer<void>? readGate;
  int writes = 0;

  @override
  Future<String?> read() async {
    await readGate?.future;
    if (failing != null) throw failing!;
    if (failingRead case final error?) {
      if (error is SecretStoreException && error.failure.clearsEntry) {
        value = null;
      }
      throw error;
    }
    return value;
  }

  @override
  Future<void> writeEntry(String key) async {
    if (failing != null) throw failing!;
    await writeGate?.future;
    writes++;
    value = key;
  }

  @override
  Future<void> delete() async {
    if (failing != null) throw failing!;
    value = null;
  }
}
