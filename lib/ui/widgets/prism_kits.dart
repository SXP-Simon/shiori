import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:shiori/theme/nouveau_palette.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/widgets/prism_press.dart';

/// iOS / prism_ui-inspired tinted squircle icon badge for grouped rows & headers.
class PrismGlyphBadge extends StatelessWidget {
  const PrismGlyphBadge({
    super.key,
    required this.icon,
    this.color,
    this.size = 32,
    this.iconSize = 17,
  });

  final IconData icon;
  final Color? color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final dark = palette.brightness == Brightness.dark;
    final tint = color ?? palette.scheme.primary;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: dark ? 0.22 : 0.13),
        borderRadius: BorderRadius.circular(size * 0.31),
        border: Border.all(
          color: tint.withValues(alpha: dark ? 0.36 : 0.24),
          width: 0.9,
        ),
      ),
      child: Center(
        child: Icon(icon, size: iconSize, color: tint),
      ),
    );
  }
}

/// Editorial Art Nouveau × prism_ui section header with clear functional title.
class PrismSectionHeader extends StatelessWidget {
  const PrismSectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.iconColor,
    this.badge,
    this.trailing,
  });

  final String title;
  final IconData? icon;
  final Color? iconColor;
  final String? badge;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        if (icon != null) ...[
          PrismGlyphBadge(
            icon: icon!,
            color: iconColor ?? scheme.primary,
            size: 30,
            iconSize: 16,
          ),
          const SizedBox(width: 10),
        ],
        Flexible(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (badge != null && badge!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: palette.goldStroke, width: 0.8),
                  ),
                  child: Text(
                    badge!,
                    style: textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 10),
          trailing!,
        ],
      ],
    );
  }
}

/// prism_ui-inspired grouped inset surface with continuous corners and hairline dividers.
class PrismGroupedCard extends StatelessWidget {
  const PrismGroupedCard({
    super.key,
    required this.children,
    this.header,
    this.radius = 24,
  });

  final List<Widget> children;
  final Widget? header;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (header != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
            child: header!,
          ),
        ],
        Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: palette.goldStroke, width: 1),
            boxShadow: [
              BoxShadow(
                color: palette.shadowColor,
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 0.8,
                    indent: 58,
                    endIndent: 16,
                    color: scheme.outlineVariant.withValues(alpha: 0.55),
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// prism_ui-inspired settings/action row with glyph badge, title, concise subtitle, and trailing widget.
class PrismListRow extends StatelessWidget {
  const PrismListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final content = Padding(
      padding: padding,
      child: Row(
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyLarge?.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 0,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 10),
            trailing!,
          ],
        ],
      ),
    );

    if (onTap == null) return content;
    return PrismPress(
      onTap: onTap,
      scaleDown: 0.985,
      child: content,
    );
  }
}

/// Subtle animated 3-bar golden audio equalizer indicator for the active episode.
class PlayingWaveBars extends StatefulWidget {
  const PlayingWaveBars({
    super.key,
    this.color = NouveauColors.gold,
    this.size = 14,
  });

  final Color color;
  final double size;

  @override
  State<PlayingWaveBars> createState() => _PlayingWaveBarsState();
}

class _PlayingWaveBarsState extends State<PlayingWaveBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value * math.pi * 2;
          final h1 = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t));
          final h2 = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t + 2.1));
          final h3 = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t + 4.2));
          final barW = math.max(2.0, widget.size * 0.22);
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _bar(barW, widget.size * h1),
              _bar(barW, widget.size * h2),
              _bar(barW, widget.size * h3),
            ],
          );
        },
      ),
    );
  }

  Widget _bar(double w, double h) => Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(999),
        ),
      );
}
