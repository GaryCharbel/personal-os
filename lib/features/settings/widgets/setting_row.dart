import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// One labelled setting. Help text lives in a tooltip, never under the label.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.label,
    required this.control,
    this.help,
  });

  final String label;
  final String? help;
  final Widget control;

  /// Below this width the control moves under the label.
  static const _stackBelow = 560.0;

  @override
  Widget build(BuildContext context) {
    final labelRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            label,
            style: context.text.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (help != null) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: help!,
            child: Icon(
              Icons.info_outline_rounded,
              size: 15,
              color: context.glass.textSecondary,
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Insets.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < _stackBelow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                labelRow,
                const SizedBox(height: Insets.sm),
                control,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: labelRow),
              const SizedBox(width: Insets.lg),
              Flexible(
                flex: 2,
                child: Align(alignment: Alignment.centerRight, child: control),
              ),
            ],
          );
        },
      ),
    );
  }
}

class SettingSwitch extends StatelessWidget {
  const SettingSwitch({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.help,
  });

  final String label;
  final String? help;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SettingRow(
    label: label,
    help: help,
    control: Switch(value: value, onChanged: onChanged),
  );
}

class SettingSlider extends StatelessWidget {
  const SettingSlider({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.help,
    this.format,
  });

  final String label;
  final String? help;
  final double value;
  final ValueChanged<double> onChanged;
  final String Function(double)? format;

  @override
  Widget build(BuildContext context) => SettingRow(
    label: label,
    help: help,
    control: SizedBox(
      width: 280,
      child: Row(
        children: [
          Expanded(
            child: Slider(value: value, onChanged: onChanged),
          ),
          SizedBox(
            width: 44,
            child: Text(
              format?.call(value) ?? '${(value * 100).round()}%',
              textAlign: TextAlign.end,
              style: context.text.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: context.glass.textPrimary,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Segmented choice for small enums.
class SettingChoice<T> extends StatelessWidget {
  const SettingChoice({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.help,
  });

  final String label;
  final String? help;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => SettingRow(
    label: label,
    help: help,
    control: SegmentedButton<T>(
      showSelectedIcon: false,
      segments: [
        for (final e in options.entries)
          ButtonSegment(value: e.key, label: Text(e.value)),
      ],
      selected: {value},
      onSelectionChanged: (s) => onChanged(s.first),
    ),
  );
}

/// Round colour swatch picker.
class SwatchPicker extends StatelessWidget {
  const SwatchPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.colors = AppPalette.accents,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final c in colors)
        Semantics(
          button: true,
          selected: c.toARGB32() == value,
          label:
              'Colour #${c.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => onChanged(c.toARGB32()),
            child: AnimatedContainer(
              duration: context.motion(Motion.fast),
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: c,
                shape: BoxShape.circle,
                border: Border.all(
                  color: c.toARGB32() == value
                      ? context.glass.textPrimary
                      : Colors.transparent,
                  width: 2.5,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
