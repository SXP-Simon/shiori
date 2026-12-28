import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'common.dart';
import 'detail_widgets.dart';
import 'rich_text.dart';

class AniListProfileScreen extends StatefulWidget {
  const AniListProfileScreen({
    super.key,
    required this.controller,
    required this.initial,
  });
  final AppController controller;
  final AniListRef initial;
  @override
  State<AniListProfileScreen> createState() => _AniListProfileScreenState();
}

class _AniListProfileScreenState extends State<AniListProfileScreen> {
  late AniListCreditType _type;
  late String _sort;
  AniListKind? _medium;
  String _language = 'JAPANESE';
  bool _aliases = false;
  bool _selectedType = false;
  AppController get controller => widget.controller;
  AniListKind? get _mediaFilter => _type.supportsMediaType ? _medium : null;
  bool get _showLanguage =>
      _type == AniListCreditType.appearances && _medium != AniListKind.manga;
  bool get _pairedCredits => _showLanguage || _type == AniListCreditType.voice;

  @override
  void initState() {
    super.initState();
    _type = switch (widget.initial.kind) {
      AniListKind.character => AniListCreditType.appearances,
      AniListKind.staff => AniListCreditType.voice,
      _ => AniListCreditType.studio,
    };
    _sort = _type == AniListCreditType.appearances
        ? 'POPULARITY_DESC'
        : 'START_DATE_DESC';
  }

