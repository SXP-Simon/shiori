import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/theater_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.onNavigateTab,
    this.onSearch,
  });

  final AppController controller;
  final VoidCallback? onNavigateTab;
  final VoidCallback? onSearch;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _freshFilter = 'ALL';
  bool _topWeek = true;

  void _openDetail(AnimeCardItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailScreen(
          controller: widget.controller,
          infoUrl: item.infoUrl,
          initialItem: item,
        ),
      ),
    );
  }

  void _watchHero(AnimeCardItem item) {
    if (item.directWatchUrl.trim().isNotEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TheaterScreen(
            controller: widget.controller,
            watchUrl: item.directWatchUrl,
            infoUrl: item.infoUrl,
            initialAudio: widget.controller.preferredAudio,
          ),
        ),
      );
      return;
    }
    _openDetail(item);
  }

  void _openResume(WatchProgress progress) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TheaterScreen(
          controller: widget.controller,
          watchUrl: progress.episodeWatchUrl,
          infoUrl: progress.infoUrl,
          initialProgress: progress,
          initialAudio: progress.audio,
        ),
      ),
    );
  }

  List<AnimeCardItem> _filteredFresh(List<AnimeCardItem> items) {
    switch (_freshFilter) {
      case 'SUB':
        return items.where((e) => e.subCount > 0).toList();
      case 'DUB':
        return items.where((e) => e.dubCount > 0).toList();
      default:
        return items;
    }
  }

  Widget _header(BuildContext context, double hPad) {
    final showBrand =
        MediaQuery.sizeOf(context).width < NouveauAdaptiveShell.railBreakpoint;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        hPad,
        MediaQuery.paddingOf(context).top + (showBrand ? 12 : 16),
        hPad,
        14,
      ),
      child: Row(
        children: [
          if (showBrand)
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: ViewingBrand(controller: widget.controller),
              ),
            )
          else
            const Spacer(),
          if (showBrand && widget.onNavigateTab != null)
            IconButton(
              tooltip: context.tr('观看历史', 'Watch history'),
              onPressed: widget.onNavigateTab,
              icon: const Icon(Icons.history_rounded),
            ),
          if (widget.onSearch != null)
            IconButton.filledTonal(
              tooltip: context.tr('搜索番剧', 'Search anime'),
              onPressed: widget.onSearch,
              icon: const Icon(Icons.search_rounded),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final loading = controller.homeFeed == null && controller.homeLoading;
        final feed =
            controller.homeFeed ??
            const HomeFeed(featured: [], fresh: [], topWeek: [], topAll: []);
        final resumeList = controller.resumeListFor(mode: ViewingMode.english);
        final lang = controller.titleLanguage;

        if (!loading && feed.isEmpty && resumeList.isEmpty) {
          return ListView(
            padding: const EdgeInsets.only(bottom: 112),
            children: [
              _header(context, 16),
              const SizedBox(height: 32),
              NouveauCrestEmptyState(
                title: context.tr('暂时无法加载首页内容', 'Could not load the home feed'),
                actionIcon: Icons.refresh_rounded,
                actionLabel: context.tr('重新加载', 'Retry'),
                onAction: controller.refreshHome,
                bottomPadding: 12,
              ),
              Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: () =>
                          showViewingPreferences(context, controller),
                      icon: const Icon(Icons.swap_horiz_rounded),
                      label: Text(context.tr('切换追番模式', 'Switch viewing mode')),
                    ),
                    TextButton.icon(
                      onPressed: () => openConnections(context, controller),
                      icon: const Icon(Icons.network_check_rounded),
                      label: Text(context.tr('连接与诊断', 'Connections')),
                    ),
                  ],
                ),
              ),
            ],
          );
        }

        final featured = context.tr('精选推荐', 'Featured');
        final freshItems = _filteredFresh(feed.fresh);
        final topItems = (_topWeek ? feed.topWeek : feed.topAll)
            .take(10)
            .toList();

        return RefreshIndicator(
          color: palette.scheme.primary,
          backgroundColor: palette.scheme.surfaceContainerLow,
          onRefresh: controller.refreshHome,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final viewportWidth = constraints.maxWidth;
              final layout = NouveauPosterLayout.of(context, viewportWidth);
              final hPad = layout.padding;
              final gridWidth = viewportWidth - hPad * 2;
              final resumeCols = (gridWidth / 236).floor().clamp(2, 5);
              final resumeWidth = gridWidth < 470
                  ? math.min(228.0, gridWidth * .74)
                  : (gridWidth - (resumeCols - 1) * 16) / resumeCols;
              final resumeHeight =
                  resumeWidth * 9 / 16 +
                  MediaQuery.textScalerOf(context).scale(15) * 1.28 +
                  12;

              return CustomScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverToBoxAdapter(child: _header(context, hPad)),
                  if (!feed.isEmpty && controller.homeError != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 8),
                        child: PrismListRow(
                          title: context.tr(
                            '无法刷新首页，正在显示上次内容',
                            'Could not refresh Home. Showing previous content.',
                          ),
                          trailing: const Icon(Icons.refresh_rounded),
                          onTap: controller.refreshHome,
                        ),
                      ),
                    ),
                  if (loading || feed.featured.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPad),
                        child: loading
                            ? const NouveauHomeSkeleton.spotlight()
                            : NouveauHeroSpotlightCarousel(
                                key: const PageStorageKey('home-spotlight'),
                                slides: feed.featured.map((item) {
                                  final countParts = <String>[
                                    if (item.subCount > 0)
                                      'SUB ${item.subCount}',
                                    if (item.dubCount > 0)
                                      'DUB ${item.dubCount}',
                                  ];
                                  final counts = countParts.join(' / ');
                                  final badgeText = counts.isNotEmpty
                                      ? '$featured · $counts'
                                      : item.latestEp.trim().isNotEmpty
                                      ? '$featured · ${item.latestEp.trim()}'
                                      : featured;
                                  return NouveauHeroSlide(
                                    subtitle:
                                        item.jpTitle.isEmpty ||
                                            item.jpTitle == item.enTitle
                                        ? null
                                        : lang == TitleLanguage.jp
                                        ? item.enTitle
                                        : item.jpTitle,
                                    title: item.titleFor(lang),
                                    backdropUrl: item.backdropUrl,
                                    posterUrl: item.posterUrl,
                                    badgeText: badgeText,
                                    compactBadgeText: counts,
                                  );
                                }).toList(),
                                height: NouveauPosterLayout.spotlightHeight(
                                  gridWidth,
                                  textScaler: MediaQuery.textScalerOf(context),
                                ),
                                onWatch: (index) =>
                                    _watchHero(feed.featured[index]),
                                onDetail: (index) =>
                                    _openDetail(feed.featured[index]),
                              ),
                      ),
                    ),
                  if (resumeList.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 24, hPad, 12),
                        child: PrismSectionHeader(
                          title: context.tr('继续观看', 'Continue watching'),
                          icon: Icons.play_circle_outline_rounded,
                          badge: '${resumeList.length}',
                          trailing: widget.onNavigateTab != null
                              ? NouveauSectionLinkPill(
                                  label: context.tr('全部记录', 'View history'),
                                  onTap: widget.onNavigateTab!,
                                )
                              : null,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: resumeHeight,
                        child: NouveauDragScroll(
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding: EdgeInsets.symmetric(horizontal: hPad),
                            itemCount: resumeList.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 16),
                            itemBuilder: (context, index) {
                              final progress = resumeList[index];
                              final watchedAt = progress.formatWatchedAt(
                                chinese: context.isChinese,
                              );
                              final status = [
                                'EP ${progress.episodeNumber} · ${progress.formattedProgress}',
                                if (watchedAt.isNotEmpty) watchedAt,
                              ].join(' · ');
                              return ResumeBackdropCard(
                                width: resumeWidth,
                                title: progress.titleFor(lang),
                                backdropUrl: progress.backdropUrl,
                                posterUrl: progress.posterUrl,
                                statusLabel: status,
                                progressRatio: progress.progressRatio,
                                onTap: () => _openResume(progress),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(hPad, 24, hPad, 14),
                      child: PrismSectionHeader(
                        title: context.tr('最新更新', 'Latest updates'),
                        icon: Icons.bolt_rounded,
                        trailing: !loading && feed.isEmpty
                            ? TextButton.icon(
                                onPressed: controller.refreshHome,
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 18,
                                ),
                                label: Text(context.tr('重新加载', 'Retry')),
                              )
                            : PrismSegmentedPill<String>(
                                compact: true,
                                selected: _freshFilter,
                                onChanged: (value) {
                                  setState(() => _freshFilter = value);
                                },
                                options: [
                                  PillOption(
                                    value: 'ALL',
                                    label: context.tr('全部', 'All'),
                                  ),
                                  PillOption(
                                    value: 'SUB',
                                    label: context.tr('字幕', 'Sub'),
                                  ),
                                  PillOption(
                                    value: 'DUB',
                                    label: context.tr('配音', 'Dub'),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                  if (loading || freshItems.isNotEmpty)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: hPad),
                      sliver: SliverGrid(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            if (loading) {
                              return NouveauPosterSkeleton(index: index);
                            }
                            final item = freshItems[index];
                            return NouveauPosterCard(
                              title: item.titleFor(lang),
                              posterUrl: item.posterUrl,
                              fallbackUrl: item.backdropUrl,
                              subCount: item.subCount,
                              dubCount: item.dubCount,
                              badgeFallback: item.latestEp,
                              onTap: () => _openDetail(item),
                            );
                          },
                          childCount: loading
                              ? layout.grid.crossAxisCount * 2
                              : freshItems.length,
                        ),
                        gridDelegate: layout.grid,
                      ),
                    )
                  else if (feed.isEmpty)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: hPad),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          context.tr(
                            '暂时无法加载首页内容',
                            'Could not load the home feed',
                          ),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: palette.scheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    )
                  else
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 36),
                        child: NouveauCrestEmptyState(
                          title: context.tr(
                            '当前筛选暂无更新',
                            'No updates for this filter',
                          ),
                          crestSize: 64,
                          bottomPadding: 0,
                        ),
                      ),
                    ),
                  if (feed.topWeek.isNotEmpty || feed.topAll.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: hPad,
                          vertical: 20,
                        ),
                        child: const NouveauWaveDivider(blossom: false),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 14),
                        child: PrismSectionHeader(
                          title: context.tr('热度榜单', 'Trending'),
                          icon: Icons.local_fire_department_rounded,
                          iconColor: NouveauColors.gold,
                          trailing: PrismSegmentedPill<bool>(
                            compact: true,
                            selected: _topWeek,
                            onChanged: (value) {
                              setState(() => _topWeek = value);
                            },
                            options: [
                              PillOption(
                                value: true,
                                label: context.tr('本周', 'This week'),
                              ),
                              PillOption(
                                value: false,
                                label: context.tr('总榜', 'All time'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: hPad),
                      sliver: SliverList.separated(
                        itemCount: topItems.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final item = topItems[index];
                          return NouveauRankingRowCard(
                            rank: item.rank ?? (index + 1),
                            title: item.titleFor(lang),
                            posterUrl: item.posterUrl,
                            fallbackUrl: item.backdropUrl,
                            tokens: [
                              if (item.subCount > 0) 'SUB ${item.subCount}',
                              if (item.dubCount > 0) 'DUB ${item.dubCount}',
                              if (item.subCount == 0 &&
                                  item.dubCount == 0 &&
                                  item.latestEp.isNotEmpty)
                                item.latestEp,
                            ],
                            onTap: () => _openDetail(item),
                          );
                        },
                      ),
                    ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 112)),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
