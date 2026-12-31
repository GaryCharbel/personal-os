// Renders the JARVIS page from the REAL widget tree to PNGs for visual
// review (and PR screenshots). Not part of the test suite.
// Run:  flutter test tool/review/assistant_screens_test.dart
//       (add --dart-define=REVIEW_OUT=<folder> to write somewhere else)
// Output: build/review_frames/jarvis_*.png
//
// Made-up data only: an in-memory key store holding a sample key that looks
// nothing like a real one, and a stand-in for Anthropic's API that answers
// with sample text (nothing is sent anywhere).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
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
import 'package:personal_os/data/repositories/assistant_repository.dart';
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

final now = DateTime(2027, 1, 9, 10, 30);

const question = 'Plan a calm sample week for the Website relaunch';
const answer =
    "Here's a light plan for the week:\n\n"
    '- **Monday:** review the sample brief with Alex Doe\n'
    '- **Tuesday:** draft the homepage copy\n'
    '- **Wednesday:** build the contact form (see the '
    '[sample guide](https://example.com/forms))\n\n'
    'A small helper for the form:\n\n'
    '```dart\n'
    "bool looksLikeEmail(String s) => s.contains('@') && s.contains('.');\n"
    '```\n\n'
    'Shall I break Wednesday down further?';

class _MemoryStore extends SecretStore {
  _MemoryStore(this.value);
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> writeEntry(String key) async => value = key;

  @override
  Future<void> delete() async => value = null;
}

/// What the stand-in API does with the next request.
enum _Api { stream, offline }

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