  Future<AniListProfile> _load() async {
    final session = controller.aniListSession;
    final epoch = session.epoch;
    final profile = await controller.anilist.fetchProfile(
      kind: widget.initial.kind,
      id: widget.initial.id,
      token: controller.anilistToken,
    );
    // AniListResource drops stale results after this method returns. Guard
    // the profile's choice of credits before it can affect the new session.
    if (mounted &&
        session == controller.aniListSession &&
        epoch == session.epoch &&
        !_selectedType &&
        profile.ref.kind == AniListKind.staff) {
      final role = widget.initial.subtitle;
      final fromProduction =
          role.isNotEmpty &&
          !aniListVoiceLanguages.containsKey(role.toUpperCase());
      _type =
          profile.hasVoiceRoles == false ||
              (fromProduction && profile.hasProductionRoles == true)
          ? AniListCreditType.production
          : AniListCreditType.voice;
    }
    return profile;
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.initial;
    return AniListPageScaffold(
      title: switch (initial.kind) {
        AniListKind.character => context.tr('角色档案', 'Character'),
        AniListKind.staff => context.tr('声优与制作人员', 'Staff & voice actors'),
        _ => context.tr('制作公司', 'Studio'),
      },
      child: AniListResource<AniListProfile>(
        controller: controller,
        load: _load,
        loading: LayoutBuilder(
          builder: (context, box) => AniListSkeletonList(
            item: AniListSkeleton.credit(paired: _pairedCredits),
            columns: true,
            header: Padding(
              padding: EdgeInsets.fromLTRB(
                aniListInset(box.maxWidth),
                4,
                aniListInset(box.maxWidth),
                12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(context, AniListProfile(ref: initial), loading: true),
                  const SizedBox(height: 18),
                  const NouveauParagraphSkeleton(),
                  const SizedBox(height: 18),
                  const NouveauSkeletonLine(fraction: .62, height: 32),
                ],
              ),
            ),
          ),
        ),
        builder: (context, profile, refresh) {
          final ref = profile.ref;
          return LayoutBuilder(
            builder: (context, box) {
              final inset = aniListInset(box.maxWidth);
              return AniListPagedView<AniListCredit>(
                skeleton: AniListSkeleton.credit(paired: _pairedCredits),
                requestKey: (
                  ref.key,
                  _sort,
                  _type,
                  _mediaFilter,
                  _language,
                  controller.aniListSession.epoch,
                ),
                onRefresh: refresh,
                keepHeaderPosition: true,
                columns: true,
                emptyLabel: switch (_type) {
                  _ when _mediaFilter != null => context.tr(
                    '暂无这类作品，可切回「全部类型」',
                    'No titles of this type. Try All media.',
                  ),
                  AniListCreditType.voice => context.tr(
                    '暂无配音记录，可切换到「参与制作」',
                    'No voice roles found. Check staff credits.',
                  ),
                  AniListCreditType.production => context.tr(
                    '暂无制作记录，可切换到「配音角色」',
                    'No staff credits found. Check voice roles.',
                  ),
                  _ => context.tr('暂无关联作品', 'No related titles'),
                },
                header: Padding(
                  padding: EdgeInsets.fromLTRB(inset, 4, inset, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _header(context, profile),
                      if (profile.description.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        PrismSectionHeader(
                          title: context.tr('简介', 'About'),
                          icon: Icons.auto_stories_outlined,
                        ),
                        const SizedBox(height: 8),
                        AniListRichText(
                          controller: controller,
                          source: profile.description,
                          expandable: true,
                        ),
                      ],
                      const SizedBox(height: 18),
                      const NouveauWaveDivider(blossom: true),
                      const SizedBox(height: 16),
                      if (ref.kind == AniListKind.staff)
                        AniListTabs<AniListCreditType>(
                          values: {
                            AniListCreditType.voice: context.tr(
                              '配音角色',
                              'Voice roles',
                            ),
                            AniListCreditType.production: context.tr(
                              '参与制作',
                              'Staff credits',
                            ),
                          },
                          value: _type,
                          segmented: true,
                          onChanged: (type) => setState(() {
                            _selectedType = true;
                            _type = type;
                          }),
                        )
                      else
                        PrismSectionHeader(
                          title: _type.nameFor(chinese: context.isChinese),
                          icon: Icons.movie_filter_outlined,
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (_type.supportsMediaType)
                            AniListPicker(
                              title: context.tr('作品类型', 'Media type'),
                              icon: Icons.filter_alt_outlined,
                              values: {
                                '': context.tr('全部类型', 'All media'),
                                'ANIME': context.tr('动画', 'Anime'),
                                'MANGA': context.tr('漫画与小说', 'Manga & novels'),
                              },
                              selected: _medium?.type ?? '',
                              onChanged: (v) => setState(() {
                                _medium = v.isEmpty
                                    ? null
                                    : AniListKind.media(v);
                              }),
                            ),
                          if (_showLanguage)
                            AniListLanguagePicker(
                              selected: _language,
                              onChanged: (v) => setState(() => _language = v),
                            ),
                          AniListPicker(
                            title: context.tr('作品排序', 'Sort credits'),
                            values: {
                              'POPULARITY_DESC': context.tr(
                                '人气优先',
                                'Most popular',
                              ),
                              'START_DATE_DESC': context.tr(
                                '最新优先',
                                'Newest first',
                              ),
                              'START_DATE': context.tr('最早优先', 'Oldest first'),
                              'SCORE_DESC': context.tr('评分最高', 'Highest rated'),
                            },
                            selected: _sort,
                            onChanged: (v) => setState(() => _sort = v),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                load: (page) => controller.anilist.fetchCredits(
                  person: ref,
                  type: _type,
                  mediaType: _mediaFilter,
                  sort: _sort,
                  language: _language.isEmpty ? null : _language,
                  page: page,
                  token: controller.anilistToken,
                ),
                itemBuilder: (context, credit) {
                  final media = credit.media;
                  final caption = [
                    aniListLabel(media.subtitle, chinese: context.isChinese),
                    aniListLabel(credit.role, chinese: context.isChinese),
                  ].where((s) => s.isNotEmpty).join(' · ');
                  return AniListCreditCard(
                    controller: controller,
                    primary: media,
                    caption: caption,
                    secondary: _type == AniListCreditType.voice
                        ? credit.characters
                        : credit.voiceActors,
                    extraCaption: _type == AniListCreditType.voice
                        ? context.tr('配音角色', 'Voiced')
                        : '',
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _header(
    BuildContext context,
    AniListProfile profile, {
    bool loading = false,
  }) {
    final palette = context.nouveau;
    final text = Theme.of(context).textTheme;
    final ref = profile.ref;
    final studio = ref.kind == AniListKind.studio;
    final names = {...profile.aliases, if (_aliases) ...profile.spoilerAliases}
      ..removeAll([ref.name, ref.nativeName]);
    return NouveauVineCard(
      padding: const EdgeInsets.all(18),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth > 660;
          final vertical =
              box.maxWidth < 230 ||
              (box.maxWidth < 330 &&
                  MediaQuery.textScalerOf(context).scale(14) > 20);
          final width = studio
              ? 70.0
              : wide
              ? 148.0
              : vertical
              ? 116.0
              : box.maxWidth < 380
              ? 88.0
              : 112.0;
          final portrait = studio
              ? PrismGlyphBadge(
                  icon: Icons.apartment_rounded,
                  size: width,
                  iconSize: 32,
                )
              : loading && ref.imageUrl.isEmpty
              ? NouveauStreamingShimmer(
                  width: width,
                  height: width * 1.42,
                  radius: 20,
                )
              : Tooltip(
                  message: ref.imageUrl.isEmpty
                      ? context.tr('暂无照片', 'No photo')
                      : context.tr('查看大图', 'View full image'),
                  child: PrismPress(
                    onTap: ref.imageUrl.isEmpty
                        ? null
                        : () =>
                              showAniListImage(context, ref.imageUrl, ref.name),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: palette.hairline),
                        color: palette.glassFill,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: AniListPortrait(
                          ref,
                          radius: 17,
                          width: width - 6,
                          height: width * 1.42 - 6,
                        ),
                      ),
                    ),
                  ),
                );
          final identity = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (loading && ref.name.isEmpty)
                const NouveauSkeletonLine(fraction: .82, height: 22)
              else
                SelectableText(
                  ref.name,
                  style: (wide ? text.headlineMedium : text.titleLarge)
                      ?.copyWith(fontWeight: FontWeight.bold, height: 1.17),
                ),
              if (ref.nativeName.isNotEmpty && ref.nativeName != ref.name) ...[
                const SizedBox(height: 5),
                SelectableText(
                  ref.nativeName,
                  style: text.titleMedium?.copyWith(
                    color: palette.scheme.primary,
                  ),
                ),
              ],
              if (names.isNotEmpty) ...[
                const SizedBox(height: 6),
                SelectableText(
                  names.join(' · '),
                  style: text.bodySmall?.copyWith(
                    color: palette.scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (profile.spoilerAliases.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() => _aliases = !_aliases),
                  icon: Icon(
                    _aliases
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 16,
                  ),
                  label: Text(
                    _aliases
                        ? context.tr('隐藏剧透别名', 'Hide spoiler aliases')
                        : context.tr('显示剧透别名', 'Show spoiler aliases'),
                  ),
                ),
              const SizedBox(height: 12),
              if (loading)
                const NouveauStreamingShimmer(
                  width: 106,
                  height: 40,
                  radius: 20,
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    AniListFavouriteButton(controller: controller, ref: ref),
                    IconButton(
                      tooltip: context.tr('分享', 'Share'),
                      onPressed: () => shareAniList(
                        context,
                        controller,
                        title: ref.name,
                        url: ref.siteUrl,
                        subject: studio
                            ? context.tr('公司', 'Studios')
                            : ref.kind == AniListKind.character
                            ? context.tr('角色', 'Characters')
                            : context.tr('人员', 'Staff'),
                      ),
                      color: palette.scheme.primary,
                      icon: const Icon(Icons.share_outlined, size: 20),
                    ),
                  ],
                ),
              if (wide && profile.facts.isNotEmpty) ...[
                const SizedBox(height: 16),
                AniListFacts(profile.factsFor(chinese: context.isChinese)),
              ],
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (vertical) ...[
                portrait,
                const SizedBox(height: 16),
                identity,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    portrait,
                    SizedBox(width: wide ? 24 : 14),
                    Expanded(child: identity),
                  ],
                ),
              if (!wide && profile.facts.isNotEmpty) ...[
                Divider(height: 30, color: palette.hairline),
                AniListFacts(profile.factsFor(chinese: context.isChinese)),
              ],
            ],
          );
        },
      ),
    );
  }
}
