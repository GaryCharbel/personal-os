import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../domain/models/ai_limits.dart';
import '../../../domain/models/ai_model_defaults.dart';
import '../../../domain/models/app_settings.dart';
import '../../../domain/services/ai_cost.dart';
import '../../../domain/services/ai_errors.dart';
import '../../../domain/services/ai_failed_save.dart';
import '../../../domain/services/api_key.dart';
import '../../../domain/services/key_store_errors.dart';
import '../../../services/ai/anthropic_client.dart';
import '../../../services/ai/secret_store.dart';
import '../../../services/log_redaction.dart';
import '../../../services/logger.dart';
import 'ai_budget.dart';

// =========================================================== infrastructure

/// The platform whose key store keeps the API key, for its wording. Tests
/// override it so messages don't depend on the machine running them.
final keyStorePlatformProvider = Provider<KeyStorePlatform>(
  (ref) => currentKeyStorePlatform(),
);

/// Where the API key is kept. Tests override it with an in-memory store.
final secretStoreProvider = Provider<SecretStore>(
  (ref) =>
      SecureStorageSecretStore(platform: ref.watch(keyStorePlatformProvider)),
);

/// [error] from the key store while doing [action] on [platform], as an
/// actionable message: for the step that failed when the error names one
/// (a save that failed while checking for a saved key). Errors that aren't
/// a [SecretStoreException] count as unknown.
String keyStoreErrorMessage(
  Object error, {
  required KeyStorePlatform platform,
  required KeyStoreAction action,
}) => switch (error) {
  SecretStoreException(:final failure, action: final step) => keyStoreMessage(
    failure,
    platform: platform,
    action: step ?? action,
  ),
  _ => keyStoreMessage(
    KeyStoreFailure.unknown,
    platform: platform,
    action: action,
  ),
};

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

/// Why a key can't be saved over the one already saved: a saved key is
/// locked until it's deleted.
const keyAlreadySavedMessage =
    'A key is already saved. Delete it first to use another one.';

/// What the locked, saved key says on hover and to a screen reader.
const keyLockedHint =
    'Locked. To use another key, delete this one, then paste the new key.';

/// Whether the key store cleared a saved key it couldn't read (Windows
/// deletes a file it can't decrypt), so Settings says so above the empty
/// field instead of showing it as if no key was ever saved.
class KeyClearedController extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool cleared) => state = cleared;
}

final keyClearedProvider = NotifierProvider<KeyClearedController, bool>(
  KeyClearedController.new,
);

/// The saved key as Settings shows it ([maskKey]), or null when none is
/// saved. The key itself is read from the store only to send a request,
/// and never held in the app's state.
class SavedKeyController extends AsyncNotifier<String?> {
  @override
  Future<String?> build() => _load();

  Future<String?> _load() async {
    final key = await ref.read(secretStoreProvider).read();
    return key == null || key.isEmpty ? null : maskKey(key);
  }

  /// Reads the store again after a failed read. When the failure was one
  /// that removes the entry and nothing is found now, the key was cleared:
  /// [keyClearedProvider] says so.
  Future<void> retry() async {
    final last = switch (state.error) {
      SecretStoreException(:final failure) => failure,
      _ => null,
    };
    state = const AsyncLoading();
    final next = await AsyncValue.guard(_load);
    if (!ref.mounted) return;
    if (next case AsyncData(:final value)) {
      ref
          .read(keyClearedProvider.notifier)
          .set(keyWasCleared(lastFailure: last, found: value != null));
    }
    state = next;
  }

  /// The store removed the key while reading it for a request: show the
  /// empty field, with the notice.
  void markCleared() {
    ref.read(keyClearedProvider.notifier).set(true);
    state = const AsyncData(null);
  }

  /// Saves [key] (already checked with [keyProblem]) in the store, unless
  /// a key is already saved there ([SecretStore.saveIfAbsent]): a saved key
  /// is locked until it's deleted, so nothing overwrites it. False when
  /// refused (nothing is written, and the saved key shows again), or when
  /// another save hasn't finished yet: two saves never interleave, even if
  /// Settings was closed and opened again in between.
  Future<bool> save(String key) async {
    if (_saving != null) return false;
    final saving = _save(key);
    _saving = saving;
    try {
      return await saving;
    } finally {
      _saving = null;
    }
  }

  /// The save still writing, if any.
  Future<bool>? _saving;

