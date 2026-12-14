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
    final glassEnabled = ref.watch(liquidGlassProvider);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 20.0;
    final showChrome = isBarVisible && !keyboardOpen;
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
    final miniPlayerBottom = bottomPadding + 10.0 + _navBarHeight + 6.0;
    final activeAccent = isDark ? const Color(0xFF0091FF) : const Color(0xFF0088FF);
    final idleInk = isDark
        ? Colors.white.withValues(alpha: 0.92)
        : Colors.black.withValues(alpha: 0.84);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      extendBody: true,
      body: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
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
                duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                offset: showChrome ? Offset.zero : const Offset(0, 2.2),
                child: IgnorePointer(
                  ignoring: !showChrome,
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
                duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                offset: showChrome ? Offset.zero : const Offset(0, 1.8),
                child: IgnorePointer(
                  ignoring: !showChrome || ytExpandProgress > 0.4,
                  child: SafeArea(
                    top: false,
                    child: glassEnabled
                        ? GlassTabBar.bottom(
                            quality: GlassQuality.premium,
                            settings: (isDark
                                    ? LiquidGlassSettings.ios27Dark
                                    : LiquidGlassSettings.ios27Light)
                                .copyWith(
                              glassColor: isDark
                                  ? const Color(0x10FFFFFF)
                                  : const Color(0x45F8F8F8),
                              frostOpacity: isDark ? 0.38 : 0.28,
                            ),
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
                          )
                        : _SolidNavBar(
                            selectedIndex: selectedIndex,
                            isDark: isDark,
                            activeColor: activeAccent,
                            idleColor: idleInk,
                            onTabSelected: (index) => _onItemTapped(context, ref, index),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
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

class _SolidNavBar extends StatelessWidget {
  final int selectedIndex;
  final bool isDark;
  final Color activeColor;
  final Color idleColor;
  final ValueChanged<int> onTabSelected;

  const _SolidNavBar({
    required this.selectedIndex,
    required this.isDark,
    required this.activeColor,
    required this.idleColor,
    required this.onTabSelected,
  });

  static const _items = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.music_note_outlined, Icons.music_note_rounded, 'Music'),
    (Icons.auto_stories_outlined, Icons.auto_stories_rounded, 'Manga'),
    (Icons.video_library_outlined, Icons.video_library_rounded, 'Library'),
    (Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);
    final pillColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
      padding: const EdgeInsets.all(4.0),
      height: HomeScreen._navBarHeight,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(HomeScreen._navBarHeight * 0.5),
        border: Border.all(color: border, width: 1.0),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.40 : 0.12),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: List.generate(_items.length, (i) {
          final item = _items[i];
          final selected = i == selectedIndex;
          final color = selected ? activeColor : idleColor;
          return Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTabSelected(i),
              child: Container(
                decoration: selected
                    ? BoxDecoration(
                        color: pillColor,
                        borderRadius: BorderRadius.circular((HomeScreen._navBarHeight - 8.0) * 0.5),
                      )
                    : null,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(selected ? item.$2 : item.$1, size: 23, color: color),
                    const SizedBox(height: 2),
                    Text(
                      item.$3,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}
