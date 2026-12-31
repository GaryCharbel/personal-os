import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/app/shell/sidebar.dart';
import 'package:personal_os/core/widgets/common.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/ai_usage_repository.dart';
import 'package:personal_os/data/repositories/assistant_repository.dart';
import 'package:personal_os/data/repositories/settings_repository.dart';
import 'package:personal_os/domain/models/ai_model_defaults.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/ai_cost.dart';
import 'package:personal_os/domain/services/ai_errors.dart';
import 'package:personal_os/domain/services/budget_guard.dart';
import 'package:personal_os/features/assistant/application/chat_controller.dart';
import 'package:personal_os/features/assistant/presentation/chat_message.dart';
import 'package:personal_os/features/assistant/presentation/jarvis_screen.dart';
import 'package:personal_os/features/settings/sections/shortcuts_section.dart';

import '../helpers/app_harness.dart';
import '../helpers/fake_ai_http.dart';
import '../helpers/test_db.dart';

/// Made up: it looks nothing like a real key.
const sampleKey = 'sample-key-not-real-0001';

/// A Saturday morning in a January with nothing spent yet.
final now = DateTime(2027, 1, 9, 10, 30);

/// AI on, accepted, a name set, and still animations (so the page can
/// settle while an answer arrives).
final on = AppSettings(
  aiEnabled: true,
  aiConsentAt: DateTime(2027, 1, 2),
  userName: 'Alex',
  reduceMotion: true,
);

/// The usage repository with a gate in front of settling a row, so a test
/// can act while an answer is being settled.
class GatedUsageRepository extends AiUsageRepository {
  GatedUsageRepository(super.db);

  Completer<void>? gate;

  @override
  Future<bool> finish(
    String id, {
    required String status,
    required int costMicros,
    int? inputTokens,
    int? outputTokens,
    int? cacheReadTokens,
    int? cacheWriteTokens,
    String? model,
    String? errorType,
    required int latencyMs,
  }) async {
    await gate?.future;
    return super.finish(
      id,
      status: status,
      costMicros: costMicros,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      cacheReadTokens: cacheReadTokens,
      cacheWriteTokens: cacheWriteTokens,
      model: model,
      errorType: errorType,
      latencyMs: latencyMs,
    );
  }
}

/// A settings store whose writes fail once [failing] is set, as a full or
/// locked disk would.
class FailingSettingsRepository extends SettingsRepository {
  FailingSettingsRepository(super.db);

  bool failing = false;

  @override
  Future<void> save(AppSettings settings) async {
    if (failing) throw StateError('sample: the disk is full');
    return super.save(settings);
  }
}

