import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart' as material show ThemeMode;
import 'package:flutter/material.dart' hide ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:media_kit/media_kit.dart';

import 'core/theme/app_theme.dart';
import 'features/music/music_providers.dart';
import 'core/router/app_router.dart';
import 'core/services/settings_storage.dart';
import 'core/utils/providers.dart';
import 'data/models/app_settings.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize persistent settings storage
  await SettingsStorage.init();

  // Initialize media_kit for audio and video playback
  MediaKit.ensureInitialized();

  // Initialize iOS 26/27 Liquid Glass shaders
  await LiquidGlassWidgets.initialize();

  // Set preferred orientations
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Enable edge-to-edge mode
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  runApp(
    const ProviderScope(
      child: AniwhereApp(),
    ),
  );
}

/// Root application widget for Aniwhere
class AniwhereApp extends ConsumerWidget {
  const AniwhereApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeNotifierProvider);
    final reduceMotion = ref.watch(reduceAnimationProvider) || MediaQuery.disableAnimationsOf(context);
    final flutterThemeMode = _mapThemeMode(themeMode);

    // Determine the effective brightness
    final brightness = flutterThemeMode == material.ThemeMode.dark
        ? Brightness.dark
        : flutterThemeMode == material.ThemeMode.light
            ? Brightness.light
            : MediaQuery.platformBrightnessOf(context);

    // Adapt status bar & nav bar to current theme
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness:
          brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    ));

    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        return MaterialApp.router(
          title: 'Aniwhere',
          debugShowCheckedModeBanner: false,
          // Theme configuration with Material You dynamic colors
          theme: AppTheme.lightTheme(lightDynamic),
          darkTheme: AppTheme.darkTheme(darkDynamic),
          themeMode: flutterThemeMode,
          scrollBehavior: !reduceMotion && defaultTargetPlatform == TargetPlatform.android
              ? const MaterialScrollBehavior().copyWith(
                  physics: const BouncingScrollPhysics(parent: RangeMaintainingScrollPhysics()),
                  overscroll: false,
                )
              : null,
          themeAnimationDuration: reduceMotion ? Duration.zero : kThemeAnimationDuration,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
            child: LiquidGlassWidgets.wrap(
              brightnessResolver: Theme.maybeBrightnessOf,
              child: child!,
            ),
          ),
          // Router configuration
          routerConfig: AppRouter.router,
        );
      },
    );
  }

  /// Map our custom ThemeMode to Flutter's ThemeMode
  material.ThemeMode _mapThemeMode(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return material.ThemeMode.light;
      case ThemeMode.dark:
        return material.ThemeMode.dark;
      case ThemeMode.system:
        return material.ThemeMode.system;
    }
  }
}
