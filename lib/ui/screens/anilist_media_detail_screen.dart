import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/cast.dart';
import 'package:shiori/ui/anilist/catalog.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/detail_widgets.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/rich_text.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

class AniListMediaDetailScreen extends StatefulWidget {
  const AniListMediaDetailScreen({
    super.key,
    required this.controller,
    required this.mediaId,
    this.initialTitle = '',
    this.initialCoverUrl = '',
    this.initialKind = AniListKind.anime,
  });

  final AppController controller;
  final int mediaId;
  final String initialTitle;
  final String initialCoverUrl;
  final AniListKind initialKind;

  @override
  State<AniListMediaDetailScreen> createState() =>
      _AniListMediaDetailScreenState();
}

class _AniListMediaDetailScreenState extends State<AniListMediaDetailScreen> {
  bool _findingSource = false;
  bool _showSpoilers = false;
  bool _allTags = false;
  AppController get controller => widget.controller;

  Future<AniListMediaInfo> _load() async {
    final media = await controller.anilist.fetchMedia(
      id: widget.mediaId,
      token: controller.anilistToken,
      includeRichDetails: true,
    );
    if (media == null || media.id <= 0 || media.id != widget.mediaId) {
      throw StateError('未找到这部作品');
    }
    return media;
  }

  Future<void> _watchInShiori(AniListMediaInfo media) async {
    if (_findingSource) return;
    final origin = (id: media.id, malId: media.idMal);
    if (controller.activeRule?.builtIn == false) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: SafeArea(
              bottom: false,
              child: DiscoverScreen(
                controller: controller,
                showBackButton: true,
                initialQuery: media.bestTitle,
                aniListOrigin: origin,
              ),
            ),
          ),
        ),
      );
      return;
    }
    setState(() => _findingSource = true);
    try {
      final queries = {media.englishTitle, media.romajiTitle, media.nativeTitle}
        ..remove('');
      final candidates = <String, AnimeCardItem>{};
      var failed = false;
      final attempted = <String>{};
      for (final query in queries) {
        if (!attempted.add(aniListTitleKey(query))) continue;
        final List<AnimeCardItem> results;
        try {
          results = await controller.client.search(query);
        } catch (_) {
          if (!mounted) return;
          failed = true;
          continue;
        }
        if (!mounted) return;
        for (final r in results) {
          if (r.infoUrl.isNotEmpty) candidates[r.infoUrl] = r;
        }
      }
      if (!mounted) return;
      if (candidates.isEmpty) {
        aniListToast(context, failed ? '搜索播放源失败，请稍后重试' : '当前片源未找到这部作品');
        return;
      }
      final exact = candidates.values.where(
        (item) => matchesAniListSource(media, item),
      );
      var automatic = exact.length == 1 ? exact.single : null;
      final details = <String, AnimeDetail>{};
      while (mounted && candidates.isNotEmpty) {
        final item = automatic ?? await _chooseSource(candidates.values);
        if (!mounted || item == null) return;
        final AnimeDetail detail;
        try {
          detail = details[item.infoUrl] ??= await controller.client
              .fetchDetail(item.infoUrl);
        } catch (_) {
          if (!mounted) return;
          candidates.remove(item.infoUrl);
          automatic = null;
          aniListToast(
            context,
            candidates.isEmpty ? '片源详情加载失败，请稍后重试' : '该片源暂时不可用，请选择其他片源',
          );
          continue;
        }
        if (!mounted) return;
        final query = aniListSourceQuery(detail: detail, origin: origin);
        if (query.conflict) {
          candidates.remove(item.infoUrl);
          automatic = null;
          aniListToast(context, '片源与所选 AniList 作品不一致，已排除该片源');
          continue;
        }
        if (automatic != null &&
            query.title != null &&
            !matchesAniListSource(media, detail.toCardItem())) {
          // The detail page has less reliable metadata than the search card.
          candidates[item.infoUrl] = detail.toCardItem();
          automatic = null;
          continue;
        }
        setState(() => _findingSource = false);
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AnimeDetailScreen(
              controller: controller,
              infoUrl: item.infoUrl,
              initialItem: item,
              initialDetail: detail,
              aniListOrigin: origin,
            ),
          ),
        );
        return;
      }
    } catch (_) {
      if (mounted) aniListToast(context, '搜索播放源失败，请稍后重试');
    } finally {
      if (mounted && _findingSource) setState(() => _findingSource = false);
    }
  }

  Future<AnimeCardItem?> _chooseSource(Iterable<AnimeCardItem> candidates) =>
      showNouveauGlassBottomSheet<AnimeCardItem>(
        context: context,
        title: '选择匹配的番剧',
        titleIcon: Icons.movie_filter_outlined,
        child: Builder(
          builder: (sheet) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in candidates)
                PrismListRow(
                  title: item.titleFor(controller.titleLanguage),
                  subtitle: [
                    if (item.jpTitle != item.enTitle)
                      controller.titleLanguage == TitleLanguage.jp &&
                              item.jpTitle.isNotEmpty
                          ? item.enTitle
                          : item.jpTitle,
                    item.meta,
                  ].where((s) => s.isNotEmpty).join(' · '),
                  leading: SizedBox(
                    width: 44,
                    height: 60,
                    child: NouveauNetworkImage(
                      url: item.posterUrl,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onTap: () => Navigator.pop(sheet, item),
                ),
            ],
          ),
        ),
      );

  Future<void> _tracking(AniListMediaInfo media) async {
    if (!await requireAniListAccount(context, controller) || !mounted) return;
    await showAniListEntrySheet(context, controller, media);
  }

  void _openSection(AniListMediaInfo media, AniListMediaTab tab) {
    pushAniListPage(
      context,
      AniListMediaSectionScreen(
        controller: controller,
        media: media.ref,
        tab: tab,
        recommendationBlocked: media.details.recommendationBlocked,
        reviewBlocked: media.details.reviewBlocked,
      ),
    );
  }

  void _browse(AniListMediaInfo media, String key, String name) {
    pushAniListPage(
      context,
      AniListPageScaffold(
        title: key == 'genre' ? aniListLabel(name) : name,
        child: AniListDiscover(
          controller: controller,
          initialKind: media.kind,
          initialQuery: {key: name},
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.nouveau.scheme.surface,
    body: SafeArea(
      top: false,
      bottom: false,
      child: AniListResource<AniListMediaInfo>(
        controller: controller,
        load: _load,
        loading: _placeholder(),
        errorBuilder: (context, error, retry) =>
            _placeholder(error: error, retry: retry),
        builder: (context, media, refresh) => ListenableBuilder(
          listenable: controller.aniListSession,
          builder: (context, _) => LayoutBuilder(
            builder: (context, box) =>
                _body(context, media, refresh, box.maxWidth),
          ),
        ),
      ),
    ),
  );

  Widget _placeholder({Object? error, VoidCallback? retry}) => LayoutBuilder(
    builder: (context, box) => ListView(
      padding: EdgeInsets.zero,
      children: [
        NouveauDetailHeroHeader(
          title: widget.initialTitle.isEmpty
              ? widget.initialKind.label
              : widget.initialTitle,
          posterUrl: widget.initialCoverUrl,
          backdropUrl: widget.initialCoverUrl,
          horizontalPadding: aniListInset(box.maxWidth),
          backdropHeight: box.maxWidth < 620 ? 220 : 290,
          onBack: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(height: 24),
        if (error != null)
          AniListFailure(error, retry: retry!)
        else
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ],
    ),
  );

  Widget _body(
    BuildContext context,
    AniListMediaInfo media,
    Future<void> Function() refresh,
    double width,
  ) {
    final inset = aniListInset(width);
    final details = media.details;
    final recommendations = controller.aniListSession.recommended(media);
    final entry = controller.aniListSession.entry(media);
    final scheme = context.nouveau.scheme;
    final title =
        controller.titleLanguage == TitleLanguage.jp &&
            media.romajiTitle.isNotEmpty
        ? media.romajiTitle
        : media.bestTitle;
    final cover = media.coverUrl.isNotEmpty
        ? media.coverUrl
        : widget.initialCoverUrl;
    final facts = [
      if (media.format.isNotEmpty) aniListLabel(media.format),
      if (media.seasonYear != null)
        '${media.seasonYear} ${aniListLabel(media.season)}'.trim(),
      if (media.averageScore != null) '★ ${media.averageScore}%',
      if (media.total != null) '${media.total} ${media.isManga ? '话' : '集'}',
      if (details.volumes != null) '${details.volumes} 卷',
      if (media.status.isNotEmpty) aniListLabel(media.status),
    ];
    final trackLabel = !controller.isAniListAuthenticated
        ? '连接 AniList'
        : entry == null
        ? '加入列表'
        : '${entry.status.labelFor(media.kind)} · ${entry.progress} ${media.isManga ? '话' : '集'}';
    Widget padded(Widget child, {double top = 0, double bottom = 0}) => Padding(
      padding: EdgeInsets.fromLTRB(inset, top, inset, bottom),
      child: child,
    );
    Widget heading(String label, IconData icon, {Widget? trailing}) => padded(
      PrismSectionHeader(title: label, icon: icon, trailing: trailing),
      top: 22,
      bottom: 10,
    );
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        padding: EdgeInsets.zero,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        children: [
          NouveauDetailHeroHeader(
            title: title,
            backdropUrl: media.bannerUrl,
            posterUrl: cover,
            horizontalPadding: inset,
            backdropHeight: width < 620 ? 220 : 290,
            factChips: facts,
            primaryActionLabel: media.isManga
                ? trackLabel
                : _findingSource
                ? '正在匹配片源…'
                : '在 Shiori 搜源观看',
            primaryActionIcon: media.isManga
                ? Icons.collections_bookmark_outlined
                : Icons.play_arrow_rounded,
            onPrimaryAction: media.isManga
                ? () => _tracking(media)
                : _findingSource
                ? null
                : () => _watchInShiori(media),
            onBack: () => Navigator.of(context).maybePop(),
            topTrailingWidget: cover.isEmpty
                ? null
                : IconButton(
                    tooltip: '查看封面',
                    icon: const Icon(
                      Icons.fullscreen_rounded,
                      color: Colors.white,
                      shadows: [Shadow(blurRadius: 8)],
                    ),
                    onPressed: () => showAniListImage(context, cover, title),
                  ),
          ),
          padded(
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (!media.isManga)
                  NouveauTheaterRoutePill(
                    icon: entry != null
                        ? Icons.bookmark_added_rounded
                        : Icons.bookmark_add_outlined,
                    iconColor: scheme.primary,
                    label: trackLabel,
                    highlighted: entry != null,
                    onTap: () => _tracking(media),
                  ),
                AniListFavouriteButton(controller: controller, ref: media.ref),
                if (media.trailerUrl.isNotEmpty)
                  NouveauTheaterRoutePill(
                    icon: Icons.play_circle_outline_rounded,
                    iconColor: scheme.primary,
                    label: 'PV 预告',
                    onTap: () =>
                        openAniListUrl(context, controller, media.trailerUrl),
                  ),
                NouveauTheaterRoutePill(
                  icon: Icons.share_rounded,
                  iconColor: scheme.primary,
                  label: '分享',
                  onTap: () => shareAniList(
                    context,
                    controller,
                    title: title,
                    url: media.siteUrl,
                    subject: media.isManga ? '漫画' : '番剧',
                    score: media.averageScore == null
                        ? null
                        : '${media.averageScore}%',
                    malUrl: media.idMal == null
                        ? null
                        : 'https://myanimelist.net/${media.kind.name}/${media.idMal}',
                  ),
                ),
              ],
            ),
            top: 14,
          ),
          if (media.nextAiringAt != null && media.nextAiringEpisode != null)
            padded(
              Text(
                '第 ${media.nextAiringEpisode} 集预计于 ${aniListTime(media.nextAiringAt!)} 播出',
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: scheme.primary),
              ),
              top: 12,
            ),
          if (media.description.isNotEmpty ||
              details.descriptionHtml.isNotEmpty) ...[
            heading('作品简介', Icons.auto_stories_rounded),
            padded(
              details.descriptionHtml.isEmpty
                  ? NouveauExpandableText(text: media.description)
                  : AniListRichText(
                      controller: controller,
                      source: details.descriptionHtml,
                      expandable: true,
                    ),
            ),
          ],
          if (media.characters.isNotEmpty)
            AniListCastSection(
              controller: controller,
              media: media,
              inset: inset,
            ),
          if (details.staff.isNotEmpty)
            AniListCastSection(
              controller: controller,
              media: media,
              inset: inset,
              staff: true,
            ),
          if (media.relations.isNotEmpty) ...[
            heading('关联系列', Icons.timeline_rounded),
            _related(context, inset, media.relations),
          ],
          if (recommendations.isNotEmpty) ...[
            heading(
              '社区推荐',
              Icons.auto_awesome_rounded,
              trailing: NouveauSectionLinkPill(
                label: details.recommendationBlocked ? '全部' : '全部与投票',
                onTap: () =>
                    _openSection(media, AniListMediaTab.recommendations),
              ),
            ),
            _related(context, inset, recommendations),
          ],
          heading('社区', Icons.forum_outlined),
          padded(
            PrismGroupedCard(
              children: [
                for (final tab in [
                  AniListMediaTab.reviews,
                  AniListMediaTab.stats,
                  AniListMediaTab.social,
                  if (recommendations.isEmpty && !details.recommendationBlocked)
                    AniListMediaTab.recommendations,
                ])
                  PrismListRow(
                    leading: PrismGlyphBadge(icon: tab.icon),
                    title: tab.label,
                    subtitle: switch (tab) {
                      AniListMediaTab.reviews =>
                        details.reviewBlocked ? '阅读评价与投票' : '阅读、撰写长评与投票',
                      AniListMediaTab.recommendations => '为喜欢这部作品的人推荐相似作品',
                      AniListMediaTab.stats => '查看状态与评分分布',
                      _ => '查看最新动态和讨论串',
                    },
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => _openSection(media, tab),
                  ),
              ],
            ),
          ),
          heading('作品档案', Icons.inventory_2_outlined),
          padded(_archive(context, media)),
          if (media.genres.isNotEmpty ||
              details.tags.isNotEmpty ||
              media.tags.isNotEmpty) ...[
            heading('题材与标签', Icons.tag_rounded),
            padded(_tags(context, media)),
          ],
          if (details.externalLinks.isNotEmpty) ...[
            heading('相关链接', Icons.link_rounded),
            padded(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final link in details.externalLinks)
                    NouveauTheaterRoutePill(
                      label: link.site,
                      icon: Icons.open_in_new_rounded,
                      iconColor: scheme.primary,
                      onTap: () =>
                          openAniListUrl(context, controller, link.url),
                    ),
                ],
              ),
            ),
          ],
          SizedBox(height: MediaQuery.paddingOf(context).bottom + 36),
        ],
      ),
    );
  }

  Widget _archive(BuildContext context, AniListMediaInfo media) {
    final details = media.details;
    final facts = <String, String>{
      if (media.nativeTitle.isNotEmpty) '原名': media.nativeTitle,
      if (media.romajiTitle.isNotEmpty) '罗马音': media.romajiTitle,
      if (media.englishTitle.isNotEmpty) '英文名': media.englishTitle,
      if (details.startDate.isNotEmpty) '开始日期': details.startDate,
      if (details.endDate.isNotEmpty) '结束日期': details.endDate,
      if (media.duration != null) '单集时长': '${media.duration} 分钟',
      if (media.source.isNotEmpty) '来源': aniListLabel(media.source),
      if (media.popularity != null) '人气': '${media.popularity}',
      if (media.meanScore != null) '平均分': '${media.meanScore}%',
    };
    return NouveauVineCard(
      showVine: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AniListFacts(facts),
          if (details.synonyms.isNotEmpty) ...[
            const SizedBox(height: 14),
            SelectableText(
              '别名  ${details.synonyms.join(' · ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (details.rankings.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final label in details.rankings.take(4))
                  NouveauFactPill(label: label),
              ],
            ),
          ],
          if (details.companies.isNotEmpty) ...[
            Divider(height: 28, color: context.nouveau.hairline),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final studio in details.companies)
                  NouveauTheaterRoutePill(
                    label: '${studio.subtitle} · ${studio.name}',
                    icon: Icons.apartment_rounded,
                    iconColor: context.nouveau.scheme.primary,
                    onTap: () => openAniListRef(context, controller, studio),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _tags(BuildContext context, AniListMediaInfo media) {
    final all = media.details.tags;
    final filtered = all.where((e) => _showSpoilers || !e.spoiler);
    final tags = _allTags || _showSpoilers ? filtered : filtered.take(6);
    return Wrap(
      spacing: 8,
      runSpacing: 9,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final genre in media.genres)
          NouveauTheaterRoutePill(
            label: aniListLabel(genre),
            highlighted: true,
            onTap: () => _browse(media, 'genre', genre),
          ),
        if (all.isEmpty)
          for (final tag in media.tags)
            NouveauTheaterRoutePill(
              label: tag,
              onTap: () => _browse(media, 'tag', tag),
            ),
        for (final tag in tags)
          Tooltip(
            message: tag.description,
            child: NouveauTheaterRoutePill(
              label: '${tag.name}${tag.rank > 0 ? '  ${tag.rank}%' : ''}',
              icon: tag.spoiler ? Icons.visibility_outlined : null,
              onTap: () => _browse(media, 'tag', tag.name),
            ),
          ),
        if (!_showSpoilers && filtered.length > 6)
          NouveauSectionLinkPill(
            label: _allTags ? '收起' : '更多标签',
            onTap: () => setState(() => _allTags = !_allTags),
          ),
        if (all.any((e) => e.spoiler))
          NouveauSectionLinkPill(
            label: _showSpoilers ? '隐藏剧透' : '显示剧透标签',
            onTap: () => setState(() => _showSpoilers = !_showSpoilers),
          ),
      ],
    );
  }

  Widget _related(
    BuildContext context,
    double inset,
    List<AniListRelatedItem> items,
  ) => SizedBox(
    height: 124 / .67 + NouveauPosterLayout.captionHeight(context),
    child: NouveauDragScroll(
      child: ListView.separated(
        padding: EdgeInsets.symmetric(horizontal: inset),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final item = items[i];
          final badge = item.relationType.isNotEmpty
              ? [
                  aniListLabel(item.relationType),
                  aniListLabel(item.format),
                ].where((s) => s.isNotEmpty).join(' · ')
              : item.averageScore != null
              ? '★ ${item.averageScore}%'
              : aniListLabel(item.format);
          return SizedBox(
            width: 124,
            child: NouveauPosterCard(
              title: item.title,
              posterUrl: item.coverUrl,
              badgeFallback: badge,
              onTap: () => openAniListRef(context, controller, item.ref),
            ),
          );
        },
      ),
    ),
  );
}
