import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../domain/models/app_settings.dart';
import 'providers.dart';
import 'router.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final router = buildRouter();
  ref.onDispose(router.dispose);
  return router;
});

/// The app-wide messenger, for messages from outside any page (the tray
/// menu): they show on whatever page is open.
final appMessengerKey = GlobalKey<ScaffoldMessengerState>();

class PersonalOsApp extends ConsumerWidget {
  const PersonalOsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    // Reduce motion: the setting, or the OS asking for less animation.
    final reduceMotion =
        s.reduceMotion ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    ThemeData theme(bool dark) => AppTheme.build(
      dark: dark,
      accent: Color(s.accentColor),
      glassIntensity: s.glassIntensity,
      blurIntensity: s.blurIntensity,
      reduceMotion: reduceMotion,
    );
    return MaterialApp.router(
      title: 'Personal OS',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: appMessengerKey,
      theme: theme(false),
      darkTheme: theme(true),
      themeMode: switch (s.themeMode) {
        AppThemeMode.dark => ThemeMode.dark,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.system => ThemeMode.system,
      },
      themeAnimationDuration: reduceMotion ? Duration.zero : Motion.medium,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) {
        // Reduced motion: disable implicit animations app-wide.
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            disableAnimations: mq.disableAnimations || s.reduceMotion,
          ),
          child: child!,
        );
      },
    );
  }
}
