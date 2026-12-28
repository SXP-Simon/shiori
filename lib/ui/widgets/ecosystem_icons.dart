import 'package:flutter/material.dart';

/// Official app/favicon icons for Bangumi (`bgm.tv`), Kazumi (`Predidit/Kazumi`),
/// and Animeko (`open-ani/animeko`), bundled as 128×128 RGBA WebP assets with
/// transparent alpha channels (~16.7 KB total) so they blend natively in both
/// light and dark themes.

const String _kBangumiAsset = 'assets/icons/bangumi.webp';
const String _kKazumiAsset = 'assets/icons/kazumi.webp';
const String _kAnimekoAsset = 'assets/icons/animeko.webp';

const Color _kKazumiBrand = Color(0xFF4CAF50);

const ColorFilter _kMutedFilter = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 0.50, 0,
]);

class _OfficialAssetIcon extends StatelessWidget {
  const _OfficialAssetIcon({
    required this.asset,
    required this.size,
    required this.muted,
    this.padding = 0,
  });

  final String asset;
  final double size;
  final bool muted;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final dim = size - padding * 2;
    Widget image = Image.asset(
      asset,
      width: dim,
      height: dim,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      excludeFromSemantics: true,
    );
    if (muted) {
      image = ColorFiltered(colorFilter: _kMutedFilter, child: image);
    }
    return SizedBox(
      width: size,
      height: size,
      child: padding > 0
          ? Padding(
              padding: EdgeInsets.all(padding),
              child: Center(child: image),
            )
          : Center(child: image),
    );
  }
}

/// Official Bangumi (`bgm.tv`) pink TV icon with transparent alpha channel.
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
  Widget build(BuildContext context) =>
      _OfficialAssetIcon(asset: _kBangumiAsset, size: size, muted: muted);
}

class BangumiGlyphBadge extends StatelessWidget {
  const BangumiGlyphBadge({super.key, this.size = 38, this.muted = false});

  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context) => _OfficialAssetIcon(
    asset: _kBangumiAsset,
    size: size,
    muted: muted,
    padding: size * 0.06,
  );
}

/// Official Kazumi (`Predidit/Kazumi`) icon with transparent alpha channel.
class KazumiIcon extends StatelessWidget {
  const KazumiIcon({super.key, this.size = 18, this.color, this.muted = false});

  final double size;
  final Color? color;
  final bool muted;

  @override
  Widget build(BuildContext context) =>
      _OfficialAssetIcon(asset: _kKazumiAsset, size: size, muted: muted);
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
      padding: size * 0.04,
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
            right: -2,
            bottom: -2,
            child: Container(
              width: 15,
              height: 15,
              decoration: BoxDecoration(
                color: scheme.surface,
                shape: BoxShape.circle,
                border: Border.all(color: tint.withValues(alpha: 0.55), width: 1),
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

/// Official Animeko (`open-ani/animeko`) circular icon with transparent alpha channel.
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
  Widget build(BuildContext context) =>
      _OfficialAssetIcon(asset: _kAnimekoAsset, size: size, muted: muted);
}

class AnimekoGlyphBadge extends StatelessWidget {
  const AnimekoGlyphBadge({super.key, this.size = 38, this.muted = false});

  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context) => _OfficialAssetIcon(
    asset: _kAnimekoAsset,
    size: size,
    muted: muted,
    padding: size * 0.05,
  );
}

/// Dual-mark badge displaying the official transparent Kazumi and Animeko icons.
class SourceEcosystemGlyphBadge extends StatelessWidget {
  const SourceEcosystemGlyphBadge({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    final mini = size * 0.62;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(left: 0, top: 0, child: KazumiIcon(size: mini)),
          Positioned(right: 0, bottom: 0, child: AnimekoIcon(size: mini)),
        ],
      ),
    );
  }
}
