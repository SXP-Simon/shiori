import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';

import 'common.dart';
import 'images.dart';

// These are AniList's named wire values. Custom colors from the API use the
// same six-digit RGB format. Neither changes the local theme or text colors.
const _profileHex = {
  'blue': '#3DB4F2',
  'purple': '#C063FF',
  'pink': '#FC9DD6',
  'orange': '#EF881B',
  'red': '#E13433',
  'green': '#4DCA51',
  'gray': '#677B94',
};

Color _profileRgb(String hex) =>
    Color(int.parse('ff${hex.substring(1)}', radix: 16));

final Map<String, Color> aniListProfileColors = Map.unmodifiable(
  _profileHex.map((name, value) => MapEntry(name, _profileRgb(value))),
);

Color? aniListProfileColor(String value) =>
    RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(value)
    ? _profileRgb(value)
    : aniListProfileColors[value];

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
    final joined = aniListTime(context, createdAt, dateOnly: true);
    return NouveauIdentityCard(
      name: user.name,
      avatarUrl: user.avatarUrl,
      bannerUrl: showBanner ? user.bannerUrl : '',
      compact: !showBanner,
      accentColor: aniListProfileColor(profileColor),
      badge: badge,
      subtitle: joined.isEmpty
          ? ''
          : context.isChinese
          ? '$joined 加入'
          : 'Joined $joined',
      actions: actions,
      onAvatarTap: user.avatarUrl.isEmpty
          ? null
          : () => showAniListImage(context, user.avatarUrl, user.name),
      onBannerTap: !showBanner || user.bannerUrl.isEmpty
          ? null
          : () => showAniListImage(context, user.bannerUrl, user.name),
    );
  }
}
