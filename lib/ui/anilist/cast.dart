import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'catalog.dart';
import 'common.dart';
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
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: NouveauNetworkImage(
      url: ref.imageUrl,
      borderRadius: BorderRadius.circular(radius),
      alignment: const Alignment(0, -.42),
      placeholder: DecoratedBox(
        decoration: BoxDecoration(
          color: context.nouveau.scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Center(
          child: Icon(
            switch (ref.kind) {
              AniListKind.studio => Icons.apartment_rounded,
              AniListKind.character => Icons.face_rounded,
              AniListKind.staff => Icons.mic_none_rounded,
              AniListKind.anime ||
              AniListKind.manga => Icons.auto_stories_outlined,
              AniListKind.user => Icons.person_outline_rounded,
            },
            size: width.clamp(16, 48) * .68,
            color: context.nouveau.scheme.primary,
          ),
        ),
      ),
    ),
  );
}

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
    if (count == 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 22, inset, 12),
          child: PrismSectionHeader(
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
                  tab: staff
                      ? AniListMediaTab.staff
                      : AniListMediaTab.characters,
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
        ),
        _CastRail(
          inset: inset,
          count: count,
          itemBuilder: (context, index, width, height) {
            final character = staff ? null : media.characters[index];
            final main = character?.character ?? media.details.staff[index];
            final actor = character?.voiceActors.firstOrNull;
            final second =
                actor?.name ??
                (character?.vaName.isNotEmpty == true
                    ? character!.vaName
                    : aniListLabel(main.subtitle, chinese: context.isChinese));
            final style = Theme.of(context).textTheme;
            final scheme = context.nouveau.scheme;
            final label = Text(
              second,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: style.labelSmall?.copyWith(
                fontSize: 11.5,
                height: 1.26,
                color: actor == null ? scheme.onSurfaceVariant : scheme.primary,
                fontWeight: actor == null ? FontWeight.normal : FontWeight.w600,
              ),
            );
            return SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Tooltip(
                    message: [
                      main.name,
                      main.nativeName,
                      aniListLabel(main.subtitle, chinese: context.isChinese),
                    ].where((s) => s.isNotEmpty).join(' · '),
                    child: PrismPress(
                      key: ValueKey('cast-${main.kind.name}-${main.id}'),
                      onTap: main.id <= 0
                          ? null
                          : () => openAniListRef(context, controller, main),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AniListPortrait(
                            main,
                            width: width,
                            height: height,
                            radius: 15,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            main.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style.labelMedium?.copyWith(
                              fontSize: 13,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (actor != null)
                    Expanded(
                      child: Tooltip(
                        message: (context.isChinese
                            ? '声优 · ${actor.name}'
                            : 'Voice actor · ${actor.name}'),
                        child: PrismPress(
                          key: ValueKey('cast-actor-${main.id}-${actor.id}'),
                          onTap: () =>
                              openAniListRef(context, controller, actor),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 5, bottom: 4),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AniListPortrait(
                                    actor,
                                    width: 18,
                                    height: 18,
                                    radius: 9,
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(child: label),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (second.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Tooltip(message: second, child: label),
                    ),
                ],
              ),
            );
          },
        ),
      ],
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
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(inset, 22, inset, 12),
        child: PrismSectionHeader(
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
      ),
      _CastRail(inset: inset, count: 12),
    ],
  );
}

class _CastRail extends StatelessWidget {
  const _CastRail({required this.inset, required this.count, this.itemBuilder});

  final double inset;
  final int count;
  final Widget Function(BuildContext, int, double, double)? itemBuilder;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final width =
        ((MediaQuery.sizeOf(context).width < 520 ? 100.0 : 110.0) *
                scale.clamp(1, 1.28))
            .ceilToDouble();
    final height = (width * 1.16).roundToDouble();
    final textHeight = (scale * 19).ceilToDouble();
    return SizedBox(
      height: height + textHeight * 3 + 20,
      child: NouveauDragScroll(
        child: ListView.separated(
          primary: false,
          padding: EdgeInsets.symmetric(horizontal: inset),
          scrollDirection: Axis.horizontal,
          physics: itemBuilder == null
              ? const NeverScrollableScrollPhysics()
              : const BouncingScrollPhysics(),
          itemCount: count,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (context, index) =>
              itemBuilder?.call(context, index, width, height) ??
              SizedBox(
                width: width,
                child: Column(
                  children: [
                    NouveauStreamingShimmer(height: height, radius: 12),
                    const SizedBox(height: 8),
                    NouveauSkeletonLine(
                      fraction: index.isEven ? .82 : .98,
                      lineHeight: textHeight,
                    ),
                    const SizedBox(height: 5),
                    NouveauSkeletonLine(
                      fraction: .64,
                      lineHeight: textHeight,
                      height: 10,
                    ),
                  ],
                ),
              ),
        ),
      ),
    );
  }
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
    final palette = context.nouveau;
    Widget side(AniListRef ref, String meta, {bool reverse = false}) {
      final text = Theme.of(context).textTheme;
      final name = ref.nativeName == ref.name ? '' : ref.nativeName;
      return Tooltip(
        message: [ref.name, name, meta].where((s) => s.isNotEmpty).join(' · '),
        child: PrismPress(
          onTap: () => openAniListRef(context, controller, ref),
          child: Row(
            textDirection: reverse ? TextDirection.rtl : TextDirection.ltr,
            children: [
              AniListPortrait(ref, width: 50, height: 66),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: reverse
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    Text(
                      ref.name,
                      textAlign: reverse ? TextAlign.end : TextAlign.start,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        height: 1.22,
                      ),
                    ),
                    if (name.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall?.copyWith(
                          color: palette.scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        meta,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall?.copyWith(
                          color: palette.scheme.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final first = side(
      primary,
      caption.isNotEmpty
          ? caption
          : aniListLabel(primary.subtitle, chinese: context.isChinese),
    );
    return AniListPanel(
      padding: const EdgeInsets.all(10),
      child: LayoutBuilder(
        builder: (context, box) {
          final paired = aniListPairFits(context, box.maxWidth);
          final more = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, ref) in secondary.indexed) ...[
                if (i > 0) const SizedBox(height: 10),
                side(
                  ref,
                  extraCaption.isNotEmpty
                      ? extraCaption
                      : aniListLabel(ref.subtitle, chinese: context.isChinese),
                  reverse: paired,
                ),
              ],
            ],
          );
          if (secondary.isEmpty && !emptyActor) return first;
          if (secondary.isEmpty) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                first,
                const SizedBox(height: 8),
                Text(
                  context.tr(
                    '暂无所选语种的配音记录',
                    'No voice credits in this language',
                  ),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.scheme.onSurfaceVariant,
                  ),
                ),
              ],
            );
          }
          if (!paired) {
            return Column(
              children: [
                first,
                Divider(height: 20, color: palette.hairline),
                more,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: first),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Icon(
                  Icons.link_rounded,
                  color: palette.brassInk,
                  size: 16,
                ),
              ),
              Expanded(child: more),
            ],
          );
        },
      ),
    );
  }
}
