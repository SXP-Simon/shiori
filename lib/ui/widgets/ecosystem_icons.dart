import 'package:flutter/widgets.dart';
import 'package:shiori_ui/shiori_ui.dart';

// The host owns the official, transparent WebP assets.
const _bangumi = AssetImage('assets/icons/bangumi.webp');
const _kazumi = AssetImage('assets/icons/kazumi.webp');
const _animeko = AssetImage('assets/icons/animeko.webp');

class BangumiIcon extends NouveauBrandIcon {
  const BangumiIcon({super.key, super.size, super.color, super.muted})
    : super(image: _bangumi);
}

class BangumiGlyphBadge extends NouveauBrandIcon {
  const BangumiGlyphBadge({super.key, super.size, super.muted})
    : super.bangumiBadge(image: _bangumi);
}

class KazumiIcon extends NouveauBrandIcon {
  const KazumiIcon({super.key, super.size, super.color, super.muted})
    : super(image: _kazumi);
}

class KazumiGlyphBadge extends NouveauBrandIcon {
  const KazumiGlyphBadge({super.key, super.size, super.muted, this.cdn = false})
    : super.kazumiBadge(image: _kazumi, cdn: cdn);

  final bool cdn;
}

class AnimekoIcon extends NouveauBrandIcon {
  const AnimekoIcon({super.key, super.size, super.color, super.muted})
    : super(image: _animeko);
}

class AnimekoGlyphBadge extends NouveauBrandIcon {
  const AnimekoGlyphBadge({super.key, super.size, super.muted})
    : super.animekoBadge(image: _animeko);
}

class SourceEcosystemGlyphBadge extends NouveauBrandPair {
  const SourceEcosystemGlyphBadge({super.key, super.size})
    : super(first: _kazumi, second: _animeko);
}
