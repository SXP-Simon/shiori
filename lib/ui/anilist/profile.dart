import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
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
  String _language = 'JAPANESE';
  bool _aliases = false;
  bool _selectedType = false;
  AppController get controller => widget.controller;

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
    final profile = await controller.anilist.fetchProfile(
      kind: widget.initial.kind,
      id: widget.initial.id,
      token: controller.anilistToken,
    );
    if (mounted && !_selectedType && profile.ref.kind == AniListKind.staff) {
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
        AniListKind.character => '角色档案',
        AniListKind.staff => '声优与制作人员',
        _ => '制作公司',
      },
      child: AniListResource<AniListProfile>(
        controller: controller,
        load: _load,
        loading: const NouveauTimelineSkeleton(itemCount: 4),
        builder: (context, profile, refresh) {
          final ref = profile.ref;
          return LayoutBuilder(
            builder: (context, box) {
              final inset = aniListInset(box.maxWidth);
              return AniListPagedView<AniListCredit>(
                requestKey: (
                  ref.key,
                  _sort,
                  _type,
                  _language,
                  controller.aniListSession.epoch,
                ),
                onRefresh: refresh,
                keepHeaderPosition: true,
                columns: true,
                emptyLabel: switch (_type) {
                  AniListCreditType.voice => '暂无配音记录，可切换到「参与制作」',
                  AniListCreditType.production => '暂无制作记录，可切换到「配音角色」',
                  _ => '暂无关联作品',
                },
                header: Padding(
                  padding: EdgeInsets.fromLTRB(inset, 4, inset, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _header(context, profile),
                      if (profile.description.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        const PrismSectionHeader(
                          title: '简介',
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
                          values: const {
                            AniListCreditType.voice: '配音角色',
                            AniListCreditType.production: '参与制作',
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
                          title: _type.label,
                          icon: Icons.movie_filter_outlined,
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (_type == AniListCreditType.appearances)
                            AniListLanguagePicker(
                              selected: _language,
                              onChanged: (v) => setState(() => _language = v),
                            ),
                          AniListPicker(
                            title: '作品排序',
                            values: const {
                              'POPULARITY_DESC': '人气优先',
                              'START_DATE_DESC': '最新优先',
                              'START_DATE': '最早优先',
                              'SCORE_DESC': '评分最高',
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
                  sort: _sort,
                  language: _language.isEmpty ? null : _language,
                  page: page,
                  token: controller.anilistToken,
                ),
                itemBuilder: (context, credit) {
                  final media = credit.media;
                  final caption = [
                    media.subtitle,
                    credit.role,
                  ].where((s) => s.isNotEmpty).join(' · ');
                  return AniListCreditCard(
                    controller: controller,
                    primary: media,
                    caption: caption,
                    secondary: _type == AniListCreditType.voice
                        ? credit.characters
                        : credit.voiceActors,
                    extraCaption: _type == AniListCreditType.voice
                        ? '配音角色'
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

  Widget _header(BuildContext context, AniListProfile profile) {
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
              : Tooltip(
                  message: ref.imageUrl.isEmpty ? '暂无照片' : '查看大图',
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
              SelectableText(
                ref.name,
                style: (wide ? text.headlineMedium : text.titleLarge)?.copyWith(
                  fontWeight: FontWeight.bold,
                  height: 1.17,
                ),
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
                  label: Text(_aliases ? '隐藏剧透别名' : '显示剧透别名'),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AniListFavouriteButton(controller: controller, ref: ref),
                  IconButton(
                    tooltip: '分享',
                    onPressed: () => shareAniList(
                      context,
                      controller,
                      title: ref.name,
                      url: ref.siteUrl,
                      subject: studio
                          ? '公司'
                          : ref.kind == AniListKind.character
                          ? '角色'
                          : '人员',
                    ),
                    color: palette.scheme.primary,
                    icon: const Icon(Icons.share_outlined, size: 20),
                  ),
                ],
              ),
              if (wide && profile.facts.isNotEmpty) ...[
                const SizedBox(height: 16),
                AniListFacts(profile.facts),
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
                AniListFacts(profile.facts),
              ],
            ],
          );
        },
      ),
    );
  }
}
