import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/adaptation_cutoff.dart';
import 'package:shiori/data/reading/cross_tracker_links.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/anilist/cast.dart';
import 'package:shiori/ui/anilist/catalog.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/detail_widgets.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/rich_text.dart';
import 'package:shiori/ui/reading/anime_source_handoff_card.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/widgets/cross_tracker_align_sheet.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

class AniListMediaDetailScreen extends StatefulWidget {
  const AniListMediaDetailScreen({
    super.key,
    required this.controller,
    required this.mediaId,
    this.initialTitle = '',
    this.initialCoverUrl = '',
    this.initialKind = AniListKind.anime,
    this.cutoffClient,
    this.bookLinks,
  });

  final AppController controller;
  final int mediaId;
  final String initialTitle;
  final String initialCoverUrl;
  final AniListKind initialKind;
  final AdaptationCutoffClient? cutoffClient;
  final CrossTrackerBookLinks? bookLinks;

  @override
  State<AniListMediaDetailScreen> createState() =>
      _AniListMediaDetailScreenState();
}

class _AniListMediaDetailScreenState extends State<AniListMediaDetailScreen> {
  int? _searchEpoch;
  int _requestedDetail = 0;
  int _loadedDetail = 0;
  bool _showSpoilers = false;
  bool _allTags = false;
  AppController get controller => widget.controller;
  bool get _findingSource =>
      _searchEpoch == controller.aniListSession.epoch &&
      controller.activeRule?.builtIn != false;

  Future<AniListMediaInfo> _load() async {
    final request = ++_requestedDetail;
    final media = await controller.anilist.fetchMedia(
      id: widget.mediaId,
      token: controller.anilistToken,
      includeRichDetails: true,
    );
    if (media == null || media.id <= 0 || media.id != widget.mediaId) {
      throw LocalizedStateError('未找到这部作品', 'Title not found');
    }
    if (request == _requestedDetail) _loadedDetail = request;
    return media;
  }

