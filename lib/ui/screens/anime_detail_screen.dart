import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/episode_thumbnails.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/bangumi/source_panel.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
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
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/ui/widgets/download_batch_sheet.dart';
import 'package:shiori/ui/widgets/relation_timeline_screen.dart';

class AnimeDetailScreen extends StatefulWidget {
  const AnimeDetailScreen({
    super.key,
    required this.controller,
    required this.infoUrl,
    this.initialItem,
    this.initialDetail,
    this.initialAniList,
    this.aniListOrigin,
  });

  final AppController controller;
  final String infoUrl;
  final AnimeCardItem? initialItem;
  final AnimeDetail? initialDetail;
  final ({int epoch, AniListMediaInfo media})? initialAniList;
  final AniListOrigin? aniListOrigin;

  @override
  State<AnimeDetailScreen> createState() => _AnimeDetailScreenState();
}

class _AnimeDetailScreenState extends State<AnimeDetailScreen> {
  late final int? _native = bangumiIdFromUrl(widget.infoUrl);
  bool get _bangumi => widget.controller.useBangumi;
  AnimeDetail? _detail;
  AniListMediaInfo? _anilistMedia;
  Future<void>? _aniListLookup;
  late int _accountEpoch;
  Object? _aniListError;
  bool _matching = false;
  bool _loading = true;
  Object? _error;
  AudioTrack? _audioOverride;
  Map<int, String> _aniZipThumbnails = const {};
  String _thumbnailKey = '';
  String _thumbnailSettingsKey = '';
  bool _loadingThumbnails = false;

  @override
  void initState() {
    super.initState();
    if (_native != null) return;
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
    if (_native == null) {
      widget.controller.aniListSession.removeListener(_sessionChanged);
    }
    super.dispose();
  }

