import 'package:flutter/material.dart';

/// Touch feedback for custom controls that do not draw Material ink.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.behavior,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final HitTestBehavior? behavior;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  bool _pressed = false;
  late final AnimationController _controller =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 85),
        reverseDuration: const Duration(milliseconds: 190),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_pressed) {
          _controller.reverse();
        }
      });
  late final Animation<double> _scale = Tween(
    begin: 1.0,
    end: 0.965,
  ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(_controller);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animate =
        !MediaQuery.disableAnimationsOf(context) &&
        (widget.onTap != null || widget.onLongPress != null);
    return GestureDetector(
      behavior: widget.behavior,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: animate
          ? (_) {
              _pressed = true;
              _controller.forward();
            }
          : null,
      onTapUp: animate
          ? (_) {
              _pressed = false;
              if (_controller.isCompleted) _controller.reverse();
            }
          : null,
      onTapCancel: animate
          ? () {
              _pressed = false;
              _controller.reverse();
            }
          : null,
      child: animate
          ? ScaleTransition(scale: _scale, child: widget.child)
          : widget.child,
    );
  }
}
