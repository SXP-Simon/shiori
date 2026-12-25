import 'package:flutter/material.dart';

import '../../models/anime_models.dart';
import '../../theme/nouveau_palette.dart';
import '../../theme/nouveau_theme.dart';
import 'nouveau_network_image.dart';
import 'prism_press.dart';

class AnimePosterCard extends StatefulWidget {
  const AnimePosterCard({
    super.key,
    required this.item,
    required this.titleLanguage,
    required this.onTap,
    this.aspectRatio = 0.67,
  });

  final AnimeCardItem item;
  final TitleLanguage titleLanguage;
  final VoidCallback onTap;
  final double aspectRatio;

  @override
  State<AnimePosterCard> createState() => _AnimePosterCardState();
}

class _AnimePosterCardState extends State<AnimePosterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final textTheme = Theme.of(context).textTheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final item = widget.item;
    final hasSub = item.subCount > 0;
    final hasDub = item.dubCount > 0;
    final epFallback =
        !hasSub && !hasDub && item.latestEp.trim().isNotEmpty
            ? item.latestEp.trim()
            : null;
    const cardRadius = BorderRadius.all(Radius.circular(24));

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PrismPress(
        onTap: widget.onTap,
        scaleDown: 0.972,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: widget.aspectRatio,
              child: AnimatedContainer(
                duration: disableMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: NouveauMotion.curve,
                decoration: BoxDecoration(
                  borderRadius: cardRadius,
                  border: Border.all(
                    color: NouveauColors.gold.withValues(
                      alpha: _hovered ? 0.65 : 0.32,
                    ),
                    width: _hovered ? 1.25 : 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: palette.shadowColor.withValues(
                        alpha: _hovered ? 0.32 : 0.20,
                      ),
                      blurRadius: _hovered ? 22 : 16,
                      offset: Offset(0, _hovered ? 9 : 6),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: cardRadius,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      NouveauNetworkImage(
                        url: item.posterUrl,
                        fallbackUrl: item.backdropUrl,
                        fit: BoxFit.cover,
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 44,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.36),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (hasSub || hasDub || epFallback != null)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: _AudioDualBadge(
                            subCount: item.subCount,
                            dubCount: item.dubCount,
                            fallback: epFallback,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                item.titleFor(widget.titleLanguage),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium?.copyWith(
                  fontSize: 14.5,
                  height: 1.24,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AudioDualBadge extends StatelessWidget {
  const _AudioDualBadge({
    required this.subCount,
    required this.dubCount,
    this.fallback,
  });

  final int subCount;
  final int dubCount;
  final String? fallback;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final hasSub = subCount > 0;
    final hasDub = dubCount > 0;

    final baseStyle = textTheme.labelSmall?.copyWith(
      fontSize: 10,
      fontWeight: FontWeight.w700,
      height: 1.0,
      letterSpacing: 0.2,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xA608080B),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: 0.16)
              : NouveauColors.gold.withValues(alpha: 0.48),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasSub)
            Text(
              'SUB $subCount',
              maxLines: 1,
              style: baseStyle?.copyWith(color: NouveauColors.softIvory),
            ),
          if (hasSub && hasDub)
            Container(
              width: 1,
              height: 9,
              margin: const EdgeInsets.symmetric(horizontal: 5),
              color: NouveauColors.gold.withValues(alpha: 0.52),
            ),
          if (hasDub)
            Text(
              'DUB $dubCount',
              maxLines: 1,
              style: baseStyle?.copyWith(color: NouveauColors.gold),
            ),
          if (!hasSub && !hasDub && fallback != null)
            Text(
              fallback!,
              maxLines: 1,
              style: baseStyle?.copyWith(color: NouveauColors.softIvory),
            ),
        ],
      ),
    );
  }
}
