import 'package:flutter/material.dart';

/// A short entrance for a section as it comes into view.
class SectionEntrance extends StatelessWidget {
  const SectionEntrance({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutBack,
      child: child,
      builder: (context, value, child) =>
          Transform.translate(offset: Offset(0, (1 - value) * 9), child: child),
    );
  }
}
