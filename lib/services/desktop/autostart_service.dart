import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger.dart';

/// "Launch at startup" without extra plugins:
/// - Windows: HKCU\…\Run registry value (per-user, no admin rights).
/// - macOS: a LaunchAgent plist in ~/Library/LaunchAgents.
/// - Linux: an XDG autostart .desktop entry.
class AutostartService {
  AutostartService({String? executable})
    : _exe = executable ?? Platform.resolvedExecutable;

  final String _exe;
  static const _name = 'PersonalOS';
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

  /// Started minimized when launched by the OS at login.
  static const startupFlag = '--autostart';

  Future<bool> isEnabled() async {
    try {
      if (Platform.isWindows) {
        final r = await Process.run('reg', ['query', _runKey, '/v', _name]);
        return r.exitCode == 0;
      }
      return File(_unixPath()).existsSync();
    } on Object catch (e) {
      log.warn('autostart query failed', e);
      return false;
    }
  }

  /// Returns true when the OS accepted the change.
  Future<bool> setEnabled(bool enabled) async {
    try {
      if (Platform.isWindows) {
        final args = enabled
            ? [
                'add',
                _runKey,
                '/v',
                _name,
                '/t',
                'REG_SZ',
                '/d',
                '"$_exe" $startupFlag',
                '/f',
              ]
            : ['delete', _runKey, '/v', _name, '/f'];
        final r = await Process.run('reg', args);
        // Deleting a value that doesn't exist is fine.
        return r.exitCode == 0 || (!enabled && !(await isEnabled()));
      }
      final file = File(_unixPath());
      if (!enabled) {
        if (await file.exists()) await file.delete();
        return true;
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(Platform.isMacOS ? _plist() : _desktopEntry());
      return true;
    } on Object catch (e, st) {
      log.error('autostart change failed', e, st);
      return false;
    }
  }

  String _unixPath() {
    final home = Platform.environment['HOME'] ?? '';
    return Platform.isMacOS
        ? p.join(
            home,
            'Library',
            'LaunchAgents',
            'com.garycharbel.personalos.plist',
          )
        : p.join(home, '.config', 'autostart', 'personal-os.desktop');
  }

  String _plist() =>
      '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.garycharbel.personalos</string>
  <key>ProgramArguments</key><array><string>$_exe</string><string>$startupFlag</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
''';

  String _desktopEntry() =>
      '''[Desktop Entry]
Type=Application
Name=Personal OS
Exec="$_exe" $startupFlag
X-GNOME-Autostart-enabled=true
''';
}