  Future<void> _watchInShiori(AniListMediaInfo media) async {
    if (_findingSource) return;
    final origin = (id: media.id, malId: media.idMal);
    final rule = controller.activeRule;
    if (rule?.builtIn == false) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NouveauPage(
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
    final epoch = controller.aniListSession.epoch;
    final read = _loadedDetail;
    bool current() =>
        epoch == controller.aniListSession.epoch &&
        rule == controller.activeRule &&
        ModalRoute.isCurrentOf(context) != false;
    setState(() => _searchEpoch = epoch);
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
          if (!mounted || !current()) return;
          failed = true;
          continue;
        }
        if (!mounted || !current()) return;
        for (final r in results) {
          if (r.infoUrl.isNotEmpty) candidates[r.infoUrl] = r;
        }
      }
      if (!mounted || !current()) return;
      if (candidates.isEmpty) {
        showErrorToast(
          context,
          failed
              ? context.tr(
                  '搜索播放源失败，请稍后重试',
                  'Couldn’t search sources. Try again later.',
                )
              : context.tr('当前片源未找到这部作品', 'No match from this source'),
        );
        return;
      }
      final exact = candidates.values.where(
        (item) => matchesAniListSource(media, item),
      );
      var automatic = exact.length == 1 ? exact.single : null;
      final details = <String, AnimeDetail>{};
      while (mounted && candidates.isNotEmpty) {
        final item = automatic ?? await _chooseSource(candidates.values);
        if (!mounted || !current() || item == null) return;
        final AnimeDetail detail;
        try {
          detail = details[item.infoUrl] ??= await controller.client
              .fetchDetail(item.infoUrl);
        } catch (_) {
          if (!mounted || !current()) return;
          candidates.remove(item.infoUrl);
          automatic = null;
          showErrorToast(
            context,
            candidates.isEmpty
                ? context.tr(
                    '片源详情加载失败，请稍后重试',
                    'Couldn’t load this source. Try again later.',
                  )
                : context.tr(
                    '该片源暂时不可用，请选择其他片源',
                    'This source is unavailable. Try another one.',
                  ),
          );
          continue;
        }
        if (!mounted || !current()) return;
        final query = aniListSourceQuery(detail: detail, origin: origin);
        if (query.conflict) {
          candidates.remove(item.infoUrl);
          automatic = null;
          showErrorToast(
            context,
            context.tr(
              '片源与所选 AniList 作品不一致，已排除该片源',
              'This source doesn’t match the selected AniList title and was skipped.',
            ),
          );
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
        // The selected record has already passed the ID checks above.
        // Title-only matches and adult entries keep the online lookup.
        final verified =
            query.title == null && query.malId == media.idMal && !media.isAdult;
        setState(() => _searchEpoch = null);
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AnimeDetailScreen(
              controller: controller,
              infoUrl: item.infoUrl,
              initialItem: item,
              initialDetail: detail,
              aniListOrigin: origin,
              // A refresh while finding the source invalidates the snapshot.
              initialAniList: verified && read == _requestedDetail
                  ? (epoch: epoch, media: media)
                  : null,
            ),
          ),
        );
        return;
      }
    } catch (_) {
      if (mounted && current()) {
        showErrorToast(
          context,
          context.tr(
            '搜索播放源失败，请稍后重试',
            'Couldn’t search sources. Try again later.',
          ),
        );
      }
    } finally {
      if (mounted && _searchEpoch == epoch) setState(() => _searchEpoch = null);
    }
  }

  Future<AnimeCardItem?> _chooseSource(Iterable<AnimeCardItem> candidates) =>
      showNouveauGlassBottomSheet<AnimeCardItem>(
        context: context,
        title: context.tr('选择匹配的番剧', 'Choose a match'),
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
                  leading: NouveauPosterThumbnail(url: item.posterUrl),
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

  Future<void> _trackRelatedSource(
    AniListRelatedItem item,
    AdaptationCutoffCandidate? cutoff,
  ) async {
    if (!await requireAniListAccount(context, controller) || !mounted) return;
    final epoch = controller.aniListSession.epoch;
    AniListMediaInfo? target;
    try {
      target = await controller.anilist.fetchMedia(
        id: item.id,
        token: controller.anilistToken,
        includeRichDetails: true,
      );
    } catch (_) {
      if (!mounted || controller.aniListSession.epoch != epoch) return;
      showErrorToast(
        context,
        context.tr(
          '无法读取原作条目，请稍后重试',
          'Could not load the source entry. Try again later.',
        ),
      );
      return;
    }
    if (!mounted || controller.aniListSession.epoch != epoch) return;
    if (target == null || target.isAdult) {
      showErrorToast(
        context,
        context.tr('未找到可用的原作条目', 'Source entry is unavailable.'),
      );
      return;
    }
    await showAniListEntrySheet(
      context,
      controller,
      target,
      localEpisodeProgress: cutoff?.endChapter,
      initialVolumes: cutoff?.endVolume,
      initialStatus: AniListMediaStatus.current,
    );
  }

  Widget? _sourceHandoffCard(BuildContext context, AniListMediaInfo media) {
    if (media.isManga || media.isAdult) return null;
    final sources =
        media.relations
            .where(
              (item) =>
                  item.kind == AniListKind.manga &&
                  (item.relationType == 'SOURCE' ||
                      item.relationType == 'ADAPTATION'),
            )
            .toList()
          ..sort((a, b) {
            final ar = a.relationType == 'SOURCE' ? 0 : 1;
            final br = b.relationType == 'SOURCE' ? 0 : 1;
            if (ar != br) return ar.compareTo(br);
            return (a.year ?? 9999).compareTo(b.year ?? 9999);
          });
    if (sources.isEmpty) return null;
    final epoch = controller.aniListSession.epoch;
    return AnimeSourceHandoffCard(
      key: ValueKey('al-handoff-${media.id}'),
      cutoffClient: widget.cutoffClient,
      isRelevant: () => controller.aniListSession.epoch == epoch,
      queryAliases: [
        if (media.englishTitle.isNotEmpty) media.englishTitle,
        if (media.romajiTitle.isNotEmpty) media.romajiTitle,
        if (media.nativeTitle.isNotEmpty) media.nativeTitle,
        ...media.details.synonyms.take(2),
      ],
      candidates: [
        for (final item in sources)
          SourceWorkCandidate(
            key: 'al-${item.id}',
            title: item.title,
            mediaBadge: item.format.isNotEmpty
                ? aniListLabel(item.format, chinese: context.isChinese)
                : context.tr('漫画/书籍', 'Manga/Book'),
            subtitle: [
              aniListLabel(item.relationType, chinese: context.isChinese),
              if (item.year != null) '${item.year}',
              '#${item.id}',
            ].where((s) => s.isNotEmpty).join(' · '),
            isNovel: item.format == 'NOVEL',
            isManga: item.format == 'MANGA' || item.format == 'ONE_SHOT',
            year: item.year,
            queryAliases: [item.title],
            onOpen: () => openAniListRef(context, controller, item.ref),
            onTrack: (cutoff) {
              if (!context.mounted ||
                  controller.aniListSession.epoch != epoch) {
                return;
              }
              _trackRelatedSource(item, cutoff);
            },
          ),
      ],
    );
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
        title: key == 'genre'
            ? aniListLabel(name, chinese: context.isChinese)
            : name,
        child: AniListDiscover(
          controller: controller,
          initialKind: media.kind,
          initialQuery: {key: name},
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => NouveauPage(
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
    builder: (context, box) => CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: NouveauDetailHeroHeader(
            loading: error == null,
            title: error != null && widget.initialTitle.isEmpty
                ? widget.initialKind.nameFor(chinese: context.isChinese)
                : widget.initialTitle,
            posterUrl: widget.initialCoverUrl,
            backdropUrl: widget.initialCoverUrl,
            horizontalPadding: aniListInset(box.maxWidth),
            backdropHeight: box.maxWidth < 620 ? 220 : 290,
            onBack: () => Navigator.of(context).maybePop(),
          ),
        ),
        if (error != null)
          AniListFailure.sliver(error, retry: retry!)
        else
          SliverList.list(
            children: [
              const SizedBox(height: 24),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: aniListInset(box.maxWidth),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        NouveauStreamingShimmer(
                          width: 98,
                          height: 38,
                          radius: 19,
                        ),
                        NouveauStreamingShimmer(
                          width: 80,
                          height: 38,
                          radius: 19,
                        ),
                        NouveauStreamingShimmer(
                          width: 74,
                          height: 38,
                          radius: 19,
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    PrismSectionHeader(
                      title: context.tr('作品简介', 'Synopsis'),
                      icon: Icons.auto_stories_rounded,
                    ),
                    const SizedBox(height: 10),
                    const NouveauParagraphSkeleton(),
                  ],
                ),
              ),
              AniListCastSkeleton(
                inset: aniListInset(box.maxWidth),
                manga: widget.initialKind == AniListKind.manga,
              ),
            ],
          ),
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
    final externalLinks = _externalLinks(context, media).toList();
    final recommendations = controller.aniListSession.recommended(media);
    final direct = <String, List<AniListRelatedItem>>{};
    final others = <AniListRelatedItem>[];
    for (final item in media.relations) {
      final type = item.relationType;
      if (media.kind == AniListKind.anime &&
          item.kind == AniListKind.anime &&
          _relationIcons.containsKey(type)) {
        (direct[type] ??= []).add(item);
      } else {
        others.add(item);
      }
    }
    final entry = controller.aniListSession.entry(media);
    final scheme = context.nouveau.scheme;
    final title =
        media.preferredTitle.isEmpty &&
            controller.titleLanguage == TitleLanguage.jp &&
            media.romajiTitle.isNotEmpty
        ? media.romajiTitle
        : media.bestTitle;
    final cover = media.coverUrl.isNotEmpty
        ? media.coverUrl
        : widget.initialCoverUrl;
    final facts = [
      if (media.format.isNotEmpty)
        aniListLabel(media.format, chinese: context.isChinese),
      if (media.seasonYear != null)
        context.isChinese
            ? '${media.seasonYear} ${aniListLabel(media.season, chinese: context.isChinese)}'
                  .trim()
            : '${aniListLabel(media.season, chinese: context.isChinese)} ${media.seasonYear}'
                  .trim(),
      if (media.averageScore != null) '★ ${media.averageScore}%',
      if (media.total != null)
        '${media.total} ${media.isManga ? context.tr('话', 'ch') : context.tr('集', 'ep')}',
      if (details.volumes != null)
        (context.isChinese
            ? '${details.volumes} 卷'
            : '${details.volumes} volumes'),
      if (media.status.isNotEmpty)
        aniListLabel(media.status, chinese: context.isChinese),
    ];
    final trackLabel = !controller.isAniListAuthenticated
        ? context.tr('连接 AniList', 'Connect AniList')
        : entry == null
        ? context.tr('加入列表', 'Add to list')
        : '${entry.status.labelFor(media.kind, chinese: context.isChinese)} · ${entry.progress} ${media.isManga ? context.tr('话', 'ch') : context.tr('集', 'ep')}';
    Widget padded(Widget child, {double top = 0, double bottom = 0}) => Padding(
      padding: EdgeInsets.fromLTRB(inset, top, inset, bottom),
      child: child,
    );
    Widget heading(String label, IconData icon, {Widget? trailing}) => padded(
      PrismSectionHeader(title: label, icon: icon, trailing: trailing),
      top: 22,
      bottom: 10,
    );
    return NouveauRefreshIndicator(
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
                ? context.tr('正在匹配片源…', 'Finding sources…')
                : context.tr('在 Shiori 搜源观看', 'Find in Shiori'),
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
                : NouveauIconButton(
                    tooltip: context.tr('查看封面', 'View cover'),
                    icon: const Icon(Icons.fullscreen_rounded),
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
                if (!media.isAdult) ...[
                  NouveauTheaterRoutePill(
                    key: const ValueKey('al-open-bangumi'),
                    icon: media.isManga
                        ? Icons.menu_book_rounded
                        : Icons.live_tv_rounded,
                    label: 'Bangumi',
                    iconColor: scheme.primary,
                    onTap: () async {
                      if (media.isManga) {
                        final links =
                            widget.bookLinks ?? CrossTrackerBookLinks.shared;
                        final link = await links.findByAniList(media.id);
                        if (!context.mounted) return;
                        if (link != null) {
                          await pushBgm<void>(
                            context,
                            BangumiDetailScreen(
                              controller: controller,
                              id: link.bangumiBookId,
                              bookLinks: links,
                            ),
                          );
                        } else {
                          await openBangumiSearch(
                            context,
                            controller,
                            type: 1,
                            initialQuery: media.nativeTitle.isEmpty
                                ? title
                                : media.nativeTitle,
                            focus: false,
                          );
                        }
                        return;
                      }
                      final row = await controller.catalog.index.find(
                        aniList: media.id,
                        mal: media.idMal,
                      );
                      if (!context.mounted) return;
                      if (row != null) {
                        await openBgmSubject(context, controller, row.subject);
                      } else {
                        await openBangumiSearch(
                          context,
                          controller,
                          initialQuery: media.nativeTitle.isEmpty
                              ? title
                              : media.nativeTitle,
                          focus: false,
                        );
                      }
                    },
                  ),
                  NouveauTheaterRoutePill(
                    key: const ValueKey('al-align-trackers'),
                    icon: Icons.sync_alt_rounded,
                    label: context.tr('双站进度核对', 'Align trackers'),
                    iconColor: scheme.primary,
                    onTap: () => showCrossTrackerAlignSheet(
                      context,
                      controller,
                      aniListMedia: media,
                      bookLinks: widget.bookLinks,
                    ),
                  ),
                ],
                // Keep the two sharing / preview controls together when
                // a longer translated label forces the actions to wrap.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (media.trailerUrl.isNotEmpty)
                      NouveauTheaterRoutePill(
                        icon: Icons.play_circle_outline_rounded,
                        iconColor: scheme.primary,
                        label: context.tr('PV 预告', 'Trailer'),
                        onTap: () => openAniListUrl(
                          context,
                          controller,
                          media.trailerUrl,
                        ),
                      ),
                    NouveauTheaterRoutePill(
                      icon: Icons.share_rounded,
                      iconColor: scheme.primary,
                      label: context.tr('分享', 'Share'),
                      onTap: () => shareAniList(
                        context,
                        controller,
                        title: title,
                        url: media.siteUrl,
                        subject: media.isManga
                            ? context.tr('漫画', 'Manga')
                            : context.tr('番剧', 'anime'),
                        media: media,
                        malUrl: media.idMal == null
                            ? null
                            : 'https://myanimelist.net/${media.kind.name}/${media.idMal}',
                      ),
                    ),
                  ],
                ),
              ],
            ),
            top: 14,
          ),
          if (direct.isNotEmpty)
            padded(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final type in _relationIcons.keys)
                    if (direct[type] case final items?)
                      _relationAction(context, type, items),
                ],
              ),
              top: 10,
            ),
          if (media.nextAiringAt != null && media.nextAiringEpisode != null)
            padded(
              Text(
                (context.isChinese
                    ? '第 ${media.nextAiringEpisode} 集预计于 ${aniListTime(context, media.nextAiringAt!)} 播出'
                    : 'Episode ${media.nextAiringEpisode} airs ${aniListTime(context, media.nextAiringAt!)}'),
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: scheme.primary),
              ),
              top: 12,
            ),
          if (media.description.isNotEmpty ||
              details.descriptionHtml.isNotEmpty) ...[
            heading(context.tr('作品简介', 'Synopsis'), Icons.auto_stories_rounded),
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
          if (_sourceHandoffCard(context, media) case final handoff?)
            padded(handoff, top: 18),
          if (others.isNotEmpty) ...[
            heading(context.tr('关联系列', 'Relations'), Icons.timeline_rounded),
            _related(context, inset, others),
          ],
          if (recommendations.isNotEmpty) ...[
            heading(
              context.tr('社区推荐', 'Community picks'),
              Icons.auto_awesome_rounded,
              trailing: NouveauSectionLinkPill(
                label: details.recommendationBlocked
                    ? context.tr('全部', 'All')
                    : context.tr('全部与投票', 'View all & vote'),
                onTap: () =>
                    _openSection(media, AniListMediaTab.recommendations),
              ),
            ),
            _related(context, inset, recommendations),
          ],
          heading(context.tr('社区', 'Community'), Icons.forum_outlined),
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
                    title: tab.label(context),
                    subtitle: switch (tab) {
                      AniListMediaTab.reviews =>
                        details.reviewBlocked
                            ? context.tr('阅读评价与投票', 'Read and rate reviews')
                            : context.tr(
                                '阅读、撰写长评与投票',
                                'Read, write and rate reviews',
                              ),
                      AniListMediaTab.recommendations => context.tr(
                        '为喜欢这部作品的人推荐相似作品',
                        'Recommend similar titles to fans',
                      ),
                      AniListMediaTab.stats => context.tr(
                        '查看状态与评分分布',
                        'View status and score distributions',
                      ),
                      _ => context.tr(
                        '查看最新动态和讨论串',
                        'See recent activity and threads',
                      ),
                    },
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => _openSection(media, tab),
                  ),
              ],
            ),
          ),
          heading(
            context.tr('作品档案', 'Information'),
            Icons.inventory_2_outlined,
          ),
          padded(_archive(context, media)),
          if (media.genres.isNotEmpty ||
              details.tags.isNotEmpty ||
              media.tags.isNotEmpty) ...[
            heading(context.tr('题材与标签', 'Genres & tags'), Icons.tag_rounded),
            padded(_tags(context, media)),
          ],
          if (externalLinks.isNotEmpty) ...[
            heading(context.tr('相关链接', 'External links'), Icons.link_rounded),
            padded(Wrap(spacing: 8, runSpacing: 8, children: externalLinks)),
          ],
          SizedBox(height: MediaQuery.paddingOf(context).bottom + 36),
        ],
      ),
    );
  }

  Iterable<Widget> _externalLinks(
    BuildContext context,
    AniListMediaInfo media,
  ) sync* {
    final links = media.details.externalLinks;
    final ink = context.nouveau.scheme.primary;
    Widget pill(String site, String url) => NouveauTheaterRoutePill(
      label: site,
      icon: Icons.open_in_new_rounded,
      iconColor: ink,
      onTap: () => openAniListUrl(context, controller, url),
    );
    if (media.kind != AniListKind.anime) {
      for (final link in links) {
        yield pill(link.site, link.url);
      }
      return;
    }

    // The display name includes the language. Preserve site and URL order.
    final sites = <String, Set<({String url, String source})>>{};
    for (final link in links) {
      final source = _linkSource(link.url);
      if (source == null) continue;
      (sites[link.site] ??= {}).add((url: link.url, source: source));
    }
    for (final MapEntry(key: site, value: targets) in sites.entries) {
      if (targets.length == 1) {
        yield pill(site, targets.single.url);
        continue;
      }
      yield PrismGroupedCard(
        children: [
          for (final (index, target) in targets.indexed)
            PrismListRow(
              leading: Text(
                '${index + 1}',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              title: site,
              titleMaxLines: null,
              subtitle: target.source,
              subtitleMaxLines: null,
              trailing: Icon(Icons.open_in_new_rounded, color: ink),
              onTap: () => openAniListUrl(context, controller, target.url),
            ),
        ],
      );
    }
  }

  // Keep paths, query parameters, fragments and credentials out of labels.
  String? _linkSource(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      return uri.origin;
    }
    // Relative and app links can still open via openAniListUrl.
    return AniListLink.parse(url, relative: true) != null ? 'AniList' : null;
  }

  Widget _archive(BuildContext context, AniListMediaInfo media) {
    final details = media.details;
    final facts = <String, String>{
      if (media.nativeTitle.isNotEmpty)
        context.tr('原名', 'Native'): media.nativeTitle,
      if (media.romajiTitle.isNotEmpty)
        context.tr('罗马音', 'Romaji'): media.romajiTitle,
      if (media.englishTitle.isNotEmpty)
        context.tr('英文名', 'English'): media.englishTitle,
      if (details.startDate.isNotEmpty)
        context.tr('开始日期', 'Start date'): details.startDate.format(
          chinese: context.isChinese,
        ),
      if (details.endDate.isNotEmpty)
        context.tr('结束日期', 'End date'): details.endDate.format(
          chinese: context.isChinese,
        ),
      if (media.duration != null)
        context.tr('单集时长', 'Duration'): (context.isChinese
            ? '${media.duration} 分钟'
            : '${media.duration} min'),
      if (media.source.isNotEmpty)
        context.tr('来源', 'Source'): aniListLabel(
          media.source,
          chinese: context.isChinese,
        ),
      if (media.popularity != null)
        context.tr('人气', 'Popularity'): '${media.popularity}',
      if (media.meanScore != null)
        context.tr('平均分', 'Mean score'): '${media.meanScore}%',
    };
    return NouveauVineCard(
      showVine: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AniListFacts(facts),
          if (details.synonyms.isNotEmpty) ...[
            const SizedBox(height: 14),
            NouveauSelectableText(
              (context.isChinese
                  ? '别名  ${details.synonyms.join(' · ')}'
                  : 'Synonyms  ${details.synonyms.join(' · ')}'),
              role: NouveauTextRole.detail,
            ),
          ],
          if (details.rankings.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final rank in details.rankings.take(4))
                  NouveauFactPill(
                    label: rank.format(chinese: context.isChinese),
                  ),
              ],
            ),
          ],
          if (details.companies.isNotEmpty) ...[
            NouveauDivider(height: 28),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final studio in details.companies)
                  NouveauTheaterRoutePill(
                    label:
                        '${aniListLabel(studio.subtitle, chinese: context.isChinese)} · ${studio.name}',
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
            label: aniListLabel(genre, chinese: context.isChinese),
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
          NouveauTooltip(
            message: tag.description,
            child: NouveauTheaterRoutePill(
              label: '${tag.name}${tag.rank > 0 ? '  ${tag.rank}%' : ''}',
              icon: tag.spoiler ? Icons.visibility_outlined : null,
              onTap: () => _browse(media, 'tag', tag.name),
            ),
          ),
        if (!_showSpoilers && filtered.length > 6)
          NouveauSectionLinkPill(
            label: _allTags
                ? context.tr('收起', 'Show less')
                : context.tr('更多标签', 'More tags'),
            onTap: () => setState(() => _allTags = !_allTags),
          ),
        if (all.any((e) => e.spoiler))
          NouveauSectionLinkPill(
            label: _showSpoilers
                ? context.tr('隐藏剧透', 'Hide spoilers')
                : context.tr('显示剧透标签', 'Show spoiler tags'),
            onTap: () => setState(() => _showSpoilers = !_showSpoilers),
          ),
      ],
    );
  }

  static const _relationIcons = {
    'PREQUEL': Icons.skip_previous_rounded,
    'SEQUEL': Icons.skip_next_rounded,
  };

  Widget _relationAction(
    BuildContext context,
    String type,
    List<AniListRelatedItem> items,
  ) {
    final icon = _relationIcons[type]!;
    final relation = aniListLabel(type, chinese: context.isChinese);
    String format(AniListRelatedItem item) {
      if (item.format.isNotEmpty) {
        return aniListLabel(item.format, chinese: context.isChinese);
      }
      return context.tr('动画', 'Anime');
    }

    final single = items.length == 1 ? items.single : null;
    return NouveauTheaterRoutePill(
      icon: icon,
      iconColor: context.nouveau.scheme.primary,
      label: single == null
          ? '$relation · ${items.length}'
          : '$relation · ${format(single)} · ${single.title}',
      onTap: () async {
        final session = controller.aniListSession;
        final epoch = session.epoch;
        final choice =
            single ??
            await showNouveauSelectOptionSheet<AniListRelatedItem?>(
              context: context,
              title: relation,
              titleIcon: icon,
              selectedValue: null,
              options: [
                for (final item in items)
                  NouveauSelectOption(
                    value: item,
                    label: item.title,
                    icon: icon,
                    tag: [
                      format(item),
                      if (item.year != null) '${item.year}',
                      '#${item.id}',
                    ].join(' · '),
                  ),
              ],
            );
        if (!context.mounted ||
            choice == null ||
            session != controller.aniListSession ||
            epoch != session.epoch) {
          return;
        }
        await openAniListRef(context, controller, choice.ref);
      },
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
                  aniListLabel(item.relationType, chinese: context.isChinese),
                  aniListLabel(item.format, chinese: context.isChinese),
                ].where((s) => s.isNotEmpty).join(' · ')
              : item.averageScore != null
              ? '★ ${item.averageScore}%'
              : aniListLabel(item.format, chinese: context.isChinese);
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
