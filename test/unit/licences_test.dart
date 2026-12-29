import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/features/settings/application/licences.dart';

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
      _entry([interLicencePackage]),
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

  test('registers the bundled Inter licence', () async {
    LicenseRegistry.reset();
    addTearDown(LicenseRegistry.reset);
    registerBundledLicences();
    final entries = await LicenseRegistry.licenses.toList();
    expect(entries.single.packages, [interLicencePackage]);
    final text = entries.single.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('The Inter Project Authors'));
    expect(text, contains('SIL OPEN FONT LICENSE'));
  });

  test('main registers them at startup', () {
    expect(
      File('lib/main.dart').readAsStringSync(),
      contains('  registerBundledLicences();'),
    );
  });
}
