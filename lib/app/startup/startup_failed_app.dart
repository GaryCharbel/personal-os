import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/glass.dart';
import '../../services/logger.dart';

/// Shown when startup fails for a reason other than the database (that has
/// its own [RecoveryApp]). Without it a failed start, especially a hidden
/// one at sign-in, would leave a process running with no window at all.
class StartupFailedApp extends StatelessWidget {
  const StartupFailedApp({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.build(
      dark: true,
      accent: AppPalette.blue,
      glassIntensity: 0.6,
      blurIntensity: 0.6,
    ),
    home: _StartupFailedScreen(error: error),
  );
}

class _StartupFailedScreen extends StatelessWidget {
  const _StartupFailedScreen({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    final logPath = log.path;
    return Scaffold(
      body: AmbientBackground(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: GlassPanel(
              strong: true,
              padding: const EdgeInsets.all(Insets.xxl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Personal OS couldn't start",
                    style: context.text.headlineSmall,
                  ),
                  const SizedBox(height: Insets.md),
                  Text(
                    '$error\n\nYour data has not been changed. Quit and open '
                    'the app again. If this keeps happening, open the logs '
                    'folder and include the latest log when you report it.',
                    style: context.text.bodyMedium,
                  ),
                  const SizedBox(height: Insets.xl),
                  Wrap(
                    spacing: Insets.md,
                    runSpacing: Insets.md,
                    children: [
                      if (logPath != null)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.folder_open_rounded, size: 18),
                          label: const Text('Open logs folder'),
                          onPressed: () => launchUrl(
                            Uri.directory(
                              p.dirname(logPath),
                              windows: Platform.isWindows,
                            ),
                          ),
                        ),
                      FilledButton(
                        onPressed: () async {
                          await log.flush();
                          exit(0);
                        },
                        child: const Text('Quit'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