  Future<void> _loadDetail({bool refresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched =
          (!refresh || widget.infoUrl.isEmpty) && widget.initialDetail != null
          ? widget.initialDetail!
          : await widget.controller.client.fetchDetail(widget.infoUrl);
      if (!mounted) return;
      setState(() {
        _detail = fetched;
        _loading = false;
      });
      final initial = widget.initialAniList;
      if (!_bangumi &&
          initial != null &&
          initial.epoch == _accountEpoch &&
          initial.media.id == widget.aniListOrigin?.id &&
          widget.initialDetail == fetched) {
        _anilistMedia = initial.media;
      } else {
        _loadAniListInfo(fetched);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _loadAniListInfo(AnimeDetail detail) {
    if (_bangumi) return;
    _aniListError = null;
    _matching = true;
    _aniListLookup = _fetchAniListInfo(detail);
  }

  Future<void> _fetchAniListInfo(AnimeDetail detail) async {
    final epoch = _accountEpoch;
    bool current() =>
        mounted && !_bangumi && epoch == _accountEpoch && detail == _detail;
    try {
      final token = widget.controller.anilistToken;
      final query = aniListSourceQuery(
        detail: detail,
        origin: widget.aniListOrigin,
      );
      final media = await widget.controller.aniListSession.refreshFrom(
        query.fetch(
          widget.controller.anilist,
          index: widget.controller.catalog.index,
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
      unawaited(
        _loadEpisodeThumbnails(
          aniListId: media?.id ?? detail.anilistId,
          malId: media?.idMal ?? detail.malId,
          existing: media?.episodeThumbnails ?? const {},
        ),
      );
    } catch (e) {
      if (current()) {
        setState(() {
          _matching = false;
          _aniListError = e;
        });
      }
    }
  }

  Future<void> _loadEpisodeThumbnails({
    int? aniListId,
    int? malId,
    Map<int, String> existing = const {},
  }) async {
    final settings = widget.controller.episodeThumbnailSettings;
    if (!settings.enabled) {
      if (mounted && (_aniZipThumbnails.isNotEmpty || _loadingThumbnails)) {
        setState(() {
          _aniZipThumbnails = const {};
          _loadingThumbnails = false;
          _thumbnailSettingsKey = settings.cacheKey;
        });
      }
      return;
    }
    final key = '${aniListId ?? 0}:${malId ?? 0}';
    if (key == '0:0') return;
    if (_thumbnailKey == key && _thumbnailSettingsKey == settings.cacheKey) {
      return;
    }
    _thumbnailKey = key;
    _thumbnailSettingsKey = settings.cacheKey;
    final media = _anilistMedia;
    if (mounted) {
      setState(() => _loadingThumbnails = true);
    }
    try {
      final thumbs = await EpisodeThumbnailService.shared.fetch(
        settings: settings,
        aniListId: aniListId,
        malId: malId,
        title: [
          if (media?.romajiTitle.isNotEmpty == true) media!.romajiTitle,
          if (_detail?.romajiTitle.isNotEmpty == true) _detail!.romajiTitle,
          if (_detail?.jpTitle.isNotEmpty == true) _detail!.jpTitle,
          if (_detail?.enTitle.isNotEmpty == true) _detail!.enTitle,
        ].firstOrNull,
        year: media?.seasonYear ?? int.tryParse(_detail?.year ?? ''),
        expectedEpisodes: media?.episodes ?? _detail?.episodes.length,
        existing: existing,
        fetchAniList: media == null && aniListId != null && aniListId > 0
            ? () => widget.controller.anilist.fetchStreamingEpisodes(aniListId)
            : null,
      );
      if (mounted &&
          _thumbnailKey == key &&
          _thumbnailSettingsKey == settings.cacheKey) {
        setState(() {
          _aniZipThumbnails = thumbs;
          _loadingThumbnails = false;
        });
      }
    } catch (_) {
      if (mounted &&
          _thumbnailKey == key &&
          _thumbnailSettingsKey == settings.cacheKey) {
        setState(() => _loadingThumbnails = false);
      }
    }
  }

  Future<void> _openAniListAction(WatchProgress? progress) async {
    final detail = _detail;
    if (detail == null) {
      showToast(
        context,
        _loading
            ? context.tr('正在加载片源详情', 'Loading source details')
            : context.tr('请先重新加载片源详情', 'Reload source details first'),
      );
      return;
    }
    final query = aniListSourceQuery(
      detail: detail,
      origin: widget.aniListOrigin,
    );
    if (query.conflict) {
      showErrorToast(
        context,
        context.tr(
          '片源与所选 AniList 作品不一致，已停用进度同步',
          'This source doesn’t match the selected AniList title. Progress sync is off.',
        ),
      );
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
            title: context.tr('选择匹配的 AniList 作品', 'Choose an AniList match'),
            child: AniListDiscover(
              controller: widget.controller,
              initialQuery: {'search': query.searchTitle},
            ),
          ),
        );
        return;
      }
      showToast(
        context,
        context.tr('暂未在 AniList 匹配到该作品', 'No match on AniList'),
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
    if (_bangumi) {
      final id = widget.controller.bangumiSubjectFor(_effectiveSlug);
      await ShioriShare.showShareSheet(
        context,
        title: title,
        primaryUrl: id == null ? widget.infoUrl : 'https://bgm.tv/subject/$id',
        anime: AnimeShare(
          title: title,
          chinese: context.isChinese,
          bangumi: id == null
              ? null
              : widget.controller.catalog.memory(id)?.subject ??
                    widget.controller.bangumi.entry(id)?.subject,
          source: detail,
          card: widget.initialItem,
        ),
      );
      return;
    }
    final alUrl = (detail?.anilistUrl.isNotEmpty ?? false)
        ? detail!.anilistUrl
        : (_anilistMedia?.siteUrl ?? '');
    final malUrl = detail?.malUrl ?? '';
    await ShioriShare.showShareSheet(
      context,
      title: title,
      primaryUrl: detail?.infoUrl ?? widget.infoUrl,
      anime: AnimeShare(
        title: title,
        chinese: context.isChinese,
        aniList: _anilistMedia,
        source: detail,
        card: widget.initialItem,
      ),
      anilistUrl: alUrl.isNotEmpty ? alUrl : null,
      onOpenAniList: alUrl.isEmpty
          ? null
          : () => openAniListUrl(context, widget.controller, alUrl),
      malUrl: malUrl.isNotEmpty ? malUrl : null,
      onPostToAniList: widget.controller.isAniListAuthenticated
          ? (text) async {
              final posted = await showAniListPostActivitySheet(
                context,
                widget.controller,
                defaultText: text,
              );
              if (posted == true && mounted) {
                showSuccessToast(
                  context,
                  context.tr('已发布到 AniList 公开动态', 'Posted publicly on AniList'),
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
          initialAudio:
              initialAudio ??
              _audioOverride ??
              widget.controller.preferredAudio,
        ),
      ),
    );
  }

  Future<void> _openEpisodeSheet(
    BuildContext context,
    AnimeDetail detail,
    WatchProgress? progress,
    AudioTrack audio,
  ) async {
    final picked = await showNouveauEpisodeSheet(
      context: context,
      title: context.tr('选择剧集', 'Select episode'),
      watchedLabel: context.tr('已看完', 'Watched'),
      dubLabel: context.tr('英配', 'DUB'),
      currentEpisodeNumber: progress?.episodeNumber,
      watchedEpisodes: progress?.watchedEpisodes ?? const <int>{},
      loadingThumbnails:
          widget.controller.episodeThumbnailSettings.enabled &&
          _loadingThumbnails,
      episodes: [
        for (final ep in detail.episodes)
          NouveauEpisodeItem(
            number: ep.number,
            title: ep.title,
            thumbnailUrl: widget.controller.episodeThumbnailSettings.enabled
                ? (_aniZipThumbnails[ep.number] ??
                      _anilistMedia?.episodeThumbnails[ep.number] ??
                      '')
                : '',
            hasDub: ep.hasDub,
            data: ep,
          ),
      ],
    );
    if (picked != null && context.mounted) {
      final ep = picked.data as EpisodeItem;
      _openTheater(
        watchUrl: ep.watchUrl,
        initialProgress: progress,
        initialAudio: audio,
      );
    }
  }

  void _openWatchOrderTimeline(
    BuildContext context,
    AnimeDetail detail,
    String title,
  ) {
    final nodes = <NouveauRelationTimelineNode>[
      for (final season in detail.watchOrder)
        NouveauRelationTimelineNode(
          label: context.tr('第 ${season.order} 部', 'Part ${season.order}'),
          statusLabel: season.isCurrent ? context.tr('当前', 'Current') : '',
          title: season.title,
          meta: [
            if (season.year.isNotEmpty) season.year,
            if (season.type.isNotEmpty) season.type,
            if (season.episodes.isNotEmpty) season.episodes,
          ].join(' · '),
          posterUrl: season.posterUrl,
          isCurrent: season.isCurrent,
          onTap: season.isCurrent ? null : () => _openDetail(season.infoUrl),
        ),
    ];
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            RelationTimelineScreen(seriesTitle: title, nodes: nodes),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_native case final int id) {
      return BangumiDetailScreen(
        controller: widget.controller,
        id: id,
        initial: bangumiBookmark(id, widget.initialItem),
      );
    }
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final lang = widget.controller.titleLanguage;

        final detail = _detail;
        final pending = _loading && detail == null;
        final initial = widget.initialItem;
        final slug = _effectiveSlug;
        final isBookmarked = widget.controller.isBookmarked(slug);
        final progress = widget.controller.progressFor(slug);
        final bookmarkPayload = _bookmarkPayload();
        final initialFailure = _error != null && detail == null;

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

        return NouveauPage(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final viewportWidth = constraints.maxWidth;
              final hPad = viewportWidth > 1100
                  ? (viewportWidth - 1100) / 2 + 20.0
                  : viewportWidth < 520
                  ? 16.0
                  : 20.0;

              return NouveauRefreshIndicator(
                onRefresh: () => _loadDetail(refresh: true),
                child: CustomScrollView(
                  cacheExtent: 600,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  slivers: [
                    SliverToBoxAdapter(
                      child: RepaintBoundary(
                        child: NouveauDetailHeroHeader(
                          loading: pending,
                          title: title.isEmpty && initialFailure
                              ? context.tr('番剧详情', 'Anime')
                              : title,
                          backdropUrl: backdropUrl,
                          posterUrl: posterUrl,
                          horizontalPadding: hPad,
                          backdropHeight: viewportWidth < 620 ? 228 : 306,
                          infoTrailer: detail == null && initial == null
                              ? null
                              : () {
                                  final rawScore =
                                      double.tryParse(detail?.score ?? '') ?? 0;
                                  final alScore = _anilistMedia?.averageScore;
                                  final hasDub =
                                      (detail?.dubCount ??
                                          initial?.dubCount ??
                                          0) >
                                      0;
                                  final subCount =
                                      detail?.subCount ??
                                      initial?.subCount ??
                                      0;
                                  final dubCount =
                                      detail?.dubCount ??
                                      initial?.dubCount ??
                                      0;
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          if (detail?.year.trim().isNotEmpty ??
                                              false)
                                            NouveauFactPill(
                                              label: detail!.year.trim(),
                                            ),
                                          if (detail?.type.trim().isNotEmpty ??
                                              false)
                                            NouveauFactPill(
                                              label: detail!.typeLabel(
                                                context.appLanguage,
                                              ),
                                            ),
                                          if (hasDub)
                                            NouveauFactPill(
                                              label: context.tr(
                                                '含英配 $dubCount',
                                                'DUB $dubCount',
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (subCount > 0 || dubCount > 0) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          [
                                            if (subCount > 0)
                                              context.tr(
                                                '日配 $subCount 集',
                                                'SUB $subCount eps',
                                              ),
                                            if (dubCount > 0)
                                              context.tr(
                                                '英配 $dubCount 集',
                                                'DUB $dubCount eps',
                                              ),
                                            if (detail?.status
                                                    .trim()
                                                    .isNotEmpty ??
                                                false)
                                              detail!.statusLabel(
                                                context.appLanguage,
                                              ),
                                          ].join(' · '),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: context
                                                    .nouveau
                                                    .scheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                      if (rawScore > 0) ...[
                                        const SizedBox(height: 10),
                                        NouveauStarRating(
                                          score: rawScore,
                                          caption: alScore != null
                                              ? 'AniList $alScore%'
                                              : '',
                                        ),
                                      ] else if (alScore != null &&
                                          alScore > 0) ...[
                                        const SizedBox(height: 10),
                                        NouveauStarRating(
                                          score: alScore.toDouble(),
                                          maxScore: 100,
                                          caption: 'AniList',
                                        ),
                                      ],
                                    ],
                                  );
                                }(),
                          actionTrailing: initialFailure && initial != null
                              ? PrismSegmentedPill<TitleLanguage>(
                                  compact: true,
                                  selected: widget.controller.titleLanguage,
                                  onChanged: widget.controller.setTitleLanguage,
                                  options: [
                                    const PillOption(
                                      value: TitleLanguage.en,
                                      label: 'EN',
                                    ),
                                    PillOption(
                                      value: TitleLanguage.jp,
                                      label: context.tr('日本語', 'Romaji'),
                                    ),
                                  ],
                                )
                              : null,
                          onBack: () => Navigator.of(context).maybePop(),
                          isBookmarked: isBookmarked,
                          onToggleBookmark: bookmarkPayload == null
                              ? null
                              : () async {
                                  if (widget.controller.isBookmarked(
                                        bookmarkPayload.slug,
                                      ) !=
                                      isBookmarked) {
                                    return;
                                  }
                                  try {
                                    await widget.controller.toggleBookmark(
                                      bookmarkPayload,
                                    );
                                    if (!context.mounted ||
                                        widget.controller.isBookmarked(
                                              bookmarkPayload.slug,
                                            ) ==
                                            isBookmarked) {
                                      return;
                                    }
                                    showSuccessToast(
                                      context,
                                      isBookmarked
                                          ? context.tr(
                                              '已移除书签',
                                              'Bookmark removed',
                                            )
                                          : context.tr(
                                              '已加入书签匣',
                                              'Bookmark added',
                                            ),
                                      icon: isBookmarked
                                          ? Icons.bookmark_remove_rounded
                                          : Icons.bookmark_added_rounded,
                                    );
                                  } catch (_) {
                                    if (context.mounted) {
                                      showErrorToast(
                                        context,
                                        context.tr(
                                          '未能保存书签更改，请重试',
                                          'Could not update bookmarks. Try again.',
                                        ),
                                      );
                                    }
                                  }
                                },
                        ),
                      ),
                    ),
                    if (detail != null || initial != null) ...[
                      if (!initialFailure)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 0),
                            child: NouveauDetailMetricsBar(
                              summary: [
                                if (_anilistMedia?.popularity != null)
                                  context.tr(
                                    '${formatCompactStat(context, _anilistMedia!.popularity!)} 追番',
                                    '${formatCompactStat(context, _anilistMedia!.popularity!)} lists',
                                  ),
                                if (_anilistMedia?.favourites != null)
                                  context.tr(
                                    '${formatCompactStat(context, _anilistMedia!.favourites!)} 喜欢',
                                    '${formatCompactStat(context, _anilistMedia!.favourites!)} favs',
                                  ),
                              ].join(' / '),
                              trailing: PrismSegmentedPill<TitleLanguage>(
                                compact: true,
                                selected: widget.controller.titleLanguage,
                                onChanged: widget.controller.setTitleLanguage,
                                options: [
                                  const PillOption(
                                    value: TitleLanguage.en,
                                    label: 'EN',
                                  ),
                                  PillOption(
                                    value: TitleLanguage.jp,
                                    label: context.tr('日本語', 'Romaji'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (detail != null || primaryAction.watchUrl.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 0),
                            child: NouveauDetailActionBar(
                              primaryLabel: primaryAction.label,
                              onPrimaryPressed: primaryAction.watchUrl.isEmpty
                                  ? null
                                  : () => _openTheater(
                                      watchUrl: primaryAction.watchUrl,
                                      initialProgress: progress,
                                      initialAudio:
                                          _audioOverride ??
                                          progress?.audio ??
                                          widget.controller.preferredAudio,
                                    ),
                              leadingIcon: detail == null || episodes.isEmpty
                                  ? null
                                  : Icons.grid_view_rounded,
                              leadingTooltip: context.tr(
                                '选择剧集',
                                'Select episode',
                              ),
                              onLeadingPressed:
                                  detail == null || episodes.isEmpty
                                  ? null
                                  : () => _openEpisodeSheet(
                                      context,
                                      detail,
                                      progress,
                                      _audioOverride ??
                                          progress?.audio ??
                                          widget.controller.preferredAudio,
                                    ),
                            ),
                          ),
                        ),
                      if (detail != null && detail.dubCount > 0)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 0),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: PrismSegmentedPill<AudioTrack>(
                                compact: true,
                                selected:
                                    _audioOverride ??
                                    progress?.audio ??
                                    widget.controller.preferredAudio,
                                onChanged: (track) =>
                                    setState(() => _audioOverride = track),
                                options: [
                                  PillOption(
                                    value: AudioTrack.sub,
                                    label: context.tr(
                                      '日配 SUB ${detail.subCount}',
                                      'SUB ${detail.subCount}',
                                    ),
                                  ),
                                  PillOption(
                                    value: AudioTrack.dub,
                                    label: context.tr(
                                      '英配 DUB ${detail.dubCount}',
                                      'DUB ${detail.dubCount}',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (detail != null && episodes.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 18),
                            child: NouveauEpisodeStrip(
                              horizontalPadding: hPad,
                              sectionTitle: context.tr('选集', 'Episodes'),
                              watchedLabel: context.tr('已看完', 'Watched'),
                              dubLabel: context.tr('英配', 'DUB'),
                              summaryLabel: context.tr(
                                '已看 ${(progress?.watchedEpisodes ?? const <int>{}).length} · 全 ${episodes.length} 话',
                                '${(progress?.watchedEpisodes ?? const <int>{}).length} / ${episodes.length} eps',
                              ),
                              currentEpisodeNumber: progress?.episodeNumber,
                              watchedEpisodes:
                                  progress?.watchedEpisodes ?? const <int>{},
                              loadingThumbnails:
                                  widget
                                      .controller
                                      .episodeThumbnailSettings
                                      .enabled &&
                                  _loadingThumbnails,
                              onViewAll: () => _openEpisodeSheet(
                                context,
                                detail,
                                progress,
                                _audioOverride ??
                                    progress?.audio ??
                                    widget.controller.preferredAudio,
                              ),
                              episodes: [
                                for (final ep in episodes)
                                  NouveauEpisodeItem(
                                    number: ep.number,
                                    title: ep.title,
                                    thumbnailUrl:
                                        widget
                                            .controller
                                            .episodeThumbnailSettings
                                            .enabled
                                        ? (_aniZipThumbnails[ep.number] ??
                                              _anilistMedia
                                                  ?.episodeThumbnails[ep
                                                  .number] ??
                                              '')
                                        : '',
                                    hasDub: ep.hasDub,
                                    data: ep,
                                  ),
                              ],
                              onSelectEpisode: (item) {
                                final ep = item.data as EpisodeItem;
                                _openTheater(
                                  watchUrl: ep.watchUrl,
                                  initialProgress: progress,
                                  initialAudio:
                                      _audioOverride ??
                                      progress?.audio ??
                                      widget.controller.preferredAudio,
                                );
                              },
                            ),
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
                    ],
                    if (pending ||
                        (detail != null &&
                            detail.synopsis.trim().isNotEmpty)) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 10),
                          child: PrismSectionHeader(
                            title: context.tr('剧情简介', 'Synopsis'),
                            icon: Icons.auto_stories_rounded,
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 4),
                          child: detail == null
                              ? const NouveauParagraphSkeleton()
                              : NouveauExpandableText(
                                  text: detail.synopsis.trim(),
                                ),
                        ),
                      ),
                    ],
                    if (initialFailure)
                      NouveauCrestEmptyState.sliver(
                        title: context.tr('加载失败', 'Could not load'),
                        subtitle:
                            _error is LocalizedStateError ||
                                _error is LocalizedArgumentError
                            ? localizedErrorMessage(
                                _error!,
                                chinese: context.isChinese,
                              )!
                            : context.tr(
                                '暂时无法加载番剧详情，请检查网络后重试',
                                'Could not load anime details. Check your connection and try again.',
                              ),
                        mascotMood: NouveauMascotMood.oops,
                        actionLabel: context.tr('重试', 'Retry'),
                        actionIcon: Icons.refresh_rounded,
                        onAction: () => _loadDetail(refresh: true),
                        bottomPadding: NouveauAdaptiveShell.bottomInsetOf(
                          context,
                        ),
                        crestSize: 56,
                      ),
                    if (pending) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 14),
                          child: const NouveauWaveDivider(blossom: true),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: hPad),
                          child: const NouveauEpisodeGridSkeleton(),
                        ),
                      ),
                    ],
                    if (!_bangumi &&
                        _anilistMedia?.characters.isNotEmpty == true)
                      SliverToBoxAdapter(
                        child: AniListCastSection(
                          controller: widget.controller,
                          media: _anilistMedia!,
                          inset: hPad,
                        ),
                      )
                    else if (_matching && detail != null)
                      SliverToBoxAdapter(
                        child: AniListCastSkeleton(inset: hPad),
                      )
                    else if (!_bangumi &&
                        _aniListError != null &&
                        detail != null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 0),
                          child: PrismListRow(
                            title: context.tr(
                              '角色与声优暂未加载',
                              'Couldn’t load the cast',
                            ),
                            subtitle: aniListError(context, _aniListError!),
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
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              PrismSectionHeader(
                                title: context.tr('系列观看顺序', 'Watch order'),
                                icon: Icons.playlist_play_rounded,
                                badge: context.isChinese
                                    ? '共 ${detail.watchOrder.length} 部'
                                    : '${detail.watchOrder.length} titles',
                              ),
                              NouveauSectionLinkPill(
                                label: context.tr('系列关系图', 'Timeline'),
                                onTap: () => _openWatchOrderTimeline(
                                  context,
                                  detail,
                                  title,
                                ),
                              ),
                            ],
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
                    if (detail != null && _bangumi)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: hPad),
                          child: BangumiSourcePanel(
                            controller: widget.controller,
                            detail: detail,
                            slug: slug,
                          ),
                        ),
                      )
                    else if (detail != null)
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
                    if (!initialFailure)
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: MediaQuery.paddingOf(context).bottom + 36,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildEcosystemActionRow(
    BuildContext context, {
    required AnimeDetail? detail,
    required String title,
    required WatchProgress? progress,
  }) {
    final scheme = context.nouveau.scheme;

    final entry = _anilistMedia == null
        ? null
        : widget.controller.aniListSession.entry(_anilistMedia!);
    final alLabel = entry != null
        ? '${entry.status.labelFor(AniListKind.anime, chinese: context.isChinese)} ${entry.progress}'
        : widget.controller.isAniListAuthenticated
        ? context.tr('同步 AniList', 'Sync AniList')
        : 'AniList';

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (detail != null && detail.episodes.isNotEmpty)
          ListenableBuilder(
            listenable: widget.controller.downloads.libraryChanges,
            builder: (context, _) {
              final downloads = widget.controller.downloads;
              final activeCount = downloads.activeCountFor(detail.slug);
              final cachedCount = activeCount > 0
                  ? 0
                  : downloads
                        .cachedEpisodesFor(
                          detail.slug,
                          widget.controller.preferredAudio,
                        )
                        .length;
              final cacheLabel = activeCount > 0
                  ? (context.isChinese
                        ? '缓存中 ($activeCount)'
                        : 'Downloading ($activeCount)')
                  : cachedCount > 0
                  ? (context.isChinese
                        ? '离线缓存 ($cachedCount)'
                        : 'Downloads ($cachedCount)')
                  : context.tr('选集缓存', 'Download episodes');

              return NouveauTheaterRoutePill(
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
              );
            },
          ),
        if (_bangumi && detail != null)
          NouveauTheaterRoutePill(
            label: widget.controller.bangumiSubjectFor(detail.slug) == null
                ? context.tr('关联 Bangumi', 'Link Bangumi')
                : 'Bangumi',
            icon: Icons.live_tv_rounded,
            iconColor: scheme.primary,
            onTap: () => openBangumiMatch(context, widget.controller, detail),
          )
        else if (!_bangumi)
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
          label: context.tr('分享', 'Share'),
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
    final durationText = detail.durationLabel(anilist, context.appLanguage);
    final episodesText = detail.episodesLabel(anilist, context.appLanguage);
    final partial = episodesText.startsWith(context.tr('更新至 ', 'Through '));
    final airStatus = anilist != null && anilist.status.isNotEmpty
        ? [
            aniListLabel(anilist.status, chinese: context.isChinese),
            if (partial && anilist.episodes != null)
              (context.isChinese
                  ? '共 ${anilist.episodes} 集'
                  : '${anilist.episodes} episodes'),
          ].join(' · ')
        : detail.statusLabel(context.appLanguage);
    final seasonText = detail.season.isNotEmpty
        ? detail.seasonLabel(context.appLanguage)
        : (anilist != null && anilist.season.isNotEmpty
              ? '${anilist.seasonYear ?? ''} ${aniListLabel(anilist.season, chinese: context.isChinese)}'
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
        (label: context.tr('评分', 'Score'), value: '${detail.score} / 10')
      else if (anilist?.averageScore != null)
        (label: 'AniList', value: '${anilist!.averageScore}%'),
      if (seasonText.isNotEmpty)
        (label: context.tr('季度', 'Season'), value: seasonText)
      else if (detail.aired.isNotEmpty)
        (
          label: context.tr('首播', 'Premiere'),
          value: detail.airedLabel(context.appLanguage),
        ),
      if (episodesText.isNotEmpty)
        (
          label: partial
              ? context.tr('片源进度', 'Available')
              : context.tr('集数', 'Episodes'),
          value: episodesText,
        ),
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
        (
          label: context.tr('首播日期', 'Premiered'),
          value: detail.airedLabel(context.appLanguage),
        ),
      if (airStatus.isNotEmpty)
        (label: context.tr('放送状态', 'Status'), value: airStatus),
      if (studios.isNotEmpty)
        (label: context.tr('制作公司', 'Studio'), value: studios.join(' / ')),
      if (durationText.isNotEmpty)
        (label: context.tr('单集时长', 'Duration'), value: durationText),
      if (validRated)
        (label: context.tr('分级', 'Rating'), value: detail.rated.trim()),
      if (anilist?.averageScore != null && detail.score.isNotEmpty)
        (
          label: context.tr('AniList 均分', 'AniList score'),
          value: '${anilist!.averageScore}%',
        ),
      if (anilist?.popularity != null || favouriteCount != null)
        (
          label: context.tr('社区热度', 'Popularity'),
          value: [
            if (anilist?.popularity != null)
              (context.isChinese
                  ? '${aniListCount(context, anilist!.popularity!)} 追番'
                  : '${aniListCount(context, anilist!.popularity!)} on lists'),
            if (favouriteCount != null)
              (context.isChinese
                  ? '${aniListCount(context, favouriteCount)} 喜欢'
                  : '${aniListCount(context, favouriteCount)} favorites'),
          ].join(' · '),
        ),
      if (anilist?.source.isNotEmpty ?? false)
        (
          label: context.tr('原作来源', 'Adapted from'),
          value: aniListLabel(anilist!.source, chinese: context.isChinese),
        ),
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
        title: context.tr('番剧档案', 'Details'),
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
                NouveauFactHighlights(facts: highlights),
                const SizedBox(height: 16),
              ],
              if (detailRows.isNotEmpty) ...[
                for (var i = 0; i < detailRows.length; i++) ...[
                  if (i > 0) NouveauDivider(subtle: true, height: 18),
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
                            detailRows[i].label ==
                                    context.tr('制作公司', 'Studio') &&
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
                                style: textTheme.metadataValue,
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
                          label: aniListLabel(g, chinese: context.isChinese),
                          onTap: () => pushAniListPage(
                            context,
                            AniListPageScaffold(
                              title: aniListLabel(
                                g,
                                chinese: context.isChinese,
                              ),
                              child: AniListDiscover(
                                controller: widget.controller,
                                initialQuery: {'genre': g},
                              ),
                            ),
                          ),
                        )
                      else
                        NouveauFactPill(
                          label: aniListLabel(g, chinese: context.isChinese),
                        ),
                  ],
                ),
              ],
              if (jpName.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  context.tr('原名', 'Native'),
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                NouveauSelectableText(jpName, role: NouveauTextRole.detail),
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
                        label: context.tr('PV 预告', 'Trailer'),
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
        label: (context.isChinese
            ? '继续观看 · EP ${progress.episodeNumber}'
            : 'Resume · EP ${progress.episodeNumber}'),
        watchUrl: targetUrl,
      );
    }
    if (episodes.isNotEmpty) {
      return (
        label: (context.isChinese
            ? '立即播放 · EP ${episodes.first.number}'
            : 'Play · EP ${episodes.first.number}'),
        watchUrl: episodes.first.watchUrl,
      );
    }
    if (initial != null && initial.directWatchUrl.isNotEmpty) {
      return (
        label: context.tr('立即播放 · EP 1', 'Play · EP 1'),
        watchUrl: initial.directWatchUrl,
      );
    }
    return (label: context.tr('立即播放 · EP 1', 'Play · EP 1'), watchUrl: '');
  }
}
