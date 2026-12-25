import 'package:flutter/material.dart';

import '../../models/anime_models.dart';
import '../../theme/nouveau_palette.dart';
import '../../theme/nouveau_theme.dart';
import 'nouveau_network_image.dart';
import 'prism_kits.dart';
import 'prism_press.dart';

class ResumeBackdropCard extends StatefulWidget {
  const ResumeBackdropCard({
    super.key,
    required this.progress,
    required this.titleLanguage,
    required this.onTap,
    this.onDismiss,
    this.width = 244,
  });

  final WatchProgress progress;
  final TitleLanguage titleLanguage;
  final VoidCallback onTap;
  final VoidCallback? onDismiss;
  final double width;

  @override
  State<ResumeBackdropCard> createState() => _ResumeBackdropCardState();
}

class _ResumeBackdropCardState extends State<ResumeBackdropCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final textTheme = Theme.of(context).textTheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final progress = widget.progress;
    const cardRadius = BorderRadius.all(Radius.circular(24));
    final artworkUrl = progress.backdropUrl.isNotEmpty
        ? progress.backdropUrl
        : progress.posterUrl;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        width: widget.width,
        child: PrismPress(
          onTap: widget.onTap,
          onLongPress: widget.onDismiss,
          scaleDown: 0.975,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: AnimatedContainer(
                  duration: disableMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: NouveauMotion.curve,
                  decoration: BoxDecoration(
                    borderRadius: cardRadius,
                    border: Border.all(
                      color: _hovered
                          ? NouveauColors.gold.withValues(alpha: 0.68)
                          : palette.goldStroke,
                      width: _hovered ? 1.25 : 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: palette.shadowColor.withValues(
                          alpha: _hovered ? 0.34 : 0.22,
                        ),
                        blurRadius: _hovered ? 22 : 18,
                        offset: Offset(0, _hovered ? 9 : 7),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: cardRadius,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        NouveauNetworkImage(
                          url: artworkUrl,
                          fallbackUrl: progress.posterUrl,
                          fit: BoxFit.cover,
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.20),
                                Colors.black.withValues(alpha: 0.78),
                              ],
                              stops: const [0.0, 0.50, 1.0],
                            ),
                          ),
                        ),
                        Center(
                          child: AnimatedScale(
                            scale: _hovered ? 1.08 : 1.0,
                            duration: disableMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 220),
                            curve: NouveauMotion.curve,
                            child: Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.black.withValues(alpha: 0.58),
                                border: Border.all(
                                  color: NouveauColors.gold.withValues(
                                    alpha: 0.78,
                                  ),
                                  width: 1.1,
                                ),
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                color: NouveauColors.softIvory,
                                size: 24,
                              ),
                            ),
                          ),
                        ),
                        if (widget.onDismiss != null)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: Tooltip(
                              message: '移除记录',
                              child: PrismPress(
                                onTap: widget.onDismiss,
                                scaleDown: 0.88,
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(0xAD08080B),
                                    border: Border.all(
                                      color: NouveauColors.gold.withValues(
                                        alpha: 0.42,
                                      ),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.close_rounded,
                                    size: 14,
                                    color: NouveauColors.softIvory,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          left: 10,
                          right: 10,
                          bottom: 10,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xAD08080B),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: NouveauColors.gold.withValues(
                                    alpha: 0.46,
                                  ),
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const PlayingWaveBars(
                                    color: NouveauColors.gold,
                                    size: 10,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      '续播 · EP ${progress.episodeNumber} · ${progress.formattedPosition}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.labelSmall?.copyWith(
                                        color: NouveauColors.softIvory,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        height: 1.0,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            height: 3.5,
                            color: NouveauColors.softIvory.withValues(
                              alpha: 0.22,
                            ),
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: progress.progressRatio,
                              child: Container(
                                decoration: const BoxDecoration(
                                  color: NouveauColors.gold,
                                  borderRadius: BorderRadius.horizontal(
                                    right: Radius.circular(999),
                                  ),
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
              const SizedBox(height: 7),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  progress.titleFor(widget.titleLanguage),
                  maxLines: 1,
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
      ),
    );
  }
}
