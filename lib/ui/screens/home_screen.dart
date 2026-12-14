import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/router/app_router.dart';
import '../../features/music/mini_player.dart';
import '../../features/music/music_providers.dart';
import '../../features/youtube/youtube_screen.dart';

/// Main screen with iOS 26/27 Liquid Glass navigation bar powered by
/// `liquid_glass_widgets` (`GlassTabBar.bottom` with `GlassQuality.premium`).
class HomeScreen extends ConsumerWidget {
  final Widget child;

  const HomeScreen({
    super.key,
    required this.child,
  });

  static const double _navBarHeight = 62.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedIndex = _calculateSelectedIndex(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final hasTrack = ref.watch(musicPlayerProvider.select((s) => s.hasTrack));
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isBarVisible = ref.watch(isBottomBarVisibleProvider);
    final systemPip = ref.watch(youtubeSystemPipProvider);
    final activeYtVideo = ref.watch(activeYouTubeVideoProvider);
    final ytExpandProgress = ref.watch(ytExpandProgressProvider);

    // Automatically close the YouTube overlay when a Music track starts playing
    ref.listen(musicPlayerProvider, (prev, next) {
      final startedNewTrack = next.currentTrack != null &&
          (next.isPlaying || next.isLoading) &&
          (prev?.currentTrack?.id != next.currentTrack?.id ||
              (!(prev?.isPlaying ?? false) && next.isPlaying));
      if (startedNewTrack && ref.read(activeYouTubeVideoProvider) != null) {
        ref.read(activeYouTubeVideoProvider.notifier).state = null;
        ref.read(ytExpandProgressProvider.notifier).state = 0.0;
      }
    });

    final navBottomMargin = bottomPadding > 0 ? bottomPadding : 16.0;
    final miniPlayerBottom = navBottomMargin + _navBarHeight + 16.0;
    final activeAccent = isDark ? const Color(0xFF0091FF) : const Color(0xFF0088FF);
    final idleInk = isDark
        ? Colors.white.withValues(alpha: 0.92)
        : Colors.black.withValues(alpha: 0.84);

    return Scaffold(
      extendBody: true,
      body: Stack(
        clipBehavior: Clip.none,
        children: [
          Offstage(offstage: systemPip, child: RepaintBoundary(child: child)),

          // Floating Music Mini Player stays cleanly above the 5-tab Liquid Glass bar
          if (hasTrack && activeYtVideo == null)
            Positioned(
              left: 0,
              right: 0,
              bottom: miniPlayerBottom,
              child: AnimatedSlide(
                duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                offset: isBarVisible ? Offset.zero : const Offset(0, 1.8),
                child: IgnorePointer(
                  ignoring: !isBarVisible,
                  child: const MiniPlayer(),
                ),
              ),
            ),

          // Persistent Draggable YouTube Player & MiniPlayer (drag down -> miniplayer, swipe up -> full player)
          YouTubeDraggablePlayerOverlay(
            bottomNavOffset: miniPlayerBottom,
          ),

          // Bottom iOS 26/27 Liquid Glass Navigation Bar (liquid_glass_widgets)
          if (!systemPip)
            Positioned(
              left: 0,
              right: 0,
              bottom: -(navBottomMargin + _navBarHeight + 24.0) * ytExpandProgress,
              child: AnimatedSlide(
                duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 380),
                curve: Curves.easeOutCubic,
                offset: isBarVisible ? Offset.zero : const Offset(0, 1.6),
                child: IgnorePointer(
                  ignoring: !isBarVisible || ytExpandProgress > 0.4,
                  child: SafeArea(
                    top: false,
                    child: GlassTabBar.bottom(
                      quality: GlassQuality.premium,
                      barHeight: _navBarHeight,
                      horizontalPadding: 16.0,
                      verticalPadding: 10.0,
                      selectedIndex: selectedIndex,
                      onTabSelected: (index) => _onItemTapped(context, ref, index),
                      selectedIconColor: activeAccent,
                      selectedLabelColor: activeAccent,
                      unselectedIconColor: idleInk,
                      unselectedLabelColor: idleInk,
                      tabs: const [
                        GlassTab(
                          icon: Icon(Icons.home_outlined),
                          activeIcon: Icon(Icons.home_rounded),
                          label: 'Home',
                        ),
                        GlassTab(
                          icon: Icon(Icons.music_note_outlined),
                          activeIcon: Icon(Icons.music_note_rounded),
                          label: 'Music',
                        ),
                        GlassTab(
                          icon: Icon(Icons.auto_stories_outlined),
                          activeIcon: Icon(Icons.auto_stories_rounded),
                          label: 'Manga',
                        ),
                        GlassTab(
                          icon: Icon(Icons.video_library_outlined),
                          activeIcon: Icon(Icons.video_library_rounded),
                          label: 'Library',
                        ),
                        GlassTab(
                          icon: Icon(Icons.settings_outlined),
                          activeIcon: Icon(Icons.settings_rounded),
                          label: 'Settings',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  int _calculateSelectedIndex(BuildContext context) {
    final location = GoRouterState.of(context).uri.path;
    if (location == AppRouter.home) return 0;
    if (location == AppRouter.music) return 1;
    if (location == AppRouter.browse) return 2;
    if (location == AppRouter.library) return 3;
    if (location == AppRouter.settings) return 4;
    return 0;
  }

  void _onItemTapped(BuildContext context, WidgetRef ref, int index) {
    ref.read(isBottomBarVisibleProvider.notifier).state = true;

    final shellNavigator = AppRouter.shellNavigatorKey.currentState;
    if (shellNavigator != null && shellNavigator.canPop()) {
      shellNavigator.pop();
    }

    switch (index) {
      case 0:
        context.go(AppRouter.home);
        break;
      case 1:
        context.go(AppRouter.music);
        break;
      case 2:
        context.go(AppRouter.browse);
        break;
      case 3:
        context.go(AppRouter.library);
        break;
      case 4:
        context.go(AppRouter.settings);
        break;
    }
  }
}