  Future<bool> _save(String key) async {
    final existing = await ref.read(secretStoreProvider).saveIfAbsent(key);
    if (!ref.mounted) return existing == null;
    if (existing != null) {
      state = AsyncData(maskKey(existing));
      return false;
    }
    ref.read(keyClearedProvider.notifier).set(false);
    state = AsyncData(maskKey(key));
    return true;
  }

  Future<void> delete() async {
    await ref.read(secretStoreProvider).delete();
    ref.read(keyClearedProvider.notifier).set(false);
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
/// deleted (and perhaps another saved), or AI was turned off, is dropped: it's about a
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
  /// failed test, with this platform's message; when the store cleared it
  /// on the way, Settings shows the empty field with a notice. Any other
  /// unexpected error has its own message.
  Future<void> run() async {
    if (!ref.read(settingsProvider).aiEnabled) return;
    if (state.status == ConnectionStatus.testing) return;
    final run = ++_run;
    state = const ConnectionTest(ConnectionStatus.testing);
    final outcome = await _test(run);
    if (!ref.mounted || run != _run) return;
    state = outcome;
  }

  ConnectionTest _failed(String message) => ConnectionTest(
    ConnectionStatus.failed,
    AiFailure(AiFailureKind.unknown, message),
  );

  Future<ConnectionTest> _test(int run) async {
    final String? key;
    try {
      key = await ref.read(secretStoreProvider).read();
    } on Object catch (e, st) {
      log.error('ai connection test could not read the key', e, st);
      if (ref.mounted &&
          run == _run &&
          e is SecretStoreException &&
          e.failure.clearsEntry) {
        ref.read(savedKeyProvider.notifier).markCleared();
      }
      return _failed(
        keyStoreErrorMessage(
          e,
          platform: ref.read(keyStorePlatformProvider),
          action: KeyStoreAction.read,
        ),
      );
    }
    if (key == null || key.isEmpty) {
      return _failed(ApiKeyProblem.empty.message);
    }
    try {
      final result = await ref.read(aiClientProvider).testConnection(key);
      return switch (result) {
        ConnectionOk() => const ConnectionTest(ConnectionStatus.passed),
        ConnectionFailed(:final failure) => ConnectionTest(
          ConnectionStatus.failed,
          failure,
        ),
      };
    } on Object catch (e, st) {
      log.error('ai connection test failed unexpectedly', e, st);
      return _failed(
        'The connection test stopped on an unexpected problem in the app '
        '(${describeError(e)}). Try again; if it keeps happening, restart '
        'Personal OS.',
      );
    }
  }
}

final connectionTestProvider =
    NotifierProvider<ConnectionTestController, ConnectionTest>(
      ConnectionTestController.new,
    );

/// Applies [change] to the settings in [container] and stores them. When
/// the write fails, the stricter of the stored and the attempted value stays
/// in force for each AI setting the change made ([settingsAfterFailedAiSave]),
/// nothing is written, and an [AiSettingNotSaved] is thrown. The budget
/// guard, the chat and the screen read that value: a change that tightens
/// spending holds (and is written with the next save that succeeds), one
/// that loosens it (AI on, consent given) doesn't, and anything changed
/// elsewhere meanwhile is kept.
Future<void> applyAiSetting(
  ProviderContainer container,
  AppSettings Function(AppSettings s) change,
) async {
  final controller = container.read(settingsProvider.notifier);
  final before = container.read(settingsProvider);
  final after = change(before);
  try {
    await controller.update((_) => after);
  } on Object catch (e) {
    // What the store holds now, not [before]: that may be an unsaved value
    // from an earlier save still on its way, or one that failed.
    final stored = container.read(storedSettingsProvider);
    controller.setUnsaved(
      settingsAfterFailedAiSave(
        before: before,
        attempted: after,
        current: container.read(settingsProvider),
        stored: stored,
      ),
    );
    throw AiSettingNotSaved(
      e,
      held: stricterAiSettings(stored: stored, attempted: after) == after,
    );
  }
}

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
  /// the last test, even when it can't be saved: then it's off for now and
  /// saved with the next setting that is. On lifts a billing stop (the
  /// person has dealt with it).
  Future<void> setEnabled(bool on) async {
    try {
      await _apply(
        (s) => s.copyWith(
          aiEnabled: on,
          aiBillingStoppedAt: on ? null : s.aiBillingStoppedAt,
        ),
      );
      if (!on) _container.read(connectionTestProvider.notifier).reset();
      Toast.successOn(
        _messenger,
        on
            ? 'AI is on. Test the connection to check your key.'
            : 'AI is off. Nothing is sent to Anthropic.',
      );
    } on Object catch (e, st) {
      log.error('ai switch failed', e, st);
      if (!on) {
        _container.read(connectionTestProvider.notifier).reset();
        final why = describeError(e is AiSettingNotSaved ? e.error : e);
        Toast.errorOn(
          _messenger,
          "Couldn't save that change ($why), but AI is off now: nothing is "
          "sent to Anthropic. It's saved with the next setting you change.",
        );
        return;
      }
      Toast.errorOn(_messenger, _failedMessage(e));
    }
  }

