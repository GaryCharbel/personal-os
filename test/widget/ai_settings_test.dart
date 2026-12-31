import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/settings_repository.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/key_store_errors.dart';
import 'package:personal_os/features/assistant/application/ai_settings.dart';
import 'package:personal_os/features/settings/sections/ai_section.dart';
import 'package:personal_os/services/ai/anthropic_client.dart';
import 'package:personal_os/services/ai/secret_store.dart';

import '../helpers/app_harness.dart';
import '../helpers/fake_ai_http.dart';
import '../helpers/test_db.dart';

/// Made up: it looks nothing like a real key.
const sampleKey = 'sample-key-not-real-0001';
const otherKey = 'sample-key-not-real-0002';

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FakeSecretStore store;
  late FakeAiHttp api;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_ai_settings_test');
    store = FakeSecretStore();
    api = FakeAiHttp();
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    AppSettings settings = const AppSettings(),
    Size size = const Size(1440, 900),
    KeyStorePlatform platform = KeyStorePlatform.linux,
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    settings: settings,
    size: size,
    location: '/settings?tab=ai',
    secretStore: store,
    aiHttp: api.client,
    keyStorePlatform: platform,
  );

  Finder byKey(String k) => find.byKey(Key(k));
  Finder status(String text) =>
      find.descendant(of: byKey('ai-status'), matching: find.text(text));
  bool testEnabled(WidgetTester tester) =>
      tester.widget<ButtonStyleButton>(byKey('ai-test')).enabled;
  AppSettings settingsOf(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(AiSection)),
  ).read(settingsProvider);

  /// Every row of every table, as one string.
  Future<String> wholeDatabase(WidgetTester tester) async {
    final dump = await tester.runAsync(() async {
      final out = StringBuffer();
      for (final t in db.allTables) {
        final rows = await db
            .customSelect('SELECT * FROM "${t.actualTableName}"')
            .get();
        out.writeln(jsonEncode([for (final r in rows) r.data]));
      }
      return out.toString();
    });
    return dump!;
  }

  Future<void> typeKey(WidgetTester tester, String key) async {
    await tester.enterText(byKey('ai-key-field'), key);
    await tester.pump();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleApp(tester);
  }

  testWidgets('starts with AI off and no key; nothing is sent', (tester) async {
    await open(tester);
    expect(find.byType(AiSection), findsOneWidget);
    final sw = tester.widget<Switch>(
      find.descendant(of: byKey('ai-enabled'), matching: find.byType(Switch)),
    );
    expect(sw.value, isFalse);
    expect(byKey('ai-key-field'), findsOneWidget);
    expect(status('AI is off'), findsOneWidget);
    expect(testEnabled(tester), isFalse);
    expect(api.requests, isEmpty);
  });

  testWidgets('a saved key goes to the store only: never the settings row '
      'or the database, and shows masked', (tester) async {
    await open(tester);
    await typeKey(tester, '  $sampleKey ');
    // Doesn't start the usual way: a warning, not a refusal.
    expect(find.textContaining('usually start with sk-ant-'), findsOneWidget);
    await submit(tester);

    expect(store.value, sampleKey);
    expect(byKey('ai-key-field'), findsNothing);
    final masked = tester.widget<Text>(byKey('ai-key-masked')).data!;
    // 24 characters: a quarter (6) shown, the last 4 and the first 2.
    expect(masked, startsWith('sa'));
    expect(masked, isNot(startsWith('sam')));
    expect(masked, endsWith('0001'));
    expect(masked, isNot(contains('not-real')));
    expect(find.textContaining('not-real'), findsNothing);

    final everything = await wholeDatabase(tester);
    expect(everything, isNot(contains(sampleKey)));
    expect(everything, isNot(contains('not-real')));
    final row = await tester.runAsync(() => SettingsRepository(db).load());
    expect(jsonEncode(row!.toJson()), isNot(contains('not-real')));
    expect(api.requests, isEmpty);
  });

  testWidgets('a key with a problem is refused with what to do', (
    tester,
  ) async {
    await open(tester);
    await typeKey(tester, 'abc123');
    await tester.tap(byKey('ai-key-save'));
    await settleApp(tester);
    expect(find.textContaining('too short to be an API key'), findsOneWidget);
    expect(store.writes, 0);

    await typeKey(tester, 'sample key not real 01');
    await tester.tap(byKey('ai-key-save'));
    await settleApp(tester);
    expect(find.textContaining('space or a line break'), findsOneWidget);
    expect(store.writes, 0);
  });

  testWidgets('a saved key is locked: no Replace, only Delete and the test', (
    tester,
  ) async {
    store.value = sampleKey;
    await open(tester, settings: const AppSettings(aiEnabled: true));
    expect(byKey('ai-key-masked'), findsOneWidget);
    expect(byKey('ai-key-replace'), findsNothing);
    expect(find.text('Replace'), findsNothing);
    expect(byKey('ai-key-field'), findsNothing);
    expect(byKey('ai-key-delete'), findsOneWidget);
    expect(testEnabled(tester), isTrue);
    final tip = tester.widget<Tooltip>(
      find.ancestor(of: byKey('ai-key-masked'), matching: find.byType(Tooltip)),
    );
    expect(tip.message, contains('Locked'));
    expect(tip.message, contains('delete'));
  });

  testWidgets('saving over a saved key is refused and the key is kept', (
    tester,
  ) async {
    store.value = sampleKey;
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AiSection)),
    );
    final saved = await tester.runAsync(
      () => container.read(savedKeyProvider.notifier).save(otherKey),
    );
    expect(saved, isFalse);
    expect(store.value, sampleKey);
    expect(store.writes, 0);

    // Through the user-facing action: refused with what to do.
    final ok = await tester.runAsync(
      () => AiSettingsActions.of(
        tester.element(find.byType(AiSection)),
      ).saveKey(otherKey),
    );
    await settleApp(tester);
    expect(ok, isFalse);
    expect(store.value, sampleKey);
    expect(store.writes, 0);
    expect(find.text(keyAlreadySavedMessage), findsOneWidget);
    expect(tester.widget<Text>(byKey('ai-key-masked')).data, endsWith('0001'));
  });

  testWidgets('a locked keyring while checking for a saved key: nothing is '
      'written over it, and the error says what to do', (tester) async {
    await open(tester);
    expect(byKey('ai-key-field'), findsOneWidget);
    // Saved elsewhere since the page loaded; now the keyring won't answer.
    store
      ..value = sampleKey
      ..failingRead = const SecretStoreException(KeyStoreFailure.locked);
    await typeKey(tester, otherKey);
    await submit(tester);
    expect(store.writes, 0);
    expect(store.value, sampleKey);
    expect(
      find.text(
        "The system keyring is locked or not running, so the app couldn't "
        'check for a saved key and the new key was not saved. Unlock it, '
        'then try again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Windows cleared a key it could not decrypt while checking: '
      'the new key is saved', (tester) async {
    await open(tester, platform: KeyStorePlatform.windows);
    expect(byKey('ai-key-field'), findsOneWidget);
    store
      ..value = sampleKey
      ..failingRead = const SecretStoreException(KeyStoreFailure.undecryptable);
    await typeKey(tester, otherKey);
    await submit(tester);
    expect(store.writes, 1);
    expect(store.value, otherKey);
    expect(tester.widget<Text>(byKey('ai-key-masked')).data, endsWith('0002'));
  });

  testWidgets('a second save while one is still writing is refused, even '
      'after Settings was closed and opened again', (tester) async {
    await open(tester);
    final gate = Completer<void>();
    store.writeGate = gate;
    await typeKey(tester, sampleKey);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    final router = GoRouter.of(tester.element(find.byType(AppShell)));
    router.go('/tasks');
    await settleApp(tester);
    expect(find.byType(AiSection), findsNothing);
    router.go('/settings?tab=ai');
    await settleApp(tester);
    expect(byKey('ai-key-field'), findsOneWidget);
    expect(store.writes, 0, reason: 'the first save is still writing');

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AiSection)),
    );
    final second = container.read(savedKeyProvider.notifier).save(otherKey);

    gate.complete();
    await settleApp(tester);
    expect(await tester.runAsync(() => second), isFalse);
    expect(store.writes, 1);
    expect(store.value, sampleKey);
    expect(tester.widget<Text>(byKey('ai-key-masked')).data, endsWith('0001'));
  });

  testWidgets('a save refused because a key was saved meanwhile: the typed '
      'key is dropped and focus lands on Delete', (tester) async {
    await open(tester);
    // Saved elsewhere since the page loaded.
    store.value = sampleKey;
    await tester.tap(byKey('ai-key-field'));
    await typeKey(tester, otherKey);
    await submit(tester);
    expect(store.writes, 0);
    expect(find.text(keyAlreadySavedMessage), findsOneWidget);
    expect(tester.widget<Text>(byKey('ai-key-masked')).data, endsWith('0001'));
    final delete = Focus.of(
      tester.element(
        find.descendant(
          of: byKey('ai-key-delete'),
          matching: find.text('Delete'),
        ),
      ),
    );
    expect(delete.hasPrimaryFocus, isTrue, reason: 'focus moves to Delete');

    await tester.tap(byKey('ai-key-delete'));
    await settleApp(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Delete'),
      ),
    );
    await settleApp(tester);
    expect(store.value, isNull);
    expect(
      tester.widget<TextField>(byKey('ai-key-field')).controller!.text,
      isEmpty,
      reason: 'the refused key is not kept',
    );
  });

  testWidgets('to change the key: delete it, then paste the new one', (
    tester,
  ) async {
    store.value = sampleKey;
    await open(tester);
    await tester.tap(byKey('ai-key-delete'));
    await settleApp(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Delete'),
      ),
    );
    await settleApp(tester);
    expect(store.value, isNull);
    await typeKey(tester, otherKey);
    await submit(tester);
    expect(store.value, otherKey);
    expect(tester.widget<Text>(byKey('ai-key-masked')).data, endsWith('0002'));
    expect(byKey('ai-key-field'), findsNothing);
  });

  testWidgets('keyboard only: Delete is reached by Tab, its dialog opens on '
      'Cancel, and focus lands on the key field afterwards', (tester) async {
    store.value = sampleKey;
    await open(tester, settings: const AppSettings(aiEnabled: true));
    final delete = Focus.of(
      tester.element(
        find.descendant(
          of: byKey('ai-key-delete'),
          matching: find.text('Delete'),
        ),
      ),
    );
    final test = Focus.of(tester.element(find.text('Test connection')));
    // Tab from the switch: Delete comes before the test, and nothing in the
    // locked key area besides Delete takes focus (the masked key is text).
    final sw = Focus.of(
      tester.element(
        find
            .descendant(
              of: find.descendant(
                of: byKey('ai-enabled'),
                matching: find.byType(Switch),
              ),
              matching: find.byType(CustomPaint),
            )
            .first,
      ),
    );
    sw.requestFocus();
    await tester.pump();
    final order = <String>[];
    for (var i = 0; i < 12 && !test.hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final now = FocusManager.instance.primaryFocus!;
      order.add(
        now == delete
            ? 'delete'
            : now == test
            ? 'test'
            : now.debugLabel ?? 'other',
      );
    }
    expect(order, contains('delete'));
    expect(order.last, 'test', reason: '$order');
    expect(order.indexOf('delete'), lessThan(order.indexOf('test')));
    expect(
      order.where((o) => o.contains('key')),
      isEmpty,
      reason: 'no field or Replace in the locked area: $order',
    );

    delete.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(find.text('Delete the API key?'), findsOneWidget);
    final cancel = Focus.of(
      tester.element(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Cancel'),
        ),
      ),
    );
    expect(cancel.hasPrimaryFocus, isTrue, reason: 'Cancel is focused');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(store.value, sampleKey);

    delete.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(store.value, isNull);
    expect(find.textContaining('Undo'), findsNothing, reason: 'no Undo');
    final field = tester.widget<TextField>(byKey('ai-key-field'));
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
  });

  testWidgets('Delete asks first, then forgets the key', (tester) async {
    store.value = sampleKey;
    await open(tester);

    await tester.tap(byKey('ai-key-delete'));
    await settleApp(tester);
    expect(find.text('Delete the API key?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settleApp(tester);
    expect(store.value, sampleKey);

    await tester.tap(byKey('ai-key-delete'));
    await settleApp(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Delete'),
      ),
    );
    await settleApp(tester);
    expect(store.value, isNull);
    expect(byKey('ai-key-field'), findsOneWidget);
    expect(find.textContaining('deleted from this computer'), findsOneWidget);
  });

  testWidgets('the switch is saved; while off the test is disabled and '
      'nothing is sent', (tester) async {
    store.value = sampleKey;
    await open(tester);
    expect(testEnabled(tester), isFalse);
    expect(status('AI is off'), findsOneWidget);

    await tester.tap(
      find.descendant(of: byKey('ai-enabled'), matching: find.byType(Switch)),
    );
    await settleApp(tester);
    expect(settingsOf(tester).aiEnabled, isTrue);
    final row = await tester.runAsync(() => SettingsRepository(db).load());
    expect(row!.aiEnabled, isTrue);
    expect(testEnabled(tester), isTrue);
    expect(status('Not tested'), findsOneWidget);

    // A passed test is forgotten when AI goes off again.
    api.modelsOk();
    await tester.tap(byKey('ai-test'));
    await settleApp(tester);
    expect(status('Connected'), findsOneWidget);
    await tester.tap(
      find.descendant(of: byKey('ai-enabled'), matching: find.byType(Switch)),
    );
    await settleApp(tester);
    expect(status('AI is off'), findsOneWidget);
    expect(byKey('ai-result'), findsNothing);
    expect(testEnabled(tester), isFalse);
    expect(api.requests, hasLength(1));
  });

  testWidgets('turning AI back on lifts a billing stop', (tester) async {
    store.value = sampleKey;
    await open(
      tester,
      settings: AppSettings(aiBillingStoppedAt: DateTime(2027, 1, 9)),
    );
    await tester.tap(
      find.descendant(of: byKey('ai-enabled'), matching: find.byType(Switch)),
    );
    await settleApp(tester);
    expect(settingsOf(tester).aiEnabled, isTrue);
    expect(settingsOf(tester).aiBillingStoppedAt, isNull);
    final row = await tester.runAsync(() => SettingsRepository(db).load());
    expect(row!.aiBillingStoppedAt, isNull);
    expect(api.requests, isEmpty);
  });

  testWidgets('with AI on but no key, the test waits for a key', (
    tester,
  ) async {
    await open(tester, settings: const AppSettings(aiEnabled: true));
    expect(status('No key'), findsOneWidget);
    expect(testEnabled(tester), isFalse);
  });

  group('Test connection', () {
    const on = AppSettings(aiEnabled: true);

    testWidgets('success: lists models with the key, sends no message', (
      tester,
    ) async {
      store.value = sampleKey;
      await open(tester, settings: on);
      api.modelsOk();
      await tester.tap(byKey('ai-test'));
      await settleApp(tester);

      expect(status('Connected'), findsOneWidget);
      expect(find.textContaining('accepted your key'), findsOneWidget);
      final r = api.requests.single;
      expect(r.method, 'GET');
      expect(r.url.host, 'api.anthropic.com');
      expect(r.url.path, '/v1/models');
      expect(r.headers['authorization'], 'Bearer $sampleKey');
      expect(r.headers['anthropic-version'], AnthropicClient.apiVersion);
      expect(r.body, isEmpty);
      expect(r.followRedirects, isFalse, reason: 'the key is never sent on');
    });

    testWidgets('a redirect: something is in the way, and it is not '
        'followed', (tester) async {
      store.value = sampleKey;
      await open(tester, settings: on);
      api.answer(302);
      await tester.tap(byKey('ai-test'));
      await settleApp(tester);
      expect(status('Failed'), findsOneWidget);
      expect(find.textContaining('Wi-Fi sign-in page'), findsOneWidget);
      expect(api.requests.single.followRedirects, isFalse);
    });

    testWidgets('a 200 that is not a model list does not pass', (tester) async {
      store.value = sampleKey;
      await open(tester, settings: on);
      api.answer(200, '<html>Sign in to the network</html>');
      await tester.tap(byKey('ai-test'));
      await settleApp(tester);
      expect(status('Failed'), findsOneWidget);
      expect(
        find.textContaining('did not come from Anthropic'),
        findsOneWidget,
      );
    });

    testWidgets('an unexpected error in the test itself is not blamed on '
        'the key', (tester) async {
      store.value = sampleKey;
      await open(tester, settings: on);
      api.crash();
      await tester.tap(byKey('ai-test'));
      await settleApp(tester);
      expect(status('Failed'), findsOneWidget);
      expect(
        find.textContaining('unexpected problem in the app'),
        findsOneWidget,
      );
      expect(find.textContaining('read the'), findsNothing);
      expect(find.textContaining('keyring'), findsNothing);
    });

    testWidgets('Windows clears a key it cannot decrypt while testing: the '
        'field comes back with a notice', (tester) async {
      store.value = sampleKey;
      await open(tester, settings: on, platform: KeyStorePlatform.windows);
      store.failing = const SecretStoreException(KeyStoreFailure.undecryptable);
      await tester.tap(byKey('ai-test'));
      await settleApp(tester);
      expect(byKey('ai-key-masked'), findsNothing);
      expect(byKey('ai-key-field'), findsOneWidget);
      expect(
        find.text(keyClearedMessage(KeyStorePlatform.windows)),
        findsOneWidget,
      );
      expect(api.requests, isEmpty);
    });

    testWidgets('401: says the key was not accepted and what to do', (
      tester,
    ) async {
      store.value = sampleKey;
      await open(tester, settings: on);
      api.error(401, 'authentication_error');
      await tester.tap(byKey('ai-test'));
      await settleApp(tester);
      expect(status('Failed'), findsOneWidget);
      expect(
        find.textContaining('did not accept this API key'),
        findsOneWidget,
      );
      expect(find.textContaining('delete it here'), findsOneWidget);
    });

    testWidgets('offline: says it could not reach Anthropic', (tester) async {
      store.value = sampleKey;
      await open(tester, settings: on);
      api.offline();
      await tester.tap(byKey('ai-test'));
      await settleApp(tester);
      expect(status('Failed'), findsOneWidget);
      expect(find.textContaining('Could not reach Anthropic'), findsOneWidget);
    });

    testWidgets('timeout: shows Testing, then gives up after 15 s', (
      tester,
    ) async {
      store.value = sampleKey;
      await open(tester, settings: on);
      api.hang();
      await tester.tap(byKey('ai-test'));
      await tester.pump();
      expect(status('Testing…'), findsOneWidget);
      expect(testEnabled(tester), isFalse, reason: 'one test at a time');
      await tester.pump(const Duration(seconds: 14));
      expect(status('Testing…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await settleApp(tester);
      expect(status('Failed'), findsOneWidget);
      expect(find.textContaining('took too long'), findsOneWidget);
      expect(api.requests, hasLength(1));
    });

    testWidgets(
      'a result about a key that was deleted and re-entered meanwhile is dropped',
      (tester) async {
        store.value = sampleKey;
        await open(tester, settings: on);
        api.hang();
        await tester.tap(byKey('ai-test'));
        await tester.pump();
        await tester.tap(byKey('ai-key-delete'));
        await settleApp(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(FilledButton, 'Delete'),
          ),
        );
        await settleApp(tester);
        await typeKey(tester, otherKey);
        await submit(tester);
        expect(status('Not tested'), findsOneWidget);
        await tester.pump(const Duration(seconds: 16));
        await settleApp(tester);
        expect(
          status('Not tested'),
          findsOneWidget,
          reason: 'old result dropped',
        );
      },
    );
  });

  testWidgets('a locked keyring: an actionable error, and Try again', (
    tester,
  ) async {
    store.failing = const SecretStoreException(KeyStoreFailure.locked);
    await open(tester);
    expect(byKey('ai-key-error'), findsOneWidget);
    expect(
      find.text(
        'The system keyring is locked or not running. Unlock it, then try '
        'again.',
      ),
      findsOneWidget,
    );
    store
      ..failing = null
      ..value = sampleKey;
    await tester.tap(byKey('ai-key-retry'));
    await settleApp(tester);
    expect(byKey('ai-key-masked'), findsOneWidget);
    expect(byKey('ai-key-cleared'), findsNothing);
  });

  testWidgets('a locked macOS keychain says so in its own words', (
    tester,
  ) async {
    store.failing = const SecretStoreException(KeyStoreFailure.locked);
    await open(tester, platform: KeyStorePlatform.macos);
    expect(
      find.text(
        "Keychain didn't release the key. Unlock your keychain, then try "
        'again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Windows: a key it cannot decrypt, then Try again says it was '
      'cleared instead of showing an empty field silently', (tester) async {
    store.failing = const SecretStoreException(KeyStoreFailure.undecryptable);
    await open(tester, platform: KeyStorePlatform.windows);
    expect(
      find.text(
        "The saved key can't be decrypted on this Windows account (it was "
        'saved by another user or on another PC). Paste your key again.',
      ),
      findsOneWidget,
    );
    // The store deleted the file it couldn't decrypt.
    store
      ..failing = null
      ..value = null;
    await tester.tap(byKey('ai-key-retry'));
    await settleApp(tester);
    expect(byKey('ai-key-field'), findsOneWidget);
    expect(
      find.descendant(
        of: byKey('ai-key-cleared'),
        matching: find.text(
          "The saved key couldn't be decrypted on this Windows account, so "
          'it was cleared. Paste your key again.',
        ),
      ),
      findsOneWidget,
    );

    await typeKey(tester, otherKey);
    await submit(tester);
    expect(store.value, otherKey);
    expect(byKey('ai-key-cleared'), findsNothing);
  });

  testWidgets(
    'a screen reader hears the end of the key and that it is locked, not the dots',
    (tester) async {
      final semantics = tester.ensureSemantics();
      store.value = sampleKey;
      await open(tester);
      expect(
        find.bySemanticsLabel('Saved key ending in 0001. $keyLockedHint'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('•')), findsNothing);
      expect(
        tester.widget<Text>(byKey('ai-key-masked')).data,
        contains('••••'),
        reason: 'the visible text keeps its dots',
      );
      semantics.dispose();
    },
  );

  testWidgets('keyboard only: paste, Enter saves and focuses the test, '
      'Enter tests', (tester) async {
    await open(tester, settings: const AppSettings(aiEnabled: true));
    await tester.tap(byKey('ai-key-field'));
    await typeKey(tester, sampleKey);
    await submit(tester);
    expect(store.value, sampleKey);
    final test = Focus.of(tester.element(find.text('Test connection')));
    expect(test.hasPrimaryFocus, isTrue, reason: 'focus moves to the test');

    api.modelsOk();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(status('Connected'), findsOneWidget);
  });

  group('fits', () {
    for (final (scale, size) in [
      (1.0, const Size(1100, 700)),
      (2.0, const Size(1100, 700)),
      (2.0, const Size(1600, 1000)),
    ]) {
      testWidgets('at text size x$scale in ${size.width.round()}x'
          '${size.height.round()}, with a failure shown', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        store.value = sampleKey;
        await open(
          tester,
          settings: const AppSettings(aiEnabled: true),
          size: size,
        );
        api.error(
          429,
          'rate_limit_error',
          code: 'enforced_spend_limit_reached',
        );
        await tester.ensureVisible(byKey('ai-test'));
        await tester.tap(byKey('ai-test'));
        await settleApp(tester);
        expect(find.textContaining('because of billing'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // and the entry form, with its warning, once the key is deleted
        await tester.ensureVisible(byKey('ai-key-delete'));
        await tester.tap(byKey('ai-key-delete'));
        await settleApp(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(FilledButton, 'Delete'),
          ),
        );
        await settleApp(tester);
        expect(tester.takeException(), isNull);
        await typeKey(tester, otherKey);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
