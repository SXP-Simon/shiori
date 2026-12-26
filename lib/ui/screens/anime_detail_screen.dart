import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/cast.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/source_recommendations.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori/ui/widgets/anime_facts.dart';
import 'package:shiori/ui/widgets/download_batch_sheet.dart';

class AnimeDetailScreen extends StatefulWidget {
  const AnimeDetailScreen({
    super.key,
    required this.controller,
    required this.infoUrl,
    this.initialItem,
    this.initialDetail,
    this.aniListOrigin,
  });

  final AppController controller;
  final String infoUrl;
  final AnimeCardItem? initialItem;
  final AnimeDetail? initialDetail;
  final AniListOrigin? aniListOrigin;

  @override
  State<AnimeDetailScreen> createState() => _AnimeDetailScreenState();
}

class _AnimeDetailScreenState extends State<AnimeDetailScreen> {
  AnimeDetail? _detail;
  AniListMediaInfo? _anilistMedia;
  Future<void>? _aniListLookup;
  late int _accountEpoch;
  Object? _aniListError;
  bool _matching = false;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _accountEpoch = widget.controller.aniListSession.epoch;
    widget.controller.aniListSession.addListener(_sessionChanged);
    _loadDetail();
  }

  void _sessionChanged() {
    final epoch = widget.controller.aniListSession.epoch;
    if (_accountEpoch != epoch) {
      _accountEpoch = epoch;
      _anilistMedia = null;
      if (_detail != null) _loadAniListInfo(_detail!);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.aniListSession.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched =
          widget.initialDetail ??
          await widget.controller.client.fetchDetail(widget.infoUrl);
      if (!mounted) return;
      setState(() {
        _detail = fetched;
        _loading = false;
      });
      _loadAniListInfo(fetched);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _loadAniListInfo(AnimeDetail detail) {
    _aniListError = null;
    _matching = true;
    _aniListLookup = _fetchAniListInfo(detail);
  }

  Future<void> _fetchAniListInfo(AnimeDetail detail) async {
    final epoch = _accountEpoch;
    bool current() => mounted && epoch == _accountEpoch && detail == _detail;
    try {
      final token = widget.controller.anilistToken;
      final query = aniListSourceQuery(
        detail: detail,
        origin: widget.aniListOrigin,
      );
      final media = await widget.controller.aniListSession.refreshFrom(
        query.fetch(
          widget.controller.anilist,
          token: token.isNotEmpty ? token : null,
          rich: true,
          isCurrent: current,
        ),
      );
      if (!current()) return;
      setState(() {
        _anilistMedia = media;
        _matching = false;
        _aniListError = null;
      });
    } catch (e) {
      if (current()) {
        setState(() {
          _matching = false;
          _aniListError = e;
        });
      }
    }
  }

  Future<void> _openAniListAction(WatchProgress? progress) async {
    final detail = _detail;
    if (detail == null) {
      aniListToast(context, _loading ? '正在加载片源详情' : '请先重新加载片源详情');
      return;
    }
    final query = aniListSourceQuery(
      detail: detail,
      origin: widget.aniListOrigin,
    );
    if (query.conflict) {
      aniListToast(context, '片源与所选 AniList 作品不一致，已停用进度同步');
      return;
    }
    if (!widget.controller.isAniListAuthenticated) {
      final id = _anilistMedia?.id ?? detail.anilistId;
      if (id != null && id > 0) {
        await openAniListRef(
          context,
          widget.controller,
          _anilistMedia?.ref ??
              AniListRef(
                kind: AniListKind.anime,
                id: id,
                name: detail.enTitle,
                imageUrl: detail.posterUrl,
              ),
        );
        return;
      }
    }
    final epoch = _accountEpoch;
    if (_aniListError != null) _loadAniListInfo(detail);
    if (_anilistMedia == null) await _aniListLookup;
    if (!mounted || epoch != _accountEpoch || detail != _detail) return;
    final media = _anilistMedia;
    if (media == null) {
      if (query.id == null &&
          query.malId == null &&
          query.searchTitle.isNotEmpty &&
          _aniListError == null) {
        // Let the user choose a work explicitly. Never attach local progress
        // to an unverified title or make the selection an automatic sync target.
        pushAniListPage(
          context,
          AniListPageScaffold(
            title: '选择匹配的 AniList 作品',
            child: AniListDiscover(
              controller: widget.controller,
              initialQuery: {'search': query.searchTitle},
            ),
          ),
        );
        return;
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('暂未在 AniList 匹配到该作品'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (!widget.controller.isAniListAuthenticated) {
      await openAniListRef(context, widget.controller, media.ref);
      return;
    }
    final updated = await showAniListEntrySheet(
      context,
      widget.controller,
      media,
      localEpisodeProgress: progress?.episodeNumber,
    );
    if (mounted &&
        epoch == _accountEpoch &&
        updated != null &&
        updated.id == media.id) {
      setState(() => _anilistMedia = updated);
    }
  }

  Future<void> _openShare(AnimeDetail? detail, String title) async {
    final alUrl = (detail?.anilistUrl.isNotEmpty ?? false)
        ? detail!.anilistUrl
        : (_anilistMedia?.siteUrl ?? '');
    final malUrl = detail?.malUrl ?? '';
    await ShioriShare.showShareSheet(
      context,
      title: title,
      primaryUrl: detail?.infoUrl ?? widget.infoUrl,
      score: detail?.score,
      season: detail?.season,
      anilistUrl: alUrl.isNotEmpty ? alUrl : null,
      onOpenAniList: alUrl.isEmpty
          ? null
          : () => openAniListUrl(context, widget.controller, alUrl),
      malUrl: malUrl.isNotEmpty ? malUrl : null,
      onPostToAniList: widget.controller.isAniListAuthenticated
          ? () async {
              final posted = await showAniListPostActivitySheet(
                context,
                widget.controller,
                defaultText: alUrl.isNotEmpty
                    ? 'Watching [$title]($alUrl)'
                    : 'Watching $title',
              );
              if (posted == true && mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(
                    content: Text('已发布到 AniList 公开动态'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            }
          : null,
    );
  }

  String get _effectiveSlug =>
      _detail?.slug ?? widget.initialItem?.slug ?? widget.infoUrl;

  AnimeCardItem? _bookmarkPayload() {
    if (_detail != null) return _detail!.toCardItem();
    return widget.initialItem;
  }

  void _openDetail(String infoUrl, {AnimeCardItem? initialItem}) {
    if (infoUrl.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailScreen(
          controller: widget.controller,
          infoUrl: infoUrl,
          initialItem: initialItem,
        ),
      ),
    );
  }

  void _openTheater({
    required String watchUrl,
    WatchProgress? initialProgress,
    AudioTrack? initialAudio,
  }) {
    if (watchUrl.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TheaterScreen(
          controller: widget.controller,
          watchUrl: watchUrl,
          animeDetail: _detail,
          infoUrl: widget.infoUrl,
          aniListOrigin: widget.aniListOrigin,
          initialProgress: initialProgress,
          initialAudio: initialAudio ?? widget.controller.preferredAudio,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final palette = context.nouveau;
        final scheme = palette.scheme;
        final lang = widget.controller.titleLanguage;

        final detail = _detail;
        final initial = widget.initialItem;
        final slug = _effectiveSlug;
        final isBookmarked = widget.controller.isBookmarked(slug);
        final progress = widget.controller.progressFor(slug);

        final title = detail?.titleFor(lang) ?? initial?.titleFor(lang) ?? '';
        final posterUrl = (detail?.posterUrl.isNotEmpty ?? false)
            ? detail!.posterUrl
            : (initial?.posterUrl ?? '');
        final backdropUrl = (detail?.backdropUrl.isNotEmpty ?? false)
            ? detail!.backdropUrl
            : (initial?.bestArtworkUrl ?? posterUrl);

        final episodes = detail?.episodes ?? const <EpisodeItem>[];
        final primaryAction = _resolvePrimaryAction(
          episodes,
          progress,
          initial,
        );

        return Scaffold(
          backgroundColor: scheme.surface,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final viewportWidth = constraints.maxWidth;
              final hPad = viewportWidth > 1100
                  ? (viewportWidth - 1100) / 2 + 20.0
                  : viewportWidth < 520
                  ? 16.0
                  : 20.0;

              return CustomScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverToBoxAdapter(
                    child: NouveauDetailHeroHeader(
                      title: title,
                      backdropUrl: backdropUrl,
                      posterUrl: posterUrl,
                      horizontalPadding: hPad,
                      backdropHeight: viewportWidth < 620 ? 228 : 306,
                      factChips: _buildFactChips(detail, initial),
                      primaryActionLabel: primaryAction.label,
                      onPrimaryAction: primaryAction.watchUrl.isEmpty
                          ? null
                          : () => _openTheater(
                              watchUrl: primaryAction.watchUrl,
                              initialProgress: progress,
                              initialAudio:
                                  progress?.audio ??
                                  widget.controller.preferredAudio,
                            ),
                      actionTrailing: PrismSegmentedPill<TitleLanguage>(
                        compact: true,
                        selected: widget.controller.titleLanguage,
                        onChanged: widget.controller.setTitleLanguage,
                        options: const [
                          PillOption(value: TitleLanguage.en, label: 'EN'),
                          PillOption(value: TitleLanguage.jp, label: '日本語'),
                        ],
                      ),
                      onBack: () => Navigator.of(context).maybePop(),
                      isBookmarked: isBookmarked,
                      onToggleBookmark: () {
                        final payload = _bookmarkPayload();
                        if (payload != null) {
                          widget.controller.toggleBookmark(payload);
                        }
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 2),
                      child: _buildEcosystemActionRow(
                        context,
                        detail: detail,
                        title: title,
                        progress: progress,
                      ),
                    ),
                  ),
                  if (detail != null && detail.synopsis.trim().isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 10),
                        child: const PrismSectionHeader(
                          title: '剧情简介',
                          icon: Icons.auto_stories_rounded,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 4),
                        child: NouveauExpandableText(
                          text: detail.synopsis.trim(),
                        ),
                      ),
                    ),
                  ],
                  if (_error != null && detail == null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 42),
                        child: Center(
                          child: PrismPress(
                            onTap: _loadDetail,
                            borderRadius: BorderRadius.circular(999),
                            child: PrismGlassSurface(
                              borderRadius: BorderRadius.circular(999),
                              padding: const EdgeInsets.all(14),
                              child: Icon(
                                Icons.refresh_rounded,
                                size: 24,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_loading && detail == null)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: SizedBox(
                            width: 26,
                            height: 26,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          ),
                        ),
                      ),
                    ),
                  if (episodes.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 14),
                        child: const NouveauWaveDivider(blossom: true),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPad),
                        child: NouveauEpisodePillGrid(
                          episodes: episodes
                              .map(
                                (ep) => NouveauEpisodeItem(
                                  number: ep.number,
                                  title: ep.title,
                                  data: ep,
                                ),
                              )
                              .toList(),
                          currentEpisodeNumber: progress?.episodeNumber,
                          watchedEpisodes:
                              progress?.watchedEpisodes ?? const <int>{},
                          onSelectEpisode: (item) {
                            final ep = item.data as EpisodeItem;
                            _openTheater(
                              watchUrl: ep.watchUrl,
                              initialProgress: progress,
                              initialAudio:
                                  progress?.audio ??
                                  widget.controller.preferredAudio,
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                  if (_anilistMedia?.characters.isNotEmpty == true)
                    SliverToBoxAdapter(
                      child: AniListCastSection(
                        controller: widget.controller,
                        media: _anilistMedia!,
                        inset: hPad,
                      ),
                    )
                  else if (_aniListError != null && detail != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 0),
                        child: PrismListRow(
                          title: '角色与声优暂未加载',
                          subtitle: aniListError(_aniListError!),
                          leading: const PrismGlyphBadge(
                            icon: Icons.people_outline_rounded,
                          ),
                          trailing: const Icon(Icons.refresh_rounded),
                          onTap: () {
                            setState(() => _aniListError = null);
                            _loadAniListInfo(detail);
                          },
                        ),
                      ),
                    ),
                  if (detail != null && detail.watchOrder.length > 1) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 10),
                        child: PrismSectionHeader(
                          title: '系列观看顺序',
                          icon: Icons.playlist_play_rounded,
                          badge: '共 ${detail.watchOrder.length} 部',
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: NouveauSeasonStrip(
                        horizontalPadding: hPad,
                        items: detail.watchOrder
                            .map(
                              (season) => NouveauSeasonItem(
                                order: season.order,
                                title: season.title,
                                caption: season.year.isNotEmpty
                                    ? season.year
                                    : season.title,
                                posterUrl: season.posterUrl,
                                isCurrent: season.isCurrent,
                              ),
                            )
                            .toList(),
                        onSelect: (index) =>
                            _openDetail(detail.watchOrder[index].infoUrl),
                      ),
                    ),
                  ],
                  if (detail != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 4),
                        child: _buildMetadataArchive(
                          context,
                          detail: detail,
                          anilist: _anilistMedia,
                        ),
                      ),
                    ),
                  if (detail != null)
                    SliverToBoxAdapter(
                      child: AniListSourceRecommendations(
                        controller: widget.controller,
                        media: _anilistMedia,
                        fallback: detail.similar,
                        sourceTitle: title,
                        resolving: _matching,
                        inset: hPad,
                        onOpenSource: (item) =>
                            _openDetail(item.infoUrl, initialItem: item),
                        onRetry: _aniListError == null
                            ? null
                            : () => setState(() => _loadAniListInfo(detail)),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: MediaQuery.paddingOf(context).bottom + 36,
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  List<String> _buildFactChips(AnimeDetail? detail, AnimeCardItem? initial) {
    final chips = <String>[];
    if (detail != null) {
      if (detail.type.trim().isNotEmpty) chips.add(detail.typeLabel);
      if (detail.year.trim().isNotEmpty) chips.add(detail.year.trim());
      if (detail.score.trim().isNotEmpty) {
        chips.add('★ ${detail.score.trim()}');
      }
      final rated = detail.rated.trim();
      if (rated.isNotEmpty &&
          !const {
            'none',
            'n/a',
            'unknown',
            '-',
          }.contains(rated.toLowerCase())) {
        chips.add(rated);
      }
      if (detail.subCount > 0) chips.add('SUB ${detail.subCount}');
      if (detail.dubCount > 0) chips.add('DUB ${detail.dubCount}');
      if (detail.status.trim().isNotEmpty) chips.add(detail.statusLabel);
    } else if (initial != null) {
      if (initial.subCount > 0) chips.add('SUB ${initial.subCount}');
      if (initial.dubCount > 0) chips.add('DUB ${initial.dubCount}');
      if (initial.meta.trim().isNotEmpty) chips.add(initial.meta.trim());
    }
    return chips;
  }

  Widget _buildEcosystemActionRow(
    BuildContext context, {
    required AnimeDetail? detail,
    required String title,
    required WatchProgress? progress,
  }) {
    final scheme = context.nouveau.scheme;

    final cachedCount = detail == null
        ? 0
        : widget.controller.downloads
              .cachedEpisodesFor(detail.slug, widget.controller.preferredAudio)
              .length;
    final activeCount = detail == null
        ? 0
        : widget.controller.downloads.activeTasks
              .where((t) => t.animeSlug == detail.slug)
              .length;

    final entry = _anilistMedia == null
        ? null
        : widget.controller.aniListSession.entry(_anilistMedia!);
    final alLabel = entry != null
        ? '${entry.status.labelZh} ${entry.progress}'
        : widget.controller.isAniListAuthenticated
        ? '同步 AniList'
        : 'AniList';

    final cacheLabel = activeCount > 0
        ? '缓存中 ($activeCount)'
        : cachedCount > 0
        ? '离线缓存 ($cachedCount)'
        : '离线缓存';

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (detail != null && detail.episodes.isNotEmpty)
          NouveauTheaterRoutePill(
            icon: activeCount > 0
                ? Icons.downloading_rounded
                : Icons.download_for_offline_rounded,
            iconColor: scheme.primary,
            label: cacheLabel,
            onTap: () => showEpisodeDownloadSheet(
              context,
              controller: widget.controller,
              detail: detail,
            ),
          ),
        NouveauTheaterRoutePill(
          label: alLabel,
          icon: ShioriIcons.anilist,
          highlighted: entry != null,
          iconColor: scheme.primary,
          onTap: () => _openAniListAction(progress),
        ),
        NouveauTheaterRoutePill(
          icon: Icons.share_rounded,
          iconColor: scheme.primary,
          label: '分享',
          onTap: () => _openShare(detail, title),
        ),
      ],
    );
  }

  Widget _buildMetadataArchive(
    BuildContext context, {
    required AnimeDetail detail,
    required AniListMediaInfo? anilist,
  }) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;

    final studios = detail.studios.isNotEmpty
        ? detail.studios
        : (anilist?.studios ?? const <String>[]);
    final genres = detail.genres.isNotEmpty
        ? detail.genres
        : (anilist?.genres ?? const <String>[]);

    final companies = {
      for (final company in anilist?.details.companies ?? const <AniListRef>[])
        company.name.toLowerCase(): company,
    };
    final durationText = detail.durationLabel(anilist);
    final episodesText = detail.episodesLabel(anilist);
    final partial = episodesText.startsWith('更新至 ');
    final airStatus = anilist != null && anilist.status.isNotEmpty
        ? [
            aniListLabel(anilist.status),
            if (partial && anilist.episodes != null) '共 ${anilist.episodes} 集',
          ].join(' · ')
        : detail.statusLabel;
    final seasonText = detail.season.isNotEmpty
        ? detail.seasonLabel
        : (anilist != null && anilist.season.isNotEmpty
              ? '${anilist.seasonYear ?? ''} ${aniListLabel(anilist.season)}'
                    .trim()
              : '');

    final jpName = detail.displayJapaneseName.isNotEmpty
        ? detail.displayJapaneseName
        : [
            if (anilist?.romajiTitle.isNotEmpty ?? false) anilist!.romajiTitle,
            if (anilist?.nativeTitle.isNotEmpty ?? false) anilist!.nativeTitle,
          ].join(' · ');

    // Top 3 airy highlight metrics (strictly max 3 for breathing room).
    final highlights = <({String label, String value})>[
      if (detail.score.isNotEmpty)
        (label: '评分', value: '${detail.score} / 10')
      else if (anilist?.averageScore != null)
        (label: 'AniList', value: '${anilist!.averageScore}%'),
      if (seasonText.isNotEmpty)
        (label: '季度', value: seasonText)
      else if (detail.aired.isNotEmpty)
        (label: '首播', value: detail.airedLabel),
      if (episodesText.isNotEmpty)
        (label: partial ? '片源进度' : '集数', value: episodesText),
    ];

    final validRated =
        detail.rated.trim().isNotEmpty &&
        !const {
          'none',
          'n/a',
          'unknown',
          '-',
        }.contains(detail.rated.trim().toLowerCase());

    final favouriteCount = anilist == null
        ? null
        : widget.controller.aniListSession.favourite(anilist.ref).count ??
              anilist.favourites;
    final detailRows = <({String label, String value})>[
      if (detail.aired.isNotEmpty && seasonText.isNotEmpty)
        (label: '首播日期', value: detail.airedLabel),
      if (airStatus.isNotEmpty) (label: '放送状态', value: airStatus),
      if (studios.isNotEmpty) (label: '制作公司', value: studios.join(' / ')),
      if (durationText.isNotEmpty) (label: '单集时长', value: durationText),
      if (validRated) (label: '分级', value: detail.rated.trim()),
      if (anilist?.averageScore != null && detail.score.isNotEmpty)
        (label: 'AniList 均分', value: '${anilist!.averageScore}%'),
      if (anilist?.popularity != null || favouriteCount != null)
        (
          label: '社区热度',
          value: [
            if (anilist?.popularity != null)
              '${aniListCount(anilist!.popularity!)} 追番',
            if (favouriteCount != null) '${aniListCount(favouriteCount)} 喜欢',
          ].join(' · '),
        ),
      if (anilist?.source.isNotEmpty ?? false)
        (label: '原作来源', value: aniListLabel(anilist!.source)),
      for (final entry in detail.extraFacts.entries)
        (label: entry.key, value: entry.value),
    ];

    final alUrl = detail.anilistUrl.isNotEmpty
        ? detail.anilistUrl
        : (anilist?.siteUrl ?? '');
    final malUrl = detail.malUrl.isNotEmpty
        ? detail.malUrl
        : (anilist?.idMal != null
              ? 'https://myanimelist.net/anime/${anilist!.idMal}'
              : '');
    final trailerUrl = anilist?.trailerUrl ?? '';

    if (highlights.isEmpty &&
        detailRows.isEmpty &&
        genres.isEmpty &&
        jpName.isEmpty &&
        alUrl.isEmpty &&
        malUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    return PrismGroupedCard(
      header: PrismSectionHeader(
        title: '番剧档案',
        icon: Icons.info_outline_rounded,
        badge: studios.isNotEmpty ? studios.first : null,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (highlights.isNotEmpty) ...[
                AnimeFactHighlights(highlights),
                const SizedBox(height: 16),
              ],
              if (detailRows.isNotEmpty) ...[
                for (var i = 0; i < detailRows.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 18,
                      thickness: 0.6,
                      color: scheme.outlineVariant.withValues(alpha: 0.35),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 96,
                        child: Text(
                          detailRows[i].label,
                          style: textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child:
                            detailRows[i].label == '制作公司' &&
                                companies.isNotEmpty
                            ? Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 6,
                                runSpacing: 5,
                                children: [
                                  for (final name in studios)
                                    if (companies[name.toLowerCase()]
                                        case final company?)
                                      NouveauTheaterRoutePill(
                                        label: name,
                                        icon: Icons.apartment_rounded,
                                        iconColor: scheme.primary,
                                        onTap: () => openAniListRef(
                                          context,
                                          widget.controller,
                                          company,
                                        ),
                                      )
                                    else
                                      Text(name, style: textTheme.bodyMedium),
                                ],
                              )
                            : Text(
                                detailRows[i].value,
                                textAlign: TextAlign.right,
                                style: textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                  height: 1.35,
                                ),
                              ),
                      ),
                    ],
                  ),
                ],
              ],
              if (genres.isNotEmpty) ...[
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final g in genres)
                      if (anilist != null && anilist.genres.contains(g))
                        NouveauTheaterRoutePill(
                          label: aniListLabel(g),
                          onTap: () => pushAniListPage(
                            context,
                            AniListPageScaffold(
                              title: aniListLabel(g),
                              child: AniListDiscover(
                                controller: widget.controller,
                                initialQuery: {'genre': g},
                              ),
                            ),
                          ),
                        )
                      else
                        NouveauFactPill(label: aniListLabel(g)),
                  ],
                ),
              ],
              if (jpName.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  '原名',
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  jpName,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.88),
                    height: 1.5,
                  ),
                ),
              ],
              if (alUrl.isNotEmpty ||
                  malUrl.isNotEmpty ||
                  trailerUrl.isNotEmpty) ...[
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (alUrl.isNotEmpty)
                      NouveauTheaterRoutePill(
                        label: 'AniList',
                        highlighted: true,
                        icon: ShioriIcons.anilist,
                        iconColor: scheme.primary,
                        onTap: () =>
                            openAniListUrl(context, widget.controller, alUrl),
                      ),
                    if (malUrl.isNotEmpty)
                      NouveauTheaterRoutePill(
                        icon: Icons.open_in_new_rounded,
                        iconColor: scheme.primary,
                        label: 'MyAnimeList',
                        onTap: () =>
                            ShioriShare.openWithFeedback(context, malUrl),
                      ),
                    if (trailerUrl.isNotEmpty)
                      NouveauTheaterRoutePill(
                        icon: Icons.play_circle_outline_rounded,
                        iconColor: scheme.primary,
                        label: 'PV 预告',
                        onTap: () =>
                            ShioriShare.openWithFeedback(context, trailerUrl),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  ({String label, String watchUrl}) _resolvePrimaryAction(
    List<EpisodeItem> episodes,
    WatchProgress? progress,
    AnimeCardItem? initial,
  ) {
    if (progress != null) {
      var targetUrl = progress.episodeWatchUrl;
      if (targetUrl.isEmpty && episodes.isNotEmpty) {
        final match = episodes.where((e) => e.number == progress.episodeNumber);
        targetUrl = match.isNotEmpty
            ? match.first.watchUrl
            : episodes.first.watchUrl;
      }
      return (
        label: '继续观看 · EP ${progress.episodeNumber}',
        watchUrl: targetUrl,
      );
    }
    if (episodes.isNotEmpty) {
      return (
        label: '立即播放 · EP ${episodes.first.number}',
        watchUrl: episodes.first.watchUrl,
      );
    }
    if (initial != null && initial.directWatchUrl.isNotEmpty) {
      return (label: '立即播放 · EP 1', watchUrl: initial.directWatchUrl);
    }
    return (label: '立即播放 · EP 1', watchUrl: '');
  }
}
