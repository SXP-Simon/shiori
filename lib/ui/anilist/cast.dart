import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'catalog.dart';
import 'navigation.dart';

class AniListPortrait extends StatelessWidget {
  const AniListPortrait(
    this.ref, {
    super.key,
    this.width = 54,
    this.height = 68,
    this.radius = 12,
  });
  final AniListRef ref;
  final double width;
  final double height;
  final double radius;
  @override
  Widget build(BuildContext context) => NouveauAvatar(
    url: ref.imageUrl,
    size: width,
    height: height,
    radius: radius,
    alignment: const Alignment(0, -.42),
    fallbackIcon: aniListPortraitIcon(ref.kind),
  );
}

IconData aniListPortraitIcon(AniListKind kind) => switch (kind) {
  AniListKind.studio => Icons.apartment_rounded,
  AniListKind.character => Icons.face_rounded,
  AniListKind.staff => Icons.mic_none_rounded,
  AniListKind.anime || AniListKind.manga => Icons.auto_stories_outlined,
  AniListKind.user => Icons.person_outline_rounded,
};

/// Compact horizontal shelves are shared by AniList and the source detail.
/// The cast member and the actor are distinct keyboard and pointer targets.
class AniListCastSection extends StatelessWidget {
  const AniListCastSection({
    super.key,
    required this.controller,
    required this.media,
    required this.inset,
    this.staff = false,
  });
  final AppController controller;
  final AniListMediaInfo media;
  final double inset;
  final bool staff;
  @override
  Widget build(BuildContext context) {
    final count = staff ? media.details.staff.length : media.characters.length;
    return NouveauCastRail(
      inset: inset,
      itemCount: count,
      header: PrismSectionHeader(
        title: staff
            ? context.tr('制作人员', 'Staff')
            : media.isManga
            ? context.tr('角色', 'Characters')
            : context.tr('角色与声优', 'Characters & voices'),
        icon: staff
            ? Icons.movie_creation_outlined
            : Icons.people_outline_rounded,
        trailing: NouveauSectionLinkPill(
          label: context.tr('全部', 'All'),
          onTap: () => pushAniListPage(
            context,
            AniListMediaSectionScreen(
              controller: controller,
              media: media.ref,
              tab: staff ? AniListMediaTab.staff : AniListMediaTab.characters,
              initialCharacters:
                  !staff && media.details.hasMoreCharacters == false
                  ? media.characters
                  : null,
              initialStaff: staff && media.details.hasMoreStaff == false
                  ? media.details.staff
                  : null,
            ),
          ),
        ),
      ),
      itemBuilder: (context, index) {
        final character = staff ? null : media.characters[index];
        final main = character?.character ?? media.details.staff[index];
        final actor = character?.voiceActors.firstOrNull;
        final second =
            actor?.name ??
            (character?.vaName.isNotEmpty == true
                ? character!.vaName
                : aniListLabel(main.subtitle, chinese: context.isChinese));

        return NouveauCastTile(
          primary: NouveauCredit(
            name: main.name,
            nativeName: main.nativeName,
            imageUrl: main.imageUrl,
            fallbackIcon: aniListPortraitIcon(main.kind),
            caption: second,
            tooltip: [
              main.name,
              main.nativeName,
              aniListLabel(main.subtitle, chinese: context.isChinese),
            ].where((s) => s.isNotEmpty).join(' · '),
            actionKey: ValueKey('cast-${main.kind.name}-${main.id}'),
            onTap: main.id <= 0
                ? null
                : () => openAniListRef(context, controller, main),
          ),
          secondary: actor == null
              ? null
              : NouveauCredit(
                  name: actor.name,
                  imageUrl: actor.imageUrl,
                  fallbackIcon: aniListPortraitIcon(actor.kind),
                  tooltip: context.isChinese
                      ? '声优 · ${actor.name}'
                      : 'Voice actor · ${actor.name}',
                  actionKey: ValueKey('cast-actor-${main.id}-${actor.id}'),
                  onTap: () => openAniListRef(context, controller, actor),
                ),
        );
      },
    );
  }
}

class AniListCastSkeleton extends StatelessWidget {
  const AniListCastSkeleton({
    super.key,
    required this.inset,
    this.manga = false,
  });

  final double inset;
  final bool manga;

  @override
  Widget build(BuildContext context) => NouveauCastRail.loading(
    inset: inset,
    header: PrismSectionHeader(
      title: manga
          ? context.tr('角色', 'Characters')
          : context.tr('角色与声优', 'Characters & voices'),
      icon: Icons.people_outline_rounded,
      trailing: const NouveauStreamingShimmer(
        width: 62,
        height: 32,
        radius: 16,
      ),
    ),
  );
}

/// Each side of a credit remains independently navigable, including multiple
/// actors for the same role and roles with no dub in the selected language.
class AniListCreditCard extends StatelessWidget {
  const AniListCreditCard({
    super.key,
    required this.controller,
    required this.primary,
    this.secondary = const [],
    this.caption = '',
    this.extraCaption = '',
    this.emptyActor = false,
  });
  final AppController controller;
  final AniListRef primary;
  final List<AniListRef> secondary;
  final String caption;
  final String extraCaption;
  final bool emptyActor;

  @override
  Widget build(BuildContext context) {
    NouveauCredit credit(AniListRef ref, String caption) => NouveauCredit(
      name: ref.name,
      nativeName: ref.nativeName,
      imageUrl: ref.imageUrl,
      caption: caption.isNotEmpty
          ? caption
          : aniListLabel(ref.subtitle, chinese: context.isChinese),
      fallbackIcon: aniListPortraitIcon(ref.kind),
      onTap: () => openAniListRef(context, controller, ref),
    );
    return NouveauCreditCard(
      primary: credit(primary, caption),
      secondary: [for (final other in secondary) credit(other, extraCaption)],
      emptyLabel: emptyActor
          ? context.tr('暂无所选语种的配音记录', 'No voice credits in this language')
          : null,
    );
  }
}
