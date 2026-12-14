import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../features/music/mini_player.dart';
import '../../features/music/music_providers.dart';
import '../../features/youtube/youtube_screen.dart';

/// Main screen with iOS 26/27 Liquid Glass navigation bar powered by
/// zakisheriff/Liquid-Glass optics & closed-form jelly springs on our working pill.
class HomeScreen extends ConsumerWidget {
  final Widget child;

  const HomeScreen({
    super.key,
    required this.child,
  });

  static const double _navBarHeight = 66.0;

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
    final miniPlayerBottom = navBottomMargin + _navBarHeight + 12.0;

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

          // Bottom Liquid Glass Navigation Bar placed directly in Stack (no Opacity layer)
          // Slides down smoothly as the YouTube player expands to fullscreen, and glides back up as it minimizes!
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
                  child: _LiquidGlassNavBar(
                    selectedIndex: selectedIndex,
                    isDark: isDark,
                    onTabSelected: (index) => _onItemTapped(context, ref, index),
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

// ============================================================================
// zakisheriff/Liquid-Glass Analytical Closed-Form Spring & Jelly Engine
// Ported directly from src/engine/spring.ts & src/engine/lensTrack.ts
// ============================================================================

class _ZakiSpringConfig {
  final double stiffness;
  final double damping;

  const _ZakiSpringConfig(this.stiffness, this.damping);

  /// Converts Apple-style (response, dampingFraction) into k/c (spring.ts: springFrom).
  factory _ZakiSpringConfig.from(double response, double dampingFraction) {
    final w = (2.0 * math.pi) / response;
    return _ZakiSpringConfig(w * w, 2.0 * dampingFraction * w);
  }
}

/// Exact iOS 26 screen-recording presets from zakisheriff/Liquid-Glass/src/engine/spring.ts
class _ZakiSprings {
  static final press = _ZakiSpringConfig.from(0.22, 0.86);
  static final release = _ZakiSpringConfig.from(0.42, 0.50);
  static final drag = _ZakiSpringConfig.from(0.12, 0.92);
  static final snap = _ZakiSpringConfig.from(0.36, 0.72);
  static final lift = _ZakiSpringConfig.from(0.26, 0.78);
  static final settle = _ZakiSpringConfig.from(0.45, 0.46);
  static final jelly = _ZakiSpringConfig.from(0.30, 0.30);
  static final wobble = _ZakiSpringConfig.from(0.30, 0.24);
  static const double wobbleReach = 0.17;
  static const double tapJellyReach = 0.13;
  static const double jellySpeedPxPerSec = 1600.0;
}

class _AnalyticalSpring {
  double value;
  double target;
  double velocity = 0.0;
  double k;
  double c;

  _AnalyticalSpring(double initial, _ZakiSpringConfig config)
      : value = initial,
        target = initial,
        k = config.stiffness,
        c = config.damping;

  bool get isAtRest =>
      (value - target).abs() < 1e-4 && velocity.abs() < 1e-3;

  void tune(_ZakiSpringConfig config) {
    k = config.stiffness;
    c = config.damping;
  }

  void setTarget(double nextTarget, {bool instant = false}) {
    target = nextTarget;
    if (instant) {
      value = nextTarget;
      velocity = 0.0;
    }
  }

  /// Exact closed-form analytical damped harmonic oscillator step (no Euler drift).
  void step(double dt) {
    if (dt <= 0.0 || isAtRest) {
      if (isAtRest) {
        value = target;
        velocity = 0.0;
      }
      return;
    }
    final x = value - target;
    final v = velocity;
    final half = c * 0.5;
    final disc = half * half - k;

    if (disc.abs() < 1e-6) {
      final decay = math.exp(-half * dt);
      final b = v + half * x;
      value = target + decay * (x + b * dt);
      velocity = decay * (v - half * b * dt);
    } else if (disc > 0.0) {
      final root = math.sqrt(disc);
      final r1 = -half + root;
      final r2 = -half - root;
      final a = (v - r2 * x) / (r1 - r2);
      final b = x - a;
      final e1 = math.exp(r1 * dt);
      final e2 = math.exp(r2 * dt);
      value = target + a * e1 + b * e2;
      velocity = a * r1 * e1 + b * r2 * e2;
    } else {
      final w = math.sqrt(-disc);
      final decay = math.exp(-half * dt);
      final cosW = math.cos(w * dt);
      final sinW = math.sin(w * dt);
      value = target + decay * (x * cosW + ((v + half * x) / w) * sinW);
      velocity = decay * (v * cosW - ((half * v + k * x) / w) * sinW);
    }

    if (isAtRest) {
      value = target;
      velocity = 0.0;
    }
  }
}

double _tanh(double x) {
  if (x > 20.0) return 1.0;
  if (x < -20.0) return -1.0;
  final e2x = math.exp(2.0 * x);
  return (e2x - 1.0) / (e2x + 1.0);
}

/// iOS-style rubber banding for overscroll past end tabs (spring.ts: rubberband).
double _rubberband(double offset, double dimension, [double constant = 0.55]) {
  if (dimension <= 0.0 || offset == 0.0) return 0.0;
  final sign = offset.sign;
  final absX = offset.abs();
  return sign * (1.0 - 1.0 / ((absX * constant) / dimension + 1.0)) * dimension;
}

// ============================================================================
// Liquid Glass Navigation Bar (Working Pill + zakisheriff/Liquid-Glass Optics)
// ============================================================================

class _LiquidGlassNavBar extends ConsumerStatefulWidget {
  final int selectedIndex;
  final bool isDark;
  final ValueChanged<int> onTabSelected;

  const _LiquidGlassNavBar({
    required this.selectedIndex,
    required this.isDark,
    required this.onTabSelected,
  });

  @override
  ConsumerState<_LiquidGlassNavBar> createState() => _LiquidGlassNavBarState();
}

class _LiquidGlassNavBarState extends ConsumerState<_LiquidGlassNavBar>
    with SingleTickerProviderStateMixin {
  static const int _tabCount = 5;
  static const double _barHeight = 66.0;
  static const double _barPad = 4.0;
  static const double _overhang = 16.0; // Lifted lens overhangs 8px above & 8px below bar
  static const double _spread = 0.30;   // Lifted lens gains 30% width spread (LensTrack.tsx)
  static const double _barSwellPx = 8.0;

  // zakisheriff/Liquid-Glass accent tokens (base.css: --lg-accent)
  static const Color _accentDark = Color(0xFF0091FF);
  static const Color _accentLight = Color(0xFF0088FF);

  late final _AnalyticalSpring _xSpring;     // Slot coordinate (0.0 .. 4.0)
  late final _AnalyticalSpring _liftSpring;  // 0.0 = resting pill, 1.0 = inflated liquid lens
  late final _AnalyticalSpring _swellSpring; // 0.0 .. 1.0 whole-bar horizontal press swell
  late final _AnalyticalSpring _jellySpring; // Speed-driven squash & stretch wobble

  late final Ticker _ticker;
  Duration? _lastTickElapsed;

  // Double-buffered Impeller FragmentShader instances for live refraction
  ui.FragmentShader? _shaderA;
  ui.FragmentShader? _shaderB;
  bool _shaderToggle = false;

  int? _activePointer;
  bool _isInteracting = false;
  bool _isDragging = false;
  bool _previewing = false;
  double _startX = 0.0;
  double _anchorSlot = 0.0;
  double _pointerLightX = 0.5; // Normalized 0..1 finger light bloom position (--lg-x)
  double _lastSlotWidth = 72.0;
  int _hoverIndex = 0;
  DateTime? _pressStartedAt;
  Timer? _dropTimer;

  @override
  void initState() {
    super.initState();
    final initial = widget.selectedIndex.clamp(0, _tabCount - 1);
    _hoverIndex = initial;

    _xSpring = _AnalyticalSpring(initial.toDouble(), _ZakiSprings.snap);
    _liftSpring = _AnalyticalSpring(0.0, _ZakiSprings.lift);
    _swellSpring = _AnalyticalSpring(0.0, _ZakiSprings.press);
    _jellySpring = _AnalyticalSpring(0.0, _ZakiSprings.jelly);

    _ticker = createTicker(_onTick);
    _loadLiquidGlassShader();
  }

  Future<void> _loadLiquidGlassShader() async {
    try {
      final program = await ui.FragmentProgram.fromAsset('shaders/liquid_glass_lens.frag');
      if (!mounted) return;
      setState(() {
        _shaderA = program.fragmentShader();
        _shaderB = program.fragmentShader();
      });
    } catch (_) {
      // Non-shader test environments use RawMagnifier + iridescent bevel fallback.
    }
  }

  @override
  void didUpdateWidget(covariant _LiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isInteracting && oldWidget.selectedIndex != widget.selectedIndex) {
      final target = widget.selectedIndex.clamp(0, _tabCount - 1);
      _hoverIndex = target;
      _setSpring(_xSpring, target.toDouble(), config: _ZakiSprings.snap);
    }
  }

  @override
  void dispose() {
    _dropTimer?.cancel();
    _ticker.dispose();
    _shaderA?.dispose();
    _shaderB?.dispose();
    super.dispose();
  }

  bool _reduceMotion() =>
      MediaQuery.disableAnimationsOf(context) || ref.read(reduceAnimationProvider);

  void _wakeTicker() {
    if (!_ticker.isActive) {
      _lastTickElapsed = null;
      _ticker.start();
    }
  }

  void _setSpring(
    _AnalyticalSpring spring,
    double target, {
    _ZakiSpringConfig? config,
    bool instant = false,
  }) {
    if (config != null) {
      spring.tune(config);
    }
    if (instant || _reduceMotion()) {
      spring.setTarget(target, instant: true);
      setState(() {});
      return;
    }
    spring.setTarget(target);
    _wakeTicker();
  }

  void _onTick(Duration elapsed) {
    final prev = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    final dt = prev == null
        ? (1.0 / 60.0)
        : ((elapsed - prev).inMicroseconds / 1000000.0).clamp(0.0, 0.064);

    _xSpring.step(dt);
    _liftSpring.step(dt);
    _swellSpring.step(dt);

    // Feed travel speed in px/s into the jelly stretch spring (lensTrack.ts line 232)
    final velocityPxPerSec = _xSpring.velocity * _lastSlotWidth;
    final reach = _isDragging ? _ZakiSprings.wobbleReach : _ZakiSprings.tapJellyReach;
    _jellySpring.setTarget(
      reach * _tanh(velocityPxPerSec.abs() / _ZakiSprings.jellySpeedPxPerSec),
    );
    _jellySpring.step(dt);

    final allSettled = _xSpring.isAtRest &&
        _liftSpring.isAtRest &&
        _swellSpring.isAtRest &&
        _jellySpring.isAtRest;

    if (allSettled) {
      _isDragging = false;
      _ticker.stop();
      _lastTickElapsed = null;
    }

    if (mounted) {
      setState(() {});
    }
  }

  double _slotWidth(double totalWidth) =>
      ((totalWidth - _barPad * 2.0) / _tabCount).clamp(1.0, double.infinity);

  double _dxToSlot(double dx, double totalWidth) {
    final sw = _slotWidth(totalWidth);
    return (dx - _barPad - sw * 0.5) / sw;
  }

  double _rubberBandedSlot(double rawSlot, double slotWidth) {
    const maxSlot = _tabCount - 1.0;
    final giveSlots = math.min(14.0, slotWidth * 0.14) / slotWidth;
    if (rawSlot < 0.0) {
      return _rubberband(rawSlot, giveSlots, 0.55);
    }
    if (rawSlot > maxSlot) {
      return maxSlot + _rubberband(rawSlot - maxSlot, giveSlots, 0.55);
    }
    return rawSlot;
  }

  void _handlePointerDown(PointerDownEvent event, double totalWidth) {
    if (_activePointer != null) return;
    _dropTimer?.cancel();
    _previewing = false;
    _activePointer = event.pointer;
    _pressStartedAt = DateTime.now();
    _startX = event.localPosition.dx;
    _isDragging = false;

    final sw = _slotWidth(totalWidth);
    _lastSlotWidth = sw;
    final tappedIndex = _dxToSlot(event.localPosition.dx, totalWidth)
        .round()
        .clamp(0, _tabCount - 1);
    _anchorSlot = tappedIndex.toDouble();
    _pointerLightX = (event.localPosition.dx / math.max(totalWidth, 1.0)).clamp(0.0, 1.0);

    setState(() {
      _isInteracting = true;
      _hoverIndex = tappedIndex;
    });

    _jellySpring.tune(_ZakiSprings.jelly);
    _setSpring(_liftSpring, 1.0, config: _ZakiSprings.lift);
    _setSpring(_swellSpring, 1.0, config: _ZakiSprings.press);
    // The lens slides smoothly out of the old selection toward the finger (lensTrack.ts line 310)
    _setSpring(_xSpring, _anchorSlot, config: _ZakiSprings.snap);

    HapticFeedback.selectionClick();
  }

  void _handlePointerMove(PointerMoveEvent event, double totalWidth) {
    if (event.pointer != _activePointer) return;
    final sw = _slotWidth(totalWidth);
    _lastSlotWidth = sw;
    _pointerLightX = (event.localPosition.dx / math.max(totalWidth, 1.0)).clamp(0.0, 1.0);

    if (!_isDragging && (event.localPosition.dx - _startX).abs() <= 4.0) {
      return;
    }
    if (!_isDragging) {
      _isDragging = true;
      _jellySpring.tune(_ZakiSprings.wobble);
    }

    final deltaSlots = (event.localPosition.dx - _startX) / sw;
    final atSlot = _rubberBandedSlot(_anchorSlot + deltaSlots, sw);
    final newHover = atSlot.round().clamp(0, _tabCount - 1);

    if (newHover != _hoverIndex) {
      _hoverIndex = newHover;
      HapticFeedback.selectionClick();
    }

    _setSpring(_xSpring, atSlot, config: _ZakiSprings.drag);
  }

  void _handlePointerUp(PointerUpEvent event, double totalWidth) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    final sw = _slotWidth(totalWidth);
    _lastSlotWidth = sw;

    final rawTarget = _isDragging
        ? _rubberBandedSlot(_anchorSlot + (event.localPosition.dx - _startX) / sw, sw)
        : _anchorSlot;
    final targetIndex = rawTarget.round().clamp(0, _tabCount - 1);
    final elapsedMs = _pressStartedAt != null
        ? DateTime.now().difference(_pressStartedAt!).inMilliseconds
        : 250;
    final wasDrag = _isDragging;

    setState(() {
      _isInteracting = false;
      _hoverIndex = targetIndex;
    });

    // Quick taps hold full lift for 200ms so the big liquid droplet inflation is always visible (lensTrack.ts line 359)
    final holdMs = (!wasDrag && !_reduceMotion()) ? math.max(0, 200 - elapsedMs) : 0;
    if (holdMs > 0) {
      _dropTimer?.cancel();
      _dropTimer = Timer(Duration(milliseconds: holdMs), () {
        if (mounted && !_isInteracting && !_previewing) {
          _setSpring(_liftSpring, 0.0, config: _ZakiSprings.settle);
        }
      });
    } else {
      _setSpring(_liftSpring, 0.0, config: _ZakiSprings.settle);
    }

    _setSpring(_swellSpring, 0.0, config: _ZakiSprings.release);
    _setSpring(_xSpring, targetIndex.toDouble(), config: _ZakiSprings.snap);

    HapticFeedback.lightImpact();
    widget.onTabSelected(targetIndex);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    final fallback = widget.selectedIndex.clamp(0, _tabCount - 1);
    setState(() {
      _isInteracting = false;
      _isDragging = false;
      _hoverIndex = fallback;
    });
    _setSpring(_liftSpring, 0.0, config: _ZakiSprings.settle);
    _setSpring(_swellSpring, 0.0, config: _ZakiSprings.release);
    _setSpring(_xSpring, fallback.toDouble(), config: _ZakiSprings.snap);
  }

