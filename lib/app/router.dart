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

/// Fade-through between sections (respects reduce motion through
/// MediaQuery.disableAnimations): the page being left fades out in the first
/// part, then the new one fades in with a slight rise. Pages sit on a shared,
/// see-through background, so the two must never show at the same time (a
/// plain cross-fade printed one page over the other).
Page<void> _fade(GoRouterState state, Widget child) =>
    CustomTransitionPage<void>(
      key: state.pageKey,
      child: child,
      transitionDuration: Motion.medium,
      reverseTransitionDuration: Motion.medium,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (MediaQuery.of(context).disableAnimations) return child;
        // Coming in: after the old page is gone.
        final enter = CurvedAnimation(
          parent: animation,
          curve: const Interval(_handover, 1, curve: Motion.curve),
        );
        // Going out (covered by the next page): quickly, first.
        final leave = CurvedAnimation(
          parent: secondaryAnimation,
          curve: const Interval(0, _handover, curve: Curves.easeIn),
        );
        return FadeTransition(
          opacity: ReverseAnimation(leave),
          child: FadeTransition(
            opacity: enter,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, 0.012),
                end: Offset.zero,
              ).animate(enter),
              child: child,
            ),
          ),
        );
      },
    );

/// The share of a page transition spent fading the old page out.
const _handover = 0.35;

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
