import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/key_store_errors.dart';
import 'package:personal_os/features/assistant/application/ai_settings.dart';
import 'package:personal_os/services/ai/secret_store.dart';
import 'package:personal_os/services/bootstrap_config.dart';

import 'fake_ai_http.dart';

/// Pumps the whole app on [db] (in-memory) with [settings] at [size].
///
/// The API key lives in [secretStore] (an empty in-memory one unless
/// given) and requests to Anthropic go to [aiHttp] (unless given, a fake
/// that fails the test on any request), so no test reaches the system's
/// key store or the network. Key-store messages are worded for
/// [keyStorePlatform] (Linux unless given), never the machine running the
/// test.
///
/// The app is unmounted in a tear-down and drift's stream clean-up timers are
/// flushed, so no timer is left pending and the database can close.
Future<void> pumpPersonalOs(
  WidgetTester tester, {
  required AppDatabase db,
  required Directory dataDir,
  AppSettings settings = const AppSettings(),
  Size size = const Size(1440, 900),
  List<Override> overrides = const [],
  SecretStore? secretStore,
  http.Client? aiHttp,
  KeyStorePlatform keyStorePlatform = KeyStorePlatform.linux,

  /// Page to open instead of the app's start page (e.g. '/tasks').
  String? location,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });
  final bootstrap = await tester.runAsync(() => BootstrapConfig.load(dataDir));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        initialSettingsProvider.overrideWithValue(settings),
        bootstrapConfigProvider.overrideWithValue(bootstrap!),
        appDataDirProvider.overrideWithValue(() async => dataDir),
        secretStoreProvider.overrideWithValue(secretStore ?? FakeSecretStore()),
        aiHttpClientProvider.overrideWithValue(aiHttp ?? FakeAiHttp().client),
        keyStorePlatformProvider.overrideWithValue(keyStorePlatform),
        ...overrides,
      ],
      child: const PersonalOsApp(),
    ),
  );
  await settleApp(tester);
  if (location != null) {
    GoRouter.of(tester.element(find.byType(AppShell))).go(location);
    await settleApp(tester);
  }
}

/// Drift delivers query results on real timers, which the test's fake clock
/// never advances: give it real time, then render, a few rounds. The final
/// pumpAndSettle has a timeout, so a stuck spinner fails instead of hanging.
Future<void> settleApp(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 10),
  );
}

/// Ctrl+, (works whether the sidebar is collapsed or not).
Future<void> openSettings(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.comma);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await settleApp(tester);
}
