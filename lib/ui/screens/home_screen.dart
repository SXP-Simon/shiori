import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/theme/nouveau_ornaments.dart';
import 'package:shiori/theme/nouveau_palette.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/anime_poster_card.dart';
import 'package:shiori/ui/widgets/nouveau_network_image.dart';
import 'package:shiori/ui/widgets/prism_kits.dart';
import 'package:shiori/ui/widgets/prism_press.dart';
import 'package:shiori/ui/widgets/prism_segmented_pill.dart';
import 'package:shiori/ui/widgets/resume_backdrop_card.dart';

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
          return const _HomeSkeletonView();
        }

        if (feed == null || feed.isEmpty) {
          return _HomeErrorView(onRetry: controller.refreshHome);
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
                        child: _HeroSpotlightCarousel(
                          items: feed.featured,
                          controller: _heroController,
                          currentPage: _heroPage.clamp(
                            0,
                            feed.featured.length - 1,
                          ),
                          titleLanguage: lang,
                          height: viewportWidth >= 820 ? 360 : 348,
                          onPageChanged: (index) {
                            if (_heroPage != index) {
                              setState(() => _heroPage = index);
                            }
                          },
                          onWatch: _watchHero,
                          onDetail: _openDetail,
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
                              ? _SectionLinkPill(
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
                              progress: progress,
                              titleLanguage: lang,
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
                            return AnimePosterCard(
                              item: item,
                              titleLanguage: lang,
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
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 36),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const ShioriCrest(size: 64),
                            const SizedBox(height: 10),
                            Text(
                              '当前筛选暂无更新',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelMedium
                                  ?.copyWith(
                                    color: palette.scheme.onSurfaceVariant,
                                  ),
                            ),
                          ],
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
                          return _RankingRowCard(
                            rank: item.rank ?? (index + 1),
                            item: item,
                            titleLanguage: lang,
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

class _SectionLinkPill extends StatelessWidget {
  const _SectionLinkPill({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    return PrismPress(
      onTap: onTap,
      scaleDown: 0.94,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: palette.goldStroke, width: 0.9),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.primary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
    );
  }
}

class _HeroSpotlightCarousel extends StatelessWidget {
  const _HeroSpotlightCarousel({
    required this.items,
    required this.controller,
    required this.currentPage,
    required this.titleLanguage,
    required this.height,
    required this.onPageChanged,
    required this.onWatch,
    required this.onDetail,
  });

  final List<AnimeCardItem> items;
  final PageController controller;
  final int currentPage;
  final TitleLanguage titleLanguage;
  final double height;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<AnimeCardItem> onWatch;
  final ValueChanged<AnimeCardItem> onDetail;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final dark = palette.brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    const radius = BorderRadius.all(Radius.circular(32));

    return Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: palette.goldStroke,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: palette.shadowColor,
            blurRadius: 26,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: controller,
              itemCount: items.length,
              onPageChanged: onPageChanged,
              itemBuilder: (context, index) {
                final item = items[index];
                final countParts = <String>[
                  if (item.subCount > 0) 'SUB ${item.subCount}',
                  if (item.dubCount > 0) 'DUB ${item.dubCount}',
                ];
                final badgeText = countParts.isNotEmpty
                    ? '精选推荐 · ${countParts.join(' / ')}'
                    : item.latestEp.trim().isNotEmpty
                        ? '精选推荐 · ${item.latestEp.trim()}'
                        : '精选推荐';

                return PrismPress(
                  onTap: () => onDetail(item),
                  scaleDown: 0.99,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      NouveauNetworkImage(
                        url: item.backdropUrl,
                        fallbackUrl: item.posterUrl,
                        fit: BoxFit.cover,
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.18),
                              Colors.black.withValues(alpha: 0.20),
                              Colors.black.withValues(alpha: 0.86),
                            ],
                            stops: const [0.0, 0.48, 1.0],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 16,
                        left: 16,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.56),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: dark
                                      ? Colors.white.withValues(alpha: 0.22)
                                      : NouveauColors.gold.withValues(
                                          alpha: 0.55,
                                        ),
                                  width: 0.9,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 13,
                                    color: NouveauColors.gold,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    badgeText,
                                    maxLines: 1,
                                    style: textTheme.labelSmall?.copyWith(
                                      color: NouveauColors.softIvory,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 22,
                        right: 22,
                        bottom: 36,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.titleFor(titleLanguage),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.headlineMedium?.copyWith(
                                color: NouveauColors.softIvory,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                NouveauVineButton(
                                  onPressed: () => onWatch(item),
                                  icon: Icons.play_arrow_rounded,
                                  label: '立即观看',
                                ),
                                const SizedBox(width: 10),
                                PrismPress(
                                  onTap: () => onDetail(item),
                                  scaleDown: 0.94,
                                  borderRadius: BorderRadius.circular(999),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: BackdropFilter(
                                      filter: ImageFilter.blur(
                                        sigmaX: 10,
                                        sigmaY: 10,
                                      ),
                                      child: Container(
                                        height: 44,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                        ),
                                        decoration: BoxDecoration(
                                          color: NouveauColors.softIvory
                                              .withValues(alpha: 0.16),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          border: Border.all(
                                            color: NouveauColors.softIvory
                                                .withValues(alpha: 0.34),
                                            width: 1,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.info_outline_rounded,
                                              size: 16,
                                              color: NouveauColors.softIvory,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '详情',
                                              style: textTheme.labelMedium
                                                  ?.copyWith(
                                                color: NouveauColors.softIvory,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (items.length > 1)
              Positioned(
                left: 0,
                right: 0,
                bottom: 14,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List<Widget>.generate(items.length, (index) {
                    final active = index == currentPage;
                    return AnimatedContainer(
                      duration: disableMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 340),
                      curve: NouveauMotion.curve,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: active ? 20 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: active
                            ? NouveauColors.gold
                            : NouveauColors.softIvory.withValues(alpha: 0.42),
                      ),
                    );
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RankingRowCard extends StatelessWidget {
  const _RankingRowCard({
    required this.rank,
    required this.item,
    required this.titleLanguage,
    required this.onTap,
  });

  final int rank;
  final AnimeCardItem item;
  final TitleLanguage titleLanguage;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final textTheme = Theme.of(context).textTheme;

    return PrismPress(
      onTap: onTap,
      scaleDown: 0.985,
      child: NouveauVineCard(
        showVine: rank <= 3,
        radius: 24,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            _RankMedallion(rank: rank),
            const SizedBox(width: 12),
            Container(
              width: 52,
              height: 74,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: palette.goldStroke,
                  width: 0.9,
                ),
              ),
              child: NouveauNetworkImage(
                url: item.posterUrl,
                fallbackUrl: item.backdropUrl,
                borderRadius: BorderRadius.circular(15),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.titleFor(titleLanguage),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (item.subCount > 0)
                        _TokenPill(label: 'SUB ${item.subCount}'),
                      if (item.dubCount > 0)
                        _TokenPill(label: 'DUB ${item.dubCount}'),
                      if (item.subCount == 0 &&
                          item.dubCount == 0 &&
                          item.latestEp.isNotEmpty)
                        _TokenPill(label: item.latestEp),
                    ],
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: palette.scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );
  }
}

class _RankMedallion extends StatelessWidget {
  const _RankMedallion({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    if (rank > 3) {
      return SizedBox(
        width: 40,
        child: Center(
          child: Text(
            '$rank',
            style: textTheme.displaySmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
              fontSize: rank >= 10 ? 22 : 25,
              height: 1.0,
            ),
          ),
        ),
      );
    }

    final (Color top, Color bottom, Color rim, Color fg) = switch (rank) {
      1 => (
          const Color(0xFFF3DC9B),
          const Color(0xFFC5993E),
          const Color(0xFFE7C772),
          const Color(0xFF3E2B07),
        ),
      2 => (
          const Color(0xFFE8ECEF),
          const Color(0xFF9AA5B1),
          const Color(0xFFD2DAE2),
          const Color(0xFF252D35),
        ),
      _ => (
          const Color(0xFFE6B995),
          const Color(0xFFA96E44),
          const Color(0xFFD69A6F),
          const Color(0xFF3A1E0C),
        ),
    };

    return SizedBox(
      width: 40,
      height: 40,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Container(
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [top, bottom],
              ),
              border: Border.all(color: rim, width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: bottom.withValues(alpha: 0.36),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.48),
                  width: 0.8,
                ),
              ),
              child: Center(
                child: Text(
                  '$rank',
                  style: textTheme.titleMedium?.copyWith(
                    fontFamily: 'PlayfairDisplay',
                    color: fg,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    height: 1.0,
                  ),
                ),
              ),
            ),
          ),
          if (rank == 1)
            Positioned(
              top: -5,
              child: Icon(
                Icons.workspace_premium_rounded,
                size: 13,
                color: NouveauColors.gold,
              ),
            ),
        ],
      ),
    );
  }
}

class _TokenPill extends StatelessWidget {
  const _TokenPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: palette.goldStroke,
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSurface,
              fontSize: 11,
            ),
      ),
    );
  }
}

class _HomeSkeletonView extends StatelessWidget {
  const _HomeSkeletonView();

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final fill = palette.scheme.surfaceContainer;
    final border = palette.goldStroke.withValues(alpha: 0.45);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1208),
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            16,
            MediaQuery.paddingOf(context).top + 12,
            16,
            112,
          ),
          children: [
        Container(
          height: 340,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: border, width: 1),
          ),
        ),
        const SizedBox(height: 22),
        const NouveauWaveDivider(blossom: true),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AspectRatio(
                aspectRatio: 0.67,
                child: Container(
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: border, width: 1),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: AspectRatio(
                aspectRatio: 0.67,
                child: Container(
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: border, width: 1),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
        ),
      ),
    );
  }
}

class _HomeErrorView extends StatelessWidget {
  const _HomeErrorView({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 96),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ShioriCrest(size: 84),
            const SizedBox(height: 16),
            Text(
              '暂时无法加载首页内容',
              style: textTheme.titleMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            NouveauVineButton(
              onPressed: onRetry,
              icon: Icons.refresh_rounded,
              label: '重新加载',
            ),
          ],
        ),
      ),
    );
  }
}
