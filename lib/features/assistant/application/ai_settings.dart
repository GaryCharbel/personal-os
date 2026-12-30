import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../domain/services/ai_errors.dart';
import '../../../domain/services/api_key.dart';
import '../../../services/ai/anthropic_client.dart';
import '../../../services/ai/secret_store.dart';
import '../../../services/log_redaction.dart';
import '../../../services/logger.dart';

// =========================================================== infrastructure

/// Where the API key is kept. Tests override it with an in-memory store.
final secretStoreProvider = Provider<SecretStore>(
  (ref) => SecureStorageSecretStore(),
);

/// The HTTP client every request to Anthropic goes through. Tests override
/// it with a fake that fails on any request they didn't expect.
final aiHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final aiClientProvider = Provider<AnthropicClient>(
  (ref) => AnthropicClient(ref.watch(aiHttpClientProvider)),
);

// ==================================================================== state

/// The saved key as Settings shows it ([maskKey]), or null when none is
/// saved. The key itself is read from the store only to send a request,
/// and never held in the app's state.
class SavedKeyController extends AsyncNotifier<String?> {
  @override
  Future<String?> build() async {
    final key = await ref.read(secretStoreProvider).read();
    return key == null || key.isEmpty ? null : maskKey(key);
  }

  /// Saves [key] (already checked with [keyProblem]) in the store.
  Future<void> save(String key) async {
    await ref.read(secretStoreProvider).write(key);
    state = AsyncData(maskKey(key));
  }

  Future<void> delete() async {
    await ref.read(secretStoreProvider).delete();
    state = const AsyncData(null);
  }
}

/// No automatic retry: a locked keyring isn't asked again and again
/// behind the person's back; the view offers 'Try again'.
final savedKeyProvider = AsyncNotifierProvider<SavedKeyController, String?>(
  SavedKeyController.new,
  retry: (_, _) => null,
);

enum ConnectionStatus { untested, testing, passed, failed }

/// The last connection test: where it stands and, when it failed, why.
class ConnectionTest {
  const ConnectionTest(this.status, [this.failure]);

  static const untested = ConnectionTest(ConnectionStatus.untested);

  final ConnectionStatus status;
  final AiFailure? failure;
}

/// Runs the connection test. A result that arrives after the key was
/// replaced or deleted, or AI was turned off, is dropped: it's about a
/// key or a choice that no longer stands.
class ConnectionTestController extends Notifier<ConnectionTest> {
  @override
  ConnectionTest build() => ConnectionTest.untested;

  int _run = 0;

  /// Forgets the last result (the key changed, or AI was turned off).
  void reset() {
    _run++;
    state = ConnectionTest.untested;
  }

  /// Tests the saved key, unless AI is off, no key is saved or a test is
  /// already running. A key that can't be read from the store counts as a
  /// failed test, with a message that says so.
  Future<void> run() async {
    if (!ref.read(settingsProvider).aiEnabled) return;
    if (state.status == ConnectionStatus.testing) return;
    final run = ++_run;
    state = const ConnectionTest(ConnectionStatus.testing);
    ConnectionTest outcome;
    try {
      final key = await ref.read(secretStoreProvider).read();
      if (key == null || key.isEmpty) {
        outcome = ConnectionTest(
          ConnectionStatus.failed,
          AiFailure(AiFailureKind.unknown, ApiKeyProblem.empty.message),
        );
      } else {
        final result = await ref.read(aiClientProvider).testConnection(key);
        outcome = switch (result) {
          ConnectionOk() => const ConnectionTest(ConnectionStatus.passed),
          ConnectionFailed(:final failure) => ConnectionTest(
            ConnectionStatus.failed,
            failure,
          ),
        };
      }
    } on Object catch (e, st) {
      log.error('ai connection test could not read the key', e, st);
      outcome = ConnectionTest(
        ConnectionStatus.failed,
        AiFailure(
          AiFailureKind.unknown,
          "Couldn't read the API key from the system's credential store "
          '(${describeError(e)}). Unlock your keyring or sign in again, '
          'then try again; if it keeps failing, replace the key.',
        ),
      );
    }
    if (!ref.mounted || run != _run) return;
    state = outcome;
  }
}

final connectionTestProvider =
    NotifierProvider<ConnectionTestController, ConnectionTest>(
      ConnectionTestController.new,
    );

// ================================================================== actions

/// User-facing AI settings operations: each reports what happened or an
/// actionable error. Like the other actions, they hold the app's container
/// and messenger so messages survive the widget that started them.
class AiSettingsActions {
  AiSettingsActions._(this._container, this._messenger);

  factory AiSettingsActions.of(BuildContext context) => AiSettingsActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  /// Turns AI on or off. Off stops anything from being sent and forgets
  /// the last test.
  Future<void> setEnabled(bool on) async {
    try {
      await _container
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(aiEnabled: on));
      if (!on) _container.read(connectionTestProvider.notifier).reset();
      Toast.successOn(
        _messenger,
        on
            ? 'AI is on. Test the connection to check your key.'
            : 'AI is off. Nothing is sent to Anthropic.',
      );
    } on Object catch (e, st) {
      log.error('ai switch failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't save that change (${describeError(e)}). Try again; if it "
        'keeps failing, restart Personal OS.',
      );
    }
  }

  /// Saves [typed] as the key, or reports why it can't. True when saved.
  Future<bool> saveKey(String typed) async {
    final problem = keyProblem(typed);
    if (problem != null) {
      Toast.errorOn(_messenger, problem.message);
      return false;
    }
    try {
      await _container
          .read(savedKeyProvider.notifier)
          .save(normalizeKey(typed));
      _container.read(connectionTestProvider.notifier).reset();
      Toast.successOn(
        _messenger,
        "API key saved in the system's credential store.",
      );
      return true;
    } on Object catch (e, st) {
      log.error('ai key save failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't save the key in the system's credential store "
        '(${describeError(e)}). Unlock your keyring or sign in again, then '
        'try again.',
      );
      return false;
    }
  }

  /// Deletes the saved key. True when it's gone.
  Future<bool> deleteKey() async {
    try {
      await _container.read(savedKeyProvider.notifier).delete();
      _container.read(connectionTestProvider.notifier).reset();
      Toast.successOn(
        _messenger,
        'API key deleted from this computer. AI requests stop until you add one.',
      );
      return true;
    } on Object catch (e, st) {
      log.error('ai key delete failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't delete the key from the system's credential store "
        '(${describeError(e)}). Unlock your keyring or sign in again, then '
        'try again.',
      );
      return false;
    }
  }

  Future<void> testConnection() =>
      _container.read(connectionTestProvider.notifier).run();
}
