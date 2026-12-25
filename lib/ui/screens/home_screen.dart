import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/theater_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.onNavigateTab,
  });

  final AppController controller;
  final VoidCallback? onNavigateTab;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PageController _heroController = PageController();
  int _heroPage = 0;
  String _freshFilter = 'ALL';
  bool _topWeek = true;

  @override
  void dispose() {
    _heroController.dispose();
    super.dispose();
  }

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

  int _columnsForWidth(double width) {
    if (width < 520) return 2;
    if (width < 820) return 3;
    if (width < 1120) return 4;
    return 5;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final feed = controller.homeFeed;
        final resumeList = controller.resumeList;
        final lang = controller.titleLanguage;

        if (feed == null && controller.homeLoading) {
          return const NouveauHomeSkeleton();
        }

        if (feed == null || feed.isEmpty) {
          return NouveauCrestEmptyState(
            title: '暂时无法加载首页内容',
            actionIcon: Icons.refresh_rounded,
            actionLabel: '重新加载',
            onAction: controller.refreshHome,
          );
        }

        final freshItems = _filteredFresh(feed.fresh);
        final topItems =
            (_topWeek ? feed.topWeek : feed.topAll).take(10).toList();

        return RefreshIndicator(
          color: palette.scheme.primary,
          backgroundColor: palette.scheme.surfaceContainerLow,
          onRefresh: controller.refreshHome,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final viewportWidth = constraints.maxWidth;
              final hPad = viewportWidth > 1208
                  ? (viewportWidth - 1160) / 2
                  : (viewportWidth >= 820 ? 24.0 : 16.0);
              final gridWidth = math.max(200.0, viewportWidth - hPad * 2);
              final cols = _columnsForWidth(gridWidth);
              const spacing = 14.0;
              final tileWidth = (gridWidth - (cols - 1) * spacing) / cols;
              final tileHeight = (tileWidth / 0.67) + 52.0;

              return CustomScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: MediaQuery.paddingOf(context).top + 12,
                    ),
                  ),
                  if (feed.featured.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: hPad),
                        child: NouveauHeroSpotlightCarousel(
                          slides: feed.featured.map((item) {
                            final countParts = <String>[
                              if (item.subCount > 0) 'SUB ${item.subCount}',
                              if (item.dubCount > 0) 'DUB ${item.dubCount}',
                            ];
                            final badgeText = countParts.isNotEmpty
                                ? '精选推荐 · ${countParts.join(' / ')}'
                                : item.latestEp.trim().isNotEmpty
                                    ? '精选推荐 · ${item.latestEp.trim()}'
                                    : '精选推荐';
                            return NouveauHeroSlide(
                              title: item.titleFor(lang),
                              backdropUrl: item.backdropUrl,
                              posterUrl: item.posterUrl,
                              badgeText: badgeText,
                            );
                          }).toList(),
                          controller: _heroController,
                          currentPage: _heroPage.clamp(
                            0,
                            feed.featured.length - 1,
                          ),
                          height: viewportWidth >= 820 ? 360 : 348,
                          onPageChanged: (index) {
                            if (_heroPage != index) {
                              setState(() => _heroPage = index);
                            }
                          },
                          onWatch: (index) => _watchHero(feed.featured[index]),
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
                          title: '继续观看',
                          icon: Icons.play_circle_outline_rounded,
                          badge: '${resumeList.length}',
                          trailing: widget.onNavigateTab != null
                              ? NouveauSectionLinkPill(
                                  label: '全部 →',
                                  onTap: widget.onNavigateTab!,
                                )
                              : null,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 182,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          padding: EdgeInsets.symmetric(horizontal: hPad),
                          itemCount: resumeList.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(width: 14),
                          itemBuilder: (context, index) {
                            final progress = resumeList[index];
                            return ResumeBackdropCard(
                              title: progress.titleFor(lang),
                              backdropUrl: progress.backdropUrl,
                              posterUrl: progress.posterUrl,
                              statusLabel:
                                  '续播 · EP ${progress.episodeNumber} · ${progress.formattedPosition}',
                              progressRatio: progress.progressRatio,
                              onTap: () => _openResume(progress),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: hPad,
                        vertical: 16,
                      ),
                      child: const NouveauWaveDivider(blossom: true),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 14),
                      child: PrismSectionHeader(
                        title: '最新更新',
                        icon: Icons.bolt_rounded,
                        trailing: PrismSegmentedPill<String>(
                          compact: true,
                          selected: _freshFilter,
                          onChanged: (value) {
                            setState(() => _freshFilter = value);
                          },
                          options: const [
                            PillOption(value: 'ALL', label: '全部'),
                            PillOption(value: 'SUB', label: '字幕'),
                            PillOption(value: 'DUB', label: '配音'),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (freshItems.isNotEmpty)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: hPad),
                      sliver: SliverGrid(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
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
                          childCount: freshItems.length,
                        ),
                        gridDelegate:
                            SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          crossAxisSpacing: spacing,
                          mainAxisSpacing: 16,
                          mainAxisExtent: tileHeight,
                        ),
                      ),
                    )
                  else
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 36),
                        child: NouveauCrestEmptyState(
                          title: '当前筛选暂无更新',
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
                          title: '热度榜单',
                          icon: Icons.local_fire_department_rounded,
                          iconColor: NouveauColors.gold,
                          trailing: PrismSegmentedPill<bool>(
                            compact: true,
                            selected: _topWeek,
                            onChanged: (value) {
                              setState(() => _topWeek = value);
                            },
                            options: const [
                              PillOption(value: true, label: '本周'),
                              PillOption(value: false, label: '总榜'),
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
