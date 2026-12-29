import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';
import '../../../services/logger.dart';
import '../settings_screen.dart';
import '../widgets/licences_dialog.dart';
import '../widgets/setting_row.dart';

class AboutSection extends StatelessWidget {
  const AboutSection({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsGroup(
      title: 'About Personal OS',
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Insets.md),
          child: Image.asset(
            'assets/icons/app_icon.png',
            width: 64,
            height: 64,
            alignment: Alignment.centerLeft,
          ),
        ),
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, snap) => SettingRow(
            label: 'Version',
            control: Text(
              snap.hasData
                  ? '${snap.data!.version} (build ${snap.data!.buildNumber})'
                  : '…',
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SettingRow(
          label: 'Privacy',
          control: Text('No telemetry. Your data stays on this computer.'),
        ),
        SettingRow(
          label: 'Licences',
          help:
              'The licence of Personal OS and of the packages and fonts it '
              'includes or is built with.',
          control: TextButton.icon(
            key: const Key('about-licences'),
            icon: const Icon(Icons.description_outlined, size: 18),
            label: const Text('View licences'),
            onPressed: () => showLicences(context),
          ),
        ),
        if (log.path != null)
          SettingRow(
            label: 'Logs',
            help:
                'Local diagnostic log (no personal content). Useful when reporting a problem.',
            control: TextButton.icon(
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('Open logs folder'),
              onPressed: () => launchUrl(
                Uri.directory(
                  p.dirname(log.path!),
                  windows: Platform.isWindows,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
