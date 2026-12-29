import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// The buttons' keyboard focus outline for a hand-made control (an InkWell
/// in a Material): put it as the InkWell's child, sized like the control,
/// with the control's [shape]. While the InkWell has focus it draws
/// [AppTheme.focusRingSide] just outside that shape; at rest, on hover and
/// on press it draws nothing and never changes the layout.
class FocusRing extends StatelessWidget {
  const FocusRing({super.key, required this.shape, required this.child});

  /// The control's outline (its own side is ignored).
  final OutlinedBorder shape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The nearest Focus is the InkWell's; this rebuilds when it changes.
    final focused = Focus.maybeOf(context)?.hasPrimaryFocus ?? false;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: focused
          ? ShapeDecoration(
              shape: shape.copyWith(
                side: AppTheme.focusRingSide(context.glass),
              ),
            )
          : const BoxDecoration(),
      child: child,
    );
  }
}
