import 'dart:async';
import 'dart:convert';
import 'dart:ui';
import 'dart:io' show Platform;
import 'package:url_launcher/url_launcher.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../ui/widgets/pressable.dart';
import '../../core/services/settings_storage.dart';
import '../../core/widgets/glass_widgets.dart';
import '../auth/auth_service.dart';
import '../auth/sign_in_screen.dart';
import '../music/music_providers.dart';
import 'youtube_service.dart';
import 'youtube_downloads.dart';
import 'youtube_account_controls.dart';
import 'youtube_stream_proxy.dart';

// ============================================================================
// Global YouTube State Providers
// ============================================================================

final youtubeServiceProvider = Provider<YouTubeService>((ref) {
  return YouTubeService();
});

final youtubeSystemPipProvider = StateProvider<bool>((ref) => false);

final selectedYouTubeCategoryProvider = StateProvider<String>((ref) => 'All');

final youtubeSearchQueryProvider = StateProvider<String>((ref) => '');

/// Currently active video in the YouTube player overlay (`null` when closed).
final activeYouTubeVideoProvider = StateProvider<YouTubeVideoItem?>((ref) => null);

/// `true` when the YouTube overlay is expanded (fullscreen), `false` when minimized to the floating PiP MiniPlayer.
final isYouTubePlayerExpandedProvider = StateProvider<bool>((ref) => true);

/// Continuous expansion progress (`0.0` = floating PiP MiniPlayer, `1.0` = full player).
final ytExpandProgressProvider = StateProvider<double>((ref) => 0.0);

/// Liked YouTube video IDs persisted locally.
final likedYouTubeVideosProvider =
    StateNotifierProvider<LikedYouTubeVideosNotifier, Set<String>>((ref) {
  return LikedYouTubeVideosNotifier();
});

class LikedYouTubeVideosNotifier extends StateNotifier<Set<String>> {
  static const _kKey = 'yt_liked_video_ids';
  LikedYouTubeVideosNotifier() : super(_load());

  static Set<String> _load() {
    final raw = SettingsStorage.getString(_kKey);
    if (raw.isEmpty) return {};
    return raw.split('|').where((s) => s.isNotEmpty).toSet();
  }

  void toggle(String videoId) {
    final next = Set<String>.from(state);
    if (!next.remove(videoId)) {
      next.add(videoId);
    }
    state = next;
    SettingsStorage.setString(_kKey, next.join('|'));
  }
}

/// Saved / Watch Later YouTube video IDs.
final savedYouTubeVideosProvider =
    StateNotifierProvider<SavedYouTubeVideosNotifier, Set<String>>((ref) {
  return SavedYouTubeVideosNotifier();
});

class SavedYouTubeVideosNotifier extends StateNotifier<Set<String>> {
  static const _kKey = 'yt_saved_video_ids';
  SavedYouTubeVideosNotifier() : super(_load());

  static Set<String> _load() {
    final raw = SettingsStorage.getString(_kKey);
    if (raw.isEmpty) return {};
    return raw.split('|').where((s) => s.isNotEmpty).toSet();
  }

  void toggle(String videoId) {
    final next = Set<String>.from(state);
    if (!next.remove(videoId)) {
      next.add(videoId);
    }
    state = next;
    SettingsStorage.setString(_kKey, next.join('|'));
  }
}

// ============================================================================
// Reusable Frosted Glass UI Components (Matching Screenshot 1 & Screenshot 3)
// ============================================================================

