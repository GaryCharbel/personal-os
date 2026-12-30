import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/ai_errors.dart';
import 'package:personal_os/domain/services/chat_request.dart';
import 'package:personal_os/services/ai/anthropic_client.dart';
import 'package:personal_os/services/ai/message_stream.dart';

import '../helpers/fake_ai_http.dart';

/// Made up: it looks nothing like a real key.
const sampleKey = 'sample-key-not-real-0001';

const request = ChatRequest(
  model: 'sample-model',
  system: 'Sample instructions.',
  turns: [ChatTurn(ChatRole.user, 'Plan a sample week')],
  maxTokens: 500,
);

/// Collects [stream]'s updates as they arrive.
class Collected {
  Collected(Stream<StreamUpdate> stream) {
    done = stream.forEach(updates.add);
  }

  final updates = <StreamUpdate>[];
  late final Future<void> done;

  String get text => updates.whereType<StreamText>().map((t) => t.text).join();
  StreamUpdate get last => updates.last;
}

/// Lets the stream's microtasks and pending events run.
Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeAiHttp api;
  late AnthropicClient client;

  setUp(() {
    api = FakeAiHttp();
    client = AnthropicClient(api.client);
  });

  test('sends one streamed request with the version, no redirects', () async {
    final sse = api.stream();
    final c = Collected(client.streamMessage(sampleKey, request));
    await flush();
    sse
      ..start()
      ..finish();
    await c.done;
    final sent = api.requests.single;
    expect(sent.method, 'POST');
    expect(sent.url.path, '/v1/messages');
    expect(sent.followRedirects, isFalse);
    expect(sent.headers['anthropic-version'], AnthropicClient.apiVersion);
    expect(sent.headers['authorization'], 'Bearer $sampleKey');
    expect(sent.headers.containsKey('x-api-key'), isFalse);
    final body = jsonDecode(sent.body) as Map<String, Object?>;
    expect(body['stream'], isTrue);
    expect(body['model'], 'sample-model');
    expect(body['max_tokens'], 500);
    expect(body['system'], 'Sample instructions.');
    expect(body['messages'], [
      {'role': 'user', 'content': 'Plan a sample week'},
    ]);
    // Rejected on this API version: never sent.
    expect(body.containsKey('temperature'), isFalse);
  });

  test('text arrives in pieces, then the end with the real usage', () async {
    final sse = api.stream();
    final c = Collected(client.streamMessage(sampleKey, request));
    await flush();
    sse.start(input: 40, cacheRead: 5, cacheWrite: 6);
    sse.text('Mon');
    await flush();
    expect(c.text, 'Mon');
    sse
      ..ping()
      ..text('day: review')
      ..finish(output: 33);
    await c.done;
    expect(c.text, 'Monday: review');
    final done = c.last as StreamDone;
    expect(done.end, AnswerEnd.complete);
    expect(
      done.usage,
      const StreamUsage(input: 40, output: 33, cacheRead: 5, cacheWrite: 6),
    );
  });

  test('cancel closes the connection and keeps the usage so far', () async {
    final sse = api.stream();
    final stop = Completer<void>();
    final c = Collected(
      client.streamMessage(sampleKey, request, cancel: stop.future),
    );
    await flush();
    sse
      ..start(input: 40)
      ..text('Partial');
    await flush();
    stop.complete();
    await c.done;
    expect(sse.aborted, isTrue);
    expect(c.text, 'Partial');
    expect((c.last as StreamCancelled).usage!.input, 40);
    // Anything sent after the stop isn't read.
    sse.text(' more');
    await flush();
    expect(c.text, 'Partial');
  });

  test('cancel before the answer starts aborts the request', () async {
    api.hang();
    final stop = Completer<void>();
    final c = Collected(
      client.streamMessage(sampleKey, request, cancel: stop.future),
    );
    await flush();
    stop.complete();
    await c.done;
    expect(c.last, isA<StreamCancelled>());
    expect((c.last as StreamCancelled).usage, isNull);
  });

  test('402 is a billing stop, before any text', () async {
    api.error(402, 'billing_error');
    final c = Collected(client.streamMessage(sampleKey, request));
    await c.done;
    final failed = c.last as StreamFailed;
    expect(failed.failure.kind, AiFailureKind.billing);
    expect(failed.failure.stopsSpending, isTrue);
    expect(failed.usage, isNull);
  });

  test('429 with the spend-limit code is a billing stop too', () async {
    api.error(429, 'rate_limit_error', code: spendLimitErrorCode);
    final c = Collected(client.streamMessage(sampleKey, request));
    await c.done;
    expect((c.last as StreamFailed).failure.stopsSpending, isTrue);
  });

  test('no connection at all is offline', () async {
    api.offline();
    final c = Collected(client.streamMessage(sampleKey, request));
    await c.done;
    expect((c.last as StreamFailed).failure.kind, AiFailureKind.offline);
  });

  test('a connection lost part way is a cut-off answer', () async {
    final sse = api.stream();
    final c = Collected(client.streamMessage(sampleKey, request));
    await flush();
    sse
      ..start()
      ..text('Half')
      ..drop();
    await c.done;
    expect(c.text, 'Half');
    final failed = c.last as StreamFailed;
    expect(failed.failure.kind, AiFailureKind.cutOff);
    expect(failed.usage!.input, 25);
  });

  test('a stream that just ends is a cut-off answer', () async {
    final sse = api.stream();
    final c = Collected(client.streamMessage(sampleKey, request));
    await flush();
    sse
      ..start()
      ..text('Half')
      ..close();
    await c.done;
    expect((c.last as StreamFailed).failure.kind, AiFailureKind.cutOff);
  });

  test(
    'overloaded mid-stream keeps the text and fails as overloaded',
    () async {
      final sse = api.stream();
      final c = Collected(client.streamMessage(sampleKey, request));
      await flush();
      sse
        ..start()
        ..text('Some')
        ..error('overloaded_error');
      await c.done;
      expect(c.text, 'Some');
      expect((c.last as StreamFailed).failure.kind, AiFailureKind.overloaded);
    },
  );

  test(
    'a 200 that is not an event stream did not come from Anthropic',
    () async {
      api.answer(200, '<html>Sign in to the Wi-Fi</html>');
      final c = Collected(client.streamMessage(sampleKey, request));
      await c.done;
      expect((c.last as StreamFailed).failure.kind, AiFailureKind.intercepted);
    },
  );

  test('a redirect is not followed', () async {
    api.answer(302);
    final c = Collected(client.streamMessage(sampleKey, request));
    await c.done;
    expect((c.last as StreamFailed).failure.kind, AiFailureKind.intercepted);
    expect(api.requests, hasLength(1));
  });

  test('no answer within the timeout gives up', () async {
    api.hang();
    final c = Collected(
      client.streamMessage(
        sampleKey,
        request,
        timeout: const Duration(milliseconds: 1),
      ),
    );
    await c.done;
    expect((c.last as StreamFailed).failure.kind, AiFailureKind.timeout);
  });

  test('the listener cancelling aborts the request', () async {
    final sse = api.stream();
    final sub = client.streamMessage(sampleKey, request).listen((_) {});
    await flush();
    sse.start();
    await flush();
    await sub.cancel();
    await flush();
    expect(sse.aborted, isTrue);
  });
}
