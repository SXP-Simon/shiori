import 'package:flutter/material.dart';

import '../../theme/nouveau_theme.dart';

class PrismPress extends StatefulWidget {
  const PrismPress({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scaleDown = 0.975,
    this.borderRadius,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scaleDown;
  final BorderRadius? borderRadius;

  @override
  State<PrismPress> createState() => _PrismPressState();
}

class _PrismPressState extends State<PrismPress> {
  bool _pressed = false;

  bool get _interactive => widget.onTap != null || widget.onLongPress != null;

  void _setPressed(bool value) {
    if (!_interactive || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final scale = (!disableMotion && _pressed) ? widget.scaleDown : 1.0;

    Widget content = widget.child;
    if (widget.borderRadius != null) {
      content = ClipRRect(
        borderRadius: widget.borderRadius!,
        child: content,
      );
    }

    return Semantics(
      button: _interactive,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        child: AnimatedScale(
          scale: scale,
          duration: disableMotion
              ? Duration.zero
              : const Duration(milliseconds: 140),
          curve: NouveauMotion.curve,
          child: content,
        ),
      ),
    );
  }
}
