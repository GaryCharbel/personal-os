import 'package:material_ui/material_ui.dart';

/// Shows a dialog the way every dialog in the app is shown: [showDialog]
/// with the same arguments, its content wrapped in [KeepsKeyboard] so a
/// page the app goes to underneath can't take the keyboard from it.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
  bool fullscreenDialog = false,
  bool? requestFocus,
  AnimationStyle? animationStyle,
}) => showDialog<T>(
  context: context,
  builder: (context) => KeepsKeyboard(child: builder(context)),
  barrierDismissible: barrierDismissible,
  barrierColor: barrierColor,
  barrierLabel: barrierLabel,
  useSafeArea: useSafeArea,
  useRootNavigator: useRootNavigator,
  routeSettings: routeSettings,
  anchorPoint: anchorPoint,
  traversalEdgeBehavior: traversalEdgeBehavior,
  fullscreenDialog: fullscreenDialog,
  requestFocus: requestFocus,
  animationStyle: animationStyle,
);

/// Keeps the keyboard in a dialog while it is the top route. A dialog is
/// shown above the whole app and the pages live one navigator below (the
/// shell's), so a page the app goes to underneath (a notification's Open,
/// a shortcut) could take the keyboard with its autofocus, and then Tab
/// and the page's keys would act behind the dialog. Whatever takes it is
/// left as the page's last focus, so it gets the keyboard back when the
/// dialog closes. A second dialog over this one is the top route then, so
/// the two never pull the keyboard from each other.
class KeepsKeyboard extends StatefulWidget {
  const KeepsKeyboard({super.key, required this.child});

  final Widget child;

  @override
  State<KeepsKeyboard> createState() => _KeepsKeyboardState();
}

class _KeepsKeyboardState extends State<KeepsKeyboard> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_reclaim);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_reclaim);
    super.dispose();
  }

  void _reclaim() {
    if (!mounted || !(ModalRoute.isCurrentOf(context) ?? false)) return;
    final dialog = FocusScope.of(context);
    final now = FocusManager.instance.primaryFocus;
    if (now == null || now == dialog || now.ancestors.contains(dialog)) {
      return;
    }
    dialog.requestFocus();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Whether nothing is open on top of [context]'s page: its route is the
/// current one in its own navigator, and so is every route that holds that
/// navigator. (A page's own route doesn't see a dialog: dialogs are on the
/// app's root navigator, a level above the pages.) For callbacks, not for
/// a build.
bool isTopRoute(BuildContext context) {
  BuildContext? at = context;
  while (at != null) {
    if (!(ModalRoute.of(at)?.isCurrent ?? true)) return false;
    at = at.findAncestorStateOfType<NavigatorState>()?.context;
  }
  return true;
}
