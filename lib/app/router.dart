import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/widgets/common.dart';
import 'sections.dart';
import 'shell/app_shell.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

GoRouter buildRouter() => GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: initialLocation,
  routes: [
    ShellRoute(
      builder: (context, state, child) =>
          AppShell(location: state.uri.path, child: child),
      routes: [
        for (final s in appSections)
          GoRoute(
            path: s.path,
            pageBuilder: (context, state) =>
                _fade(state, s.builder(context, state)),
            routes: s.routes,
          ),
      ],
    ),
  ],
  errorBuilder: (context, state) => NotFoundScreen(path: state.uri.toString()),
);

/// Quick cross-fade + slight rise between sections (respects reduce motion
/// through MediaQuery.disableAnimations).
Page<void> _fade(GoRouterState state, Widget child) =>
    CustomTransitionPage<void>(
      key: state.pageKey,
      child: child,
      transitionDuration: Motion.medium,
      reverseTransitionDuration: Motion.fast,
      transitionsBuilder: (context, animation, _, child) {
        if (MediaQuery.of(context).disableAnimations) return child;
        final curved = CurvedAnimation(parent: animation, curve: Motion.curve);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.012),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );

class NotFoundScreen extends StatelessWidget {
  const NotFoundScreen({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: EmptyState(
      icon: Icons.explore_off_rounded,
      title: 'Nothing lives at this address',
      message:
          '“$path” is not a page in Personal OS. It may have been removed or mistyped.',
      action: FilledButton.icon(
        onPressed: () => context.go(initialLocation),
        icon: const Icon(Icons.home_rounded, size: 18),
        label: const Text('Go to start'),
      ),
    ),
  );
}
