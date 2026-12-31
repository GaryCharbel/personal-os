import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../domain/services/api_key.dart';
import '../../../domain/services/key_store_errors.dart';
import '../../assistant/application/ai_settings.dart';
import '../settings_screen.dart';
import '../widgets/setting_row.dart';
import 'ai_spend_groups.dart';

/// Settings › AI: the switch that lets the app talk to Anthropic, the API
/// key (kept in the system's key store, shown masked and locked until it's
/// deleted), the connection test, then the model, spend limits and prices
/// ([AiSpendGroups]). With AI off nothing is sent, so the test and the
/// other controls wait for
/// the switch.
class AiSection extends ConsumerStatefulWidget {
  const AiSection({super.key});

  @override
  ConsumerState<AiSection> createState() => _AiSectionState();
}

class _AiSectionState extends ConsumerState<AiSection> {
  final _keyField = TextEditingController();
  final _keyFocus = FocusNode(debugLabel: 'ai key field');
  final _deleteFocus = FocusNode(debugLabel: 'ai delete saved');
  final _testFocus = FocusNode(debugLabel: 'ai test connection');

  /// Why the last Save was refused, until the text changes.
  ApiKeyProblem? _problem;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _keyField.addListener(_typed);
  }

  @override
  void dispose() {
    _keyField
      ..removeListener(_typed)
      ..dispose();
    _keyFocus.dispose();
    _deleteFocus.dispose();
    _testFocus.dispose();
    super.dispose();
  }

  void _typed() {
    // (rebuilds the "usually starts with" hint, and drops an old refusal)
    if (mounted) setState(() => _problem = null);
  }

  /// Focuses [node] once the frame that shows it is built.
  void _focusLater(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.context != null) node.requestFocus();
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = keyProblem(_keyField.text);
    if (problem != null) {
      setState(() => _problem = problem);
      _keyFocus.requestFocus();
      return;
    }
    setState(() => _saving = true);
    final saved = await AiSettingsActions.of(context).saveKey(_keyField.text);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      // Refused because a key was saved meanwhile: the locked key replaces
      // the field, so the typed one goes too, and Delete is the way on.
      if (ref.read(savedKeyProvider).value != null) {
        _keyField.clear();
        setState(() => _problem = null);
        _focusLater(_deleteFocus);
      }
      return;
    }
    // The typed key isn't kept on screen (or in memory) once it's saved.
    _keyField.clear();
    setState(() => _problem = null);
    _focusLater(
      ref.read(settingsProvider).aiEnabled ? _testFocus : _deleteFocus,
    );
  }

  Future<void> _delete() async {
    final actions = AiSettingsActions.of(context);
    final ok = await confirmAction(
      context,
      title: 'Delete the API key?',
      message:
          'It is removed from this computer. AI requests stop until you add a '
          'key again. The key keeps working elsewhere until you disable it in '
          'the Claude Console.',
      focusCancel: true,
    );
    if (!ok || !mounted) return;
    if (await actions.deleteKey()) _focusLater(_keyFocus);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = ref.watch(settingsProvider.select((s) => s.aiEnabled));
    final savedKey = ref.watch(savedKeyProvider);
    final test = ref.watch(connectionTestProvider);
    return Column(
      children: [
        SettingsGroup(
          title: 'AI assistant',
          info:
              'JARVIS uses Anthropic’s Claude as its reasoning engine. '
              'Everything else in Personal OS works the same with AI off.',
          children: [
            SettingSwitch(
              key: const Key('ai-enabled'),
              label: 'Use AI',
              help:
                  'While this is off, nothing is sent to Anthropic, not even '
                  'a connection test.',
              value: enabled,
              onChanged: (v) => AiSettingsActions.of(context).setEnabled(v),
            ),
          ],
        ),
        SettingsGroup(
          title: 'API key',
          info:
              'Your Anthropic API key. On Windows it is encrypted for your '
              'Windows account and kept in the app’s own folder; on macOS it '
              'is kept in Keychain; on Linux, in the system keyring. Never in '
              'the database, backups or logs. Anyone signed in to this '
              'computer as you could still read it, so use a key with a spend '
              'limit.',
          children: [_key(context, savedKey)],
        ),
        SettingsGroup(
          title: 'Connection',
          info:
              'Asks Anthropic for the list of models your key can use. It '
              'sends no message and uses no tokens.',
          children: _connection(
            context,
            enabled: enabled,
            hasKey: savedKey.value != null,
            test: test,
          ),
        ),
        const AiSpendGroups(),
      ],
    );
  }

  Widget _key(BuildContext context, AsyncValue<String?> savedKey) {
    final g = context.glass;
    final platform = ref.watch(keyStorePlatformProvider);
    final cleared = ref.watch(keyClearedProvider);
    return switch (savedKey) {
      AsyncError(:final error) => EmptyState(
        key: const Key('ai-key-error'),
        compact: true,
        icon: Icons.key_off_rounded,
        title: 'Couldn’t read the saved key',
        message: keyStoreErrorMessage(
          error,
          platform: platform,
          action: KeyStoreAction.read,
        ),
        action: OutlinedButton.icon(
          key: const Key('ai-key-retry'),
          onPressed: () => ref.read(savedKeyProvider.notifier).retry(),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('Try again'),
        ),
      ),
      // Locked until deleted: read-only, with Delete as the only way on.
      AsyncData(value: final masked?) => SettingRow(
        label: 'Saved key',
        control: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Insets.sm,
          runSpacing: Insets.sm,
          children: [
            Semantics(
              label: '${maskedKeyLabel(masked)}. $keyLockedHint',
              excludeSemantics: true,
              child: Tooltip(
                message: keyLockedHint,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_rounded, size: 16, color: g.textSecondary),
                    const SizedBox(width: Insets.xs),
                    Flexible(
                      child: Text(
                        masked,
                        key: const Key('ai-key-masked'),
                        style: context.text.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: g.textPrimary,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            TextButton.icon(
              key: const Key('ai-key-delete'),
              focusNode: _deleteFocus,
              style: TextButton.styleFrom(
                foregroundColor: AppPalette.dangerText(isDark: g.isDark),
              ),
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Delete'),
            ),
          ],
        ),
      ),
      AsyncData() when cleared => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ResultLine(
            key: const Key('ai-key-cleared'),
            icon: Icons.warning_amber_rounded,
            color: AppPalette.warningText(isDark: g.isDark),
            message: keyClearedMessage(platform),
          ),
          _entry(context),
        ],
      ),
      AsyncData() => _entry(context),
      _ => const SizedBox(
        key: Key('ai-key-loading'),
        height: 48,
        child: LoadingState(),
      ),
    };
  }

  /// The field a key is pasted into, with Save.
  Widget _entry(BuildContext context) {
    final g = context.glass;
    final typed = normalizeKey(_keyField.text);
    final warn =
        _problem == null &&
        typed.isNotEmpty &&
        keyProblem(typed) == null &&
        !looksLikeAnthropicKey(typed);
    return SettingRow(
      label: 'Anthropic key',
      help:
          'Create a key in the Claude Console under API keys, then paste it '
          'here.',
      control: LayoutBuilder(
        builder: (context, box) {
          final field = TextField(
            key: const Key('ai-key-field'),
            controller: _keyField,
            focusNode: _keyFocus,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Paste your API key',
              errorText: _problem?.message,
              errorMaxLines: 4,
              helperText: warn
                  ? 'Anthropic keys usually start with sk-ant-. You can '
                        'still save this one.'
                  : null,
              helperMaxLines: 3,
              helperStyle: context.text.bodySmall?.copyWith(
                color: AppPalette.warningText(isDark: g.isDark),
              ),
            ),
          );
          final buttons = [
            FilledButton(
              key: const Key('ai-key-save'),
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
          ];
          // Beside the field when there's room; under it when the column is
          // narrow or the text enlarged, so the buttons never push past it.
          final inline =
              box.maxWidth >= 420 &&
              MediaQuery.textScalerOf(context).scale(1) <= 1.2;
          if (inline) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: field),
                for (final b in buttons) ...[
                  const SizedBox(width: Insets.sm),
                  b,
                ],
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field,
              const SizedBox(height: Insets.sm),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: Insets.sm,
                runSpacing: Insets.sm,
                children: buttons,
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _connection(
    BuildContext context, {
    required bool enabled,
    required bool hasKey,
    required ConnectionTest test,
  }) {
    final g = context.glass;
    final testing = test.status == ConnectionStatus.testing;
    final blockedBy = !enabled
        ? 'Turn on Use AI first. While it’s off, nothing is sent to Anthropic.'
        : !hasKey
        ? 'Save an API key first.'
        : null;
    final (label, icon, color) = switch (test.status) {
      _ when !enabled => (
        'AI is off',
        Icons.toggle_off_rounded,
        g.textSecondary,
      ),
      _ when !hasKey => ('No key', Icons.key_off_rounded, g.textSecondary),
      ConnectionStatus.untested => (
        'Not tested',
        Icons.help_outline_rounded,
        g.textSecondary,
      ),
      ConnectionStatus.testing => (
        'Testing…',
        Icons.hourglass_top_rounded,
        g.accent,
      ),
      ConnectionStatus.passed => (
        'Connected',
        Icons.check_circle_rounded,
        AppPalette.success,
      ),
      ConnectionStatus.failed => (
        'Failed',
        Icons.error_rounded,
        AppPalette.danger,
      ),
    };
    final button = FilledButton.icon(
      key: const Key('ai-test'),
      focusNode: _testFocus,
      onPressed: blockedBy != null || testing
          ? null
          : () => AiSettingsActions.of(context).testConnection(),
      icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
      label: Text(testing ? 'Testing…' : 'Test connection'),
    );
    final showResult = blockedBy == null;
    return [
      SettingRow(
        label: 'Status',
        control: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Insets.md,
          runSpacing: Insets.sm,
          children: [
            Semantics(
              liveRegion: true,
              child: _StatusBadge(
                key: const Key('ai-status'),
                label: label,
                icon: icon,
                color: color,
              ),
            ),
            if (blockedBy == null)
              button
            else
              Tooltip(message: blockedBy, child: button),
          ],
        ),
      ),
      if (showResult && test.status == ConnectionStatus.passed)
        const _ResultLine(
          key: Key('ai-result'),
          icon: Icons.check_circle_rounded,
          color: AppPalette.success,
          message: 'Anthropic accepted your key. JARVIS can use it.',
        ),
      if (showResult && test.status == ConnectionStatus.failed)
        _ResultLine(
          key: const Key('ai-result'),
          icon: Icons.error_rounded,
          color: AppPalette.dangerText(isDark: g.isDark),
          message: test.failure!.message,
        ),
    ];
  }
}

/// Where the connection stands, as a bold label in a tinted outline.
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Insets.md,
        vertical: Insets.xs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: Insets.xs),
          Flexible(
            child: Text(
              label,
              style: context.text.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: g.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The outcome of the last test, in words.
class _ResultLine extends StatelessWidget {
  const _ResultLine({
    super.key,
    required this.icon,
    required this.color,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Insets.xs, bottom: Insets.sm),
    child: Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: Insets.sm),
          Expanded(
            child: Text(
              message,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: context.glass.textPrimary,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
