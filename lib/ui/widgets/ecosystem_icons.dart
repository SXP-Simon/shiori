import 'package:flutter/material.dart';

/// Official app/favicon icons for Bangumi (`bgm.tv`), Kazumi (`Predidit/Kazumi`),
/// and Animeko (`open-ani/animeko`), bundled as compact 128×128 WebP assets
/// (~9.4 KB total) so source and ecosystem entries are immediately recognizable.

const String _kBangumiAsset = 'assets/icons/bangumi.webp';
const String _kKazumiAsset = 'assets/icons/kazumi.webp';
const String _kAnimekoAsset = 'assets/icons/animeko.webp';

const Color _kBangumiBrand = Color(0xFFF09199);
const Color _kKazumiBrand = Color(0xFF4CAF50);
const Color _kAnimekoBrand = Color(0xFF56A8F5);

const ColorFilter _kMutedFilter = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 0.55, 0,
]);

class _OfficialAssetIcon extends StatelessWidget {
  const _OfficialAssetIcon({
    required this.asset,
    required this.size,
    required this.muted,
    this.radiusFactor = 0.24,
    this.padding = 0,
    this.background,
    this.borderColor,
  });

  final String asset;
  final double size;
  final bool muted;
  final double radiusFactor;
  final double padding;
  final Color? background;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * radiusFactor);
    Widget image = Image.asset(
      asset,
      width: size - padding * 2,
      height: size - padding * 2,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      excludeFromSemantics: true,
    );
    if (muted) {
      image = ColorFiltered(colorFilter: _kMutedFilter, child: image);
    }
    return Container(
      width: size,
      height: size,
      padding: padding > 0 ? EdgeInsets.all(padding) : null,
      decoration: BoxDecoration(
        color: background,
        borderRadius: radius,
        border: borderColor == null
            ? null
            : Border.all(color: borderColor!, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Center(
        child: ClipRRect(
          borderRadius: padding > 0
              ? BorderRadius.circular((size - padding * 2) * 0.18)
              : radius,
          child: image,
        ),
      ),
    );
  }
}

/// Official Bangumi (`bgm.tv`) pink TV icon.
class BangumiIcon extends StatelessWidget {
  const BangumiIcon({
    super.key,
    this.size = 18,
    this.color,
    this.muted = false,
  });

  final double size;
  final Color? color;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _OfficialAssetIcon(
      asset: _kBangumiAsset,
      size: size,
      muted: muted,
      borderColor: (muted ? scheme.outline : _kBangumiBrand).withValues(
        alpha: 0.28,
      ),
    );
  }
}

class BangumiGlyphBadge extends StatelessWidget {
  const BangumiGlyphBadge({super.key, this.size = 38, this.muted = false});

  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _OfficialAssetIcon(
      asset: _kBangumiAsset,
      size: size,
      muted: muted,
      radiusFactor: 0.30,
      borderColor: (muted ? scheme.outline : _kBangumiBrand).withValues(
        alpha: 0.32,
      ),
    );
  }
}

/// Official Kazumi (`Predidit/Kazumi`) app icon.
class KazumiIcon extends StatelessWidget {
  const KazumiIcon({super.key, this.size = 18, this.color, this.muted = false});

  final double size;
  final Color? color;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _OfficialAssetIcon(
      asset: _kKazumiAsset,
      size: size,
      muted: muted,
      background: scheme.surfaceContainerLowest.withValues(alpha: 0.9),
      borderColor: (muted ? scheme.outline : _kKazumiBrand).withValues(
        alpha: 0.28,
      ),
    );
  }
}

class KazumiGlyphBadge extends StatelessWidget {
  const KazumiGlyphBadge({
    super.key,
    this.size = 38,
    this.muted = false,
    this.cdn = false,
  });

  final double size;
  final bool muted;
  final bool cdn;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = muted ? scheme.outline : _kKazumiBrand;
    final badge = _OfficialAssetIcon(
      asset: _kKazumiAsset,
      size: size,
      muted: muted,
      radiusFactor: 0.30,
      padding: size * 0.06,
      background: scheme.surfaceContainerLowest.withValues(alpha: 0.94),
      borderColor: tint.withValues(alpha: 0.32),
    );
    if (!cdn) return badge;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          badge,
          Positioned(
            right: -3,
            bottom: -3,
            child: Container(
              width: 15,
              height: 15,
              decoration: BoxDecoration(
                color: scheme.surface,
                shape: BoxShape.circle,
                border: Border.all(color: tint.withValues(alpha: 0.5), width: 1),
              ),
              alignment: Alignment.center,
              child: Icon(Icons.bolt_rounded, size: 11, color: tint),
            ),
          ),
        ],
      ),
    );
  }
}

/// Official Animeko (`open-ani/animeko`) app icon.
class AnimekoIcon extends StatelessWidget {
  const AnimekoIcon({
    super.key,
    this.size = 18,
    this.color,
    this.muted = false,
  });

  final double size;
  final Color? color;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _OfficialAssetIcon(
      asset: _kAnimekoAsset,
      size: size,
      muted: muted,
      borderColor: (muted ? scheme.outline : _kAnimekoBrand).withValues(
        alpha: 0.28,
      ),
    );
  }
}

class AnimekoGlyphBadge extends StatelessWidget {
  const AnimekoGlyphBadge({super.key, this.size = 38, this.muted = false});

  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _OfficialAssetIcon(
      asset: _kAnimekoAsset,
      size: size,
      muted: muted,
      radiusFactor: 0.30,
      borderColor: (muted ? scheme.outline : _kAnimekoBrand).withValues(
        alpha: 0.32,
      ),
    );
  }
}

/// Dual-mark badge displaying the official Kazumi and Animeko icons side by side.
class SourceEcosystemGlyphBadge extends StatelessWidget {
  const SourceEcosystemGlyphBadge({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mini = size * 0.58;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: KazumiIcon(size: mini),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(mini * 0.28),
                border: Border.all(color: scheme.surface, width: 1.5),
              ),
              child: AnimekoIcon(size: mini),
            ),
          ),
        ],
      ),
    );
  }
}
