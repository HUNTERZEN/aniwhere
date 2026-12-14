import 'package:aniwhere/core/utils/providers.dart';
import 'package:aniwhere/data/models/app_settings.dart' as settings;
import 'package:aniwhere/data/repositories/settings_repository.dart';
import 'package:aniwhere/features/settings/settings_screen.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:aniwhere/data/models/music_models.dart';
import 'package:aniwhere/data/sources/music_service.dart';
import 'package:aniwhere/features/music/music_providers.dart';
import 'package:aniwhere/features/music/music_screen.dart';
import 'package:aniwhere/ui/widgets/glass_app_bar.dart';
import 'package:aniwhere/ui/widgets/pressable.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:aniwhere/ui/screens/home_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' hide GlassAppBar;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:aniwhere/core/services/settings_storage.dart';

class _Catalog extends Fake implements MusicService {
  final pages = <int>[];

  MusicTrack track(int i) => MusicTrack(
    id: '$i',
    title: 'Song $i',
    artist: 'Artist',
    album: 'Album',
    duration: const Duration(minutes: 3),
    streamUrl: '',
  );

  @override
  Future<List<MusicTrack>> search(String query) async =>
      List.generate(20, track);

  @override
  Future<List<MusicTrack>> searchCatalogPage(String query, int page) async {
    pages.add(page);
    return page == 2 ? [track(19), track(20), track(21)] : [];
  }
}

class _Preferences extends Fake implements SettingsRepository {
  final saved = settings.AppSettings();

  @override
  Future<settings.AppSettings> getSettings() async => saved;

  @override
  Stream<settings.AppSettings?> watchSettings() => Stream.value(saved);

  @override
  Future<void> updateSetting(void Function(settings.AppSettings) updater) async => updater(saved);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsStorage.init();
  });

  testWidgets('GlassTabBar renders all tabs and a tap opens its section', (tester) async {
    final router = GoRouter(routes: [
      ShellRoute(
        builder: (_, state, child) => HomeScreen(child: child),
        routes: [
          for (final path in ['/', '/music'])
            GoRoute(
              path: path,
              builder: (_, state) => Center(child: Text('Section ${state.uri.path}')),
            ),
        ],
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => LiquidGlassWidgets.wrap(
            brightnessResolver: Theme.maybeBrightnessOf,
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(GlassTabBar), findsOneWidget);
    expect(find.text('Section /'), findsOneWidget);
    await tester.tap(find.text('Music').first);
    await tester.pumpAndSettle();
    expect(find.text('Section /music'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    container.read(liquidGlassProvider.notifier).state = false;
    await tester.pumpAndSettle();
    expect(find.byType(GlassTabBar), findsNothing);
    expect(find.text('Music'), findsOneWidget);
  });

  testWidgets('custom controls release their press when scrolling wins', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(home: ListView(children: [
      Pressable(onTap: () => taps++, child: const SizedBox(height: 180, child: Text('Album'))),
      const SizedBox(height: 1200),
    ])));
    final scale = tester.widget<ScaleTransition>(find.descendant(
      of: find.byType(Pressable), matching: find.byType(ScaleTransition),
    )).scale;
    final touch = await tester.startGesture(tester.getCenter(find.byType(Pressable)));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 100));
    expect(scale.value, lessThan(1));
    await touch.moveBy(const Offset(0, -70));
    await touch.up();
    await tester.pumpAndSettle();
    expect(taps, 0);
    expect(scale.value, 1);
  });

  testWidgets('Appearance controls save theme, glass and reduced motion', (tester) async {
    PackageInfo.setMockInitialValues(appName: 'Aniwhere', packageName: 'aniwhere',
        version: '1', buildNumber: '1', buildSignature: '');
    final preferences = _Preferences();
    await tester.pumpWidget(ProviderScope(
      overrides: [settingsRepositoryProvider.overrideWithValue(preferences)],
      child: const MaterialApp(home: SettingsScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(preferences.saved.themeMode, settings.ThemeMode.dark);
    expect(find.text('Liquid Glass Blur'), findsNothing);
    expect(find.text('Liquid Glass Opacity'), findsNothing);
    expect(find.text('Glass preview'), findsNothing);
    await tester.tap(find.text('Liquid Glass'));
    await tester.pumpAndSettle();
    expect(SettingsStorage.getBool('liquid_glass_enabled', defaultValue: true), isFalse);
    await tester.ensureVisible(find.text('Reduce Animations'));
    await tester.tap(find.text('Reduce Animations'));
    await tester.pumpAndSettle();
    expect(SettingsStorage.getBool('reduce_animations'), isTrue);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'Music search scrolls into the next page in ${brightness.name} mode',
      (tester) async {
        final catalog = _Catalog();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [musicServiceProvider.overrideWithValue(catalog)],
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showSearch(
                      context: context,
                      delegate: MusicSearchDelegate(),
                    ),
                    child: const Text('Search'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Search'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('YOASOBI'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(find.text('Song 0'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Song 21'),
          350,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .last,
        );
        await tester.pumpAndSettle();
        expect(catalog.pages.where((page) => page == 2), hasLength(1));
        expect(find.text('Song 21').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Glass preference disables the shared app bar blur', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(appBar: GlassAppBar(title: Text('Settings'))),
        ),
      ),
    );
    final filter = find.descendant(
      of: find.byType(GlassAppBar),
      matching: find.byType(BackdropFilter),
    );
    expect(tester.widget<BackdropFilter>(filter).enabled, isTrue);
    container.read(liquidGlassProvider.notifier).state = false;
    await tester.pump();
    expect(tester.widget<BackdropFilter>(filter).enabled, isFalse);
    expect(
      SettingsStorage.getBool('liquid_glass_enabled', defaultValue: true),
      isFalse,
    );
  });
}
