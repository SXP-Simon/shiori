import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/nouveau_palette.dart';
import '../../theme/nouveau_theme.dart';
import 'prism_press.dart';

@immutable
class PillOption<T> {
  const PillOption({
    required this.value,
    this.label,
    this.icon,
  });

  final T value;
  final String? label;
  final IconData? icon;
}

class PrismSegmentedPill<T> extends StatelessWidget {
  const PrismSegmentedPill({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.compact = false,
    this.minSlotWidth,
  });

  final List<PillOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool compact;
  final double? minSlotWidth;

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return const SizedBox.shrink();

    final palette = context.nouveau;
    final scheme = palette.scheme;
    final dark = palette.brightness == Brightness.dark;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final count = options.length;
    final selectedIndex =
        options.indexWhere((o) => o.value == selected).clamp(0, count - 1);
    final alignX =
        count == 1 ? 0.0 : -1.0 + (2.0 * selectedIndex / (count - 1));

    final hasLabels = options.any((o) => (o.label ?? '').isNotEmpty);
    final hasIcons = options.any((o) => o.icon != null);
    final maxVisualLen = options.fold<double>(0, (prev, o) {
      final text = o.label ?? '';
      var units = 0.0;
      for (final rune in text.runes) {
        units += rune > 0x2E80 ? 1.55 : 0.92;
      }
      return math.max(prev, units);
    });

    final double computedWidth = hasLabels && hasIcons
        ? math.max(compact ? 74.0 : 94.0, maxVisualLen * 11.5 + 36)
        : hasLabels
            ? math.max(compact ? 50.0 : 66.0, maxVisualLen * 11.0 + 22)
            : (compact ? 38.0 : 46.0);
    final double slotWidth =
        minSlotWidth != null ? math.max(minSlotWidth!, computedWidth) : computedWidth;
    final double slotHeight = compact ? 32 : 38;

    final labelStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
          fontSize: compact ? 11.5 : 12.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.02,
        );

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: palette.goldStroke,
          width: 1,
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              alignment: Alignment(alignX, 0),
              duration: disableMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 440),
              curve: NouveauMotion.curve,
              child: FractionallySizedBox(
                widthFactor: 1.0 / count,
                heightFactor: 1.0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: dark
                        ? Color.alphaBlend(
                            scheme.primary.withValues(alpha: 0.22),
                            const Color(0xCC222228),
                          )
                        : scheme.primary,
                    borderRadius: BorderRadius.circular(999),
                    gradient: dark
                        ? null
                        : LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color.lerp(scheme.primary, Colors.white, 0.12)!,
                              scheme.primary,
                            ],
                          ),
                    border: Border.all(
                      color: dark
                          ? scheme.primary.withValues(alpha: 0.45)
                          : NouveauColors.gold.withValues(alpha: 0.5),
                      width: 0.9,
                    ),
                    boxShadow: dark
                        ? null
                        : [
                            BoxShadow(
                              color: palette.shadowColor,
                              blurRadius: 10,
                              offset: const Offset(0, 2),
                            ),
                          ],
                  ),
                ),
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: options.map((option) {
              final isSelected = option.value == selected;
              final fgColor = isSelected
                  ? (dark ? const Color(0xFFF4F4F7) : scheme.onPrimary)
                  : scheme.onSurfaceVariant;

              return SizedBox(
                width: slotWidth,
                height: slotHeight,
                child: PrismPress(
                  onTap: () {
                    if (option.value != selected) {
                      HapticFeedback.selectionClick();
                      onChanged(option.value);
                    }
                  },
                  scaleDown: 0.95,
                  borderRadius: BorderRadius.circular(999),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (option.icon != null)
                            Icon(
                              option.icon,
                              size: compact ? 15 : 16,
                              color: fgColor,
                            ),
                          if (option.icon != null &&
                              (option.label ?? '').isNotEmpty)
                            const SizedBox(width: 4),
                          if ((option.label ?? '').isNotEmpty)
                            Flexible(
                              child: Text(
                                option.label!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: labelStyle?.copyWith(color: fgColor),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
