// Renders Settings › AI from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/ai_screens_test.dart
//       (add --dart-define=REVIEW_OUT=<folder> to write somewhere else)
// Output: build/review_frames/ai_*.png
//
// Made-up data only: an in-memory key store holding a sample key that looks
// nothing like a real one, a stand-in for Anthropic's API (nothing is
// sent anywhere), and made-up spend on a fixed day in January 2027.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:personal_os/app/app.dart';
import 'package:personal_os/app/providers.dart';
import 'package:personal_os/app/shell/app_shell.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/ai_usage_repository.dart';
import 'package:personal_os/domain/models/ai_model_defaults.dart';
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/key_store_errors.dart';
import 'package:personal_os/features/assistant/application/ai_settings.dart';
import 'package:personal_os/services/ai/secret_store.dart';
import 'package:personal_os/services/ai/spend_ledger.dart';
import 'package:personal_os/services/bootstrap_config.dart';

const outDir = String.fromEnvironment(
  'REVIEW_OUT',
  defaultValue: 'build/review_frames',
);

/// Made up: it looks nothing like a real key.
const sampleKey = 'sample-key-not-real';

class _MemoryStore extends SecretStore {
  _MemoryStore(this.value, {this.unreadable = false});
  String? value;

  /// The first read fails the way Windows does with a key it can't
  /// decrypt, and the key is gone afterwards.
  bool unreadable;

  @override
  Future<String?> read() async {
    if (unreadable) {
      unreadable = false;
      value = null;
      throw const SecretStoreException(KeyStoreFailure.undecryptable);
    }
    return value;
  }

  @override
  Future<void> writeEntry(String key) async => value = key;

  @override
  Future<void> delete() async => value = null;
}

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

