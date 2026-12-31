// Renders Settings › AI from the REAL widget tree to PNGs for visual review
// (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/ai_screens_test.dart
//       (add --dart-define=REVIEW_OUT=<folder> to write somewhere else)
// Output: build/review_frames/ai_*.png
//
// Made-up data only: an in-memory key store holding a sample key that looks
// nothing like a real one, and a stand-in for Anthropic's API (nothing is
// sent anywhere).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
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
import 'package:personal_os/domain/models/app_settings.dart';
import 'package:personal_os/domain/services/key_store_errors.dart';
import 'package:personal_os/features/assistant/application/ai_settings.dart';
import 'package:personal_os/services/ai/secret_store.dart';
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
                AppSettings(
                  userName: 'Alex Doe',
                  themeMode: theme,
                  aiEnabled: on,
                ),
              ),
              bootstrapConfigProvider.overrideWithValue(bootstrap!),
              appDataDirProvider.overrideWithValue(() async => tmp),
              secretStoreProvider.overrideWithValue(
                _MemoryStore(key, unreadable: unreadable),
              ),
              keyStorePlatformProvider.overrideWithValue(
                KeyStorePlatform.windows,
              ),
              aiHttpClientProvider.overrideWithValue(api),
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
    }
  }
}
