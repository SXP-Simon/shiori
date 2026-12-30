import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';

import 'catalog.dart';
import 'common.dart';
import 'discover.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/ui/widgets/relation_timeline_screen.dart';
import 'navigation.dart';

/// Shared by the original detail page and both layouts of the player. Never
/// use the results of a similarity search for a tracking or voting target.
class AniListSourceRecommendations extends StatefulWidget {
  const AniListSourceRecommendations({
    super.key,
    required this.controller,
    required this.media,
    required this.fallback,
    required this.onOpenSource,
    this.beforeOpen,
    this.onRetry,
    this.sourceTitle = '',
    this.resolving = false,
    this.inset = 0,
    this.compact = false,
  });

  final AppController controller;
  final AniListMediaInfo? media;
  final List<AnimeCardItem> fallback;
  final ValueChanged<AnimeCardItem> onOpenSource;
  final VoidCallback? beforeOpen;
  final VoidCallback? onRetry;
  final String sourceTitle;
  final bool resolving;
  final double inset;
  final bool compact;

  @override
  State<AniListSourceRecommendations> createState() =>
      _AniListSourceRecommendationsState();
}

class _AniListSourceRecommendationsState
    extends State<AniListSourceRecommendations> {
  Future<List<AniListRelatedItem>>? _similar;
  AniListMediaInfo? _preview;
  AniListMediaInfo? get _media => widget.media ?? _preview;
  int _generation = 0;
  bool _choosing = false;

  // Local to this shelf. A manual preview is never sent to playback,
  // account tracking, the source archive or a subsequent release.
  Future<void> _choose() async {
    if (_choosing || widget.media != null || widget.resolving) return;
    final generation = ++_generation;
    bool current() => mounted && generation == _generation;
    widget.beforeOpen?.call();
    final controller = widget.controller;
    final title = widget.sourceTitle;
    final choice = await Navigator.of(context).push<AniListRef>(
      MaterialPageRoute(
        builder: (picker) => AniListPageScaffold(
          title: context.tr('选择动画查看推荐', 'Choose an anime for recommendations'),
          child: AniListDiscover(
            controller: controller,
            initialQuery: {'search': title},
            previewAnimeOnly: true,
            onSelectMedia: (work) => Navigator.pop(picker, work.ref),
          ),
        ),
      ),
    );
    if (!current() || choice == null || choice.kind != AniListKind.anime) {
      return;
    }
    setState(() => _choosing = true);
    try {
      final match = await widget.controller.anilist.fetchMedia(
        id: choice.id,
        includeRecommendations: true,
      );
      if (!current()) return;
      if (match == null ||
          match.id != choice.id ||
          match.isManga ||
          match.isAdult) {
        throw LocalizedStateError('未找到对应的动画作品', 'Anime not found');
      }
      setState(() {
        _preview = match;
        _load();
      });
    } catch (e) {
      if (mounted && generation == _generation) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (current()) setState(() => _choosing = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AniListSourceRecommendations oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sourceTitle != oldWidget.sourceTitle ||
        widget.resolving != oldWidget.resolving ||
        widget.media?.id != oldWidget.media?.id ||
        widget.media?.recommendations.isEmpty !=
            oldWidget.media?.recommendations.isEmpty ||
        widget.controller != oldWidget.controller) {
      _generation++;
      _preview = null;
      _choosing = false;
      _load();
    }
  }

  void _load() {
    final media = _media;
    _similar =
        media != null &&
            media.recommendations.isEmpty &&
            (media.tags.isNotEmpty || media.genres.isNotEmpty)
        ? widget.controller.anilist.fetchSimilarAnime(media)
        : null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller.aniListSession,
    builder: (context, _) => _buildShelf(),
  );

  Widget _buildShelf() {
    final media = _media;
    final votes = media == null
        ? const <AniListRelatedItem>[]
        : widget.controller.aniListSession.recommended(media);
    if (_similar == null) {
      return _shelf(
        votes,
        community: votes.isNotEmpty,
        loading: _choosing || widget.resolving,
        retry: widget.onRetry,
      );
    }
    return FutureBuilder<List<AniListRelatedItem>>(
      key: ObjectKey(_similar),
      future: _similar,
      builder: (context, snapshot) => votes.isNotEmpty
          ? _shelf(votes, community: true)
          : _shelf(
              snapshot.data ?? const [],
              loading: snapshot.connectionState == ConnectionState.waiting,
              retry: snapshot.hasError ? () => setState(_load) : null,
            ),
    );
  }

  Widget _shelf(
    List<AniListRelatedItem> items, {
    bool community = false,
    bool loading = false,
    VoidCallback? retry,
  }) {
    final media = _media;
    final source = items.isEmpty && widget.fallback.isNotEmpty;
    final canChoose =
        media == null && !loading && widget.sourceTitle.trim().isNotEmpty;
    final count = source ? widget.fallback.length : items.length;
    if (count == 0 &&
        media == null &&
        retry == null &&
        !canChoose &&
        !loading) {
      return const SizedBox.shrink();
    }
    final inset = widget.inset;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 22, inset, 14),
          child: const NouveauWaveDivider(),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 0, inset, 12),
          child: PrismSectionHeader(
            title: context.tr('相似推荐', 'You might also like'),
            icon: source ? Icons.auto_awesome_rounded : ShioriIcons.anilist,
            badge: source
                ? context.tr('片源推荐', 'From the source')
                : !community && items.isNotEmpty
                ? context.tr('AniList · 同题材', 'AniList · Similar themes')
                : 'AniList',
            trailing: retry != null
                ? NouveauSectionLinkPill(
                    label: context.tr('重试 AniList', 'Retry AniList'),
                    onTap: retry,
                  )
                : canChoose
                ? NouveauSectionLinkPill(
                    label: context.tr('查找作品', 'Find a title'),
                    onTap: _choose,
                  )
                : media == null ||
                      (media.details.recommendationBlocked && !community)
                ? null
                : NouveauSectionLinkPill(
                    label: community
                        ? context.tr('全部', 'All')
                        : context.tr('社区推荐', 'Community picks'),
                    onTap: () {
                      widget.beforeOpen?.call();
                      pushAniListPage(
                        context,
                        AniListMediaSectionScreen(
                          controller: widget.controller,
                          media: media.ref,
                          tab: AniListMediaTab.recommendations,
                          recommendationBlocked:
                              media.details.recommendationBlocked,
                        ),
                      );
                    },
                  ),
          ),
        ),
        if (_preview != null)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    (context.isChinese
                        ? '仅查看《${_preview!.bestTitle}》的推荐，不同步进度'
                        : 'Previewing recommendations for ${_preview!.bestTitle}. Progress sync is off.'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 6),
                NouveauSectionLinkPill(
                  label: context.tr('换一部', 'Change title'),
                  onTap: _choose,
                ),
              ],
            ),
          ),
        if (loading && count > 0)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 6),
            child: const NouveauStreamingShimmer(height: 3, radius: 2),
          ),
        if (count == 0 && !loading)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: Text(
              retry != null
                  ? context.tr(
                      'AniList 推荐加载失败，请稍后重试',
                      'Couldn’t load AniList recommendations. Try again later.',
                    )
                  : canChoose
                  ? context.tr(
                      '暂未匹配到唯一作品，可手动选择动画查看推荐。',
                      'No unique match. Choose an anime to preview recommendations.',
                    )
                  : context.tr('这部作品暂时没有相关推荐', 'No recommendations yet'),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: context.nouveau.scheme.onSurfaceVariant,
              ),
            ),
          )
        else if (count == 0)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: Column(
              children: [
                for (var i = 0; i < 4; i++)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        NouveauStreamingShimmer(
                          width: 124,
                          height: 70,
                          radius: 12,
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              NouveauSkeletonLine(fraction: 0.85, height: 14),
                              SizedBox(height: 8),
                              NouveauSkeletonLine(fraction: 0.45, height: 11),
                              SizedBox(height: 6),
                              NouveauSkeletonLine(fraction: 0.55, height: 11),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final index in List.generate(
                  count > (widget.compact ? 6 : 12)
                      ? (widget.compact ? 6 : 12)
                      : count,
                  (i) => i,
                ))
                  source
                      ? _sourceRow(widget.fallback[index])
                      : _row(items[index]),
              ],
            ),
          ),
      ],
    );
  }

  Widget _row(AniListRelatedItem item) => NouveauRecommendationRow(
    title: item.title,
    imageUrl: item.coverUrl,
    dateLabel: [
      if (item.year != null && item.year! > 0) '${item.year}',
      if (item.format.isNotEmpty)
        aniListLabel(item.format, chinese: context.isChinese),
    ].join(' · '),
    statsLabel: [
      if (item.averageScore != null && item.averageScore! > 0)
        context.tr('${item.averageScore}% 好评', '${item.averageScore}% score'),
      if (item.rating != null && item.rating! > 0)
        context.tr(
          '${formatCompactStat(context, item.rating!)} 人推荐',
          '${formatCompactStat(context, item.rating!)} recs',
        ),
    ].join(' · '),
    onTap: () {
      widget.beforeOpen?.call();
      openAniListRef(context, widget.controller, item.ref);
    },
  );

  Widget _sourceRow(AnimeCardItem item) => NouveauRecommendationRow(
    title: item.titleFor(widget.controller.titleLanguage),
    imageUrl: item.backdropUrl.isNotEmpty ? item.backdropUrl : item.posterUrl,
    dateLabel: item.meta,
    statsLabel: [
      if (item.subCount > 0) 'SUB ${item.subCount}',
      if (item.dubCount > 0)
        context.tr('英配 ${item.dubCount}', 'DUB ${item.dubCount}'),
    ].join(' · '),
    badge: item.dubCount > 0 ? context.tr('英配', 'DUB') : null,
    onTap: () {
      widget.beforeOpen?.call();
      widget.onOpenSource(item);
    },
  );
}