  /// Saves [typed] as the key, or reports why it can't (a problem with it,
  /// a key already saved, or the key store). True when saved.
  Future<bool> saveKey(String typed) async {
    final problem = keyProblem(typed);
    if (problem != null) {
      Toast.errorOn(_messenger, problem.message);
      return false;
    }
    try {
      final saved = await _container
          .read(savedKeyProvider.notifier)
          .save(normalizeKey(typed));
      if (!saved) {
        Toast.errorOn(_messenger, keyAlreadySavedMessage);
        return false;
      }
      _container.read(connectionTestProvider.notifier).reset();
      Toast.successOn(_messenger, 'API key saved on this computer.');
      return true;
    } on Object catch (e, st) {
      log.error('ai key save failed', e, st);
      Toast.errorOn(_messenger, _keyStoreMessage(e, KeyStoreAction.save));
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
      Toast.errorOn(_messenger, _keyStoreMessage(e, KeyStoreAction.delete));
      return false;
    }
  }

  Future<void> testConnection() =>
      _container.read(connectionTestProvider.notifier).run();

  /// Applies [change] and stores it, with the rollback of [applyAiSetting].
  Future<void> _apply(AppSettings Function(AppSettings s) change) =>
      applyAiSetting(_container, change);

  /// Why a save failed, as an actionable message: one that tells whether
  /// the change is in force anyway ([held], it tightens spending) or the
  /// setting stays as it was.
  String _failedMessage(Object error) {
    final why = describeError(error is AiSettingNotSaved ? error.error : error);
    if (error is AiSettingNotSaved && error.held) {
      return "Couldn't save that change ($why), but it's in force now. It's "
          'saved with the next setting you change, or press Enter on the '
          'field to try again now.';
    }
    return "Couldn't save that change ($why). The setting stays as it was. "
        'Try again; if it keeps failing, restart Personal OS.';
  }

  /// Saves [change] and reports [done], or an actionable error. True when
  /// saved; when not, the stricter of the stored and the attempted value is
  /// in force.
  Future<bool> _save(
    AppSettings Function(AppSettings s) change,
    String done,
  ) async {
    try {
      await _apply(change);
      Toast.successOn(_messenger, done);
      return true;
    } on Object catch (e, st) {
      log.error('ai setting save failed', e, st);
      Toast.errorOn(_messenger, _failedMessage(e));
      return false;
    }
  }

  /// JARVIS uses the model with [id] from now on.
  Future<bool> setModel(String id) {
    final model = AiModelDefaults.byId(id);
    if (model == null) {
      Toast.errorOn(
        _messenger,
        'That model isn’t offered any more. Pick one of the models listed.',
      );
      return Future.value(false);
    }
    return _save(
      (s) => s.copyWith(aiModelId: model.id),
      'JARVIS will use ${model.name}.',
    );
  }