/// Circular frosted glass button used on the video player overlay and sheet headers (Screenshot 1 & 3).
class _GlassCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;

  const _GlassCircleButton({
    required this.icon,
    required this.onTap,
    this.size = 40,
    this.iconSize = 20,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.38),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.24),
                width: 1.0,
              ),
            ),
            child: Icon(
              icon,
              size: iconSize,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// Individual frosted glass option pill button inside a pop-out bottom sheet (Screenshot 3).
class _GlassSheetOptionPill extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final bool isSelected;
  final VoidCallback onTap;

  const _GlassSheetOptionPill({
    required this.icon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.isSelected = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const lavenderAccent = Color(0xFFB39DDB);
    final effectiveIconColor = iconColor ?? lavenderAccent;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4.5),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: isSelected
                  ? effectiveIconColor.withValues(alpha: isDark ? 0.18 : 0.14)
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.black.withValues(alpha: 0.05)),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isSelected
                    ? effectiveIconColor.withValues(alpha: 0.45)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.07)),
                width: 0.9,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 22,
                  color: effectiveIconColor,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailingText != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    trailingText!,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
                if (isSelected) ...[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.check_circle_rounded,
                    size: 20,
                    color: effectiveIconColor,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// Main Ad-Free YouTube Home Screen (Tab 0 - Matching Screenshot 2)
// ============================================================================

class YouTubeScreen extends ConsumerStatefulWidget {
  const YouTubeScreen({super.key});

  @override
  ConsumerState<YouTubeScreen> createState() => _YouTubeScreenState();
}

class _YouTubeScreenState extends ConsumerState<YouTubeScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _isSearching = false;
  bool _isLoading = true;
  List<YouTubeVideoItem> _videos = YouTubeService.fallbackVideos;
  List<String> _suggestions = [];
  Timer? _debounce;

  static const List<String> _categories = [
    'All',
    'Today',
    'Videos',
    'Subscribed',
    'Watched',
    'Liked',
    'Music',
    'Anime',
    'Gaming',
    '4K UHD',
  ];

  @override
  void initState() {
    super.initState();
    _loadFeed('All');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _loadFeed(String category) async {
    setState(() => _isLoading = true);
    final service = ref.read(youtubeServiceProvider);
    final items = await service.getCategoryFeed(category);
    if (!mounted) return;
    setState(() {
      _videos = category == 'Subscribed' || items.isNotEmpty ? items : YouTubeService.fallbackVideos;
      _isLoading = false;
    });
  }

  Future<void> _performSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() => _suggestions = []);
      _loadFeed(ref.read(selectedYouTubeCategoryProvider));
      return;
    }
    setState(() {
      _isLoading = true;
      _suggestions = [];
    });
    final service = ref.read(youtubeServiceProvider);
    final results = await service.searchVideos(trimmed);
    if (!mounted) return;
    setState(() {
      _videos = results.isNotEmpty ? results : YouTubeService.fallbackVideos;
      _isLoading = false;
    });
  }

  void _onSearchChanged(String val) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 260), () async {
      if (!mounted) return;
      if (val.trim().isEmpty) {
        setState(() => _suggestions = []);
        return;
      }
      final s = await ref.read(youtubeServiceProvider).getSearchSuggestions(val);
      if (mounted && _isSearching) {
        setState(() => _suggestions = s);
      }
    });
  }

  void _openVideo(YouTubeVideoItem video, {bool startInMiniPlayer = false}) {
    HapticFeedback.lightImpact();
    // Pause music player when opening a YouTube video
    ref.read(musicPlayerProvider.notifier).pause();
    ref.read(activeYouTubeVideoProvider.notifier).state = video;
    ref.read(isYouTubePlayerExpandedProvider.notifier).state = !startInMiniPlayer;
    ref.read(ytExpandProgressProvider.notifier).state = startInMiniPlayer ? 0.0 : 1.0;
  }

  Future<void> _openGoogleSignIn() async {
    final ok = await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(builder: (_) => const YtMusicSignInScreen()),
    );
    if (ok == true && mounted) {
      await ref.read(youtubeServiceProvider).ensureFreshCookies();
      _loadFeed(ref.read(selectedYouTubeCategoryProvider));
    }
  }

  void _showAccountSheet() {
    final auth = ref.read(ytMusicAuthProvider);
    final isSignedIn = auth.isSignedIn || ref.read(youtubeServiceProvider).isSignedIn;
    final accountName = auth.account?.name ?? (isSignedIn ? 'Google Account' : 'Not Signed In');
    final accountHandle =
        auth.account?.handle ?? (isSignedIn ? 'Synced with YouTube & Music' : 'Sign in to load your subscriptions & watch history');

    showFrostedGlassSheet(
      context: context,
      title: 'YouTube Account',
      children: [
        _GlassSheetOptionPill(
          icon: isSignedIn ? Icons.verified_user_rounded : Icons.account_circle_outlined,
          iconColor: isSignedIn ? Colors.greenAccent : null,
          title: accountName,
          subtitle: accountHandle,
          trailingText: isSignedIn ? 'Active' : 'Sign In',
          onTap: () {
            Navigator.pop(context);
            if (!isSignedIn) {
              _openGoogleSignIn();
            }
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.subscriptions_rounded,
          title: 'Your Subscriptions',
          subtitle: 'Load latest uploads from channels you subscribe to',
          onTap: () {
            Navigator.pop(context);
            ref.read(selectedYouTubeCategoryProvider.notifier).state = 'Subscribed';
            _loadFeed('Subscribed');
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.history_rounded,
          title: 'Watched History',
          subtitle: 'Videos your Google account has watched',
          onTap: () {
            Navigator.pop(context);
            ref.read(selectedYouTubeCategoryProvider.notifier).state = 'Watched';
            _loadFeed('Watched');
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.thumb_up_alt_rounded,
          title: 'Liked Videos',
          subtitle: 'Videos liked on your Google account',
          onTap: () {
            Navigator.pop(context);
            ref.read(selectedYouTubeCategoryProvider.notifier).state = 'Liked';
            _loadFeed('Liked');
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.sync_rounded,
          title: isSignedIn ? 'Refresh Account Feed' : 'Sign in with Google',
          subtitle: isSignedIn
              ? 'Re-sync subscriptions, history & playlists'
              : 'Sync your Google account across YouTube & Music',
          onTap: () async {
            Navigator.pop(context);
            if (isSignedIn) {
              await ref.read(youtubeServiceProvider).ensureFreshCookies();
              _loadFeed(ref.read(selectedYouTubeCategoryProvider));
            } else {
              _openGoogleSignIn();
            }
          },
        ),
      ],
    );
  }

  void _showVideoThreeDotSheet(YouTubeVideoItem video) {
    final isSaved = ref.read(savedYouTubeVideosProvider).contains(video.videoId);
    final isLiked = ref.read(likedYouTubeVideosProvider).contains(video.videoId);


    showFrostedGlassSheet(
      context: context,
      title: video.title,
      headerSubtitle: Text(
        '${video.channelName} · ${video.viewCountText}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      children: [
        _GlassSheetOptionPill(
          icon: Icons.play_circle_fill_rounded,
          title: 'Play Video (Up to 4K UHD)',
          subtitle: 'Open in ad-free fullscreen player',
          onTap: () {
            Navigator.pop(context);
            _openVideo(video);
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.picture_in_picture_alt_rounded,
          title: 'Play in Floating MiniPlayer',
          subtitle: 'Keep browsing while watching in corner window',
          onTap: () {
            Navigator.pop(context);
            _openVideo(video, startInMiniPlayer: true);
          },
        ),
        _GlassSheetOptionPill(
          icon: isSaved ? Icons.watch_later_rounded : Icons.watch_later_outlined,
          title: isSaved ? 'Remove from Watch Later' : 'Save to Watch Later',
          subtitle: 'Bookmark this video in your library',
          trailingText: isSaved ? 'Saved' : null,
          onTap: () {
            ref.read(savedYouTubeVideosProvider.notifier).toggle(video.videoId);
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  isSaved ? 'Removed from Watch Later' : 'Saved to Watch Later',
                ),
                behavior: SnackBarBehavior.floating,
              ),
            );
          },
        ),
        _GlassSheetOptionPill(
          icon: isLiked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
          title: isLiked ? 'Liked Video' : 'Like Video',
          subtitle: 'Add to your liked videos',
          onTap: () {
            ref.read(likedYouTubeVideosProvider.notifier).toggle(video.videoId);
            Navigator.pop(context);
          },
        ),
        YouTubeSubscriptionButton(videoId: video.videoId),
        _GlassSheetOptionPill(
          icon: Icons.share_rounded,
          title: 'Share Video',
          subtitle: 'Copy https://youtu.be/${video.videoId}',
          onTap: () {
            Clipboard.setData(
              ClipboardData(text: 'https://youtu.be/${video.videoId}'),
            );
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Video link copied to clipboard'),
                behavior: SnackBarBehavior.floating,
              ),
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedCategory = ref.watch(selectedYouTubeCategoryProvider);
    final auth = ref.watch(ytMusicAuthProvider);
    final isSignedIn = auth.isSignedIn || ref.read(youtubeServiceProvider).isSignedIn;

    // Reload automatically when Google sign-in state changes
    ref.listen<YtMusicAuthState>(ytMusicAuthProvider, (prev, next) {
      if (prev?.cookie != next.cookie) {
        _loadFeed(ref.read(selectedYouTubeCategoryProvider));
      }
    });

    final bgColor = isDark ? Colors.black : const Color(0xFFF7F7FA);
    final textColor = isDark ? Colors.white : Colors.black;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // ── Top AppBar matching Screenshot 2 ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: _isSearching
                  ? _buildSearchBar(isDark, textColor)
                  : Row(
                      children: [
                        // Red rounded-square YouTube play badge + Bold Title (Screenshot 2)
                        Container(
                          width: 36,
                          height: 28,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE52D27),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'YouTube',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.6,
                            color: textColor,
                          ),
                        ),
                        const Spacer(),
                        // Circular dark glass Search button (Screenshot 2)
                        Pressable(
                          onTap: () {
                            setState(() => _isSearching = true);
                            Future.microtask(() => _searchFocus.requestFocus());
                          },
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06),
                            ),
                            child: Icon(
                              Icons.search_rounded,
                              color: textColor,
                              size: 22,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        // Circular Google Account Avatar button (Screenshot 2)
                        Pressable(
                          onTap: _showAccountSheet,
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isSignedIn
                                  ? const Color(0xFF264653)
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : Colors.black.withValues(alpha: 0.08)),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.18)
                                    : Colors.black.withValues(alpha: 0.12),
                                width: 1.4,
                              ),
                            ),
                            child: ClipOval(
                              child: auth.account?.photoUrl != null
                                  ? CachedNetworkImage(
                                      imageUrl: auth.account!.photoUrl!,
                                      fit: BoxFit.cover,
                                      errorWidget: (_, _, _) => Center(
                                        child: Text(
                                          (auth.account?.name ?? 'G')[0].toUpperCase(),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 16,
                                          ),
                                        ),
                                      ),
                                    )
                                  : Center(
                                      child: Text(
                                        isSignedIn
                                            ? (auth.account?.name ?? 'G')[0].toUpperCase()
                                            : 'G',
                                        style: TextStyle(
                                          color: isDark ? Colors.white : Colors.black87,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),

            // ── Category Filter Chips matching Screenshot 2 (`All`, `Today`, `Videos`, `Subscribed`, ...) ──
            SizedBox(
              height: 42,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                itemCount: _categories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final cat = _categories[index];
                  final isSelected = cat == selectedCategory && !_isSearching;
                  return Pressable(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      ref.read(selectedYouTubeCategoryProvider.notifier).state = cat;
                      if (_isSearching) {
                        setState(() {
                          _isSearching = false;
                          _suggestions = [];
                        });
                      }
                      _loadFeed(cat);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? (isDark ? Colors.white : Colors.black)
                            : (isDark
                                ? const Color(0xFF1E1E22)
                                : Colors.black.withValues(alpha: 0.07)),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        cat,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: isSelected
                              ? (isDark ? Colors.black : Colors.white)
                              : (isDark ? Colors.white : Colors.black87),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            const SizedBox(height: 8),

            // ── Live Autocomplete Suggestions or Video Feed ──
            if (_isSearching && _suggestions.isNotEmpty)
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  itemCount: _suggestions.length,
                  itemBuilder: (context, index) {
                    final s = _suggestions[index];
                    return ListTile(
                      leading: Icon(
                        Icons.search_rounded,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                      title: Text(
                        s,
                        style: TextStyle(
                          color: textColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      trailing: Icon(
                        Icons.north_west_rounded,
                        size: 18,
                        color: isDark ? Colors.white38 : Colors.black38,
                      ),
                      onTap: () {
                        _searchController.text = s;
                        _searchFocus.unfocus();
                        _performSearch(s);
                      },
                    );
                  },
                ),
              )
            else
              Expanded(
                child: _isLoading
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: Color(0xFFE52D27),
                          strokeWidth: 2.8,
                        ),
                      )
                    : RefreshIndicator(
                        color: const Color(0xFFE52D27),
                        onRefresh: () => _isSearching &&
                                _searchController.text.trim().isNotEmpty
                            ? _performSearch(_searchController.text)
                            : _loadFeed(selectedCategory),
                        child: ListView.builder(
                          cacheExtent: 700,
                          padding: const EdgeInsets.only(bottom: 150),
                          itemCount: _videos.length,
                          itemBuilder: (context, index) {
                            final video = _videos[index];
                            return RepaintBoundary(
                              child: _YouTubeFeedCard(
                                video: video,
                                isDark: isDark,
                                onTap: () => _openVideo(video),
                                onMoreTap: () => _showVideoThreeDotSheet(video),
                              ),
                            );
                          },
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar(bool isDark, Color textColor) {
    return Row(
      children: [
        IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: textColor),
          onPressed: () {
            setState(() {
              _isSearching = false;
              _suggestions = [];
              _searchController.clear();
            });
            _loadFeed(ref.read(selectedYouTubeCategoryProvider));
          },
        ),
        Expanded(
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.09)
                  : Colors.black.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(21),
            ),
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
              style: TextStyle(color: textColor, fontSize: 15),
              textInputAction: TextInputAction.search,
              onChanged: _onSearchChanged,
              onSubmitted: _performSearch,
              decoration: InputDecoration(
                hintText: 'Search YouTube (4K, channels, songs)...',
                hintStyle: TextStyle(
                  color: isDark ? Colors.white38 : Colors.black38,
                  fontSize: 14.5,
                ),
                border: InputBorder.none,
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.clear_rounded,
                          size: 18,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _suggestions = []);
                        },
                      )
                    : null,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Edge-to-Edge YouTube Feed Video Card matching Screenshot 2.
class _YouTubeFeedCard extends StatelessWidget {
  final YouTubeVideoItem video;
  final bool isDark;
  final VoidCallback onTap;
  final VoidCallback onMoreTap;

  const _YouTubeFeedCard({
    required this.video,
    required this.isDark,
    required this.onTap,
    required this.onMoreTap,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = isDark ? Colors.white : Colors.black;
    final subColor = isDark ? Colors.white60 : Colors.black54;

    final metaParts = <String>[
      video.channelName,
      if (video.viewCountText.isNotEmpty) video.viewCountText,
      if (video.publishedTimeText.isNotEmpty) video.publishedTimeText,
    ];

    return Pressable(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Edge-to-Edge 16:9 Thumbnail with Duration Badge (Screenshot 2)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CachedNetworkImage(
                    imageUrl: video.thumbnailUrl,
                    fit: BoxFit.cover,
                    placeholder: (_, _) => Container(
                      color: isDark ? const Color(0xFF141418) : Colors.black12,
                    ),
                    errorWidget: (_, _, _) => Container(
                      color: isDark ? const Color(0xFF141418) : Colors.black12,
                      child: const Icon(
                        Icons.play_circle_outline_rounded,
                        color: Colors.white38,
                        size: 42,
                      ),
                    ),
                  ),
                  if (video.durationText.isNotEmpty)
                    Positioned(
                      right: 10,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: video.isLive
                              ? const Color(0xFFE52D27)
                              : Colors.black.withValues(alpha: 0.82),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          video.durationText,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Metadata Row + 3-Dot Button (Screenshot 2)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 6, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Channel Avatar
                  CircleAvatar(
                    radius: 19,
                    backgroundColor: isDark ? Colors.white12 : Colors.black12,
                    backgroundImage: video.channelAvatarUrl != null
                        ? CachedNetworkImageProvider(video.channelAvatarUrl!)
                        : null,
                    child: video.channelAvatarUrl == null
                        ? Text(
                            video.channelName.isNotEmpty
                                ? video.channelName[0].toUpperCase()
                                : 'Y',
                            style: TextStyle(
                              color: textColor,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: textColor,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          metaParts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: subColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: isDark ? Colors.white70 : Colors.black54,
                      size: 20,
                    ),
                    onPressed: onMoreTap,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// Seamless Draggable YouTube Player Overlay (Fullscreen <-> Floating PiP Corner Window)
// ============================================================================

class YouTubeDraggablePlayerOverlay extends ConsumerStatefulWidget {
  final double bottomNavOffset;

  const YouTubeDraggablePlayerOverlay({
    super.key,
    required this.bottomNavOffset,
  });

  @override
  ConsumerState<YouTubeDraggablePlayerOverlay> createState() =>
      _YouTubeDraggablePlayerOverlayState();
}

class _YouTubeDraggablePlayerOverlayState
    extends ConsumerState<YouTubeDraggablePlayerOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _expandController;

  // Single media_kit Player instance (prevents multi-Player AudioTrack/MediaCodec contention!)
  Player? _videoPlayer;
  VideoController? _videoController;

  StreamSubscription? _posSub;
  StreamSubscription? _durSub;
  StreamSubscription? _playingSub;
  StreamSubscription? _bufferingSub;
  StreamSubscription? _completedSub;

  YouTubeVideoItem? _loadedVideo;
  YouTubeResolvedVideo? _resolvedData;
  YouTubeWatchNextData? _watchNextData;
  YouTubeQualityStream? _selectedQuality;
  YouTubeAudioTrack? _selectedAudioTrack;

  bool _isResolving = false;
  bool _hasError = false;
  bool _isPlaying = false;
  bool _isBuffering = false;
  bool _showControls = true;
  bool _isFullscreen = false;
  bool _isLooping = false;
  bool _autoplayNext = true;
  bool _captionsEnabled = false;
  BoxFit _videoFit = BoxFit.contain;
  double _videoZoom = 1.0;
  double _playbackSpeed = 1.0;

  Duration _position = Duration.zero;
  final ValueNotifier<Duration> _positionNotifier = ValueNotifier<Duration>(Duration.zero);
  bool _isScrubbingSlider = false;
  Duration _duration = const Duration(minutes: 3);
  Timer? _hideControlsTimer;
  Timer? _startupTimer;
  Timer? _progressTimer;
  bool _opening = false;
  StreamSubscription<String>? _errorSub;
  int _attempt = 0;
  int _loadGeneration = 0;
  bool _triedAlternateTransport = false;
  bool _usingProxy = false;
  Duration? _requestedPosition;
  bool _awaitingPlayback = false;
  bool _manualQuality = false;
  bool _reResolvedMidStream = false;
  final _triedStreams = <String>{};

  static const _pip = MethodChannel('com.aniwhere/youtube_pip');
  final GlobalKey _videoWidgetKey = GlobalKey();
  DateTime _lastMediaSync = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSeekAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _setPipEligible(bool playing) async {
    if (!Platform.isAndroid) return;
    try {
      await _pip.invokeMethod<void>('playing', playing);
    } on MissingPluginException {
      // Widget tests and builds without the Android host.
    } on PlatformException {
      // The device may disable picture-in-picture.
    }
  }

  Future<void> _syncMediaNotification({bool force = false}) async {
    if (!Platform.isAndroid) return;
    final video = _loadedVideo;
    if (video == null) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastMediaSync).inMilliseconds < 900) return;
    _lastMediaSync = now;
    try {
      await _pip.invokeMethod<void>('updateMedia', {
        'title': video.title,
        'artist': video.channelName,
        'artUrl': video.thumbnailUrl,
        'isPlaying': _isPlaying,
        'position': _position.inMilliseconds,
        'duration': _duration.inMilliseconds,
      });
    } on MissingPluginException {
      // Widget tests and builds without the Android host.
    } on PlatformException {
      // Notification unavailable.
    }
  }

  Future<void> _stopMediaNotification() async {
    if (!Platform.isAndroid) return;
    try {
      await _pip.invokeMethod<void>('stopMedia');
    } on MissingPluginException {
      // Ignore in widget tests.
    } on PlatformException {
      // Ignore.
    }
  }

  void _streamFailed(int attempt) {
    if (!mounted || attempt != _attempt || _loadedVideo == null || _hasError) return;
    _startupTimer?.cancel();
    final selected = _selectedQuality;
    _progressTimer?.cancel();
    final resume = _awaitingPlayback ? _requestedPosition : _position;
    _requestedPosition = resume;
    final isMidStreamFailure = resume != null && resume > const Duration(seconds: 15);
    if (!isMidStreamFailure &&
        selected != null &&
        !selected.isHls &&
        !_triedAlternateTransport) {
      _openQualityStream(selected, resumeAt: resume, manual: _manualQuality,
          useProxy: !_usingProxy);
      return;
    }
    if (!_manualQuality) {
      final choices = _resolvedData?.qualities ?? const <YouTubeQualityStream>[];
      final ordered = <YouTubeQualityStream>[
        if (isMidStreamFailure) ...choices.where((q) => q.isHls),
        ...choices.where((q) => !q.isMuxed && !q.isHls && q.height >= 720 && q.height <= 1080),
        ...choices.where((q) => !q.isMuxed && !q.isHls && q.height < 720),
        if (!isMidStreamFailure) ...choices.where((q) => q.isHls),
        ...choices.where((q) => q.isMuxed),
        ...choices,
      ];
      for (final next in ordered) {
        if (!_triedStreams.contains(next.videoUrl) && _triedStreams.length < 4) {
          _openQualityStream(next, resumeAt: resume);
          return;
        }
      }
    }
    final activeVideo = _loadedVideo;
    if (!_reResolvedMidStream &&
        activeVideo != null &&
        resume != null &&
        resume > const Duration(seconds: 15)) {
      _reResolvedMidStream = true;
      final generation = _loadGeneration;
      final retryAttempt = ++_attempt;
      setState(() => _isBuffering = true);
      ref.read(youtubeServiceProvider).resolveVideo(activeVideo).then((fresh) {
        if (!mounted ||
            generation != _loadGeneration ||
            retryAttempt != _attempt ||
            _loadedVideo?.videoId != activeVideo.videoId) {
          return;
        }
        if (fresh.qualities.isEmpty) {
          setState(() {
            _hasError = true;
            _isBuffering = false;
            _isResolving = false;
          });
          return;
        }
        _triedStreams.clear();
        setState(() {
          _resolvedData = fresh;
          if (fresh.audioTracks.isNotEmpty) {
            _selectedAudioTrack = fresh.audioTracks.first;
          }
        });
        final adaptive = fresh.qualities.where((q) => !q.isMuxed && !q.isHls).toList();
        final pick = adaptive.firstWhere(
          (q) => q.height == (_selectedQuality?.height ?? 720),
          orElse: () => adaptive.firstWhere(
            (q) => q.height >= 720 && q.height <= 1080,
            orElse: () => adaptive.isNotEmpty ? adaptive.first : fresh.qualities.first,
          ),
        );
        _openQualityStream(pick, resumeAt: resume, manual: _manualQuality);
      }).catchError((_) {
        if (!mounted || retryAttempt != _attempt) return;
        setState(() {
          _hasError = true;
          _isBuffering = false;
          _isResolving = false;
        });
      });
      return;
    }
    _attempt++;
    _awaitingPlayback = false;
    _videoPlayer?.pause();
    setState(() {
      _hasError = true;
      _isBuffering = false;
      _isResolving = false;
    });
  }

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      _pip.setMethodCallHandler((call) async {
        if (!mounted) return;
        if (call.method == 'modeChanged') {
          final inPip = call.arguments == true;
          ref.read(youtubeSystemPipProvider.notifier).state = inPip;
          if (inPip && _showControls) {
            setState(() => _showControls = false);
          }
        } else if (call.method == 'mediaAction') {
          final map = call.arguments as Map?;
          final action = map?['action']?.toString();
          switch (action) {
            case 'play':
              await _videoPlayer?.play();
              await _syncMediaNotification(force: true);
              break;
            case 'pause':
              await _videoPlayer?.pause();
              await _syncMediaNotification(force: true);
              break;
            case 'seek':
              final arg = map?['arg'] as Map?;
              final posMs = (arg?['position'] as num?)?.toInt();
              if (posMs != null) {
                await _videoPlayer?.seek(Duration(milliseconds: posMs));
                await _syncMediaNotification(force: true);
              }
              break;
            case 'next':
              final nextVid = _watchNextData?.relatedVideos.isNotEmpty == true
                  ? _watchNextData!.relatedVideos.first
                  : null;
              if (nextVid != null && mounted) {
                ref.read(activeYouTubeVideoProvider.notifier).state = nextVid;
              }
              break;
            case 'previous':
              await _videoPlayer?.seek(Duration.zero);
              await _syncMediaNotification(force: true);
              break;
          }
        }
      });
    }
    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: 1.0,
    )..addListener(() {
        setState(() {});
        final v = _expandController.value.clamp(0.0, 1.0);
        if ((ref.read(ytExpandProgressProvider) - v).abs() > 0.04 ||
            v == 0.0 ||
            v == 1.0) {
          Future.microtask(() {
            if (mounted) {
              ref.read(ytExpandProgressProvider.notifier).state = v;
            }
          });
        }
      });
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _startupTimer?.cancel();
    _progressTimer?.cancel();
    _setPipEligible(false);
    _stopMediaNotification();
    if (Platform.isAndroid) _pip.setMethodCallHandler(null);
    _disposePlayer();
    _positionNotifier.dispose();
    _expandController.dispose();
    super.dispose();
  }

  void _watchForStartup() {
    _startupTimer?.cancel();
    final attempt = _attempt;
    _startupTimer = Timer(
      Duration(seconds: _usingProxy ? 20 : 12),
      () => _streamFailed(attempt),
    );
  }

  void _watchForStall() {
    _progressTimer?.cancel();
    if (!_isPlaying || _awaitingPlayback || _hasError || _loadedVideo == null) return;
    final attempt = _attempt;
    _progressTimer = Timer(const Duration(seconds: 25), () => _streamFailed(attempt));
  }

  Future<void> _seekTo(Duration target) async {
    final maxDur = _duration > Duration.zero ? _duration : const Duration(hours: 12);
    final clamped = target < Duration.zero
        ? Duration.zero
        : (target > maxDur ? maxDur : target);
    _lastSeekAt = DateTime.now();
    _position = clamped;
    _positionNotifier.value = clamped;
    _progressTimer?.cancel();
    await _videoPlayer?.seek(clamped);
    _watchForStall();
    _syncMediaNotification(force: true);
    _scheduleHideControls();
  }

  void _ensurePlayerInitialized() {
    if (_videoPlayer != null) return;
    _videoPlayer = Player();
    _videoController = VideoController(_videoPlayer!);

    _posSub = _videoPlayer!.stream.position.listen((pos) {
      if (!mounted || _opening || _hasError || _isResolving || _loadedVideo == null) return;
      if (pos > Duration.zero && pos != _position) {
        _awaitingPlayback = false;
        _startupTimer?.cancel();
        _watchForStall();
      }
      _position = pos;
      if (!_isScrubbingSlider) {
        _positionNotifier.value = pos;
      }
      _syncMediaNotification();
    });
    _errorSub = _videoPlayer!.stream.error.listen((_) {
      // mpv also reports failed reads ahead of the playhead. Keep playing
      // buffered media and let the progress timer detect an actual stall.
      if (_awaitingPlayback && !_opening && !_isResolving && _selectedQuality != null) {
        _streamFailed(_attempt);
      }
    });
    _durSub = _videoPlayer!.stream.duration.listen((dur) {
      if (mounted && dur.inSeconds > 0) {
        setState(() => _duration = dur);
        _syncMediaNotification(force: true);
      }
    });
    _playingSub = _videoPlayer!.stream.playing.listen((playing) {
      if (mounted) {
        setState(() => _isPlaying = playing);
        if (_awaitingPlayback && !_opening && !_hasError && !_isResolving && _loadedVideo != null) {
          if (playing) {
            _watchForStartup();
          } else {
            _startupTimer?.cancel();
          }
        }
        _watchForStall();
        _setPipEligible(playing && _loadedVideo != null && !_hasError);
        _syncMediaNotification(force: true);
      }
    });
    _bufferingSub = _videoPlayer!.stream.buffering.listen((buf) {
      if (mounted) setState(() => _isBuffering = buf);
    });
    _completedSub = _videoPlayer!.stream.completed.listen((done) {
      if (done && mounted && !_opening && !_hasError && !_isResolving && _loadedVideo != null) {
        if (DateTime.now().difference(_lastSeekAt).inSeconds < 4) {
          return;
        }
        _progressTimer?.cancel();
        final duration = _videoPlayer!.state.duration;
        if (duration - _position > const Duration(seconds: 5)) {
          _streamFailed(_attempt);
          return;
        }
        if (_isLooping) {
          _videoPlayer?.seek(Duration.zero);
          _videoPlayer?.play();
        } else if (_autoplayNext &&
            _watchNextData?.relatedVideos.isNotEmpty == true) {
          final nextVid = _watchNextData!.relatedVideos.first;
          ref.read(activeYouTubeVideoProvider.notifier).state = nextVid;
        }
      }
    });
  }

  void _disposePlayer() {
    _errorSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playingSub?.cancel();
    _bufferingSub?.cancel();
    _completedSub?.cancel();
    _videoPlayer?.dispose();
    _videoPlayer = null;
    _videoController = null;
  }

  Future<void> _loadAndPlayVideo(YouTubeVideoItem video) async {
    final generation = ++_loadGeneration;
    final load = ++_attempt;
    _startupTimer?.cancel();
    _manualQuality = false;
    _reResolvedMidStream = false;
    _opening = false;
    _progressTimer?.cancel();
    _triedStreams.clear();
    _awaitingPlayback = true;
    _loadedVideo = video;
    _selectedAudioTrack = null;
    _position = Duration.zero;
    _positionNotifier.value = Duration.zero;
    setState(() {
      _isResolving = true;
      _hasError = false;
      _resolvedData = null;
      _watchNextData = null;
      _selectedQuality = null;
      _position = Duration.zero;
      _duration = Duration(seconds: video.estimatedDurationSeconds);
    });

    try {
      _ensurePlayerInitialized();
      await _videoPlayer?.stop();
    } catch (_) {
      _streamFailed(load);
      return;
    }
    if (!mounted || load != _attempt) return;

    final service = ref.read(youtubeServiceProvider);

    // Fetch comments and recommendations in background without delaying video start
    service.fetchWatchNextAndComments(
      videoId: video.videoId,
      channelName: video.channelName,
      title: video.title,
    ).then((data) {
      if (mounted && _loadedVideo?.videoId == video.videoId) {
        setState(() => _watchNextData = data);
      }
    });

    // If video is already downloaded offline, play the local file immediately
    final offline = ref.read(youtubeDownloadsProvider).findById(video.videoId);
    if (offline != null) {
      _ensurePlayerInitialized();
      if (_videoPlayer != null) {
        setState(() {
          _isResolving = false;
          _hasError = false;
          _awaitingPlayback = true;
        });
        try {
          if (_videoPlayer!.platform is NativePlayer) {
            final np = _videoPlayer!.platform as NativePlayer;
            if (offline.audioPath != null && offline.audioPath!.isNotEmpty) {
              await np.setProperty('audio-file', offline.audioPath!);
            } else {
              await np.setProperty('audio-file', '');
            }
          }
          await _videoPlayer!.open(Media(offline.filePath), play: true);
          _setPipEligible(true);
          _scheduleHideControls();
        } catch (_) {}
      }
      // Still resolve qualities in background so user can switch/download other resolutions
      service.resolveVideo(video, onAvailable: (data) {
        if (mounted && generation == _loadGeneration && _loadedVideo?.videoId == video.videoId) {
          setState(() => _resolvedData = data);
        }
      }).catchError((_) => YouTubeResolvedVideo(
            videoId: video.videoId,
            title: video.title,
            channelName: video.channelName,
            viewCountText: video.viewCountText,
            description: '',
            qualities: const [],
          ));
      return;
    }

    void accept(YouTubeResolvedVideo data) {
      if (!mounted || generation != _loadGeneration || _loadedVideo?.videoId != video.videoId) return;
      setState(() {
        _resolvedData = data;
        if (_selectedAudioTrack == null && data.audioTracks.isNotEmpty) {
          _selectedAudioTrack = data.audioTracks.first;
        }
      });
      if (data.qualities.isEmpty || _selectedQuality != null) return;
      final adaptive = data.qualities.where((q) => !q.isMuxed && !q.isHls).toList();
      final first = adaptive.firstWhere(
        (q) => q.height == 720,
        orElse: () => adaptive.firstWhere(
          (q) => q.height == 1080,
          orElse: () => adaptive.isNotEmpty
              ? adaptive.firstWhere((q) => q.height <= 1080, orElse: () => adaptive.first)
              : data.qualities.first,
        ),
      );
      setState(() => _isResolving = false);
      _openQualityStream(first);
      _scheduleHideControls();
    }

    try {
      final data = await service.resolveVideo(video, onAvailable: accept)
          .timeout(const Duration(seconds: 22));
      accept(data);
      if (data.qualities.isEmpty) _streamFailed(load);
    } catch (_) {
      _streamFailed(load);
    }

  }

  Future<void> _openQualityStream(
    YouTubeQualityStream stream, {
    Duration? resumeAt,
    bool manual = false,
    bool? useProxy,
  }) async {
    if (_videoPlayer == null) return;
    _manualQuality = manual;
    _triedAlternateTransport = useProxy != null;
    _usingProxy = useProxy ?? !stream.isHls;
    _opening = true;
    _progressTimer?.cancel();
    _requestedPosition = resumeAt;
    final attempt = ++_attempt;
    _triedStreams.add(stream.videoUrl);
    _awaitingPlayback = true;
    _watchForStartup();
    try {
      setState(() {
        _selectedQuality = stream;
        _isBuffering = true;
        _hasError = false;
      });

      String playUrl = stream.videoUrl;
      // Route through local chunking proxy for all non-HLS streams so seeking
      // never hits YouTube CDN's HTTP 403 on open-ended Range requests.
      if (!stream.isMuxed) {
        var videoUrl = stream.videoUrl;
        final activeTrack = _selectedAudioTrack;
        var audioUrl = activeTrack?.audioUrl ?? stream.audioUrl!;
        final audioLen = activeTrack?.audioLength ?? stream.audioLength;
        final audioMime = activeTrack?.mimeType ?? stream.audioMimeType;
        final audioUa = (activeTrack != null && activeTrack.userAgent.isNotEmpty)
            ? activeTrack.userAgent
            : stream.userAgent;
        if (_usingProxy) {
          videoUrl = await YouTubeStreamProxy().getProxyUrl(
            remoteUrl: videoUrl, userAgent: stream.userAgent,
            totalLength: stream.contentLength, mimeType: stream.mimeType,
          );
          audioUrl = await YouTubeStreamProxy().getProxyUrl(
            remoteUrl: audioUrl, userAgent: audioUa,
            totalLength: audioLen, mimeType: audioMime,
          );
        }
        String edlSource(String url) => '%${utf8.encode(url).length}%$url';
        playUrl = 'edl://!no_clip;${edlSource(videoUrl)};!new_stream;!no_clip;${edlSource(audioUrl)}';
      } else if (_usingProxy) {
        playUrl = await YouTubeStreamProxy().getProxyUrl(
          remoteUrl: stream.videoUrl,
          userAgent: stream.userAgent,
          totalLength: stream.contentLength,
          mimeType: stream.mimeType,
        );
      }

      if (!mounted || attempt != _attempt) return;
      await _videoPlayer!.open(
        Media(
          playUrl,
          start: resumeAt,
          httpHeaders: {
            'User-Agent': stream.userAgent,
          },
        ),
        play: true,
      );

      if (!mounted || attempt != _attempt) return;
      _opening = false;
      await _videoPlayer!.setRate(_playbackSpeed);

    } catch (_) {
      _streamFailed(attempt);
    }
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleHideControls();
  }

  void _minimizeToMiniPlayer() {
    if (_isFullscreen) {
      _exitFullscreen();
    }
    ref.read(isYouTubePlayerExpandedProvider.notifier).state = false;
    _expandController.animateTo(0.0, curve: Curves.easeOutCubic);
  }

  void _expandToFullPlayer() {
    ref.read(isYouTubePlayerExpandedProvider.notifier).state = true;
    _expandController.animateTo(1.0, curve: Curves.easeOutCubic);
  }

  void _closePlayer() {
    if (_isFullscreen) {
      _exitFullscreen();
    }
    _videoPlayer?.stop();
    _loadedVideo = null;
    ref.read(activeYouTubeVideoProvider.notifier).state = null;
    ref.read(ytExpandProgressProvider.notifier).state = 0.0;
  }

  void _toggleFullscreen() {
    if (_isFullscreen) {
      _exitFullscreen();
    } else {
      setState(() => _isFullscreen = true);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  void _exitFullscreen() {
    setState(() => _isFullscreen = false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  void _cycleAspectFit() {
    setState(() {
      if (_videoFit == BoxFit.contain) {
        _videoFit = BoxFit.cover;
      } else if (_videoFit == BoxFit.cover) {
        _videoFit = BoxFit.fill;
      } else {
        _videoFit = BoxFit.contain;
      }
    });
  }

  String get _aspectFitLabel {
    if (_videoFit == BoxFit.cover) return 'Zoom to fill';
    if (_videoFit == BoxFit.fill) return 'Stretch';
    return 'Fit to screen';
  }

  /// Shows the Frosted Glass "Playback Settings" Bottom Sheet matching Screenshot 3!
  void _showPlaybackSettingsSheet() {
    final currentQualityBadge = _selectedQuality?.badge ?? 'Auto';
    final state = _videoPlayer?.state;
    final decoded = state?.videoParams;
    final formatSummary = decoded?.w != null && decoded?.h != null
        ? '${decoded!.w} × ${decoded.h}'
        : _selectedQuality?.formatSummary ?? 'Waiting for video';
    final audio = state?.audioParams;
    final audioSummary = audio?.sampleRate == null ? 'Waiting for audio'
        : '${audio!.sampleRate} Hz · ${audio.channelCount ?? 0} channels';

    showFrostedGlassSheet(
      context: context,
      title: 'Playback Settings',
      children: [
        _GlassSheetOptionPill(
          icon: Icons.hd_rounded,
          title: 'Quality',
          trailingText: currentQualityBadge,
          onTap: () {
            Navigator.pop(context);
            _showQualityPickerSheet();
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.speed_rounded,
          title: 'Playback speed',
          trailingText: _playbackSpeed == 1.0
              ? 'Normal (1.0×)'
              : '$_playbackSpeed×',
          onTap: () {
            Navigator.pop(context);
            _showSpeedPickerSheet();
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.headphones_rounded,
          title: 'Audio track',
          trailingText: _selectedAudioTrack?.displayName ?? audioSummary,
          onTap: () {
            Navigator.pop(context);
            _showAudioTrackPickerSheet();
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.subtitles_rounded,
          title: 'Captions',
          trailingText: _captionsEnabled ? 'English (Auto)' : 'Off',
          onTap: () {
            setState(() => _captionsEnabled = !_captionsEnabled);
            Navigator.pop(context);
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.repeat_rounded,
          title: 'Loop video',
          trailingText: _isLooping ? 'On' : 'Off',
          onTap: () {
            setState(() => _isLooping = !_isLooping);
            Navigator.pop(context);
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.play_circle_filled_rounded,
          title: 'Autoplay',
          trailingText: _autoplayNext ? 'On' : 'Off',
          onTap: () {
            setState(() => _autoplayNext = !_autoplayNext);
            Navigator.pop(context);
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.crop_free_rounded,
          title: 'Video aspect',
          trailingText: _aspectFitLabel,
          onTap: () {
            _cycleAspectFit();
            Navigator.pop(context);
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.zoom_in_rounded,
          title: 'Video zoom',
          trailingText: '${_videoZoom.toStringAsFixed(1)}×',
          onTap: () {
            Navigator.pop(context);
            _showZoomPickerSheet();
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.devices_other_rounded,
          title: 'Default client',
          trailingText: YouTubeService.selectedSpoofClient.label,
          onTap: () {
            Navigator.pop(context);
            _showDefaultClientPickerSheet();
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.info_rounded,
          title: 'Video format',
          trailingText: formatSummary,
          onTap: () => Navigator.pop(context),
        ),
      ],
    );
  }

  void _showQualityPickerSheet() {
    final qualities = _resolvedData?.qualities ?? [];
    showFrostedGlassSheet(
      context: context,
      title: 'Video Quality (Up to 4K)',
      children: [
        if (qualities.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'Resolving available qualities...',
            ),
          )
        else
          ...qualities.map((q) {
            final isSel = _selectedQuality?.label == q.label &&
                _selectedQuality?.isMuxed == q.isMuxed;
            return _GlassSheetOptionPill(
              icon: q.height >= 2160
                  ? Icons.four_k_rounded
                  : (q.height >= 1080 ? Icons.hd_rounded : Icons.sd_rounded),
              title: q.label,
              subtitle: q.formatSummary,
              trailingText: q.badge,
              isSelected: isSel,
              onTap: () {
                Navigator.pop(context);
                _openQualityStream(q, resumeAt: _position, manual: true);
              },
            );
          }),
      ],
    );
  }

  void _showSpeedPickerSheet() {
    const speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    showFrostedGlassSheet(
      context: context,
      title: 'Playback Speed',
      children: speeds.map((s) {
        final isSel = (_playbackSpeed - s).abs() < 0.01;
        return _GlassSheetOptionPill(
          icon: Icons.speed_rounded,
          title: s == 1.0 ? 'Normal (1.0×)' : '$s×',
          isSelected: isSel,
          onTap: () {
            setState(() => _playbackSpeed = s);
            _videoPlayer?.setRate(s);
            Navigator.pop(context);
          },
        );
      }).toList(),
    );
  }

  void _showZoomPickerSheet() {
    const zooms = [1.0, 1.1, 1.25, 1.5, 1.75, 2.0];
    showFrostedGlassSheet(
      context: context,
      title: 'Video Zoom',
      children: zooms.map((z) {
        final isSel = (_videoZoom - z).abs() < 0.01;
        return _GlassSheetOptionPill(
          icon: Icons.zoom_in_rounded,
          title: '${z.toStringAsFixed(2)}×',
          isSelected: isSel,
          onTap: () {
            setState(() => _videoZoom = z);
            Navigator.pop(context);
          },
        );
      }).toList(),
    );
  }

  void _showDefaultClientPickerSheet() {
    final current = YouTubeService.selectedSpoofClient;
    showFrostedGlassSheet(
      context: context,
      title: 'Default client',
      children: YouTubeSpoofClient.values.map((client) {
        final isSelected = client == current;
        return _GlassSheetOptionPill(
          icon: isSelected ? Icons.check_rounded : Icons.smartphone_rounded,
          title: client.label,
          trailingText: isSelected ? 'Active' : '',
          onTap: () async {
            Navigator.pop(context);
            await YouTubeService.setSelectedSpoofClient(client);
            final active = _loadedVideo;
            if (mounted && active != null) {
              _loadAndPlayVideo(active);
            }
          },
        );
      }).toList(),
    );
  }

  void _showAudioTrackPickerSheet() {
    final tracks = _resolvedData?.audioTracks ?? [];
    if (tracks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Original video audio is active'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    showFrostedGlassSheet(
      context: context,
      title: 'Audio Language',
      children: tracks.map((t) {
        final isSelected = _selectedAudioTrack?.id == t.id ||
            (_selectedAudioTrack == null && tracks.first.id == t.id);
        return _GlassSheetOptionPill(
          icon: t.isOriginal ? Icons.record_voice_over_rounded : Icons.translate_rounded,
          title: t.displayName,
          subtitle: t.isOriginal ? 'Native video language' : 'Dubbed audio track',
          trailingText: isSelected ? 'Active' : '',
          onTap: () {
            Navigator.pop(context);
            setState(() => _selectedAudioTrack = t);
            final q = _selectedQuality;
            if (q != null && !q.isMuxed) {
              _openQualityStream(q, resumeAt: _position, manual: true);
            } else if (_resolvedData != null) {
              final adaptive = _resolvedData!.qualities.firstWhere(
                (item) => !item.isMuxed,
                orElse: () => _resolvedData!.qualities.first,
              );
              _openQualityStream(adaptive, resumeAt: _position, manual: true);
            }
          },
        );
      }).toList(),
    );
  }

  Future<void> _showDownloadVideoSheet(YouTubeVideoItem video) async {
    HapticFeedback.lightImpact();
    var qualities = _resolvedData?.qualities ?? [];
    if (qualities.isEmpty) {
      try {
        final resolved = await ref.read(youtubeServiceProvider).resolveVideo(video);
        if (mounted && _loadedVideo?.videoId == video.videoId) {
          setState(() => _resolvedData = resolved);
        }
        qualities = resolved.qualities;
      } catch (_) {}
    }

    if (!mounted) return;
    final downloadsState = ref.read(youtubeDownloadsProvider);
    final existing = downloadsState.findById(video.videoId);
    final isDownloading = downloadsState.isDownloading(video.videoId);
    final progress = downloadsState.progressByVideoId[video.videoId] ?? 0.0;
    final status = downloadsState.statusByVideoId[video.videoId] ?? '';

    if (qualities.isEmpty && existing == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Resolving video streams, try again in a moment...')),
      );
      return;
    }

    showFrostedGlassSheet(
      context: context,
      title: 'Download Video (Up to 4K)',
      children: [
        if (isDownloading)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(status, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: progress.clamp(0.0, 1.0),
                  color: const Color(0xFFE52D27),
                ),
              ],
            ),
          ),
        if (existing != null)
          _GlassSheetOptionPill(
            icon: Icons.delete_outline_rounded,
            title: 'Downloaded · ${existing.qualityLabel} (${existing.formattedSize})',
            subtitle: 'Tap to remove from Library downloads',
            onTap: () async {
              Navigator.pop(context);
              await ref.read(youtubeDownloadsProvider.notifier).deleteDownload(video.videoId);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Removed downloaded video')),
                );
              }
            },
          ),
        ...qualities.map((q) {
          final is4k = q.height >= 2160;
          final is2k = q.height >= 1440 && q.height < 2160;
          return _GlassSheetOptionPill(
            icon: is4k
                ? Icons.four_k_rounded
                : (is2k ? Icons.hd_rounded : Icons.download_rounded),
            title: is4k
                ? '${q.label} · Ultra HD'
                : (is2k ? '${q.label} · Quad HD' : q.label),
            subtitle: q.isMuxed ? 'MP4 · Video + Audio' : 'Adaptive HD · Merged MP4',
            onTap: () async {
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Downloading ${q.label} to Library...')),
              );
              try {
                await ref.read(youtubeDownloadsProvider.notifier).downloadVideo(
                      video: video,
                      quality: q,
                      resolvedTitle: _resolvedData?.title,
                      resolvedChannel: _resolvedData?.channelName,
                    );
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Saved ${q.label} to Library → Videos')),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Download failed: $e')),
                  );
                }
              }
            },
          );
        }),
      ],
    );
  }

  void _showCommentsSheet(BuildContext context) {
    final comments = _watchNextData?.comments ?? [];
    final countText = _watchNextData?.commentCountText.isNotEmpty == true
        ? _watchNextData!.commentCountText
        : (comments.isNotEmpty ? '${comments.length}' : '');

    final video = _loadedVideo;
    if (video == null) return;
    showFrostedGlassSheet(
      context: context,
      title: countText.isNotEmpty ? 'Comments · $countText' : 'Comments',
      children: [
        YouTubeCommentComposer(
          videoId: video.videoId,
          params: _watchNextData?.createCommentParams,
          onPosted: () async {
            final data = await ref.read(youtubeServiceProvider).fetchWatchNextAndComments(
              videoId: video.videoId, channelName: video.channelName, title: video.title);
            if (mounted && _loadedVideo?.videoId == video.videoId) {
              setState(() => _watchNextData = data);
            }
          },
        ),
        if (comments.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 36),
            child: Center(
              child: Text(
                'Loading or no comments available for this video.',
                style: TextStyle(fontSize: 13.5),
              ),
            ),
          )
        else
          ...comments.map(
            (c) => _CommentTile(
              comment: c,
              videoId: video.videoId,
              fallbackCreateParams: _watchNextData?.createCommentParams,
              onReplied: () async {
                final data = await ref.read(youtubeServiceProvider).fetchWatchNextAndComments(
                      videoId: video.videoId,
                      channelName: video.channelName,
                      title: video.title,
                    );
                if (mounted && _loadedVideo?.videoId == video.videoId) {
                  setState(() => _watchNextData = data);
                }
              },
            ),
          ),
      ],
    );
  }

  String _formatDuration(Duration d) {
    final totalSecs = d.inSeconds;
    if (totalSecs <= 0) return '0:00';
    final hrs = totalSecs ~/ 3600;
    final mins = (totalSecs % 3600) ~/ 60;
    final secs = totalSecs % 60;
    if (hrs > 0) {
      return '$hrs:${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    }
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final activeVideo = ref.watch(activeYouTubeVideoProvider);

    // Listen for video changes
    ref.listen<YouTubeVideoItem?>(activeYouTubeVideoProvider, (prev, next) {
      if (next != null && next.videoId != _loadedVideo?.videoId) {
        final shouldExpand = ref.read(isYouTubePlayerExpandedProvider);
        _expandController.value = shouldExpand ? 1.0 : 0.0;
        _loadAndPlayVideo(next);
      } else if (next == null) {
        _attempt++;
        _progressTimer?.cancel();
        _setPipEligible(false);
        _stopMediaNotification();
        _startupTimer?.cancel();
        _videoPlayer?.stop();
        _loadedVideo = null;
      }
    });

    // Listen for expand/minimize state changes
    ref.listen<bool>(isYouTubePlayerExpandedProvider, (prev, next) {
      if (next) {
        _expandController.animateTo(1.0, curve: Curves.easeOutCubic);
      } else {
        _expandController.animateTo(0.0, curve: Curves.easeOutCubic);
      }
    });

    // If activeVideo was set before first build, start loading it
    if (activeVideo != null && _loadedVideo?.videoId != activeVideo.videoId && !_isResolving) {
      Future.microtask(() {
        if (mounted && ref.read(activeYouTubeVideoProvider)?.videoId == activeVideo.videoId) {
          final shouldExpand = ref.read(isYouTubePlayerExpandedProvider);
          _expandController.value = shouldExpand ? 1.0 : 0.0;
          _loadAndPlayVideo(activeVideo);
        }
      });
    }

    if (activeVideo == null) {
      return const SizedBox.shrink();
    }

    final systemPip = ref.watch(youtubeSystemPipProvider);
    final mq = MediaQuery.of(context);
    final screenW = mq.size.width;
    final screenH = mq.size.height;
    final topPad = mq.padding.top;
    final t = _expandController.value.clamp(0.0, 1.0);

    // Floating PiP MiniPlayer geometry (bottom-right corner above bottom bar, matching Screenshot 2!)
    const miniW = 192.0;
    const miniH = 108.0;
    final miniLeft = screenW - miniW - 12.0;
    const miniRight = 12.0;
    final miniBottom = widget.bottomNavOffset + 4.0;
    final miniTop = screenH - miniBottom - miniH;

    final left = (systemPip || _isFullscreen) ? 0.0 : lerpDouble(miniLeft, 0.0, t)!;
    final right = (systemPip || _isFullscreen) ? 0.0 : lerpDouble(miniRight, 0.0, t)!;
    final top = (systemPip || _isFullscreen) ? 0.0 : lerpDouble(miniTop, 0.0, t)!;
    final bottom = (systemPip || _isFullscreen) ? 0.0 : lerpDouble(miniBottom, 0.0, t)!;
    final radius = (systemPip || _isFullscreen) ? 0.0 : lerpDouble(16.0, 0.0, t)!;

    // IMPORTANT: Positioned MUST be the direct outermost widget returned inside HomeScreen's Stack!
    return Positioned(
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      child: PopScope(
        canPop: _expandController.value < 0.2 && !_isFullscreen,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_isFullscreen) {
            _exitFullscreen();
          } else if (_expandController.value >= 0.2) {
            _minimizeToMiniPlayer();
          }
        },
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(radius),
            boxShadow: t < 0.95
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.55),
                      blurRadius: 22,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: GestureDetector(
            onVerticalDragUpdate: _isFullscreen ? null : (d) {
              _expandController.value = (_expandController.value -
                  d.delta.dy / (screenH - miniH)).clamp(0.0, 1.0);
            },
            onVerticalDragCancel: () {
              if (_expandController.value < 0.5) {
                _minimizeToMiniPlayer();
              } else {
                _expandToFullPlayer();
              }
            },
            onVerticalDragEnd: _isFullscreen ? null : (d) {
              final velocity = d.primaryVelocity ?? 0;
              if (_expandController.value == 0 && velocity > 600) {
                _closePlayer();
              } else if (velocity > 240 || (velocity >= -240 && _expandController.value < 0.5)) {
                _minimizeToMiniPlayer();
              } else {
                _expandToFullPlayer();
              }
            },
            child: Material(
            color: Colors.black,
            child: (!systemPip && t < 0.28)
                ? _buildFloatingPiPMiniPlayer(activeVideo)
                : _buildFullPlayerLayout(activeVideo, screenW, screenH, topPad, t, systemPip: systemPip),
          ),
          ),
        ),
      ),
    );
  }

  /// Floating Corner PiP MiniPlayer matching Screenshot 2:
  /// - Rounded video frame in the bottom-right corner above the bottom bar
  /// - Red progress bar along the bottom edge
  /// - Tap or swipe up to expand back to the full YouTube player!
  /// - Swipe down/right or tap `✕` to close.
  Widget _buildFloatingPiPMiniPlayer(YouTubeVideoItem video) {
    return Pressable(
      behavior: HitTestBehavior.opaque,
      onTap: _expandToFullPlayer,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_videoController != null && !_hasError && !_awaitingPlayback)
            Video(
              key: _videoWidgetKey,
              pauseUponEnteringBackgroundMode: false,
              controller: _videoController!,
              fit: BoxFit.cover,
              controls: NoVideoControls,
            )
          else
            CachedNetworkImage(
              imageUrl: video.thumbnailUrl,
              fit: BoxFit.cover,
            ),

          // Subtle top-right close & bottom-left pause buttons on mini window
          Positioned(
            top: 6,
            right: 6,
            child: Pressable(
              onTap: _closePlayer,
              child: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.55),
                ),
                child: const Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 8,
            right: 8,
            child: Pressable(
              onTap: () => _videoPlayer?.playOrPause(),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.55),
                ),
                child: Icon(
                  _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 17,
                  color: Colors.white,
                ),
              ),
            ),
          ),

          // Red progress line along bottom edge (matching Screenshot 2)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ValueListenableBuilder<Duration>(
              valueListenable: _positionNotifier,
              builder: (_, pos, _) {
                final p = _duration.inMilliseconds > 0
                    ? (pos.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0)
                    : 0.0;
                return LinearProgressIndicator(
                  value: p,
                  minHeight: 3.0,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFE52D27)),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Full YouTube Player Layout matching Screenshot 1!
  Widget _buildFullPlayerLayout(
    YouTubeVideoItem video,
    double screenW,
    double screenH,
    double topPad,
    double expandFactor, {
    bool systemPip = false,
  }) {
    if (_isFullscreen || systemPip) {
      return _buildVideoSurfaceWithGlassControls(
        video,
        isLandscapeFull: true,
        hideControls: systemPip,
      );
    }

    return Column(
      children: [
        SizedBox(height: topPad * expandFactor),
        // ── 16:9 Draggable Video Surface + Frosted Glass Controls (Screenshot 1) ──
        AspectRatio(
          aspectRatio: 16 / 9,
          child: _buildVideoSurfaceWithGlassControls(video, isLandscapeFull: false),
        ),

        // ── Scrollable Video Metadata, Channel, Actions, Comments & More Videos (Screenshot 1) ──
        Expanded(
          child: Opacity(
            opacity: ((expandFactor - 0.35) / 0.65).clamp(0.0, 1.0),
            child: _buildBelowVideoDetails(video),
          ),
        ),
      ],
    );
  }

  /// Video surface + Circular Frosted Glass Overlay Buttons + Bottom-edge Red Seekbar (Screenshot 1).
  Widget _buildVideoSurfaceWithGlassControls(
    YouTubeVideoItem video, {
    required bool isLandscapeFull,
    bool hideControls = false,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      onDoubleTapDown: (details) {
        final w = MediaQuery.of(context).size.width;
        if (details.localPosition.dx < w / 2) {
          _seekTo(_position - const Duration(seconds: 10));
        } else {
          _seekTo(_position + const Duration(seconds: 10));
        }
      },
      onLongPressStart: (_) {
        HapticFeedback.mediumImpact();
        _videoPlayer?.setRate(2.0);
      },
      onLongPressEnd: (_) {
        _videoPlayer?.setRate(_playbackSpeed);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Video Frame
          Container(
            color: Colors.black,
            child: _videoController != null && !_hasError
                ? Transform.scale(
                    scale: hideControls ? 1.0 : _videoZoom,
                    child: Video(
                      key: _videoWidgetKey,
                      pauseUponEnteringBackgroundMode: false,
                      controller: _videoController!,
                      fit: hideControls ? BoxFit.cover : _videoFit,
                      controls: NoVideoControls,
                    ),
                  )
                : CachedNetworkImage(
                    imageUrl: video.thumbnailUrl,
                    fit: BoxFit.cover,
                  ),
          ),

          // Loading / Buffering spinner
          if (_awaitingPlayback && !_hasError)
            CachedNetworkImage(imageUrl: video.thumbnailUrl, fit: BoxFit.cover),
          if (!_hasError && (_isResolving || _isBuffering || _awaitingPlayback))
            const Center(
              child: SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2.8,
                ),
              ),
            ),

          // Error Retry state
          if (_hasError && !_isResolving)
            Container(
              color: Colors.black.withValues(alpha: 0.78),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: Color(0xFFE52D27),
                    size: 40,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'This stream could not be played.',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      TextButton(onPressed: () {
                        if (_manualQuality && _selectedQuality != null) {
                          _openQualityStream(_selectedQuality!, resumeAt: _requestedPosition, manual: true);
                        } else {
                          _loadAndPlayVideo(video);
                        }
                      }, child: const Text('Retry')),
                      if (_resolvedData?.qualities.isNotEmpty == true)
                        TextButton(onPressed: _showQualityPickerSheet, child: const Text('Quality')),
                      TextButton(onPressed: () => launchUrl(
                        Uri.https('www.youtube.com', '/watch', {
                          'v': video.videoId,
                          't': '${(_requestedPosition ?? _position).inSeconds}s',
                        }),
                        mode: LaunchMode.externalApplication,
                      ), child: const Text('Open YouTube')),
                    ],
                  ),
                ],
              ),
            ),

          // ── Frosted Glass Overlay Controls matching Screenshot 1 ──
          if (_showControls && !_hasError && !hideControls)
            AnimatedOpacity(
              opacity: _showControls ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 180),
              child: Container(
                color: Colors.black.withValues(alpha: 0.28),
                child: Stack(
                  children: [
                    // Top Row: Minimize button on left; Crop, PiP MiniPlayer, Settings gear on right (Screenshot 1)
                    Positioned(
                      top: 10,
                      left: 12,
                      right: 12,
                      child: Row(
                        children: [
                          _GlassCircleButton(
                            icon: Icons.keyboard_arrow_down_rounded,
                            size: 38,
                            iconSize: 24,
                            onTap: _minimizeToMiniPlayer,
                          ),
                          const Spacer(),
                          _GlassCircleButton(
                            icon: Icons.crop_free_rounded,
                            size: 38,
                            iconSize: 19,
                            onTap: _cycleAspectFit,
                          ),
                          const SizedBox(width: 8),
                          _GlassCircleButton(
                            icon: Icons.picture_in_picture_alt_rounded,
                            size: 38,
                            iconSize: 19,
                            onTap: _minimizeToMiniPlayer,
                          ),
                          const SizedBox(width: 8),
                          _GlassCircleButton(
                            icon: Icons.settings_rounded,
                            size: 38,
                            iconSize: 19,
                            onTap: _showPlaybackSettingsSheet,
                          ),
                        ],
                      ),
                    ),

                    // Center Row: Replay 10s, Play/Pause, Forward 10s in Frosted Glass Circles (Screenshot 1)
                    Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _GlassCircleButton(
                            icon: Icons.replay_10_rounded,
                            size: 48,
                            iconSize: 24,
                            onTap: () {
                              final t = _position - const Duration(seconds: 10);
                              _videoPlayer?.seek(t < Duration.zero ? Duration.zero : t);
                              _scheduleHideControls();
                            },
                          ),
                          const SizedBox(width: 28),
                          _GlassCircleButton(
                            icon: _isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 66,
                            iconSize: 34,
                            onTap: () {
                              _videoPlayer?.playOrPause();
                              _scheduleHideControls();
                            },
                          ),
                          const SizedBox(width: 28),
                          _GlassCircleButton(
                            icon: Icons.forward_10_rounded,
                            size: 48,
                            iconSize: 24,
                            onTap: () {
                              final t = _position + const Duration(seconds: 10);
                              _videoPlayer?.seek(t > _duration ? _duration : t);
                              _scheduleHideControls();
                            },
                          ),
                        ],
                      ),
                    ),

                    // Bottom Row: Timestamp on left; Speed, HQ, Fullscreen glass buttons on right (Screenshot 1)
                    Positioned(
                      left: 14,
                      right: 12,
                      bottom: 12,
                      child: Row(
                        children: [
                          ValueListenableBuilder<Duration>(
                            valueListenable: _positionNotifier,
                            builder: (_, pos, _) => Text(
                              '${_formatDuration(pos)} / ${_formatDuration(_duration)}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const Spacer(),
                          if ((_resolvedData?.audioTracks.length ?? 0) > 1) ...[
                            _GlassCircleButton(
                              icon: Icons.translate_rounded,
                              size: 36,
                              iconSize: 18,
                              onTap: _showAudioTrackPickerSheet,
                            ),
                            const SizedBox(width: 8),
                          ],
                          _GlassCircleButton(
                            icon: Icons.speed_rounded,
                            size: 36,
                            iconSize: 18,
                            onTap: _showSpeedPickerSheet,
                          ),
                          const SizedBox(width: 8),
                          _GlassCircleButton(
                            icon: Icons.hd_outlined,
                            size: 36,
                            iconSize: 18,
                            onTap: _showQualityPickerSheet,
                          ),
                          const SizedBox(width: 8),
                          _GlassCircleButton(
                            icon: _isFullscreen
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                            size: 36,
                            iconSize: 20,
                            onTap: _toggleFullscreen,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Bottom-edge Red Seek Slider with Red Thumb (hidden during playback, shown on tap)
          if (_showControls && !_hasError && !hideControls)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 16,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2.8,
                  activeTrackColor: const Color(0xFFE52D27),
                  inactiveTrackColor: Colors.white24,
                  thumbColor: const Color(0xFFE52D27),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.0),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12.0),
                ),
                child: ValueListenableBuilder<Duration>(
                  valueListenable: _positionNotifier,
                  builder: (_, pos, _) {
                    final sliderVal = _duration.inMilliseconds > 0
                        ? (pos.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0)
                        : 0.0;
                    return Slider(
                      value: sliderVal,
                      onChangeStart: (_) {
                        _isScrubbingSlider = true;
                        _hideControlsTimer?.cancel();
                      },
                      onChanged: (v) {
                        final target = Duration(
                          milliseconds: (v * _duration.inMilliseconds).round(),
                        );
                        _positionNotifier.value = target;
                      },
                      onChangeEnd: (v) {
                        _isScrubbingSlider = false;
                        final target = Duration(
                          milliseconds: (v * _duration.inMilliseconds).round(),
                        );
                        _seekTo(target);
                      },
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Below-video details, channel row, action pills, comments card, and compact horizontal `More videos` list (Screenshot 1).
  Widget _buildBelowVideoDetails(YouTubeVideoItem video) {
    final title = _resolvedData?.title.isNotEmpty == true
        ? _resolvedData!.title
        : video.title;
    final channel = _resolvedData?.channelName.isNotEmpty == true
        ? _resolvedData!.channelName
        : video.channelName;
    final views = _resolvedData?.viewCountText.isNotEmpty == true
        ? _resolvedData!.viewCountText
        : video.viewCountText;
    final related = _watchNextData?.relatedVideos ?? const <YouTubeVideoItem>[];

    final isLiked = ref.watch(likedYouTubeVideosProvider).contains(video.videoId);
    final isSaved = ref.watch(savedYouTubeVideosProvider).contains(video.videoId);


    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 40),
      children: [
        // 1. Title & Metadata (Screenshot 1)
        Pressable(
          onTap: () {
            showFrostedGlassSheet(
              context: context,
              title: 'Description',
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  child: Text(
                    _resolvedData?.description.isNotEmpty == true
                        ? _resolvedData!.description
                        : '$title\n\nChannel: $channel\n$views · ${video.publishedTimeText}',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 14,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            );
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '$views · ${video.publishedTimeText.isNotEmpty ? video.publishedTimeText : 'Recently'}  ...more',
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // 2. Channel Avatar + Name + Subscribe Pill (Screenshot 1)
        Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: Colors.white12,
              backgroundImage: video.channelAvatarUrl != null
                  ? CachedNetworkImageProvider(video.channelAvatarUrl!)
                  : null,
              child: video.channelAvatarUrl == null
                  ? Text(
                      channel.isNotEmpty ? channel[0].toUpperCase() : 'Y',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    channel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Official Channel',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            YouTubeSubscriptionButton(videoId: video.videoId),

          ],
        ),

        const SizedBox(height: 14),

        // 3. Action Pills Row matching Screenshot 1 (Like | Dislike, Save, Download, Share)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              // Combined Like | Dislike pill
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    Pressable(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ref.read(likedYouTubeVideosProvider.notifier).toggle(video.videoId);
                      },
                      child: Row(
                        children: [
                          Icon(
                            isLiked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
                            size: 18,
                            color: isLiked ? Colors.white : Colors.white70,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            isLiked ? 'Liked' : 'Like',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 16,
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      color: Colors.white24,
                    ),
                    const Icon(
                      Icons.thumb_down_outlined,
                      size: 17,
                      color: Colors.white70,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _buildActionPill(
                icon: isSaved ? Icons.watch_later_rounded : Icons.access_time_rounded,
                label: isSaved ? 'Saved' : 'Save',
                onTap: () {
                  ref.read(savedYouTubeVideosProvider.notifier).toggle(video.videoId);
                },
              ),
              const SizedBox(width: 8),
              Builder(
                builder: (context) {
                  final dlState = ref.watch(youtubeDownloadsProvider);
                  final isDownloading = dlState.isDownloading(video.videoId);
                  final progress = dlState.progressByVideoId[video.videoId] ?? 0.0;
                  final downloaded = dlState.findById(video.videoId);
                  final label = isDownloading
                      ? '${(progress * 100).round()}%'
                      : (downloaded != null ? 'Saved' : 'Download');
                  final icon = isDownloading
                      ? Icons.downloading_rounded
                      : (downloaded != null
                          ? Icons.download_done_rounded
                          : Icons.download_rounded);
                  return _buildActionPill(
                    icon: icon,
                    label: label,
                    onTap: () => _showDownloadVideoSheet(video),
                  );
                },
              ),
              const SizedBox(width: 8),
              _buildActionPill(
                icon: Icons.share_rounded,
                label: 'Share',
                onTap: () {
                  Clipboard.setData(
                    ClipboardData(text: 'https://youtu.be/${video.videoId}'),
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Video link copied to clipboard'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // 4. Comments Preview Card (interactive, opens full real comments sheet)
        Pressable(
          onTap: () => _showCommentsSheet(context),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.10),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      'Comments',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _watchNextData?.commentCountText.isNotEmpty == true
                          ? _watchNextData!.commentCountText
                          : 'Top',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: Colors.white54,
                      size: 20,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (_watchNextData != null &&
                        _watchNextData!.comments.isNotEmpty &&
                        _watchNextData!.comments.first.authorAvatarUrl != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: CachedNetworkImage(
                          imageUrl: _watchNextData!.comments.first.authorAvatarUrl!,
                          width: 24,
                          height: 24,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => CircleAvatar(
                            radius: 12,
                            backgroundColor: const Color(0xFF2A5C4D),
                            child: Text(
                              _watchNextData!.comments.first.authorName.isNotEmpty
                                  ? _watchNextData!.comments.first.authorName[0].toUpperCase()
                                  : 'U',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      CircleAvatar(
                        radius: 12,
                        backgroundColor: const Color(0xFF2A5C4D),
                        child: Text(
                          channel.isNotEmpty ? channel[0].toUpperCase() : 'U',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        (_watchNextData != null && _watchNextData!.comments.isNotEmpty)
                            ? _watchNextData!.comments.first.text
                            : 'Tap to view all comments on this video...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 18),

        // 5. "More videos" Section with Compact Horizontal Cards (matching Screenshot 1!)
        const Text(
          'More videos',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 12),

        if (related.isEmpty && _watchNextData == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: CircularProgressIndicator(
                color: Color(0xFFE52D27),
                strokeWidth: 2.4,
              ),
            ),
          )
        else if (related.isEmpty)
          const Text('No related videos available.', style: TextStyle(color: Colors.white70))
        else
          ...related.map(
            (item) => _MoreVideosHorizontalRow(
              video: item,
              onTap: () {
                HapticFeedback.lightImpact();
                ref.read(activeYouTubeVideoProvider.notifier).state = item;
              },
              onMoreTap: () => _showMoreVideoOptions(item),
            ),
          ),
      ],
    );
  }

  Widget _buildActionPill({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Pressable(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: Colors.white70),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showMoreVideoOptions(YouTubeVideoItem item) {
    final isSaved = ref.read(savedYouTubeVideosProvider).contains(item.videoId);
    showFrostedGlassSheet(
      context: context,
      title: item.title,
      children: [
        _GlassSheetOptionPill(
          icon: Icons.play_arrow_rounded,
          title: 'Play Next Now',
          onTap: () {
            Navigator.pop(context);
            ref.read(activeYouTubeVideoProvider.notifier).state = item;
          },
        ),
        _GlassSheetOptionPill(
          icon: isSaved ? Icons.watch_later_rounded : Icons.watch_later_outlined,
          title: isSaved ? 'Remove from Watch Later' : 'Save to Watch Later',
          onTap: () {
            ref.read(savedYouTubeVideosProvider.notifier).toggle(item.videoId);
            Navigator.pop(context);
          },
        ),
        _GlassSheetOptionPill(
          icon: Icons.share_rounded,
          title: 'Share Video Link',
          onTap: () {
            Clipboard.setData(
              ClipboardData(text: 'https://youtu.be/${item.videoId}'),
            );
            Navigator.pop(context);
          },
        ),
      ],
    );
  }
}

/// Compact Horizontal Video Card used in "More videos" inside the player (matching Screenshot 1!).
class _MoreVideosHorizontalRow extends StatelessWidget {
  final YouTubeVideoItem video;
  final VoidCallback onTap;
  final VoidCallback onMoreTap;

  const _MoreVideosHorizontalRow({
    required this.video,
    required this.onTap,
    required this.onMoreTap,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 160x90 Rounded Thumbnail with Duration Badge (Screenshot 1)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 156,
                height: 88,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CachedNetworkImage(
                      imageUrl: video.thumbnailUrl,
                      fit: BoxFit.cover,
                      placeholder: (_, _) => Container(color: const Color(0xFF18181C)),
                      errorWidget: (_, _, _) => Container(color: const Color(0xFF18181C)),
                    ),
                    if (video.durationText.isNotEmpty)
                      Positioned(
                        right: 6,
                        bottom: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.82),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            video.durationText,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${video.channelName} · ${video.viewCountText}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(
                Icons.more_vert_rounded,
                color: Colors.white54,
                size: 18,
              ),
              onPressed: onMoreTap,
            ),
          ],
        ),
      ),
    );
  }
}

/// Rich Frosted Glass Comment Tile displaying real YouTube user comments + inline Reply
class _CommentTile extends ConsumerStatefulWidget {
  final YouTubeCommentItem comment;
  final String videoId;
  final String? fallbackCreateParams;
  final Future<void> Function()? onReplied;

  const _CommentTile({
    required this.comment,
    required this.videoId,
    this.fallbackCreateParams,
    this.onReplied,
  });

  @override
  ConsumerState<_CommentTile> createState() => _CommentTileState();
}

class _CommentTileState extends ConsumerState<_CommentTile> {
  bool _replyOpen = false;
  bool _posting = false;
  String? _replyError;
  final _replyCtrl = TextEditingController();

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitReply() async {
    final raw = _replyCtrl.text.trim();
    if (raw.isEmpty || _posting) return;
    final service = ref.read(youtubeServiceProvider);
    if (!service.isSignedIn) {
      setState(() => _replyError = 'Sign in with Google in YouTube to reply.');
      return;
    }

    setState(() {
      _posting = true;
      _replyError = null;
    });
    try {
      if (widget.comment.replyParams != null &&
          widget.comment.replyParams!.isNotEmpty) {
        await service.postCommentReply(widget.comment.replyParams!, raw);
      } else if (widget.fallbackCreateParams != null &&
          widget.fallbackCreateParams!.isNotEmpty) {
        final handle = widget.comment.authorName.trim();
        final mentionText =
            handle.isNotEmpty ? '@$handle $raw' : raw;
        await service.postComment(widget.fallbackCreateParams!, mentionText);
      } else {
        throw StateError('Reply endpoint not available for this comment.');
      }
      _replyCtrl.clear();
      if (mounted) {
        setState(() {
          _replyOpen = false;
          _posting = false;
        });
        await widget.onReplied?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _posting = false;
          _replyError = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final comment = widget.comment;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (comment.authorAvatarUrl != null && comment.authorAvatarUrl!.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: CachedNetworkImage(
                    imageUrl: comment.authorAvatarUrl!,
                    width: 28,
                    height: 28,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => _avatarFallback(),
                  ),
                )
              else
                _avatarFallback(),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  comment.authorName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
              if (comment.publishedTime.isNotEmpty)
                Text(
                  comment.publishedTime,
                  style: TextStyle(
                    color: isDark ? Colors.white38 : Colors.black38,
                    fontSize: 11.5,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            comment.text,
            style: TextStyle(
              color: isDark ? Colors.white.withValues(alpha: 0.90) : Colors.black87,
              fontSize: 13,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (comment.likeCount.isNotEmpty) ...[
                Icon(
                  Icons.thumb_up_alt_rounded,
                  size: 13,
                  color: isDark ? Colors.white54 : Colors.black54,
                ),
                const SizedBox(width: 5),
                Text(
                  comment.likeCount,
                  style: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black54,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 14),
              ],
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _replyOpen = !_replyOpen;
                    _replyError = null;
                  });
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.reply_rounded,
                      size: 15,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      comment.replyCount.isNotEmpty
                          ? 'Reply · ${comment.replyCount}'
                          : 'Reply',
                      style: TextStyle(
                        color: isDark ? Colors.white70 : Colors.black54,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_replyOpen) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _replyCtrl,
                    minLines: 1,
                    maxLines: 3,
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontSize: 13,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Reply to ${comment.authorName}...',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _posting ? null : _submitReply,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    minimumSize: Size.zero,
                  ),
                  child: Text(_posting ? '...' : 'Reply'),
                ),
              ],
            ),
            if (_replyError != null) ...[
              const SizedBox(height: 6),
              Text(
                _replyError!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 11.5),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _avatarFallback() {
    final comment = widget.comment;
    return CircleAvatar(
      radius: 14,
      backgroundColor: const Color(0xFF2A5C4D),
      child: Text(
        comment.authorName.isNotEmpty ? comment.authorName[0].toUpperCase() : 'U',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