void main() {
  late AppDatabase db;
  late Directory tmp;
  late FakeSecretStore store;
  late FakeAiHttp api;

  setUp(() async {
    db = newTestDatabase();
    tmp = await Directory.systemTemp.createTemp('pos_jarvis_test');
    store = FakeSecretStore(sampleKey);
    api = FakeAiHttp();
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    AppSettings? settings,
    Size size = const Size(1440, 900),
    String location = '/jarvis',
    List<Override> extra = const [],
  }) => pumpPersonalOs(
    tester,
    db: db,
    dataDir: tmp,
    settings: settings ?? on,
    size: size,
    location: location,
    secretStore: store,
    aiHttp: api.client,
    overrides: [
      nowProvider.overrideWithValue(now),
      todayProvider.overrideWithValue(DateTime(2027, 1, 9)),
      ...extra,
    ],
  );

  Finder byKey(String k) => find.byKey(Key(k));
  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppShell)));
  AppSettings settingsOf(WidgetTester tester) =>
      container(tester).read(settingsProvider);
  String composerText(WidgetTester tester) =>
      tester.widget<TextField>(byKey('jarvis-composer')).controller!.text;

  Future<T> read<T>(WidgetTester tester, Future<T> Function() query) async =>
      (await tester.runAsync(query)) as T;
  Future<List<AiMessage>> messages(WidgetTester tester) => read(
    tester,
    () => (db.select(
      db.aiMessages,
    )..orderBy([(m) => OrderingTerm.asc(m.rowId)])).get(),
  );
  Future<List<AiUsageData>> usage(WidgetTester tester) =>
      read(tester, () => db.select(db.aiUsage).get());

  /// Types [text] in the composer and presses Enter.
  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(byKey('jarvis-composer'), text);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
  }

  Map<String, Object?> bodyOf(int i) =>
      jsonDecode(api.requests[i].body) as Map<String, Object?>;

  testWidgets('text arrives in pieces; the finished answer is kept with its '
      'real usage', (tester) async {
    await open(tester);
    expect(byKey('jarvis-empty-chat'), findsOneWidget);
    final sse = api.stream();
    await send(tester, 'Plan a sample week');
    expect(find.text('Plan a sample week'), findsOneWidget);
    expect(composerText(tester), isEmpty, reason: 'kept, so cleared');
    expect(byKey('jarvis-streaming'), findsOneWidget);

    sse
      ..start(input: 40, cacheRead: 5, cacheWrite: 6)
      ..text('Monday: ');
    await settleApp(tester);
    expect(find.textContaining('Monday:'), findsOneWidget);
    sse.text('review the plan.');
    await settleApp(tester);
    expect(find.textContaining('Monday: review the plan.'), findsOneWidget);
    sse.finish(output: 33);
    await settleApp(tester);

    expect(byKey('jarvis-streaming'), findsNothing);
    final rows = await messages(tester);
    expect(rows.map((m) => m.status), ['sent', 'sent']);
    expect(rows.last.content, 'Monday: review the plan.');
    final u = (await usage(tester)).single;
    expect(u.status, AiUsageStatus.ok);
    expect(u.inputTokens, 40);
    expect(u.outputTokens, 33);
    expect(u.cacheReadTokens, 5);
    expect(u.cacheWriteTokens, 6);
    expect(
      u.costMicros,
      responseCostMicros(
        const AiTokenUsage(input: 40, output: 33, cacheRead: 5, cacheWrite: 6),
        AiModelDefaults.defaultModel,
      ),
    );
    // The request: the model from settings, the name and today's date in
    // the instructions, the message, and nothing else.
    final body = bodyOf(0);
    expect(body['model'], AiModelDefaults.defaultModel.id);
    expect(body['system'], contains('Alex'));
    expect(body['system'], contains('Saturday, 9 January 2027'));
    expect(body['messages'], [
      {'role': 'user', 'content': 'Plan a sample week'},
    ]);
    // Focus stays in the composer for the next message.
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: byKey('jarvis-composer'),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
  });

  testWidgets('the worst case is reserved before the request goes out and '
      'settled after', (tester) async {
    await open(tester);
    List<AiUsageData>? atRequest;
    List<AiMessage>? messagesAtRequest;
    api.onRequest = (_) async {
      atRequest = await db.select(db.aiUsage).get();
      messagesAtRequest = await db.select(db.aiMessages).get();
    };
    final sse = api.stream();
    await send(tester, 'Hello');
    expect(atRequest, hasLength(1));
    expect(atRequest!.single.status, AiUsageStatus.pending);
    expect(atRequest!.single.costMicros, greaterThan(0));
    expect(atRequest!.single.feature, 'chat');
    expect(messagesAtRequest, hasLength(2));
    sse
      ..start()
      ..text('Hi')
      ..finish(output: 3);
    await settleApp(tester);
    final settled = (await usage(tester)).single;
    expect(settled.status, AiUsageStatus.ok);
    expect(settled.costMicros, lessThan(atRequest!.single.costMicros));
  });

  testWidgets('a backup restored while an answer arrives: the request is '
      'still recorded and the month counts it', (tester) async {
    await open(tester);
    final backup = container(tester).read(backupServiceProvider);
    // A backup from before anything was spent.
    final older = await read(tester, backup.exportData);
    final sse = api.stream();
    await send(tester, 'Plan a sample week');
    sse
      ..start(input: 40)
      ..text('Monday: ');
    await settleApp(tester);
    expect(await usage(tester), hasLength(1));

    await read(tester, () => backup.importData(older));
    await settleApp(tester);
    expect(await usage(tester), isEmpty, reason: 'the restore took the row');

    sse.finish(output: 33);
    await settleApp(tester);
    expect(tester.takeException(), isNull);
    final cost = responseCostMicros(
      const AiTokenUsage(input: 40, output: 33),
      AiModelDefaults.defaultModel,
    );
    final u = (await usage(tester)).single;
    expect(u.status, AiUsageStatus.ok);
    expect(u.costMicros, cost);
    expect(u.feature, 'chat');
    final month = await read(
      tester,
      () => container(
        tester,
      ).read(aiUsageRepositoryProvider).monthSpend(spendMonth(now).$1),
    );
    expect(month.settledMicros, cost);
    expect(month.pendingMicros, 0);
  });

  testWidgets('Stop keeps the partial answer, marks it stopped and counts '
      'it at its maximum output', (tester) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'Write a long sample story');
    sse
      ..start(input: 30)
      ..text('Once upon a time');
    await settleApp(tester);
    expect(byKey('jarvis-send'), findsNothing);
    await tester.tap(byKey('jarvis-stop'));
    await settleApp(tester);

    expect(sse.aborted, isTrue, reason: 'the connection is closed');
    expect(find.textContaining('Once upon a time'), findsOneWidget);
    expect(byKey('jarvis-stopped'), findsOneWidget);
    final answer = (await messages(tester)).last;
    expect(answer.status, AiMessageStatus.stopped);
    expect(answer.content, 'Once upon a time');
    final u = (await usage(tester)).single;
    expect(u.status, AiUsageStatus.ok);
    expect(u.inputTokens, 30);
    // The real input, and every output token the request allowed: the
    // real output count only comes at the end, which never came.
    expect(u.outputTokens, on.aiMaxOutputTokens);
    expect(
      u.costMicros,
      responseCostMicros(
        AiTokenUsage(input: 30, output: on.aiMaxOutputTokens),
        AiModelDefaults.defaultModel,
      ),
    );
    expect(find.byTooltip(stoppedAnswerTooltip), findsOneWidget);
    expect(byKey('jarvis-send'), findsOneWidget);
  });

  testWidgets('Esc stops an answer while it arrives', (tester) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'Hello');
    sse
      ..start()
      ..text('Partial');
    await settleApp(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleApp(tester);
    expect(sse.aborted, isTrue);
    expect((await messages(tester)).last.status, AiMessageStatus.stopped);
  });

  testWidgets('offline: the answer fails with what to do, and Retry sends '
      'the same message through the guard again', (tester) async {
    await open(tester);
    api.offline();
    await send(tester, 'Plan a sample week');
    expect(byKey('jarvis-failed'), findsOneWidget);
    expect(find.textContaining('Could not reach Anthropic'), findsOneWidget);
    expect((await messages(tester)).last.status, AiMessageStatus.failed);
    final failedUsage = (await usage(tester)).single;
    expect(failedUsage.status, AiUsageStatus.error);
    expect(failedUsage.costMicros, 0, reason: 'it never reached Anthropic');

    final sse = api.stream();
    await tester.tap(byKey('jarvis-retry'));
    await settleApp(tester);
    expect(api.requests, hasLength(2));
    expect(bodyOf(1)['messages'], bodyOf(0)['messages']);
    sse
      ..start()
      ..text('Here is a plan.')
      ..finish();
    await settleApp(tester);
    expect(byKey('jarvis-failed'), findsNothing);
    final rows = await messages(tester);
    expect(rows.map((m) => m.role), ['user', 'assistant']);
    expect(rows.last.status, AiMessageStatus.sent);
    expect(rows.last.content, 'Here is a plan.');
    // The retry had its own reservation, settled.
    expect((await usage(tester)).map((u) => u.status), [
      AiUsageStatus.error,
      AiUsageStatus.ok,
    ]);
  });

  testWidgets('a connection lost part way keeps the text, fails, and keeps '
      'the worst case when no usage came', (tester) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'Hello');
    sse.raw('event: ping\ndata: {"type": "ping"}\n\n');
    sse.drop();
    await settleApp(tester);
    expect(
      find.textContaining('the connection to Anthropic dropped'),
      findsOneWidget,
    );
    final u = (await usage(tester)).single;
    expect(u.status, AiUsageStatus.error);
    expect(u.errorType, 'cutOff');
    expect(u.costMicros, greaterThan(0), reason: 'the reservation stays');
  });

  testWidgets('402 locks AI until it is turned back on, and nothing is '
      'retried', (tester) async {
    await open(tester);
    api.error(402, 'billing_error');
    await send(tester, 'Hello');
    expect(settingsOf(tester).aiEnabled, isFalse);
    expect(settingsOf(tester).aiBillingStoppedAt, now);
    expect(byKey('jarvis-empty-billing'), findsOneWidget);
    expect(byKey('jarvis-composer'), findsNothing);
    // The controller refuses too, without a request.
    final outcome = await read(
      tester,
      () => container(tester).read(chatControllerProvider.notifier).send('x'),
    );
    expect(outcome, SendOutcome.refused);
    await settleApp(tester);
    expect(api.requests, hasLength(1));
  });

  testWidgets('a billing pause that could not be saved says so and what to '
      'do', (tester) async {
    final settingsRepo = FailingSettingsRepository(db);
    await open(
      tester,
      extra: [settingsRepositoryProvider.overrideWithValue(settingsRepo)],
    );
    settingsRepo.failing = true;
    api.error(402, 'billing_error');
    await send(tester, 'Hello');
    expect(settingsOf(tester).aiEnabled, isFalse, reason: 'paused for now');
    expect(byKey('jarvis-empty-billing'), findsOneWidget);
    expect(find.text(billingPauseNotSavedMessage), findsOneWidget);
    // It says what is true (AI already shows off) and what to do; it no
    // longer asks to turn AI off, which it already is.
    expect(billingPauseNotSavedMessage, isNot(contains('Turn AI off')));
    expect(
      billingPauseNotSavedMessage,
      contains('saved with the next setting you change'),
    );
    expect(billingPauseNotSavedMessage, contains('restarting the app'));
    // The pause holds in memory and the next successful save writes it.
    settingsRepo.failing = false;
    await read(
      tester,
      () => container(
        tester,
      ).read(settingsProvider.notifier).update((s) => s.copyWith(use24h: true)),
    );
    final stored = await read(tester, () => SettingsRepository(db).load());
    expect(stored.aiEnabled, isFalse);
    expect(stored.aiBillingStoppedAt, now);
    final u = (await usage(tester)).single;
    expect(u.status, AiUsageStatus.error, reason: 'still settled');
    expect(api.requests, hasLength(1));
  });

  testWidgets('a 402 whose pause is saved shows no warning about saving', (
    tester,
  ) async {
    await open(tester);
    api.error(402, 'billing_error');
    await send(tester, 'Hello');
    expect(byKey('jarvis-empty-billing'), findsOneWidget);
    expect(find.text(billingPauseNotSavedMessage), findsNothing);
  });

  testWidgets('at the limit the guard refuses before anything is sent', (
    tester,
  ) async {
    await read(
      tester,
      () => db
          .into(db.aiUsage)
          .insert(
            AiUsageCompanion.insert(
              model: 'sample-model',
              feature: 'chat',
              costMicros: const Value(50 * 1000000),
              createdAt: Value(DateTime(2027, 1, 3)),
            ),
          ),
    );
    await open(tester);
    await send(tester, 'Hello');
    expect(byKey('jarvis-notice'), findsOneWidget);
    expect(
      find.textContaining('has reached the \$50.00 limit'),
      findsOneWidget,
    );
    expect(api.requests, isEmpty);
    expect(composerText(tester), 'Hello', reason: 'the message is kept');
    expect(await messages(tester), isEmpty);
    expect(await usage(tester), hasLength(1));
  });

  testWidgets('one request at a time: Enter does nothing while an answer '
      'arrives', (tester) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'First');
    sse
      ..start()
      ..text('Working');
    await settleApp(tester);
    await send(tester, 'Second');
    expect(api.requests, hasLength(1));
    expect(composerText(tester), 'Second', reason: 'kept for later');
    // The controller ignores a second send as well.
    final outcome = await read(
      tester,
      () =>
          container(tester).read(chatControllerProvider.notifier).send('Third'),
    );
    expect(outcome, SendOutcome.ignored);
    expect(api.requests, hasLength(1));
    sse.finish();
    await settleApp(tester);
    expect(
      tester.widget<ButtonStyleButton>(byKey('jarvis-send')).enabled,
      isTrue,
    );
  });

  testWidgets('consent is asked once; Not now sends nothing', (tester) async {
    await open(tester, settings: on.copyWith(aiConsentAt: null));
    await send(tester, 'Hello');
    expect(byKey('jarvis-consent'), findsOneWidget);
    expect(
      find.text('Messages you send here go to Anthropic using your own key.'),
      findsOneWidget,
    );
    await tester.tap(byKey('jarvis-consent-cancel'));
    await settleApp(tester);
    expect(api.requests, isEmpty);
    expect(composerText(tester), 'Hello');
    expect(settingsOf(tester).aiConsentAt, isNull);

    final sse = api.stream();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(byKey('jarvis-consent'), findsOneWidget);
    // Send is the default choice.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(settingsOf(tester).aiConsentAt, now);
    expect(api.requests, hasLength(1));
    sse
      ..start()
      ..finish();
    await settleApp(tester);

    api.stream();
    await send(tester, 'Again');
    expect(byKey('jarvis-consent'), findsNothing);
    expect(api.requests, hasLength(2));
  });

  testWidgets('a consent answer that could not be saved leaves consent not '
      'given, sends nothing and keeps the message', (tester) async {
    final settingsRepo = FailingSettingsRepository(db);
    await open(
      tester,
      settings: on.copyWith(aiConsentAt: null),
      extra: [settingsRepositoryProvider.overrideWithValue(settingsRepo)],
    );
    settingsRepo.failing = true;
    api.stream();
    await send(tester, 'Hello');
    expect(byKey('jarvis-consent'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    expect(settingsOf(tester).aiConsentAt, isNull, reason: 'not given');
    expect(find.textContaining("Couldn't save your answer"), findsOneWidget);
    expect(find.textContaining('nothing was sent'), findsOneWidget);
    expect(find.textContaining('Send it again to try again'), findsOneWidget);
    expect(composerText(tester), 'Hello', reason: 'the message is kept');
    expect(api.requests, isEmpty);
    // The chat itself refuses as well: consent isn't in force.
    final outcome = await read(
      tester,
      () => container(tester).read(chatControllerProvider.notifier).send('x'),
    );
    expect(outcome, SendOutcome.refused);
    await settleApp(tester);
    expect(api.requests, isEmpty);
    expect(await messages(tester), isEmpty);
  });

  testWidgets('the consent link opens Settings › AI', (tester) async {
    await open(tester, settings: on.copyWith(aiConsentAt: null));
    await send(tester, 'Hello');
    await tester.tap(byKey('jarvis-consent-settings'));
    await settleApp(tester);
    expect(find.byKey(const Key('ai-enabled')), findsOneWidget);
    expect(api.requests, isEmpty);
  });

  testWidgets('nothing is sent while AI is off or not accepted', (
    tester,
  ) async {
    await open(tester, settings: on.copyWith(aiEnabled: false));
    expect(byKey('jarvis-empty-off'), findsOneWidget);
    expect(byKey('jarvis-composer'), findsNothing);
    final c = container(tester);
    expect(
      await read(
        tester,
        () => c.read(chatControllerProvider.notifier).send('x'),
      ),
      SendOutcome.refused,
    );
    await read(
      tester,
      () => c
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(aiEnabled: true, aiConsentAt: null)),
    );
    expect(
      await read(
        tester,
        () => c.read(chatControllerProvider.notifier).send('x'),
      ),
      SendOutcome.refused,
    );
    await settleApp(tester);
    expect(api.requests, isEmpty);
    expect(await messages(tester), isEmpty);
    expect(await usage(tester), isEmpty);
  });

  testWidgets('without a key: an empty state with the way to Settings › AI', (
    tester,
  ) async {
    store.value = null;
    await open(tester);
    expect(byKey('jarvis-empty-key'), findsOneWidget);
    expect(find.textContaining(sampleKey), findsNothing);
    await tester.tap(byKey('jarvis-open-settings'));
    await settleApp(tester);
    expect(find.byKey(const Key('ai-enabled')), findsOneWidget);
  });

  testWidgets('AI off: an empty state, its button focused', (tester) async {
    await open(tester, settings: const AppSettings());
    expect(byKey('jarvis-empty-off'), findsOneWidget);
    final button = tester.widget<ButtonStyleButton>(
      byKey('jarvis-open-settings'),
    );
    expect(button.focusNode?.hasFocus ?? button.autofocus, isTrue);
  });

  testWidgets('Ctrl+J opens JARVIS from any page, and the lists say so', (
    tester,
  ) async {
    await open(tester, location: '/tasks');
    expect(find.byType(JarvisScreen), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleApp(tester);
    expect(find.byType(JarvisScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Sidebar),
        matching: find.byTooltip('JARVIS  ·  Ctrl+J'),
      ),
      findsOneWidget,
    );

    GoRouter.of(
      tester.element(find.byType(AppShell)),
    ).go('/settings?tab=shortcuts');
    await settleApp(tester);
    expect(find.text('Go to JARVIS'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ShortcutsSection),
        matching: find.byWidgetPredicate(
          (w) => w is KeyCaps && w.keys == 'Ctrl + J',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the conversation survives a restart; New starts an empty one', (
    tester,
  ) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'Remember this sample');
    sse
      ..start()
      ..text('Noted.')
      ..finish();
    await settleApp(tester);

    // The app again, on the same database.
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.text('Remember this sample'), findsOneWidget);
    expect(find.textContaining('Noted.'), findsOneWidget);

    await tester.tap(byKey('jarvis-new'));
    await settleApp(tester);
    expect(byKey('jarvis-empty-chat'), findsOneWidget);
    expect(find.text('Remember this sample'), findsNothing);
  });

  testWidgets('Delete asks first, then the conversation is gone for good', (
    tester,
  ) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'Delete this sample');
    sse
      ..start()
      ..text('Sure.')
      ..finish();
    await settleApp(tester);

    await tester.tap(byKey('jarvis-delete'));
    await settleApp(tester);
    await tester.tap(find.text('Cancel'));
    await settleApp(tester);
    expect(await messages(tester), hasLength(2));

    await tester.tap(byKey('jarvis-delete'));
    await settleApp(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settleApp(tester);
    expect(await messages(tester), isEmpty);
    expect(
      await read(tester, () => db.select(db.aiConversations).get()),
      isEmpty,
    );
    expect(find.textContaining('Conversation deleted'), findsOneWidget);
    expect(byKey('jarvis-delete'), findsNothing);
    // Its spend stays counted.
    expect(await usage(tester), hasLength(1));
  });

  testWidgets('an answer cut off by the app closing shows as failed with '
      'Retry', (tester) async {
    final x = await read(
      tester,
      () => AssistantRepository(
        db,
      ).startExchange(text: 'Hello', model: 'sample-model', at: now),
    );
    await read(
      tester,
      () => AssistantRepository(db).updateAnswerText(x.answerId, 'Half'),
    );
    await open(tester);
    expect(byKey('jarvis-failed'), findsOneWidget);
    expect(find.textContaining('did not finish'), findsOneWidget);
    expect(byKey('jarvis-retry'), findsOneWidget);
  });

  testWidgets('the arriving answer stays in view, unless scrolled up', (
    tester,
  ) async {
    final repo = AssistantRepository(db);
    await read(tester, () async {
      String? id;
      for (var i = 0; i < 12; i++) {
        final x = await repo.startExchange(
          conversationId: id,
          text: 'Sample question $i',
          model: 'sample-model',
          at: now,
        );
        id = x.conversationId;
        await repo.finishAnswer(
          x.answerId,
          'Sample answer $i\n\n${'More words. ' * 30}',
          AiMessageStatus.sent,
        );
      }
    });
    await open(tester, size: const Size(1100, 700));
    final list = find.byKey(const Key('jarvis-messages'));
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        )
        .position;

    final sse = api.stream();
    await send(tester, 'One more');
    sse.start();
    for (var i = 0; i < 5; i++) {
      sse.text('Line $i of a growing answer.\n\n');
      await settleApp(tester);
    }
    expect(position().pixels, closeTo(position().maxScrollExtent, 1));

    // Scrolled up to read: it stays where they are.
    await tester.drag(list, const Offset(0, 400));
    await settleApp(tester);
    final reading = position().pixels;
    for (var i = 0; i < 3; i++) {
      sse.text('More text $i.\n\n');
      await settleApp(tester);
    }
    expect(position().pixels, reading);
    sse.finish();
    await settleApp(tester);
  });

  testWidgets('the writing dots move, unless Reduce motion is on', (
    tester,
  ) async {
    await open(tester, settings: on.copyWith(reduceMotion: false));
    final sse = api.stream();
    await tester.enterText(byKey('jarvis-composer'), 'Hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    final dots = find.descendant(
      of: byKey('jarvis-streaming'),
      matching: find.byType(Animate),
    );
    expect(dots, findsNWidgets(3));
    sse
      ..start()
      ..finish();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(byKey('jarvis-streaming'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('still dots with Reduce motion on', (tester) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'Hello');
    expect(
      find.descendant(
        of: byKey('jarvis-streaming'),
        matching: find.byType(Animate),
      ),
      findsNothing,
    );
    sse
      ..start()
      ..finish();
    await settleApp(tester);
  });

  testWidgets('a send while a 402 is being settled makes no request; the '
      'lock comes first', (tester) async {
    final gated = GatedUsageRepository(db)..gate = Completer<void>();
    await open(
      tester,
      extra: [aiUsageRepositoryProvider.overrideWithValue(gated)],
    );
    api.error(402, 'billing_error');
    await send(tester, 'Hello');
    final c = container(tester);
    expect(c.read(chatControllerProvider).busy, isTrue, reason: 'settling');
    expect(settingsOf(tester).aiEnabled, isFalse, reason: 'locked first');
    final outcome = await read(
      tester,
      () => c.read(chatControllerProvider.notifier).send('Again'),
    );
    expect(outcome, SendOutcome.ignored);
    expect(api.requests, hasLength(1));

    gated.gate!.complete();
    await settleApp(tester);
    expect(c.read(chatControllerProvider).busy, isFalse);
    expect(api.requests, hasLength(1));
    final u = (await usage(tester)).single;
    expect(u.status, AiUsageStatus.error);
    expect(u.costMicros, 0, reason: 'Anthropic refused it before answering');
    final failure = c.read(chatControllerProvider).failures.values.single;
    expect(failure, billingLockedMessage);
  });

  testWidgets('settings are read again just before sending: AI turned off '
      'meanwhile sends nothing', (tester) async {
    await open(tester);
    store.readGate = Completer<void>();
    await tester.enterText(byKey('jarvis-composer'), 'Hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    final c = container(tester);
    expect(c.read(chatControllerProvider).phase, ChatPhase.starting);
    await read(
      tester,
      () => c
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(aiEnabled: false)),
    );
    store.readGate!.complete();
    await settleApp(tester);
    expect(api.requests, isEmpty);
    expect(c.read(chatControllerProvider).busy, isFalse);
    expect(
      (await usage(tester)).map((u) => u.costMicros),
      everyElement(0),
      reason: 'nothing went out',
    );
  });

  testWidgets('a message kept but not sent because the settings changed '
      'leaves the composer empty, so Send cannot store it twice', (
    tester,
  ) async {
    await open(tester);
    store.readGate = Completer<void>();
    await tester.enterText(byKey('jarvis-composer'), 'Hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    final c = container(tester);
    await read(
      tester,
      () => c
          .read(settingsProvider.notifier)
          .update(
            (s) => s.copyWith(aiMaxOutputTokens: s.aiMaxOutputTokens + 1),
          ),
    );
    store.readGate!.complete();
    await settleApp(tester);
    expect(api.requests, isEmpty);
    expect(byKey('jarvis-notice'), findsOneWidget);
    expect(composerText(tester), isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    final kept = await messages(tester);
    expect(kept.where((m) => m.role == 'user'), hasLength(1));
    expect(kept.last.status, AiMessageStatus.failed, reason: 'it has Retry');
    expect(api.requests, isEmpty);
  });

  testWidgets('text typed while a message is starting is kept', (tester) async {
    await open(tester);
    store.readGate = Completer<void>();
    await tester.enterText(byKey('jarvis-composer'), 'Hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleApp(tester);
    await tester.enterText(byKey('jarvis-composer'), 'The next question');
    final sse = api.stream();
    store.readGate!.complete();
    await settleApp(tester);
    expect(byKey('jarvis-streaming'), findsOneWidget);
    expect(composerText(tester), 'The next question');
    sse
      ..start()
      ..finish();
    await settleApp(tester);
  });

  testWidgets('the arriving text is redrawn at most about ten times a '
      'second, and the final text is always shown', (tester) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'Count to thirty');
    final shown = <String>[];
    final sub = container(tester).listen(
      chatControllerProvider.select((s) => s.liveText),
      (_, text) => shown.add(text),
    );
    addTearDown(sub.close);
    sse.start();
    for (var i = 0; i < 30; i++) {
      sse.text('$i ');
    }
    await settleApp(tester);
    final all = [for (var i = 0; i < 30; i++) '$i '].join();
    expect(shown.where((t) => t.isNotEmpty).length, lessThanOrEqualTo(3));
    expect(shown.last, all);
    sse.finish();
    await settleApp(tester);
    expect((await messages(tester)).last.content, all);
    expect(find.textContaining('28 29', findRichText: true), findsWidgets);
  });

  /// Collects what the app announces to screen readers.
  List<String> listenToAnnouncements(WidgetTester tester) {
    final said = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (message) async {
        final m = message as Map<dynamic, dynamic>;
        if (m['type'] == 'announce') {
          said.add((m['data'] as Map<dynamic, dynamic>)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
    );
    return said;
  }

  testWidgets('a screen reader hears once that an answer finished, was '
      'stopped or failed', (tester) async {
    await open(tester);
    final said = listenToAnnouncements(tester);
    var sse = api.stream();
    await send(tester, 'One');
    sse
      ..start()
      ..text('Some ')
      ..text('words.');
    await settleApp(tester);
    expect(said, isEmpty, reason: 'nothing per piece');
    sse.finish();
    await settleApp(tester);
    expect(said, [answerFinishedAnnouncement]);

    sse = api.stream();
    await send(tester, 'Two');
    sse
      ..start()
      ..text('Part');
    await settleApp(tester);
    await tester.tap(byKey('jarvis-stop'));
    await settleApp(tester);
    expect(said, [answerFinishedAnnouncement, answerStoppedAnnouncement]);

    api.offline();
    await send(tester, 'Three');
    expect(said, hasLength(3));
    expect(said.last, contains('Could not reach Anthropic'));
  });

  testWidgets('links in an answer read as text, with the address shown', (
    tester,
  ) async {
    await open(tester);
    final sse = api.stream();
    await send(tester, 'A link please');
    sse
      ..start()
      ..text('See [the sample site](https://example.com/sample) for more.')
      ..finish();
    await settleApp(tester);
    final rich = tester
        .widgetList<RichText>(find.byType(RichText))
        .where((r) => r.text.toPlainText().contains('the sample site'))
        .single;
    expect(
      rich.text.toPlainText(),
      contains('the sample site (https://example.com/sample)'),
    );
    var underlined = false;
    rich.text.visitChildren((span) {
      if (span is TextSpan &&
          span.style?.decoration == TextDecoration.underline) {
        underlined = true;
      }
      return true;
    });
    expect(underlined, isFalse);
  });

  testWidgets('a message whose worst case can never fit under the limit '
      'says so before sending', (tester) async {
    await open(
      tester,
      settings: on.copyWith(
        aiModelId: 'claude-fable-5-2',
        aiMaxOutputTokens: 64000,
        aiWarnAtCents: 50,
        aiStopAtCents: 100,
      ),
    );
    await send(tester, 'Hello');
    expect(api.requests, isEmpty);
    expect(byKey('jarvis-notice'), findsOneWidget);
    expect(find.textContaining("can't be sent under"), findsOneWidget);
    expect(composerText(tester), 'Hello', reason: 'the message is kept');
    expect(await messages(tester), isEmpty);
    expect(await usage(tester), isEmpty);
  });

  for (final (size, scale) in [
    (const Size(1100, 700), 1.0),
    (const Size(1100, 700), 2.0),
    (const Size(1600, 1000), 2.0),
  ]) {
    testWidgets('no overflow at ${size.width.round()}x${size.height.round()} '
        'and text x$scale, with long messages, a notice and a failure', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final repo = AssistantRepository(db);
      await read(tester, () async {
        String? id;
        for (var i = 0; i < 6; i++) {
          final x = await repo.startExchange(
            conversationId: id,
            text: 'A long sample question number $i ${'that goes on ' * 25}',
            model: 'sample-model',
            at: now,
          );
          id = x.conversationId;
          await repo.finishAnswer(
            x.answerId,
            'An answer with code:\n\n```dart\nfinal sample = '
            "'${'x' * 200}';\n```\n\n${'Words without end. ' * 40}",
            i == 5 ? AiMessageStatus.failed : AiMessageStatus.cutShort,
          );
        }
        // At the limit, so sending shows the notice.
        await db
            .into(db.aiUsage)
            .insert(
              AiUsageCompanion.insert(
                model: 'sample-model',
                feature: 'chat',
                costMicros: const Value(50 * 1000000),
                createdAt: Value(DateTime(2027, 1, 3)),
              ),
            );
      });
      await open(
        tester,
        size: size,
        settings: on.copyWith(userName: 'Alexandra Montgomery-Doe'),
      );
      expect(tester.takeException(), isNull);
      await send(tester, 'Another ${'very long ' * 40}message');
      expect(byKey('jarvis-notice'), findsOneWidget);
      expect(byKey('jarvis-failed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
