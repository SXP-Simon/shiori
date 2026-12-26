import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/theater_screen.dart';

class AnimeDetailScreen extends StatefulWidget {
  const AnimeDetailScreen({
    super.key,
    required this.controller,
    required this.infoUrl,
    this.initialItem,
  });

  final AppController controller;
  final String infoUrl;
  final AnimeCardItem? initialItem;

  @override
  State<AnimeDetailScreen> createState() => _AnimeDetailScreenState();
}

class _AnimeDetailScreenState extends State<AnimeDetailScreen> {
  AnimeDetail? _detail;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched = await widget.controller.client.fetchDetail(
        widget.infoUrl,
      );
      if (!mounted) return;
      setState(() {
        _detail = fetched;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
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
                  if (detail != null && detail.watchOrder.length > 1) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 10),
                        child: PrismSectionHeader(
                          title: '系列观看顺序',
                          icon: Icons.timeline_rounded,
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
                  if (detail != null && detail.similar.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 14),
                        child: const NouveauWaveDivider(),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 12),
                        child: const PrismSectionHeader(
                          title: '相似推荐',
                          icon: Icons.auto_awesome_rounded,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height:
                            124 / .67 +
                            NouveauPosterLayout.captionHeight(context),
                        child: NouveauDragScroll(
                          child: ListView.separated(
                            padding: EdgeInsets.symmetric(horizontal: hPad),
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            itemCount: detail.similar.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 14),
                            itemBuilder: (context, index) {
                              final item = detail.similar[index];
                              return SizedBox(
                                width: 124,
                                child: NouveauPosterCard(
                                  title: item.titleFor(lang),
                                  posterUrl: item.posterUrl,
                                  fallbackUrl: item.backdropUrl,
                                  subCount: item.subCount,
                                  dubCount: item.dubCount,
                                  badgeFallback: item.latestEp,
                                  onTap: () => _openDetail(
                                    item.infoUrl,
                                    initialItem: item,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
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
      if (detail.year.trim().isNotEmpty) chips.add(detail.year.trim());
      if (detail.score.trim().isNotEmpty) {
        chips.add('★ ${detail.score.trim()}');
      }
      if (detail.subCount > 0) chips.add('SUB ${detail.subCount}');
      if (detail.dubCount > 0) chips.add('DUB ${detail.dubCount}');
      if (detail.status.trim().isNotEmpty) chips.add(detail.status.trim());
    } else if (initial != null) {
      if (initial.subCount > 0) chips.add('SUB ${initial.subCount}');
      if (initial.dubCount > 0) chips.add('DUB ${initial.dubCount}');
      if (initial.meta.trim().isNotEmpty) chips.add(initial.meta.trim());
    }
    return chips;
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
