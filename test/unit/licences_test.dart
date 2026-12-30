import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/features/settings/application/licences.dart';
import 'package:personal_os/services/logger.dart';

LicenseEntry _entry(List<String> packages, [String text = 'Some terms.']) =>
    LicenseEntryWithLineBreaks(packages, text);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<String> labels(List<PackageLicences> packages) => [
    for (final p in packages) p.label,
  ];

  test('the app comes first, then the packages by name, ignoring case', () {
    final packages = groupLicences([
      _entry(['zlib']),
      _entry(['SQLCipher', 'angle']),
      _entry([appLicencePackage]),
      _entry(['Inter font']),
      _entry(['angle']),
    ]);
    expect(labels(packages), [
      'Personal OS',
      'angle',
      'Inter font',
      'SQLCipher',
      'zlib',
    ]);
    expect(packages[1].countLabel, '2 licences');
    expect(packages[4].countLabel, '1 licence');
  });

  test('a licence naming no package is kept, under Other', () {
    final packages = groupLicences([
      _entry([]),
      _entry(['', ' ']),
    ]);
    expect(labels(packages), ['Other']);
    expect(packages.single.entries, hasLength(2));
  });

  test('a licence naming a package twice is listed once', () {
    final packages = groupLicences([
      _entry(['skia', 'skia ']),
    ]);
    expect(packages.single.entries, hasLength(1));
  });

  test('finds by part of the name; spaces, _ and - are the same', () {
    final packages = groupLicences([
      _entry([appLicencePackage]),
      _entry(['url_launcher']),
      _entry(['double-conversion']),
      _entry(['OpenSSL']),
    ]);
    List<String> found(String query) => labels(filterLicences(packages, query));
    expect(found('  '), hasLength(4));
    expect(found('URL launcher'), ['url_launcher']);
    expect(found('url_la'), ['url_launcher']);
    expect(found('double conv'), ['double-conversion']);
    expect(found('openssl'), ['OpenSSL']);
    expect(found('personal_os'), ['Personal OS']);
    expect(found('zebra'), isEmpty);
  });

  test('the text keeps the layout it was written in', () {
    expect(
      licenceText(
        _entry([
          'a',
        ], '\r\nTerms:\r\n   * keep this\r\n     notice\r\n   * and this\f'),
      ),
      'Terms:\n   * keep this\n     notice\n   * and this',
    );
  });

  test('the list Flutter bundles has the app’s own MIT licence', () async {
    // So it isn't registered a second time. The build writes the same file.
    final data = await rootBundle.load('NOTICES.Z');
    final notices = utf8.decode(gzip.decode(data.buffer.asUint8List()));
    final own = File('LICENSE').readAsStringSync().replaceAll('\r\n', '\n');
    final blocks = notices
        .replaceAll('\r\n', '\n')
        .split('\n${'-' * 80}\n')
        .where((b) => b.split('\n\n').first.split('\n').contains('personal_os'))
        .toList();
    expect(blocks, hasLength(1));
    expect(own, startsWith('MIT License'));
    expect(blocks.single, contains(own.trim()));
  });

  test('every font in the build has its licence registered', () async {
    LicenseRegistry.reset();
    addTearDown(LicenseRegistry.reset);
    registerBundledLicences();
    final texts = {
      for (final e in await LicenseRegistry.licenses.toList())
        e.packages.single: licenceText(e),
    };
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    final families = [
      for (final font in manifest) (font as Map)['family'] as String,
    ];
    expect(families, containsAll(['Inter', 'MaterialIcons']));
    for (final family in families) {
      expect(
        texts[bundledFontLicences[family]?.name],
        isNotEmpty,
        reason: '$family needs an entry in bundledFontLicences',
      );
    }
    expect(texts['Inter font'], contains('The Inter Project Authors'));
    expect(texts['Inter font'], contains('SIL OPEN FONT LICENSE'));
    final icons = texts['Material Icons font']!;
    expect(icons, contains('Google LLC'));
    expect(icons, contains('only the icons'));
    expect(icons, contains('Version 2.0, January 2004'));
    expect(icons, contains('END OF TERMS AND CONDITIONS'));
  });

  test('a read failure is logged', () async {
    LicenseRegistry.reset();
    final dir = Directory.systemTemp.createTempSync('pos_licences_log');
    addTearDown(() {
      LicenseRegistry.reset();
      log.close();
      dir.deleteSync(recursive: true);
    });
    await log.init(dir);
    LicenseRegistry.addLicense(() => Stream.error(StateError('unreadable')));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(licencesProvider, (_, _) {});
    await expectLater(
      container.read(licencesProvider.future),
      throwsA(isStateError),
    );
    await log.flush();
    expect(
      File(log.path!).readAsStringSync(),
      contains('reading the licences failed'),
    );
  });

  test('main registers them at startup', () {
    expect(
      File('lib/main.dart').readAsStringSync(),
      contains('  registerBundledLicences();'),
    );
  });
}
