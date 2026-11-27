import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/music/music_providers.dart';
import '../../core/theme/app_colors.dart';

/// Reusable frosted glass AppBar with thin bottom border and system status bar compatibility
class GlassAppBar extends ConsumerWidget implements PreferredSizeWidget {
  final Widget? title;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final bool automaticallyImplyLeading;
  final Widget? leading;
  final double? titleSpacing;
  final bool centerTitle;

  const GlassAppBar({
    super.key,
    this.title,
    this.actions,
    this.bottom,
    this.automaticallyImplyLeading = true,
    this.leading,
    this.titleSpacing,
    this.centerTitle = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final enabled = ref.watch(liquidGlassProvider);
    final blur = ref.watch(liquidGlassIntensityProvider);
    final opacity = ref.watch(liquidGlassOpacityProvider);

    return ClipRect(
      child: BackdropFilter(
        enabled: enabled,
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: AppBar(
          backgroundColor: Theme.of(context).colorScheme.surface.withValues(
            alpha: enabled ? 0.4 + opacity * 0.6 : 1,
          ),
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: automaticallyImplyLeading,
          leading: leading,
          title: title,
          actions: actions,
          titleSpacing: titleSpacing,
          centerTitle: centerTitle,
          systemOverlayStyle: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          ),
          bottom: bottom != null
              ? _PreferredSizeWidgetWithBorder(
                  bottom: bottom!,
                  isDark: isDark,
                )
              : PreferredSize(
                  preferredSize: const Size.fromHeight(0.5),
                  child: Container(
                    height: 0.5,
                    color: isDark
                        ? AppColors.glassBorderDark
                        : AppColors.glassBorderLight,
                  ),
                ),
        ),
      ),
    );
  }

  @override
  Size get preferredSize => Size.fromHeight(
        kToolbarHeight + (bottom?.preferredSize.height ?? 0.0),
      );
}

class _PreferredSizeWidgetWithBorder extends StatelessWidget
    implements PreferredSizeWidget {
  final PreferredSizeWidget bottom;
  final bool isDark;

  const _PreferredSizeWidgetWithBorder({
    required this.bottom,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        bottom,
        Container(
          height: 0.5,
          color: isDark
              ? AppColors.glassBorderDark
              : AppColors.glassBorderLight,
        ),
      ],
    );
  }

  @override
  Size get preferredSize => bottom.preferredSize;
}
