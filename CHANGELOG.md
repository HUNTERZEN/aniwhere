# Changelog — Aniwhere

All notable changes, new features, UI overhauls, and bug fixes implemented through `v2.0.0+` (`fdcb611`).

---

## [2.0.0+] — YouTube 4K Player, Google Sync & App-Wide Frosted Glass UI

### Navigation & Home Tab Overhaul
- **5-Tab Navigation Layout** (`lib/core/router/app_router.dart`, `lib/ui/screens/home_screen.dart`):
  - Removed the bottom **Search** tab and promoted **Music** to its own dedicated tab (`/music`).
  - Added an ad-free **YouTube** experience as the **Home** tab (`/`) with in-tab search and category chips.
  - Added automatic handoff between Music and YouTube so starting a music track cleanly closes any active YouTube player overlay.
- **Draggable YouTube Player & Floating PiP MiniPlayer** (`lib/features/youtube/youtube_screen.dart`):
  - Smooth vertical drag gesture transitions the video player between fullscreen and a floating Picture-in-Picture miniplayer while sliding the bottom Liquid Glass navigation bar down/up seamlessly.
  - Circular frosted-glass player controls supporting `144p` up to `2160p (4K UHD)`, playback speed (`0.25x`–`2.0x`), video zoom, aspect ratio, loop, autoplay, and landscape fullscreen.

### YouTube 4K/2K/1080p Audio Sync, Stream Proxy & Comments
- **1080p / 1440p (2K) / 2160p (4K) Audio Synchronization** (`lib/features/youtube/youtube_service.dart`, `lib/features/youtube/youtube_screen.dart`):
  - Bound verified audio streams to adaptive video formats and attached them via `_videoPlayer!.setAudioTrack(AudioTrack.uri(stream.audioUrl!))` so high-resolution streams play video and audio in sync.
- **Local Loopback Chunking Proxy** (`lib/features/youtube/youtube_stream_proxy.dart`):
  - Added a local `127.0.0.1` `HttpServer` that converts `mpv` open-ended range requests into bounded `512 KB` byte-range requests with client `User-Agent` headers, preventing `HTTP 403 Forbidden` stream interruptions.
- **Multi-Client Stream Resolution** (`lib/features/youtube/youtube_service.dart`):
  - Parallelized `ANDROID_VR` (authenticated with Google cookies + `SAPISIDHASH`), `IOS` (adaptive `4K`/`2K`/`1080p`), and `ANDROID` (`21.26.364` direct `itag 18` muxed fallback) so brand-new uploads play on the first attempt without bot-check failures.
- **Real YouTube Comments & More Videos** (`lib/features/youtube/youtube_service.dart`, `lib/features/youtube/youtube_screen.dart`):
  - Implemented `fetchWatchNextAndComments` to load related recommendations and real comments in the background.
  - Wired the Comments preview card to open a frosted-glass Comments bottom sheet (`_showCommentsSheet`) displaying avatars, author handles, timestamps, comment text, and like counts.

### Unified Google Account Sync (Music + YouTube)
- **Shared Google Session** (`lib/features/auth/auth_service.dart`, `lib/features/auth/sign_in_screen.dart`, `lib/features/youtube/youtube_service.dart`):
  - Linked the Google WebView sign-in across both **YouTube Music** (playlist & liked-songs sync) and **YouTube** (`ensureFreshCookies` + `SAPISIDHASH` / `SAPISID1PHASH` / `SAPISID3PHASH`).
  - Personalized the YouTube Home feed using the signed-in account's **Subscriptions** (`FEsubscriptions`), **Home recommendations** (`FEwhat_to_watch`), **Watch History** (`FEhistory`), and **Liked Videos** (`FEliked_videos`).

### App-Wide Frosted Glass UI & Light/Dark Theme Fixes
- **Shared Frosted Glass Sheet System** (`lib/core/widgets/glass_widgets.dart`):
  - Added `showFrostedGlassSheet` and `FrostedGlassPillOption` (`BackdropFilter` blur, `28px` top radius, translucent pills) while keeping app and tab backgrounds unchanged.
- **Frosted Glass Option Menus Across Tabs**:
  - **YouTube**: Playback Settings, Quality, Speed, Zoom, 3-dot menus, and Comments sheet (`lib/features/youtube/youtube_screen.dart`).
  - **Music**: Track 3-dot action sheet, Add to Playlist, Audio Quality, Track Info, and Sleep Timer sheets (`lib/features/music/music_action_sheets.dart`).
  - **Library**: Entry 3-dot/long-press actions, Change Status sheet, and Filter/Sort sheet (`lib/features/library/library_screen.dart`).
  - **Details & Reader**: Tracker Status sheet (`lib/features/details/tracker_status_sheet.dart`) and Reader Settings sheet (`lib/features/reader/reader_settings_sheet.dart`).
- **Light & Dark Theme Contrast Polish** (`lib/core/theme/app_colors.dart`, `lib/core/theme/app_theme.dart`, `lib/features/browse/browse_screen.dart`, `lib/features/music/now_playing_screen.dart`):
  - Fixed invisible white-on-white segmented control labels (`Manga` / `Anime`, `Popular` / `Latest`) and `+ New` playlist button contrast in Light theme.
  - Fixed status-bar overlay brightness in `NowPlayingScreen` so system notification/clock/battery icons remain readable in Light mode.

### Native Android Platform Bridge & Music Upgrades (`v2.0.0`)
- **Android Native Bridge & MediaSession** (`android/app/src/main/kotlin/com/aniwhere/aniwhere/MainActivity.kt`, `lib/core/services/native_bridge.dart`):
  - Added `com.aniwhere/native` platform channel for WebView `CookieManager` extraction, metered cellular detection, screen wake-lock, and `MediaStore` exports to `Download/Aniwhere/`.
  - Added native `MediaSession` + `Notification.MediaStyle` controls for lock-screen, notification drawer, and Android media capsule integration.
- **Music Streaming, Offline Downloads & Liquid Glass** (`lib/data/sources/music_service.dart`, `lib/features/music/`, `lib/ui/widgets/liquid_glass.dart`):
  - Integrated 320kbps lossless + YouTube Music streaming, multi-quality offline track downloads, `MiniPlayer`, `DynamicIslandCapsule`, and interactive Liquid Glass navigation physics.
