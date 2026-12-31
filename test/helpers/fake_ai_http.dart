import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personal_os/services/ai/secret_store.dart';

/// One answer the fake gives to the next request.
class _Answer {
  _Answer({this.status = 200, this.body = '', this.error, this.hang = false});
  final int status;
  final String body;
  final Object? error;
  final bool hang;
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

  /// The next request fails before any answer (no network).
  void offline() => _answers.add(
    _Answer(error: http.ClientException('Connection refused (sample)')),
  );

  /// The next request fails with an error the client doesn't expect (a
  /// bug, not a network failure).
  void crash() => _answers.add(_Answer(error: StateError('sample crash')));

  /// The next request never gets an answer.
  void hang() => _answers.add(_Answer(hang: true));

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    if (_answers.isEmpty) {
      unexpected.add('${request.method} ${request.url}');
      fail('Unexpected request to the fake Anthropic API: ${request.url}');
    }
    final a = _answers.removeFirst();
    if (a.error != null) throw a.error!;
    if (a.hang) return Completer<http.Response>().future;
    return http.Response(a.body, a.status);
  });
}

/// An in-memory [SecretStore]. [failing] makes every call throw, as a
/// locked keyring does; [failingRead] makes only reads throw (and, for a
/// failure that clears the entry, forgets the key first, as Windows does
/// with a file it can't decrypt). A write waits for [writeGate] when one
/// is set.
class FakeSecretStore extends SecretStore {
  FakeSecretStore([this.value]);

  String? value;
  Object? failing;
  Object? failingRead;
  Completer<void>? writeGate;
  int writes = 0;

  @override
  Future<String?> read() async {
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
