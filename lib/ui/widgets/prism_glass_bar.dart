import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/nouveau_palette.dart';
import '../../theme/nouveau_theme.dart';
import 'prism_press.dart';

class PrismGlassSurface extends StatelessWidget {
  const PrismGlassSurface({
    super.key,
    required this.child,
    this.borderRadius,
    this.padding,
    this.blur = 22,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blur;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final dark = palette.brightness == Brightness.dark;
    final radius = borderRadius ?? BorderRadius.circular(28);

    return Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: palette.shadowColor,
            blurRadius: dark ? 28 : 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: palette.glassFill,
              borderRadius: radius,
              border: Border.all(
                color: palette.glassBorder,
                width: 1,
              ),
              gradient: dark
                  ? null
                  : LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.white.withValues(alpha: 0.30),
                        Colors.transparent,
                      ],
                    ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// prism_ui-inspired Liquid Glass Navigation Dock with icons + crisp functional labels
/// and spring-sliding refractive lens indicator.
class PrismGlassDock extends StatefulWidget {
  const PrismGlassDock({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.icons,
    this.labels = const <String>[],
    this.vertical = false,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final List<IconData> icons;
  final List<String> labels;
  final bool vertical;

  @override
  State<PrismGlassDock> createState() => _PrismGlassDockState();
}

class _PrismGlassDockState extends State<PrismGlassDock> {
  static const double _slotWidth = 72;
  static const double _slotHeight = 52;
  static const double _verticalSlotHeight = 58;
  static const double _verticalSlotWidth = 62;

  bool _stretching = false;

  void _handleSelect(int index) {
    if (index == widget.selectedIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _stretching = true);
    widget.onSelect(index);
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _stretching = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.icons.isEmpty) return const SizedBox.shrink();

    final palette = context.nouveau;
    final scheme = palette.scheme;
    final dark = palette.brightness == Brightness.dark;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final count = widget.icons.length;
    final safeIndex = widget.selectedIndex.clamp(0, count - 1);
    final alignScalar =
        count == 1 ? 0.0 : -1.0 + (2.0 * safeIndex / (count - 1));
    final alignment = widget.vertical
        ? Alignment(0, alignScalar)
        : Alignment(alignScalar, 0);

    final children = List<Widget>.generate(count, (index) {
      final active = index == safeIndex;
      final label = index < widget.labels.length ? widget.labels[index] : '';
      final hSlotWidth = count >= 5 ? 62.0 : _slotWidth;
      return SizedBox(
        width: widget.vertical ? _verticalSlotWidth : hSlotWidth,
        height: widget.vertical ? _verticalSlotHeight : _slotHeight,
        child: PrismPress(
          onTap: () => _handleSelect(index),
          scaleDown: 0.93,
          borderRadius: BorderRadius.circular(999),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedScale(
                  scale: active ? 1.08 : 0.95,
                  duration: disableMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 340),
                  curve: NouveauMotion.curve,
                  child: Icon(
                    widget.icons[index],
                    size: 21,
                    color: active
                        ? scheme.primary
                        : scheme.onSurfaceVariant.withValues(alpha: 0.78),
                  ),
                ),
                if (label.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  AnimatedDefaultTextStyle(
                    duration: disableMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 280),
                    style: TextStyle(
                      fontFamily: 'LXGWWenKai',
                      fontSize: 10.5,
                      height: 1.15,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active
                          ? scheme.primary
                          : scheme.onSurfaceVariant.withValues(alpha: 0.80),
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    });

    return PrismGlassSurface(
      borderRadius: BorderRadius.circular(widget.vertical ? 32 : 999),
      padding: const EdgeInsets.all(5),
      blur: 26,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              alignment: alignment,
              duration: disableMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 480),
              curve: NouveauMotion.curve,
              child: FractionallySizedBox(
                widthFactor: widget.vertical ? 1.0 : 1.0 / count,
                heightFactor: widget.vertical ? 1.0 / count : 1.0,
                child: AnimatedScale(
                  scale: (!disableMotion && _stretching) ? 1.06 : 1.0,
                  duration: const Duration(milliseconds: 190),
                  curve: Curves.easeOutCubic,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(widget.vertical ? 26 : 999),
                      color: dark
                          ? scheme.primary.withValues(alpha: 0.18)
                          : null,
                      gradient: dark
                          ? null
                          : LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: 0.65),
                                NouveauColors.gold.withValues(alpha: 0.20),
                                scheme.primary.withValues(alpha: 0.12),
                              ],
                            ),
                      border: Border.all(
                        color: dark
                            ? scheme.primary.withValues(alpha: 0.42)
                            : NouveauColors.gold.withValues(alpha: 0.55),
                        width: 1,
                      ),
                      boxShadow: dark
                          ? null
                          : [
                              BoxShadow(
                                color:
                                    NouveauColors.gold.withValues(alpha: 0.22),
                                blurRadius: 14,
                                offset: const Offset(0, 2),
                              ),
                            ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.vertical)
            Column(mainAxisSize: MainAxisSize.min, children: children)
          else
            Row(mainAxisSize: MainAxisSize.min, children: children),
        ],
      ),
    );
  }
}
