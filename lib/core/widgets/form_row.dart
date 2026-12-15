import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// A labelled line of an editor form: the label, then its controls.
class FormRow extends StatelessWidget {
  const FormRow({super.key, required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(
            label,
            style: context.text.labelLarge?.copyWith(
              color: context.glass.textSecondary,
            ),
          ),
        ),
        for (final c in children) ...[c, const SizedBox(width: Insets.sm)],
      ],
    ),
  );
}

/// A value that opens its picker (a date, a time, a repeat rule).
class ValueButton extends StatelessWidget {
  const ValueButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onPressed,
  });

  final String label;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: OutlinedButton(
      onPressed: onPressed,
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    ),
  );
}