  /// Requests stop at [cents] this month. A warn amount that isn't below
  /// it any more moves below it, and the message says where.
  Future<bool> setStopAt(int cents) {
    if (cents > aiStopCapCents || cents < aiMinStopCents) {
      Toast.errorOn(
        _messenger,
        'The stop amount must be from ${formatUsd(aiMinStopCents)} to '
        '${formatUsd(aiStopCapCents)}. Type an amount in that range.',
      );
      return Future.value(false);
    }
    final warn = _container.read(settingsProvider).aiWarnAtCents;
    final limits = AiLimits.of(warnAtCents: warn, stopAtCents: cents);
    final moved = limits.warnAtCents != warn;
    return _save(
      (s) =>
          s.copyWith(aiStopAtCents: cents, aiWarnAtCents: limits.warnAtCents),
      'Requests stop at ${formatUsd(cents)} a month.'
      '${moved ? ' The warning moved to ${formatUsd(limits.warnAtCents)} '
                'to stay below it.' : ''}',
    );
  }

  /// A warning comes at [cents], which must be below the stop amount.
  Future<bool> setWarnAt(int cents) {
    final stop = _container.read(aiLimitsProvider).stopAtCents;
    if (cents < 1 || cents >= stop) {
      Toast.errorOn(
        _messenger,
        'The warning must come below the stop amount (${formatUsd(stop)}). '
        'Type a smaller amount, or raise the stop amount first.',
      );
      return Future.value(false);
    }
    return _save(
      (s) => s.copyWith(aiWarnAtCents: cents),
      'A warning comes at ${formatUsd(cents)} a month.',
    );
  }

  /// A reply may use up to [tokens] tokens.
  Future<bool> setMaxOutputTokens(int tokens) {
    const r = aiMaxOutputTokensRange;
    if (tokens < r.min || tokens > r.max) {
      Toast.errorOn(
        _messenger,
        'Max reply length must be from ${r.min} to ${r.max} tokens.',
      );
      return Future.value(false);
    }
    return _save(
      (s) => s.copyWith(aiMaxOutputTokens: tokens),
      'Replies can use up to $tokens tokens.',
    );
  }

  /// Requests give up after [seconds].
  Future<bool> setTimeout(int seconds) {
    const r = aiTimeoutSecondsRange;
    if (seconds < r.min || seconds > r.max) {
      Toast.errorOn(
        _messenger,
        'The timeout must be from ${r.min} to ${r.max} seconds.',
      );
      return Future.value(false);
    }
    return _save(
      (s) => s.copyWith(aiTimeoutSeconds: seconds),
      'Requests give up after $seconds seconds.',
    );
  }

  /// Uses [prices] for the model with [modelId] instead of its list prices.
  /// A correction can only raise a price: one below the list price is
  /// refused.
  Future<bool> setPrices(String modelId, ModelPrices prices) {
    final model = AiModelDefaults.byId(modelId);
    final valid = [
      prices.input,
      prices.output,
      prices.cacheWrite,
      prices.cacheRead,
    ].every(ModelPrices.isValid);
    if (model == null || !valid) {
      Toast.errorOn(
        _messenger,
        'Prices must be above \$0 and at most '
        '${formatPerMillion(ModelPrices.maxPerMillion)} per million tokens.',
      );
      return Future.value(false);
    }
    final list = model.prices;
    if (prices.input < list.input ||
        prices.output < list.output ||
        prices.cacheWrite < list.cacheWrite ||
        prices.cacheRead < list.cacheRead) {
      Toast.errorOn(
        _messenger,
        'A correction can’t be lower than the built-in price. Type the '
        'built-in price or higher, or press Reset to go back to it.',
      );
      return Future.value(false);
    }
    return _save(
      (s) => s.copyWith(
        aiPriceOverrides: {...s.aiPriceOverrides, modelId: prices},
      ),
      'Prices for ${model.name} saved.',
    );
  }

  /// Goes back to Anthropic's list prices for the model with [modelId].
  Future<bool> resetPrices(String modelId) {
    final model = AiModelDefaults.byId(modelId);
    if (model == null) return Future.value(false);
    return _save(
      (s) => s.copyWith(
        aiPriceOverrides: {...s.aiPriceOverrides}..remove(modelId),
      ),
      'Prices for ${model.name} are back to Anthropic’s list prices.',
    );
  }

  /// Dates the spend recorded after today (the PC's clock was ahead) now,
  /// so it still counts this month and stops counting from next month.
  /// [amountMicros] is the amount the person saw, for the message. True
  /// when the dates changed (or there was nothing left to move).
  Future<bool> moveFutureSpendToToday(int amountMicros) async {
    try {
      final moved = await _container
          .read(aiUsageRepositoryProvider)
          .moveFutureRowsTo(_container.read(nowProvider));
      Toast.successOn(
        _messenger,
        moved == 0
            ? 'Nothing to move: no AI spend is dated after today any more.'
            : 'Moved ${formatUsd(centsUp(amountMicros))} to today. It counts '
                  'this month and stops counting from next month.',
      );
      return true;
    } on Object catch (e, st) {
      log.error('ai future spend move failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't change the dates (${describeError(e)}). The amount still "
        'counts this month. Try again; if it keeps failing, restart '
        'Personal OS.',
      );
      return false;
    }
  }

  String _keyStoreMessage(Object error, KeyStoreAction action) =>
      keyStoreErrorMessage(
        error,
        platform: _container.read(keyStorePlatformProvider),
        action: action,
      );
}

/// A settings write that failed: [error] is why, and [held] whether the
/// change stays in force anyway because it only tightened spending.
class AiSettingNotSaved implements Exception {
  const AiSettingNotSaved(this.error, {required this.held});

  final Object error;
  final bool held;

  @override
  String toString() => error.toString();
}
