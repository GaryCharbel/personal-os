import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// A row of stat tiles, all the same height: side by side when they fit,
/// otherwise two to a row (no overflow at 1100x700).
class HabitTileRow extends StatelessWidget {
  const HabitTileRow({super.key, required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        const gap = Insets.md;
        final n = tiles.length;
        final perRow = c.maxWidth >= n * 180 + (n - 1) * gap ? n : 2;
        return Column(
          children: [
            for (var i = 0; i < n; i += perRow) ...[
              if (i > 0) const SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (j, t)
                        in tiles.skip(i).take(perRow).indexed) ...[
                      if (j > 0) const SizedBox(width: gap),
                      Expanded(child: t),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