Future<void> main() async {
  var root = Directory(p.dirname(p.dirname(Platform.resolvedExecutable)));
  while (!Directory(
        p.join(root.path, 'bin', 'cache', 'artifacts'),
      ).existsSync() &&
      root.parent.path != root.path) {
    root = root.parent;
  }

  setUpAll(() async {
    await _loadFont('Inter', [
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold'])
        'assets/fonts/Inter-$w.ttf',
    ]);
    await _loadFont('MaterialIcons', [
      p.join(
        root.path,
        'bin',
        'cache',
        'artifacts',
        'material_fonts',
        'materialicons-regular.otf',
      ),
    ]);
    Directory(outDir).createSync(recursive: true);
  });

  /// Renders the AI tab with [key] saved (or none) and AI [on], answers
  /// the connection test with [status], and hands [body] a way to shoot.
  void frames(
    String name,
    Size size,
    AppThemeMode theme, {
    required String? key,
    required bool on,
    int status = 200,
    bool unreadable = false,
    AppSettings Function(AppSettings s)? tweak,

    /// Made-up requests this month: (when, cost in micro-dollars, status).
    List<(DateTime, int, String)> usage = const [],

    /// This month's spend counted before a backup was restored, in
    /// micro-dollars (0: none).
    int restoredMicros = 0,
    required Future<void> Function(
      WidgetTester tester,
      Future<void> Function(String) shot,
    )
    body,
  }) {
    testWidgets('ai $name', (tester) async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final bootstrap = await tester.runAsync(() => BootstrapConfig.load(tmp));
      await tester.runAsync(() async {
        for (final (at, micros, status) in usage) {
          await db
              .into(db.aiUsage)
              .insert(
                AiUsageCompanion.insert(
                  model: AiModelDefaults.defaultModel.id,
                  feature: 'chat',
                  costMicros: Value(micros),
                  status: Value(status),
                  createdAt: Value(at),
                ),
              );
        }
      });
      final base = AppSettings(
        userName: 'Alex Doe',
        themeMode: theme,
        aiEnabled: on,
      );
      final api = MockClient(
        (request) async => http.Response(
          status == 200
              ? jsonEncode({'data': <Object>[], 'has_more': false})
              : jsonEncode({
                  'type': 'error',
                  'error': {
                    'type': 'authentication_error',
                    'message': 'Sample.',
                  },
                }),
          status,
        ),
      );
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              initialSettingsProvider.overrideWithValue(
                tweak?.call(base) ?? base,
              ),
              // A fixed made-up day, so the month shown never changes.
              nowProvider.overrideWithValue(DateTime(2027, 1, 20, 10, 30)),
              bootstrapConfigProvider.overrideWithValue(bootstrap!),
              appDataDirProvider.overrideWithValue(() async => tmp),
              secretStoreProvider.overrideWithValue(
                _MemoryStore(key, unreadable: unreadable),
              ),
              keyStorePlatformProvider.overrideWithValue(
                KeyStorePlatform.windows,
              ),
              aiHttpClientProvider.overrideWithValue(api),
              if (restoredMicros > 0)
                spendLedgerProvider.overrideWithValue(
                  SpendLedger.memory()..raise('2027-01', restoredMicros),
                ),
            ],
            child: const PersonalOsApp(),
          ),
        ),
      );

      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      Future<void> shot(String suffix) async {
        await settle();
        await tester.runAsync(() async {
          final ro =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await ro.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(outDir, 'ai_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/settings?tab=ai');
      await settle();
      await body(tester, shot);
    });
  }

  Future<void> test(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('ai-test')));
    await tester.pump();
  }

  for (final (theme, mode) in [
    ('dark', AppThemeMode.dark),
    ('light', AppThemeMode.light),
  ]) {
    for (final (label, size) in const [
      ('1600', Size(1600, 1000)),
      ('min_1100', Size(1100, 700)),
    ]) {
      final name = '${theme}_$label';
      frames(
        name,
        size,
        mode,
        key: null,
        on: false,
        body: (t, shot) async {
          await shot('1_no_key');
          // A key being pasted that doesn't start the usual way.
          await t.enterText(find.byKey(const Key('ai-key-field')), sampleKey);
          await shot('2_typing');
        },
      );
      frames(
        '${name}_saved',
        size,
        mode,
        key: sampleKey,
        on: true,
        body: (t, shot) async {
          await shot('3_key_saved');
          // The saved key is locked: its tooltip says how to change it.
          final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: Offset.zero);
          await t.pump();
          await mouse.moveTo(
            t.getCenter(find.byKey(const Key('ai-key-masked'))),
          );
          await t.pump();
          await t.pump(const Duration(seconds: 1));
          await shot('3b_key_locked_tooltip');
          await mouse.moveTo(Offset.zero);
          await mouse.removePointer();
          await t.pump(const Duration(seconds: 2));
          await test(t);
          await shot('4_test_passed');
        },
      );
      frames(
        '${name}_failed',
        size,
        mode,
        key: sampleKey,
        on: true,
        status: 401,
        body: (t, shot) async {
          await test(t);
          await shot('5_test_failed');
          if (label == 'min_1100') {
            t.platformDispatcher.textScaleFactorTestValue = 2;
            await shot('6_large_text');
          }
        },
      );
      frames(
        '${name}_unreadable',
        size,
        mode,
        key: sampleKey,
        on: true,
        unreadable: true,
        body: (t, shot) async {
          await shot('7_key_unreadable');
          await t.tap(find.byKey(const Key('ai-key-retry')));
          await shot('8_key_cleared');
        },
      );
      final economy = AiModelDefaults.models.first;
      frames(
        '${name}_limits',
        size,
        mode,
        key: sampleKey,
        on: true,
        tweak: (s) => s.copyWith(
          aiPriceOverrides: {
            economy.id: economy.prices.copyWith(input: 110000),
          },
        ),
        usage: [
          (DateTime(2027, 1, 4, 9), 8120000, AiUsageStatus.ok),
          (DateTime(2027, 1, 18, 17), 4100000, AiUsageStatus.ok),
          (DateTime(2027, 1, 20, 8), 420000, AiUsageStatus.pending),
        ],
        body: (t, shot) async {
          await t.ensureVisible(find.byKey(const Key('ai-model-group')));
          await shot('9_model_and_limits');
          await t.ensureVisible(find.byKey(const Key('ai-prices-toggle')));
          await t.tap(find.byKey(const Key('ai-prices-toggle')));
          await t.pump(const Duration(milliseconds: 300));
          await t.ensureVisible(
            find.byKey(Key('ai-prices-${AiModelDefaults.models.first.id}')),
          );
          await shot('10_prices');
          // A slip: $1 typed for Sonnet's $10 output price.
          final output = find.byKey(
            Key('ai-price-${AiModelDefaults.defaultModel.id}-output'),
          );
          await t.ensureVisible(output);
          await t.tap(output);
          await t.enterText(output, '1');
          await shot('10b_price_refused');
          await t.testTextInput.receiveAction(TextInputAction.done);
          await t.ensureVisible(find.byKey(const Key('ai-limit-group')));
          await t.tap(find.byKey(const Key('ai-stop-at')));
          await t.enterText(find.byKey(const Key('ai-stop-at')), '75');
          await shot('11_stop_refused');
          if (label == 'min_1100') {
            t.platformDispatcher.textScaleFactorTestValue = 2;
            await t.ensureVisible(find.byKey(const Key('ai-model-group')));
            await shot('12_large_text');
            await t.ensureVisible(
              find.byKey(Key('ai-prices-reset-${economy.id}')),
            );
            await shot('13_large_text_prices');
          }
        },
      );
      frames(
        '${name}_near_limit',
        size,
        mode,
        key: sampleKey,
        on: false,
        usage: [(DateTime(2027, 1, 12, 10), 46870000, AiUsageStatus.ok)],
        body: (t, shot) async {
          await t.ensureVisible(find.byKey(const Key('ai-model-group')));
          await shot('14_near_limit_ai_off');
        },
      );
      frames(
        '${name}_after_today',
        size,
        mode,
        key: sampleKey,
        on: true,
        usage: [
          (DateTime(2027, 1, 6, 11), 3410000, AiUsageStatus.ok),
          // Written while the PC clock said February.
          (DateTime(2027, 2, 14, 9), 1260000, AiUsageStatus.ok),
        ],
        body: (t, shot) async {
          await t.ensureVisible(find.byKey(const Key('ai-limit-group')));
          await shot('15_recorded_after_today');
          if (label == 'min_1100') {
            t.platformDispatcher.textScaleFactorTestValue = 2;
            await t.pump();
            await t.ensureVisible(find.byKey(const Key('ai-future-move')));
            await t.ensureVisible(find.byKey(const Key('ai-month-spend')));
            await shot('16_large_text');
            t.platformDispatcher.clearTextScaleFactorTestValue();
            await t.pump();
          }
          await t.ensureVisible(find.byKey(const Key('ai-future-move')));
          await t.tap(find.byKey(const Key('ai-future-move')));
          await shot('17_move_to_today_confirm');
          await t.tap(find.widgetWithText(FilledButton, 'Move to today'));
          await shot('18_moved');
        },
      );
      frames(
        '${name}_restored',
        size,
        mode,
        key: sampleKey,
        on: true,
        // An older backup was restored: the database holds $3.41 of the
        // $21.75 counted this month.
        usage: [(DateTime(2027, 1, 6, 11), 3410000, AiUsageStatus.ok)],
        restoredMicros: 21750000,
        body: (t, shot) async {
          await t.ensureVisible(find.byKey(const Key('ai-limit-group')));
          await shot('19_spend_before_restore');
          final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: Offset.zero);
          await t.pump();
          await mouse.moveTo(
            t.getCenter(find.byKey(const Key('ai-restored-spend'))),
          );
          await t.pump();
          await t.pump(const Duration(seconds: 1));
          await shot('20_restore_tooltip');
          await mouse.moveTo(Offset.zero);
          await mouse.removePointer();
          await t.pump(const Duration(seconds: 2));
          if (label == 'min_1100') {
            t.platformDispatcher.textScaleFactorTestValue = 2;
            await t.pump();
            await t.ensureVisible(find.byKey(const Key('ai-restored-spend')));
            await shot('21_large_text');
          }
        },
      );
    }
  }
}