String _event(String name, Map<String, Object?> data) =>
    'event: $name\ndata: ${jsonEncode({'type': name, ...data})}\n\n';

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
    // The code font the app asks for, where this machine has it (the test
    // renderer has no system fonts, so code would show as boxes).
    const consolas = 'C:/Windows/Fonts/consola.ttf';
    if (File(consolas).existsSync()) {
      await _loadFont('Consolas', [consolas, 'C:/Windows/Fonts/consolab.ttf']);
    }
    Directory(outDir).createSync(recursive: true);
  });

  /// Renders the JARVIS page with [settings], [seed] written to the
  /// database first, the stand-in API answering as [api] says, and hands
  /// [body] a way to shoot and a sink to write the streamed answer to.
  void frames(
    String name,
    Size size,
    AppThemeMode theme, {
    required AppSettings settings,
    Future<void> Function(AppDatabase db)? seed,
    _Api api = _Api.stream,
    double textScale = 1,
    required Future<void> Function(
      WidgetTester tester,
      Future<void> Function(String) shot,
      void Function(String sse) write,
    )
    body,
  }) {
    testWidgets('jarvis $name', (tester) async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = AppDatabase(NativeDatabase.memory());
      final tmp = Directory.systemTemp.createTempSync('pos_review');
      final sse = StreamController<List<int>>();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(Duration.zero);
        // (Not awaited: with no one listening it would never finish.)
        unawaited(sse.close());
        await db.close();
        tmp.deleteSync(recursive: true);
      });
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      if (seed != null) await tester.runAsync(() => seed(db));
      final bootstrap = await tester.runAsync(() => BootstrapConfig.load(tmp));
      final client = MockClient.streaming((request, bodyStream) async {
        await bodyStream.drain<void>();
        if (api == _Api.offline) {
          throw http.ClientException('Connection refused (sample)');
        }
        return http.StreamedResponse(
          sse.stream,
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              initialSettingsProvider.overrideWithValue(
                settings.copyWith(themeMode: theme),
              ),
              bootstrapConfigProvider.overrideWithValue(bootstrap!),
              appDataDirProvider.overrideWithValue(() async => tmp),
              secretStoreProvider.overrideWithValue(_MemoryStore(sampleKey)),
              keyStorePlatformProvider.overrideWithValue(
                KeyStorePlatform.windows,
              ),
              aiHttpClientProvider.overrideWithValue(client),
              nowProvider.overrideWithValue(now),
              todayProvider.overrideWithValue(DateTime(2027, 1, 9)),
            ],
            child: const PersonalOsApp(),
          ),
        ),
      );

      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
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
            p.join(outDir, 'jarvis_${name}_$suffix.png'),
          ).writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      GoRouter.of(tester.element(find.byType(AppShell))).go('/jarvis');
      await settle();
      await body(tester, shot, (text) => sse.add(utf8.encode(text)));
    });
  }

  final on = AppSettings(
    userName: 'Alex Doe',
    aiEnabled: true,
    aiConsentAt: DateTime(2027, 1, 2),
    reduceMotion: true,
  );

  /// One exchange already in the conversation, its answer ending [status].
  Future<void> Function(AppDatabase) exchange(
    String status, {
    String text = answer,
  }) => (db) async {
    final repo = AssistantRepository(db);
    final x = await repo.startExchange(
      text: question,
      model: 'sample-model',
      at: now,
    );
    await repo.finishAnswer(x.answerId, text, status);
  };

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(find.byKey(const Key('jarvis-composer')), text);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
  }

  String start() =>
      _event('message_start', {
        'message': {
          'id': 'msg_sample',
          'type': 'message',
          'role': 'assistant',
          'content': <Object>[],
          'model': 'sample-model',
          'usage': {'input_tokens': 40, 'output_tokens': 1},
        },
      }) +
      _event('content_block_start', {
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      });
  String delta(String text) => _event('content_block_delta', {
    'index': 0,
    'delta': {'type': 'text_delta', 'text': text},
  });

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
        '${name}_empty',
        size,
        mode,
        settings: on,
        body: (t, shot, _) => shot('1_empty'),
      );
      frames(
        '${name}_consent',
        size,
        mode,
        settings: on.copyWith(aiConsentAt: null),
        body: (t, shot, _) async {
          await type(t, question);
          await shot('2_consent');
        },
      );
      frames(
        '${name}_streaming',
        size,
        mode,
        settings: on,
        seed: exchange(AiMessageStatus.sent),
        body: (t, shot, write) async {
          await type(t, 'And what about Thursday?');
          await shot('3a_waiting');
          write(start());
          write(delta('Thursday is for testing: run the sample form '));
          write(delta('on a phone and a laptop, then fix what'));
          await shot('3b_streaming');
        },
      );
      frames(
        '${name}_answer',
        size,
        mode,
        settings: on,
        seed: exchange(AiMessageStatus.sent),
        body: (t, shot, _) => shot('4_answer_with_code'),
      );
      frames(
        '${name}_stopped',
        size,
        mode,
        settings: on,
        seed: exchange(
          AiMessageStatus.stopped,
          text: "Here's a light plan for the week:\n\n- **Monday:** review",
        ),
        body: (t, shot, _) => shot('5_stopped'),
      );
      frames(
        '${name}_failed',
        size,
        mode,
        settings: on,
        api: _Api.offline,
        body: (t, shot, _) async {
          await type(t, question);
          await shot('6_failed_retry');
        },
      );
      frames(
        '${name}_limit',
        size,
        mode,
        settings: on,
        seed: (db) async {
          await exchange(AiMessageStatus.sent)(db);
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
        },
        body: (t, shot, _) async {
          await type(t, 'One more question about the sample form');
          await shot('7_limit_reached');
        },
      );
      frames(
        '${name}_off',
        size,
        mode,
        settings: const AppSettings(userName: 'Alex Doe'),
        body: (t, shot, _) => shot('8_ai_off'),
      );
      if (label == 'min_1100') {
        frames(
          '${name}_large_text',
          size,
          mode,
          settings: on,
          seed: exchange(AiMessageStatus.sent),
          textScale: 2,
          body: (t, shot, _) => shot('9_large_text'),
        );
      }
    }
  }
}