  /// Luminance-preserving backdrop saturation + brightness matrix (base.css: saturate & brightness).
  static ColorFilter _glassColorMatrix({required double saturate, required double brightness}) {
    final s = saturate;
    final b = brightness;
    return ColorFilter.matrix(<double>[
      (0.213 + 0.787 * s) * b, (0.715 - 0.715 * s) * b, (0.072 - 0.072 * s) * b, 0, 0,
      (0.213 - 0.213 * s) * b, (0.715 + 0.285 * s) * b, (0.072 - 0.072 * s) * b, 0, 0,
      (0.213 - 0.213 * s) * b, (0.715 - 0.715 * s) * b, (0.072 + 0.928 * s) * b, 0, 0,
      0,                       0,                       0,                       1, 0,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final marginBottom = bottomPadding > 0 ? bottomPadding : 16.0;
    final dpr = MediaQuery.devicePixelRatioOf(context);

    final glassEnabled = ref.watch(liquidGlassProvider);
    final intensity = ref.watch(liquidGlassIntensityProvider);
    final opacity = ref.watch(liquidGlassOpacityProvider);

    final sigma = glassEnabled ? intensity : 0.0;

    // zakisheriff/Liquid-Glass bar surface fill (--lg-fill: rgb(44 44 48 / 0.5) dark, rgb(255 255 255 / 0.54) light)
    final opacityScale = (opacity / 0.35).clamp(0.55, 1.65);
    final glassColor = !glassEnabled
        ? (isDark ? const Color(0xF01C1C20) : const Color(0xF5F4F4F8))
        : (isDark
            ? const Color(0xFF2C2C30).withValues(alpha: (0.50 * opacityScale).clamp(0.22, 0.76))
            : Colors.white.withValues(alpha: (0.54 * opacityScale).clamp(0.35, 0.82)));

    return _buildExpandedNavBar(
      context: context,
      marginBottom: marginBottom,
      isDark: isDark,
      glassColor: glassColor,
      sigma: sigma,
      dpr: dpr,
    );
  }

  Widget _buildExpandedNavBar({
    required BuildContext context,
    required double marginBottom,
    required bool isDark,
    required Color glassColor,
    required double sigma,
    required double dpr,
  }) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final liftRaw = (sigma > 0 && !reduceMotion) ? _liftSpring.value : 0.0;
    final clampedLift = liftRaw.clamp(0.0, 1.0);
    final liftOvershoot = liftRaw.clamp(0.0, 1.08);
    final squash = reduceMotion ? 0.0 : _jellySpring.value;
    final swellVal = reduceMotion ? 0.0 : _swellSpring.value.clamp(0.0, 1.2);

    const tabs = [
      _TabSpec(Icons.home_outlined, Icons.home_rounded, 'Home'),
      _TabSpec(Icons.music_note_outlined, Icons.music_note_rounded, 'Music'),
      _TabSpec(Icons.auto_stories_outlined, Icons.auto_stories_rounded, 'Manga'),
      _TabSpec(Icons.video_library_outlined, Icons.video_library_rounded, 'Library'),
      _TabSpec(Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
    ];

    final canUseGpuRefraction = ui.ImageFilter.isShaderFilterSupported &&
        _shaderA != null &&
        _shaderB != null;

    return Container(
      key: const ValueKey('expanded_navbar'),
      margin: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: marginBottom,
      ),
      height: _barHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalWidth = constraints.maxWidth;
          final slotWidth = _slotWidth(totalWidth);
          _lastSlotWidth = slotWidth;

          // Whole-bar horizontal swell while pressed (lensTrack.ts line 151 & 162)
          final barGrowX = 1.0 + (_barSwellPx / math.max(totalWidth, 1.0)) * swellVal;

          // Working concentric pill at rest (height: 58 inside 66px bar -> 4px uniform inset)
          // inflating into zakisheriff/Liquid-Glass big liquid droplet (H = 82px, W = max(slot * 1.30, slot + 24px))
          const restHeight = _barHeight - _barPad * 2.0; // 58px
          const liftedH = _barHeight + _overhang;        // 82px (8px overhang top & bottom)
          final liftedW = math.max(
            slotWidth * (1.0 + _spread),
            slotWidth + (liftedH - restHeight),
          );

          final pillWidth = ((slotWidth + (liftedW - slotWidth) * liftOvershoot) * (1.0 + squash))
              .clamp(48.0, 148.0);
          final pillHeight = ((restHeight + (liftedH - restHeight) * liftOvershoot) * (1.0 - squash * 0.6))
              .clamp(44.0, 104.0);

          final currentSlot = _xSpring.value;
          final centerX = _barPad + (currentSlot + 0.5) * slotWidth;

          final minLeft = ui.lerpDouble(_barPad, -6.0, clampedLift)!;
          final maxLeft = ui.lerpDouble(
            totalWidth - pillWidth - _barPad,
            totalWidth - pillWidth + 6.0,
            clampedLift,
          )!;
          final pillLeft = maxLeft < minLeft
              ? (totalWidth - pillWidth) * 0.5
              : (centerX - pillWidth * 0.5).clamp(minLeft, maxLeft);
          final pillTop = (_barHeight - pillHeight) * 0.5;
          final dropletRect = Rect.fromLTWH(pillLeft, pillTop, pillWidth, pillHeight);
          final dropletRRect = RRect.fromRectAndRadius(
            dropletRect,
            Radius.circular(pillHeight * 0.5),
          );

          // Resting pill rectangle (stays true pill at slot position while fading out on lift)
          final restLeft = (_barPad + currentSlot * slotWidth)
              .clamp(_barPad, math.max(_barPad, totalWidth - slotWidth - _barPad))
              .toDouble();
          final restRect = Rect.fromLTWH(restLeft, _barPad, slotWidth, restHeight);
          final restAlpha = (1.0 - clampedLift * 1.85).clamp(0.0, 1.0);

          final activeAccent = isDark ? _accentDark : _accentLight;
          final idleInk = isDark
              ? Colors.white.withValues(alpha: 0.94)
              : Colors.black.withValues(alpha: 0.86);

          // Prepare live GPU shader filter when droplet is lifted
          ui.ImageFilter? gpuLensFilter;
          if (canUseGpuRefraction && clampedLift > 0.008) {
            _shaderToggle = !_shaderToggle;
            final shader = _shaderToggle ? _shaderA! : _shaderB!;
            final strengthMult = (sigma / 24.0).clamp(0.65, 1.35);
            shader
              ..setFloat(0, pillWidth * dpr)
              ..setFloat(1, pillHeight * dpr)
              ..setFloat(2, liftOvershoot)
              ..setFloat(3, dpr)
              ..setFloat(4, isDark ? 1.0 : 0.0)
              ..setFloat(5, strengthMult);
            gpuLensFilter = ui.ImageFilter.shader(shader);
          }

          // Fast frost-melt transition inside droplet: bar sigma at rest -> 0.0px pure crystal glass on lift
          final meltT = (1.0 - clampedLift).clamp(0.0, 1.0);
          final dropletFrostSigma = sigma > 0 ? sigma * meltT * meltT * meltT : 0.0;

          return MouseRegion(
            cursor: SystemMouseCursors.click,
            onHover: (event) {
              if (_isInteracting) return;
              _pointerLightX = (event.localPosition.dx / math.max(totalWidth, 1.0)).clamp(0.0, 1.0);
              final index = _dxToSlot(event.localPosition.dx, totalWidth)
                  .round()
                  .clamp(0, _tabCount - 1);
              if (_hoverIndex == index && _previewing) return;
              _previewing = true;
              _hoverIndex = index;
              _setSpring(_xSpring, index.toDouble(), config: _ZakiSprings.snap);
              _setSpring(_liftSpring, 0.82, config: _ZakiSprings.lift);
            },
            onExit: (_) {
              _previewing = false;
              if (_isInteracting) return;
              _hoverIndex = widget.selectedIndex;
              _setSpring(_xSpring, _hoverIndex.toDouble(), config: _ZakiSprings.snap);
              _setSpring(_liftSpring, 0.0, config: _ZakiSprings.settle);
            },
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => _handlePointerDown(e, totalWidth),
              onPointerMove: (e) => _handlePointerMove(e, totalWidth),
              onPointerUp: (e) => _handlePointerUp(e, totalWidth),
              onPointerCancel: _handlePointerCancel,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (_) {},
                child: Transform.scale(
                  scaleX: barGrowX,
                  scaleY: 1.0,
                  child: Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      // ── 1. Bar Outer Shadow (--lg-shadow) + Frosted Glass Capsule ──
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(_barHeight * 0.5),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.10),
                                blurRadius: 28,
                                offset: const Offset(0, 8),
                                blurStyle: BlurStyle.outer,
                              ),
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.06),
                                blurRadius: 3,
                                offset: const Offset(0, 1),
                                blurStyle: BlurStyle.outer,
                              ),
                            ],
                          ),
                          child: ClipPath(
                            clipper: _BarMinusDropletClipper(
                              barRadius: _barHeight * 0.5,
                              dropletRect: dropletRect,
                              isLifted: clampedLift > 0.01 && sigma > 0,
                            ),
                            child: BackdropFilter(
                              enabled: sigma > 0,
                              filter: ui.ImageFilter.compose(
                                outer: _glassColorMatrix(
                                  saturate: isDark ? 1.60 : 1.85,
                                  brightness: isDark ? 0.97 : 1.04,
                                ),
                                inner: ui.ImageFilter.blur(
                                  sigmaX: sigma,
                                  sigmaY: sigma,
                                ),
                              ),
                              child: CustomPaint(
                                foregroundPainter: _TouchBloomPainter(
                                  lightX: _pointerLightX,
                                  intensity: swellVal.clamp(0.0, 1.0),
                                  isDark: isDark,
                                ),
                                child: ColoredBox(color: glassColor),
                              ),
                            ),
                          ),
                        ),
                      ),

                      // ── 1b. Bar Diagonal Specular Rim (merges cleanly into lifted droplet meniscus) ──
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ClipPath(
                            clipper: _BarMinusDropletClipper(
                              barRadius: _barHeight * 0.5,
                              dropletRect: dropletRect.deflate(1.2),
                              isLifted: clampedLift > 0.14 && sigma > 0,
                            ),
                            child: CustomPaint(
                              painter: _OuterCapsuleRimPainter(isDark: isDark),
                            ),
                          ),
                        ),
                      ),

                      // ── 2. Working Resting Frosted Selection Pill (.lg-track__select) ──
                      if (restAlpha > 0.01)
                        Positioned.fromRect(
                          rect: restRect,
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _RestingFrostedPillPainter(
                                isDark: isDark,
                                alpha: restAlpha,
                              ),
                            ),
                          ),
                        ),

                      // ── 3. Big Lifted Liquid Glass Droplet Lens (Placed BEHIND Tab Row so icons stay razor-sharp!) ──
                      if (clampedLift > 0.01 && sigma > 0)
                        Positioned.fromRect(
                          rect: dropletRect,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(pillHeight * 0.5),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(
                                      alpha: (isDark ? 0.38 : 0.18) * clampedLift,
                                    ),
                                    blurRadius: 24 * clampedLift + 2,
                                    offset: Offset(0, 7 * clampedLift),
                                    blurStyle: BlurStyle.outer,
                                  ),
                                ],
                              ),
                              child: canUseGpuRefraction
                                  ? ClipRRect(
                                      borderRadius: BorderRadius.circular(pillHeight * 0.5),
                                      child: BackdropFilter(
                                        enabled: dropletFrostSigma > 0.15,
                                        filter: ui.ImageFilter.blur(
                                          sigmaX: dropletFrostSigma,
                                          sigmaY: dropletFrostSigma,
                                        ),
                                        child: BackdropFilter(
                                          enabled: gpuLensFilter != null,
                                          filter: gpuLensFilter ??
                                              ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0),
                                          child: ColoredBox(
                                            color: glassColor.withValues(
                                              alpha: glassColor.a * meltT * meltT,
                                            ),
                                            child: const SizedBox.expand(),
                                          ),
                                        ),
                                      ),
                                    )
                                  : Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        RawMagnifier(
                                          size: Size(pillWidth, pillHeight),
                                          magnificationScale: 1.0 + (0.16 * clampedLift),
                                          decoration: MagnifierDecoration(
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(pillHeight * 0.5),
                                            ),
                                          ),
                                        ),
                                        CustomPaint(
                                          painter: _FallbackDropletRimPainter(
                                            isDark: isDark,
                                            liftFactor: clampedLift,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ),
                        ),

                      // ── 4a. Tab Row Outside Lifted Droplet (idle outline glyphs while lens is lifted) ──
                      Positioned.fill(
                        child: ClipPath(
                          clipper: _BarMinusDropletClipper(
                            barRadius: _barHeight * 0.5 + 24.0,
                            dropletRect: dropletRect,
                            isLifted: clampedLift > 0.02,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: _barPad),
                            child: Row(
                              children: List.generate(_tabCount, (i) {
                                final isRestSelected =
                                    clampedLift <= 0.02 && i == widget.selectedIndex;
                                return Expanded(
                                  child: Semantics(
                                    button: true,
                                    selected: i == widget.selectedIndex,
                                    onTap: () => widget.onTabSelected(i),
                                    child: _TabDestinationItem(
                                      spec: tabs[i],
                                      showActiveGlyph: isRestSelected,
                                      color: isRestSelected ? activeAccent : idleInk,
                                      scale: 1.0,
                                      liftY: 0.0,
                                      isDark: isDark,
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ),
                        ),
                      ),

                      // ── 4b. Tab Row Inside Lifted Droplet (crisp hovering filled #0091FF glyphs right up to capsule rim!) ──
                      if (clampedLift > 0.02)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: ClipPath(
                              clipper: _InsideDropletClipper(dropletRRect: dropletRRect),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: _barPad),
                                child: Row(
                                  children: List.generate(_tabCount, (i) {
                                    final slotCenter = _barPad + (i + 0.5) * slotWidth;
                                    final halfReach = math.max(pillWidth * 0.55, slotWidth * 0.6);
                                    final coverage = (1.0 -
                                            ((dropletRect.center.dx - slotCenter).abs() /
                                                halfReach))
                                        .clamp(0.0, 1.0);
                                    final hoverScale =
                                        1.0 + 0.11 * coverage * clampedLift;
                                    final hoverLiftY = -2.6 * coverage * clampedLift;
                                    return Expanded(
                                      child: _TabDestinationItem(
                                        spec: tabs[i],
                                        showActiveGlyph: true,
                                        color: activeAccent,
                                        scale: hoverScale,
                                        liftY: hoverLiftY,
                                        isDark: isDark,
                                      ),
                                    );
                                  }),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TabSpec {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  const _TabSpec(this.icon, this.activeIcon, this.label);
}

class _TabDestinationItem extends StatelessWidget {
  final _TabSpec spec;
  final bool showActiveGlyph;
  final Color color;
  final double scale;
  final double liftY;
  final bool isDark;

  const _TabDestinationItem({
    required this.spec,
    required this.showActiveGlyph,
    required this.color,
    required this.scale,
    required this.liftY,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 66,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Transform.translate(
              offset: Offset(0, liftY),
              child: Transform.scale(
                scale: scale,
                child: Icon(
                  showActiveGlyph ? spec.activeIcon : spec.icon,
                  size: 25,
                  color: color,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Transform.scale(
              scale: 1.0 + (scale - 1.0) * 0.45,
              child: Text(
                spec.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                  letterSpacing: 0.05,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Subtracts the full lifted droplet capsule (no concentric inner ring) when `isLifted` is true.
class _BarMinusDropletClipper extends CustomClipper<Path> {
  final double barRadius;
  final Rect dropletRect;
  final bool isLifted;

  const _BarMinusDropletClipper({
    required this.barRadius,
    required this.dropletRect,
    required this.isLifted,
  });

  @override
  Path getClip(Size size) {
    final barPath = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(barRadius)),
      );
    if (!isLifted || dropletRect.isEmpty) {
      return barPath;
    }
    final hole = dropletRect.deflate(0.45);
    final holePath = Path()
      ..addRRect(
        RRect.fromRectAndRadius(hole, Radius.circular(hole.height * 0.5)),
      );
    return Path.combine(PathOperation.difference, barPath, holePath);
  }

  @override
  bool shouldReclip(covariant _BarMinusDropletClipper old) =>
      old.barRadius != barRadius ||
      old.dropletRect != dropletRect ||
      old.isLifted != isLifted;
}

/// Clips strictly INSIDE the lifted droplet capsule so icons fill in blue right at the glass boundary.
class _InsideDropletClipper extends CustomClipper<Path> {
  final RRect dropletRRect;

  const _InsideDropletClipper({required this.dropletRRect});

  @override
  Path getClip(Size size) => Path()..addRRect(dropletRRect);

  @override
  bool shouldReclip(covariant _InsideDropletClipper old) =>
      old.dropletRRect != dropletRRect;
}

/// Light bloom under the finger (.lg-glass::after in zakisheriff/Liquid-Glass/src/styles/base.css).
class _TouchBloomPainter extends CustomPainter {
  final double lightX;
  final double intensity;
  final bool isDark;

  const _TouchBloomPainter({
    required this.lightX,
    required this.intensity,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (intensity <= 0.01 || size.isEmpty) return;
    final rect = Offset.zero & size;
    final alignX = (lightX * 2.0 - 1.0).clamp(-1.0, 1.0);
    final glowAlpha = (isDark ? 0.16 : 0.45) * intensity;
    final paint = Paint()
      ..shader = RadialGradient(
        center: Alignment(alignX, 0.0),
        radius: 0.85,
        colors: [
          Colors.white.withValues(alpha: glowAlpha),
          Colors.white.withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(size.height * 0.5)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _TouchBloomPainter old) =>
      old.lightX != lightX || old.intensity != intensity || old.isDark != isDark;
}

/// Baked diagonal specular hairline rim on the outer capsule bar (refraction.ts lines 290-300).
class _OuterCapsuleRimPainter extends CustomPainter {
  final bool isDark;
  const _OuterCapsuleRimPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(0.5);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(size.height * 0.5));

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..shader = SweepGradient(
        center: Alignment.center,
        transform: const GradientRotation(math.pi * 0.25),
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.28), // bottom-right internal reflection
                Colors.white.withValues(alpha: 0.07), // bottom-left dim
                Colors.white.withValues(alpha: 0.42), // top-left primary light
                Colors.white.withValues(alpha: 0.07), // top-right dim
                Colors.white.withValues(alpha: 0.28),
              ]
            : [
                Colors.white.withValues(alpha: 0.65),
                Colors.black.withValues(alpha: 0.06),
                Colors.white.withValues(alpha: 0.85),
                Colors.black.withValues(alpha: 0.06),
                Colors.white.withValues(alpha: 0.65),
              ],
        stops: const [0.0, 0.25, 0.50, 0.75, 1.0],
      ).createShader(rect);

    canvas.drawRRect(rrect, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _OuterCapsuleRimPainter old) => old.isDark != isDark;
}

/// Working resting luminous frosted pillow (.lg-track__select).
class _RestingFrostedPillPainter extends CustomPainter {
  final bool isDark;
  final double alpha;

  const _RestingFrostedPillPainter({
    required this.isDark,
    required this.alpha,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (alpha <= 0.01) return;
    final rect = Offset.zero & size;
    final radius = Radius.circular(size.height * 0.5);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    if (isDark) {
      final radialPaint = Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.15, -0.2),
          radius: 0.80,
          colors: [
            Colors.white.withValues(alpha: 0.11 * alpha),
            Colors.white.withValues(alpha: 0.19 * alpha),
            Colors.white.withValues(alpha: 0.28 * alpha),
          ],
          stops: const [0.0, 0.70, 1.0],
        ).createShader(rect);
      canvas.drawRRect(rrect, radialPaint);

      final sheenPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.20 * alpha),
            Colors.white.withValues(alpha: 0.05 * alpha),
            Colors.white.withValues(alpha: 0.14 * alpha),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(rect);
      canvas.drawRRect(rrect, sheenPaint);

      final restRimPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.42 * alpha),
            Colors.white.withValues(alpha: 0.10 * alpha),
            Colors.white.withValues(alpha: 0.26 * alpha),
          ],
        ).createShader(rect);
      canvas.drawRRect(rrect.deflate(0.5), restRimPaint);
    } else {
      final lightFill = Paint()
        ..color = Colors.black.withValues(alpha: 0.075 * alpha);
      canvas.drawRRect(rrect, lightFill);

      final lightRimPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.78 * alpha),
            Colors.black.withValues(alpha: 0.05 * alpha),
            Colors.black.withValues(alpha: 0.10 * alpha),
          ],
        ).createShader(rect);
      canvas.drawRRect(rrect.deflate(0.5), lightRimPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RestingFrostedPillPainter old) =>
      old.isDark != isDark || old.alpha != alpha;
}

/// Non-Impeller fallback iridescent droplet rim painter (used in flutter test / non-shader targets).
class _FallbackDropletRimPainter extends CustomPainter {
  final bool isDark;
  final double liftFactor;

  const _FallbackDropletRimPainter({
    required this.isDark,
    required this.liftFactor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (liftFactor <= 0.01) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(size.height * 0.5));

    final fillPaint = Paint()
      ..color = Colors.white.withValues(alpha: (isDark ? 0.08 : 0.13) * liftFactor);
    canvas.drawRRect(rrect, fillPaint);

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = SweepGradient(
        center: Alignment.center,
        transform: const GradientRotation(math.pi * 0.25),
        colors: [
          const Color(0xFFDCEBFF).withValues(alpha: 0.45 * liftFactor),
          Colors.white.withValues(alpha: 0.10 * liftFactor),
          const Color(0xFFFFE6F7).withValues(alpha: 0.62 * liftFactor),
          Colors.white.withValues(alpha: 0.10 * liftFactor),
          const Color(0xFFDCEBFF).withValues(alpha: 0.45 * liftFactor),
        ],
        stops: const [0.0, 0.25, 0.50, 0.75, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.5), rimPaint);
  }

  @override
  bool shouldRepaint(covariant _FallbackDropletRimPainter old) =>
      old.isDark != isDark || old.liftFactor != liftFactor;
}
