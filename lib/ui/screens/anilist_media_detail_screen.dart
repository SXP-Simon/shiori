import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

/// 100% native Shiori detail screen for an AniList anime entry — displays
/// artwork, synopsis, characters & Japanese VAs, relations, recommendations,
/// AniList tracking sync, and a direct "在 Shiori 搜源观看" bridge.
class AniListMediaDetailScreen extends StatefulWidget {
  const AniListMediaDetailScreen({
    super.key,
    required this.controller,
    required this.mediaId,
    this.initialTitle = '',
    this.initialCoverUrl = '',
  });

  final AppController controller;
  final int mediaId;
  final String initialTitle;
  final String initialCoverUrl;

  @override
  State<AniListMediaDetailScreen> createState() =>
      _AniListMediaDetailScreenState();
}

class _AniListMediaDetailScreenState extends State<AniListMediaDetailScreen> {
  AniListMediaInfo? _media;
  bool _loading = true;
  bool _findingSource = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final token = widget.controller.anilistToken;
      final fetched = await widget.controller.anilist.fetchMedia(
        id: widget.mediaId,
        token: token.isNotEmpty ? token : null,
        includeRichDetails: true,
      );
      if (!mounted) return;
      setState(() {
        _media = fetched;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Bad state: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _watchInShiori() async {
    final media = _media;
    final query = media?.englishTitle.isNotEmpty == true
        ? media!.englishTitle
        : (media?.romajiTitle.isNotEmpty == true
            ? media!.romajiTitle
            : widget.initialTitle);
    if (query.trim().isEmpty || _findingSource) return;

    setState(() => _findingSource = true);
    try {
      var results = await widget.controller.client.search(query.trim());
      if (results.isEmpty &&
          media != null &&
          media.romajiTitle.isNotEmpty &&
          media.romajiTitle != query) {
        results = await widget.controller.client.search(media.romajiTitle);
      }
      if (!mounted) return;
      setState(() => _findingSource = false);

      if (results.isEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('暂未在当前播放源搜到该作品'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      final best = results.first;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailScreen(
            controller: widget.controller,
            infoUrl: best.infoUrl,
            initialItem: best,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _findingSource = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('搜索播放源失败，请稍后重试'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openTracking() async {
    if (!widget.controller.isAniListAuthenticated) {
      await showAniListConnectSheet(context, widget.controller);
      if (mounted && widget.controller.isAniListAuthenticated) {
        await _load();
      }
      return;
    }
    final media = _media;
    if (media == null) return;
    final updated = await showAniListEntrySheet(
      context,
      widget.controller,
      media,
    );
    if (mounted && updated != null) {
      setState(() => _media = updated);
    }
  }

  void _openRelated(int id, String title, String cover) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AniListMediaDetailScreen(
          controller: widget.controller,
          mediaId: id,
          initialTitle: title,
          initialCoverUrl: cover,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;
    final media = _media;
    final title = media?.bestTitle ?? widget.initialTitle;
    final cover = (media?.coverUrl.isNotEmpty ?? false)
        ? media!.coverUrl
        : widget.initialCoverUrl;
    final banner = (media?.bannerUrl.isNotEmpty ?? false)
        ? media!.bannerUrl
        : cover;

    final chips = <String>[
      if (media?.format.isNotEmpty ?? false) media!.format,
      if (media?.seasonYear != null) '${media!.seasonYear}',
      if (media?.averageScore != null) '★ ${media!.averageScore}%',
      if (media?.episodes != null) '${media!.episodes} 集',
      if (media?.status.isNotEmpty ?? false) media!.status,
    ];

    final entry = media?.mediaListEntry;
    final trackLabel = entry != null
        ? '${entry.status.labelZh} · EP ${entry.progress}'
        : widget.controller.isAniListAuthenticated
            ? '记录到 AniList'
            : '连接 AniList';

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
                  backdropUrl: banner,
                  posterUrl: cover,
                  horizontalPadding: hPad,
                  backdropHeight: viewportWidth < 620 ? 220 : 290,
                  factChips: chips,
                  primaryActionLabel:
                      _findingSource ? '正在匹配片源…' : '在 Shiori 搜源观看',
                  onPrimaryAction: _findingSource ? null : _watchInShiori,
                  onBack: () => Navigator.of(context).maybePop(),
                  isBookmarked: media?.isFavourite ?? false,
                  onToggleBookmark: () async {
                    if (!widget.controller.isAniListAuthenticated) {
                      await _openTracking();
                      return;
                    }
                    final nextFav = await widget.controller
                        .toggleAniListFavourite(widget.mediaId);
                    if (mounted && nextFav != null && _media != null) {
                      setState(
                        () => _media = _media!.copyWith(isFavourite: nextFav),
                      );
                    }
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 4),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      PrismPress(
                        onTap: _openTracking,
                        scaleDown: 0.95,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: entry != null
                                ? scheme.primaryContainer
                                    .withValues(alpha: 0.72)
                                : scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: entry != null
                                  ? scheme.primary.withValues(alpha: 0.45)
                                  : palette.goldStroke,
                              width: 0.9,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AniListIcon(
                                size: 15,
                                color: entry != null
                                    ? scheme.onPrimaryContainer
                                    : scheme.primary,
                                accentColor: scheme.secondary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                trackLabel,
                                style: textTheme.labelMedium?.copyWith(
                                  color: entry != null
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (media != null && media.trailerUrl.isNotEmpty)
                        NouveauTheaterRoutePill(
                          icon: Icons.play_circle_outline_rounded,
                          iconColor: scheme.primary,
                          label: 'PV 预告',
                          onTap: () =>
                              ShioriShare.openExternalUrl(media.trailerUrl),
                        ),
                      NouveauTheaterRoutePill(
                        icon: Icons.share_rounded,
                        iconColor: scheme.primary,
                        label: '分享',
                        onTap: () => ShioriShare.showShareSheet(
                          context,
                          title: title,
                          primaryUrl: media?.siteUrl ??
                              'https://anilist.co/anime/${widget.mediaId}',
                          score: media?.averageScore != null
                              ? '${media!.averageScore}%'
                              : null,
                          anilistUrl: media?.siteUrl ??
                              'https://anilist.co/anime/${widget.mediaId}',
                          malUrl: media?.idMal != null
                              ? 'https://myanimelist.net/anime/${media!.idMal}'
                              : null,
                          onPostToAniList:
                              widget.controller.isAniListAuthenticated
                                  ? () => showAniListPostActivitySheet(
                                        context,
                                        widget.controller,
                                        defaultText:
                                            '[$title](${media?.siteUrl ?? 'https://anilist.co/anime/${widget.mediaId}'})',
                                      )
                                  : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_loading && media == null)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                  ),
                ),
              if (_error != null && media == null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        _error!,
                        style: textTheme.bodySmall?.copyWith(color: scheme.error),
                      ),
                    ),
                  ),
                ),
              if (media != null && media.description.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 10),
                    child: const PrismSectionHeader(
                      title: '作品简介',
                      icon: Icons.auto_stories_rounded,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 4),
                    child: NouveauExpandableText(text: media.description),
                  ),
                ),
              ],
              if (media != null && media.characters.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 10),
                    child: const PrismSectionHeader(
                      title: '角色与声优',
                      icon: Icons.people_outline_rounded,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 152,
                    child: ListView.separated(
                      padding: EdgeInsets.symmetric(horizontal: hPad),
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      itemCount: media.characters.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, idx) {
                        final ch = media.characters[idx];
                        return SizedBox(
                          width: 92,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 92,
                                height: 102,
                                child: NouveauNetworkImage(
                                  url: ch.imageUrl,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                ch.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (ch.vaName.isNotEmpty)
                                Text(
                                  ch.vaName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 10.5,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
              if (media != null && media.relations.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 10),
                    child: const PrismSectionHeader(
                      title: '关联系列',
                      icon: Icons.timeline_rounded,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildRelatedStrip(context, hPad, media.relations),
                ),
              ],
              if (media != null && media.recommendations.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 10),
                    child: const PrismSectionHeader(
                      title: '社区推荐',
                      icon: Icons.auto_awesome_rounded,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildRelatedStrip(
                    context,
                    hPad,
                    media.recommendations,
                  ),
                ),
              ],
              if (media != null &&
                  (media.genres.isNotEmpty || media.tags.isNotEmpty)) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 10),
                    child: const PrismSectionHeader(
                      title: '题材与标签',
                      icon: Icons.tag_rounded,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: hPad),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final g in media.genres) NouveauFactPill(label: g),
                        for (final t in media.tags) NouveauFactPill(label: t),
                      ],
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
  }

  Widget _buildRelatedStrip(
    BuildContext context,
    double hPad,
    List<AniListRelatedItem> items,
  ) {
    return SizedBox(
      height: 124 / .67 + NouveauPosterLayout.captionHeight(context),
      child: NouveauDragScroll(
        child: ListView.separated(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (context, index) {
            final item = items[index];
            final badge = item.relationType.isNotEmpty
                ? item.relationType.replaceAll('_', ' ')
                : (item.averageScore != null ? '★ ${item.averageScore}%' : '');
            return SizedBox(
              width: 124,
              child: NouveauPosterCard(
                title: item.title,
                posterUrl: item.coverUrl,
                badgeFallback: badge,
                onTap: () => _openRelated(item.id, item.title, item.coverUrl),
              ),
            );
          },
        ),
      ),
    );
  }
}
