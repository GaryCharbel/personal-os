import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';

/// Where the AI settings open.
const aiSettingsLocation = '/settings?tab=ai';

/// Asks once, before the first message is sent, whether messages may go to
/// Anthropic with the person's own key. True when they chose Send. The
/// link opens Settings › AI (and counts as not now).
Future<bool> showAiConsent(BuildContext context) async {
  final router = GoRouter.of(context);
  final choice = await showDialog<_Choice>(
    context: context,
    builder: (context) => const _ConsentDialog(),
  );
  if (choice == _Choice.settings) router.go(aiSettingsLocation);
  return choice == _Choice.send;
}

enum _Choice { send, settings }

class _ConsentDialog extends StatelessWidget {
  const _ConsentDialog();

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return AlertDialog(
      key: const Key('jarvis-consent'),
      title: const InfoTitle(
        'Send to Anthropic?',
        info:
            'Asked once. JARVIS sends what you type here, with the '
            'conversation so far, your name from Settings › General and '
            "today's date. Nothing from your tasks, notes or calendar is "
            'sent.',
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Messages you send here go to Anthropic using your own key.',
              style: context.text.bodyLarge?.copyWith(color: g.textPrimary),
            ),
            const SizedBox(height: Insets.sm),
            TextButton.icon(
              key: const Key('jarvis-consent-settings'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => Navigator.of(context).pop(_Choice.settings),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('Open Settings › AI'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('jarvis-consent-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Not now'),
        ),
        FilledButton(
          key: const Key('jarvis-consent-send'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(_Choice.send),
          child: const Text('Send'),
        ),
      ],
    );
  }
}
