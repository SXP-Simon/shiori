import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';

import 'cast.dart';
import 'common.dart';
import 'images.dart';

/// AniList's remote profile color is an identity accent. Text and controls
/// still use Shiori's locally selected, contrast-tested color scheme.
const aniListProfileColors = {
  'blue': Color(0xFF3DB4F2),
  'purple': Color(0xFFC063FF),
  'pink': Color(0xFFFC9DD6),
  'orange': Color(0xFFEF881B),
  'red': Color(0xFFE13433),
  'green': Color(0xFF4DCA51),
  'gray': Color(0xFF677B94),
};

Color? aniListProfileColor(String value) {
  if (!RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(value)) {
    return aniListProfileColors[value];
  }
  return Color(0xFF000000 | int.parse(value.substring(1), radix: 16));
}

class AniListIdentityCard extends StatelessWidget {
  const AniListIdentityCard({
    super.key,
    required this.user,
    required this.profileColor,
    this.badge = '',
    this.createdAt = 0,
    this.actions,
    this.showBanner = true,
  });

  final AniListUser user;
  final String profileColor;
  final String badge;
  final int createdAt;
  final Widget? actions;
  final bool showBanner;

  @override
  Widget build(BuildContext context) {
    final colors = context.nouveau.scheme;
    final text = Theme.of(context).textTheme;
    final accent = aniListProfileColor(profileColor);
    final banner = showBanner && user.bannerUrl.isNotEmpty;
    final joined = aniListTime(context, createdAt, dateOnly: true);
    final ref = AniListRef(
      kind: AniListKind.user,
      id: user.id,
      name: user.name,
      imageUrl: user.avatarUrl,
    );
    return NouveauVineCard(
      padding: EdgeInsets.zero,
      showVine: !banner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (banner)
            PrismPress(
              onTap: () => showAniListImage(context, user.bannerUrl, user.name),
              child: SizedBox(
                height: 126,
                width: double.infinity,
                child: NouveauNetworkImage(url: user.bannerUrl),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: LayoutBuilder(
              builder: (context, box) {
                final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
                final stacked = box.maxWidth < 450 * scale;
                final narrow = box.maxWidth < 180 * scale;
                final size = showBanner && box.maxWidth > 260 ? 68.0 : 52.0;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        PrismPress(
                          onTap: user.avatarUrl.isEmpty
                              ? null
                              : () => showAniListImage(
                                  context,
                                  user.avatarUrl,
                                  user.name,
                                ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(size * .35),
                              border: Border.all(
                                width: 2,
                                color: accent ?? context.nouveau.accentStroke,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: AniListPortrait(
                                ref,
                                width: size,
                                height: size,
                                radius: size * .25,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user.name,
                                style: narrow
                                    ? text.titleMedium
                                    : text.titleLarge,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (badge.isNotEmpty || joined.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (badge.isNotEmpty)
                                      NouveauFactPill(label: badge),
                                    if (joined.isNotEmpty)
                                      Text(
                                        context.isChinese
                                            ? '$joined 加入'
                                            : 'Joined $joined',
                                        style: text.bodySmall?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (!stacked && actions != null) ...[
                          const SizedBox(width: 12),
                          Flexible(child: actions!),
                        ],
                      ],
                    ),
                    if (stacked && actions != null) ...[
                      const SizedBox(height: 14),
                      actions!,
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
