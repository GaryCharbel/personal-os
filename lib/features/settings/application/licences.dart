import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/logger.dart';

/// The app's own name in the licence registry (its pubspec name). Flutter
/// collects the LICENSE at the top of the repository under it.
const appLicencePackage = 'personal_os';

/// The bundled fonts, by family name: the name to list each under and the
/// file with its licence. Every family in the build's font list needs one
/// (a test checks).
const bundledFontLicences = {
  'Inter': (name: 'Inter font', asset: 'assets/fonts/Inter-LICENSE.txt'),
  'MaterialIcons': (
    name: 'Material Icons font',
    asset: 'assets/fonts/MaterialIcons-LICENSE.txt',
  ),
};

/// How long the registry may stay silent before loading counts as failed.
/// If Flutter can't read its bundled list, its stream never ends and never
/// says why.
const licencesTimeout = Duration(seconds: 30);

/// Adds the licences Flutter doesn't collect by itself: it takes the app's
/// and every package's, but not a bundled font's. Call once, at startup;
/// nothing is read until the licences are opened.
void registerBundledLicences() {
  LicenseRegistry.addLicense(() async* {
    for (final font in bundledFontLicences.values) {
      final text = await rootBundle.loadString(font.asset, cache: false);
      yield LicenseEntryWithLineBreaks([font.name], text);
    }
  });
}

/// One package (or font) and the licences it comes under.
class PackageLicences {
  const PackageLicences(this.name, this.entries);

  /// The name in the registry.
  final String name;
  final List<LicenseEntry> entries;

  /// The name to show: the app's own is written as people know it.
  String get label => name == appLicencePackage ? 'Personal OS' : name;

  /// '1 licence', '12 licences'.
  String get countLabel =>
      entries.length == 1 ? '1 licence' : '${entries.length} licences';
}

/// Groups [entries] by package: the app first, then the others by name,
/// ignoring case. A licence that covers several packages is under each; one
/// that names none is under 'Other'.
List<PackageLicences> groupLicences(Iterable<LicenseEntry> entries) {
  final byName = <String, List<LicenseEntry>>{};
  for (final entry in entries) {
    final names = {
      for (final name in entry.packages)
        if (name.trim().isNotEmpty) name.trim(),
    };
    for (final name in names.isEmpty ? const {'Other'} : names) {
      (byName[name] ??= []).add(entry);
    }
  }
  return [for (final e in byName.entries) PackageLicences(e.key, e.value)]
    ..sort((a, b) {
      final aIsApp = a.name == appLicencePackage;
      if (aIsApp != (b.name == appLicencePackage)) return aIsApp ? -1 : 1;
      final byLower = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byLower != 0 ? byLower : a.name.compareTo(b.name);
    });
}

/// The packages whose name contains [query], ignoring case. Spaces, '_' and
/// '-' count as the same, so 'url launcher' finds url_launcher.
List<PackageLicences> filterLicences(
  List<PackageLicences> packages,
  String query,
) {
  final wanted = _plain(query);
  if (wanted.isEmpty) return packages;
  return [
    for (final p in packages)
      if (_plain(p.label).contains(wanted)) p,
  ];
}

String _plain(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ').trim();

/// The text of [entry] as its authors laid it out. (Flutter's own
/// paragraphs run the points of a list into each other.)
String licenceText(LicenseEntry entry) => entry is LicenseEntryWithLineBreaks
    ? entry.text.replaceAll('\r\n', '\n').replaceAll('\f', '\n').trim()
    : entry.paragraphs.map((p) => p.text).join('\n\n');

/// Every licence in the app, grouped by package. Read when the licences are
/// opened and let go when they are closed: the texts are over a megabyte.
/// No automatic retry: the view offers 'Try again'.
final licencesProvider = FutureProvider.autoDispose<List<PackageLicences>>((
  ref,
) {
  final done = Completer<List<PackageLicences>>();
  final entries = <LicenseEntry>[];
  final subscription = LicenseRegistry.licenses
      .timeout(licencesTimeout)
      .listen(
        entries.add,
        // Told at once. Not cancelOnError: that waits for the silent source
        // to stop first, which may never happen.
        onError: (Object error, StackTrace stack) {
          if (done.isCompleted) return;
          log.error('reading the licences failed', error, stack);
          done.completeError(error, stack);
        },
        onDone: () {
          if (!done.isCompleted) done.complete(groupLicences(entries));
        },
      );
  ref.onDispose(subscription.cancel);
  return done.future;
}, retry: (_, _) => null);
