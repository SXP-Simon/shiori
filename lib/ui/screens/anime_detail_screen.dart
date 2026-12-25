import 'package:flutter/material.dart';

import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/theme/nouveau_ornaments.dart';
import 'package:shiori/theme/nouveau_palette.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/anime_poster_card.dart';
import 'package:shiori/ui/widgets/nouveau_network_image.dart';
import 'package:shiori/ui/widgets/prism_glass_bar.dart';
import 'package:shiori/ui/widgets/prism_kits.dart';
import 'package:shiori/ui/widgets/prism_press.dart';
import 'package:shiori/ui/widgets/prism_segmented_pill.dart';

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
  static const int _rangeChunkSize = 50;

  AnimeDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _synopsisExpanded = false;
  int _selectedRangeIndex = 0;
  bool _didInitRange = false;
  bool _episodesDescending = false;

  final TextEditingController _epFilterController = TextEditingController();
  String _epFilter = '';

  @override
  void initState() {
    super.initState();
    _epFilterController.addListener(_onEpFilterChanged);
    _loadDetail();
  }

  @override
  void dispose() {
    _epFilterController.removeListener(_onEpFilterChanged);
    _epFilterController.dispose();
    super.dispose();
  }

  void _onEpFilterChanged() {
    final next = _epFilterController.text.trim();
    if (next != _epFilter) {
      setState(() => _epFilter = next);
    }
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched = await widget.controller.client.fetchDetail(widget.infoUrl);
      if (!mounted) return;
      final progress = widget.controller.progressFor(fetched.slug);
      var rangeIdx = _selectedRangeIndex;
      if (!_didInitRange && fetched.episodes.length > _rangeChunkSize) {
        _didInitRange = true;
        if (progress != null) {
          final epIdx = fetched.episodes.indexWhere(
            (e) => e.number == progress.episodeNumber,
          );
          if (epIdx >= 0) {
            rangeIdx = epIdx ~/ _rangeChunkSize;
          }
        }
      }
      setState(() {
        _detail = fetched;
        _selectedRangeIndex = rangeIdx;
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
        final textTheme = Theme.of(context).textTheme;
        final lang = widget.controller.titleLanguage;

        final detail = _detail;
        final initial = widget.initialItem;
        final slug = _effectiveSlug;
        final isBookmarked = widget.controller.isBookmarked(slug);
        final progress = widget.controller.progressFor(slug);

        final title = detail?.titleFor(lang) ??
            initial?.titleFor(lang) ??
            '';
        final posterUrl = (detail?.posterUrl.isNotEmpty ?? false)
            ? detail!.posterUrl
            : (initial?.posterUrl ?? '');
        final backdropUrl = (detail?.backdropUrl.isNotEmpty ?? false)
            ? detail!.backdropUrl
            : (initial?.bestArtworkUrl ?? posterUrl);

        final episodes = detail?.episodes ?? const <EpisodeItem>[];

        return Scaffold(
          backgroundColor: scheme.surface,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final viewportWidth = constraints.maxWidth;
              final hPad = viewportWidth > 1100
                  ? (viewportWidth - 1100) / 2 + 20.0
                  : 20.0;

              return CustomScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverToBoxAdapter(
                    child: _buildHeroAndHeader(
                      context: context,
                      palette: palette,
                      scheme: scheme,
                      textTheme: textTheme,
                      title: title,
                      posterUrl: posterUrl,
                      backdropUrl: backdropUrl,
                      detail: detail,
                      initial: initial,
                      progress: progress,
                      isBookmarked: isBookmarked,
                      episodes: episodes,
                      hPad: hPad,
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
                      child: _buildWatchOrderStrip(
                        context,
                        palette,
                        detail.watchOrder,
                        hPad,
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
                        child: _buildSynopsis(context, detail.synopsis.trim()),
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
                      child: _buildEpisodePicker(
                        context: context,
                        palette: palette,
                        scheme: scheme,
                        episodes: episodes,
                        progress: progress,
                        hPad: hPad,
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
                        height: 242,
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
                              child: AnimePosterCard(
                                item: item,
                                titleLanguage: lang,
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

  Widget _buildHeroAndHeader({
    required BuildContext context,
    required NouveauPalette palette,
    required ColorScheme scheme,
    required TextTheme textTheme,
    required String title,
    required String posterUrl,
    required String backdropUrl,
    required AnimeDetail? detail,
    required AnimeCardItem? initial,
    required WatchProgress? progress,
    required bool isBookmarked,
    required List<EpisodeItem> episodes,
    required double hPad,
  }) {
    final chips = _buildFactChips(detail, initial);
    final primaryAction = _resolvePrimaryAction(episodes, progress, initial);

    return Stack(
      children: [
        // 260px immersive backdrop fading into scheme.surface
        SizedBox(
          height: 260,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              NouveauNetworkImage(
                url: backdropUrl,
                fallbackUrl: posterUrl,
                fit: BoxFit.cover,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.34, 0.72, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.42),
                      Colors.transparent,
                      scheme.surface.withValues(alpha: 0.76),
                      scheme.surface,
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // Minimal whisper-light corner controls so backdrop artwork stays unobstructed
        SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '返回',
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                        shadows: [
                          Shadow(blurRadius: 10, color: Colors.black87),
                        ],
                      ),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: isBookmarked ? '取消收藏' : '收藏番剧',
                      icon: Icon(
                        isBookmarked
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        color: isBookmarked ? NouveauColors.gold : Colors.white,
                        shadows: const [
                          Shadow(blurRadius: 10, color: Colors.black87),
                        ],
                      ),
                      onPressed: () {
                        final payload = _bookmarkPayload();
                        if (payload != null) {
                          widget.controller.toggleBookmark(payload);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Header Row positioned cleanly over the lower backdrop fade
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 152, hPad, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              NouveauArchFrame(
                width: 118,
                height: 174,
                child: NouveauNetworkImage(
                  url: posterUrl,
                  fallbackUrl: backdropUrl,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.headlineMedium?.copyWith(
                        fontSize: 24,
                        height: 1.16,
                      ),
                    ),
                    if (chips.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: chips
                            .map((label) => _FactPill(label: label))
                            .toList(),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: NouveauVineButton(
                            icon: Icons.play_arrow_rounded,
                            label: primaryAction.label,
                            onPressed: primaryAction.watchUrl.isEmpty
                                ? null
                                : () => _openTheater(
                                      watchUrl: primaryAction.watchUrl,
                                      initialProgress: progress,
                                      initialAudio: progress?.audio ??
                                          widget.controller.preferredAudio,
                                    ),
                          ),
                        ),
                        PrismSegmentedPill<TitleLanguage>(
                          compact: true,
                          selected: widget.controller.titleLanguage,
                          onChanged: widget.controller.setTitleLanguage,
                          options: const [
                            PillOption(value: TitleLanguage.en, label: 'EN'),
                            PillOption(value: TitleLanguage.jp, label: '日本語'),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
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
        targetUrl =
            match.isNotEmpty ? match.first.watchUrl : episodes.first.watchUrl;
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

  Widget _buildWatchOrderStrip(
    BuildContext context,
    NouveauPalette palette,
    List<SeasonOrderItem> items,
    double hPad,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      height: 132,
      child: ListView.separated(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final season = items[index];
          return SizedBox(
            width: 82,
            child: PrismPress(
              onTap: season.isCurrent
                  ? null
                  : () => _openDetail(season.infoUrl),
              scaleDown: 0.96,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: season.isCurrent
                              ? NouveauColors.gold
                              : palette.goldStroke,
                          width: season.isCurrent ? 2.0 : 1.0,
                        ),
                        boxShadow: season.isCurrent
                            ? [
                                BoxShadow(
                                  color: NouveauColors.gold
                                      .withValues(alpha: 0.28),
                                  blurRadius: 12,
                                ),
                              ]
                            : const [],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(17),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            NouveauNetworkImage(
                              url: season.posterUrl,
                              fit: BoxFit.cover,
                            ),
                            Positioned(
                              top: 6,
                              left: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: season.isCurrent
                                      ? NouveauColors.gold
                                      : const Color(0xAD08080B),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${season.order}',
                                  style: textTheme.labelSmall?.copyWith(
                                    fontSize: 10.5,
                                    color: season.isCurrent
                                        ? const Color(0xFF0A0A0D)
                                        : NouveauColors.softIvory,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    season.year.isNotEmpty ? season.year : season.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      color: season.isCurrent
                          ? palette.scheme.primary
                          : palette.scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSynopsis(BuildContext context, String synopsis) {
    final scheme = context.nouveau.scheme;
    final textTheme = Theme.of(context).textTheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedSize(
          duration: disableMotion ? Duration.zero : NouveauMotion.quick,
          curve: NouveauMotion.curve,
          alignment: Alignment.topLeft,
          child: Text(
            synopsis,
            maxLines: _synopsisExpanded ? null : 3,
            overflow: _synopsisExpanded
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(
              fontSize: 14.5,
              height: 1.48,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 6),
        PrismPress(
          onTap: () => setState(() => _synopsisExpanded = !_synopsisExpanded),
          borderRadius: BorderRadius.circular(999),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _synopsisExpanded ? '收起' : '展开全文',
                  style: textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 2),
                AnimatedRotation(
                  turns: _synopsisExpanded ? 0.5 : 0.0,
                  duration:
                      disableMotion ? Duration.zero : NouveauMotion.quick,
                  curve: NouveauMotion.curve,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEpisodePicker({
    required BuildContext context,
    required NouveauPalette palette,
    required ColorScheme scheme,
    required List<EpisodeItem> episodes,
    required WatchProgress? progress,
    required double hPad,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final orderedEpisodes =
        _episodesDescending ? episodes.reversed.toList() : episodes;
    final showRanges = orderedEpisodes.length > _rangeChunkSize;
    final showFilter = orderedEpisodes.length > 24;
    final totalRanges = (orderedEpisodes.length / _rangeChunkSize).ceil();
    final safeRange = _selectedRangeIndex.clamp(0, totalRanges - 1);

    List<EpisodeItem> visibleEpisodes;
    if (_epFilter.isNotEmpty) {
      final q = _epFilter.toLowerCase();
      visibleEpisodes = orderedEpisodes.where((ep) {
        return ep.number.toString().contains(q) ||
            ep.title.toLowerCase().contains(q);
      }).toList();
    } else if (showRanges) {
      final start = safeRange * _rangeChunkSize;
      final end = (start + _rangeChunkSize).clamp(0, orderedEpisodes.length);
      visibleEpisodes = orderedEpisodes.sublist(start, end);
    } else {
      visibleEpisodes = orderedEpisodes;
    }

    final watchedSet = progress?.watchedEpisodes ?? const <int>{};
    final watchedCount = watchedSet.length;
    final currentEp = progress?.episodeNumber;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PrismSectionHeader(
            title: '选集列表',
            icon: Icons.view_module_rounded,
            badge: '已看 $watchedCount / ${episodes.length} 集',
            trailing: PrismPress(
              onTap: () => setState(() {
                _episodesDescending = !_episodesDescending;
                _selectedRangeIndex = 0;
              }),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: palette.goldStroke, width: 1),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _episodesDescending
                          ? Icons.arrow_downward_rounded
                          : Icons.arrow_upward_rounded,
                      size: 14,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _episodesDescending ? '倒序' : '正序',
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (showRanges) ...[
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: totalRanges,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final startEp =
                      orderedEpisodes[index * _rangeChunkSize].number;
                  final endIdx = ((index + 1) * _rangeChunkSize - 1)
                      .clamp(0, orderedEpisodes.length - 1);
                  final endEp = orderedEpisodes[endIdx].number;
                  final selected = index == safeRange && _epFilter.isEmpty;
                  return PrismPress(
                    onTap: () {
                      if (_epFilter.isNotEmpty) {
                        _epFilterController.clear();
                      }
                      setState(() => _selectedRangeIndex = index);
                    },
                    borderRadius: BorderRadius.circular(999),
                    child: AnimatedContainer(
                      duration: NouveauMotion.quick,
                      curve: NouveauMotion.curve,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primary
                            : scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: selected
                              ? NouveauColors.gold.withValues(alpha: 0.65)
                              : palette.goldStroke,
                          width: 1,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          '$startEp–$endEp',
                          style: textTheme.labelSmall?.copyWith(
                            color: selected
                                ? scheme.onPrimary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (showFilter) ...[
            SizedBox(
              height: 42,
              width: 240,
              child: TextField(
                controller: _epFilterController,
                keyboardType: TextInputType.text,
                style: textTheme.labelMedium,
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  hintText: '搜索集数或分集标题…',
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 34,
                    minHeight: 34,
                  ),
                  suffixIcon: _epFilter.isEmpty
                      ? null
                      : GestureDetector(
                          onTap: _epFilterController.clear,
                          child: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final cols = w >= 860 ? 12 : (w >= 520 ? 6 : 4);
              const gap = 10.0;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: visibleEpisodes.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: gap,
                  mainAxisExtent: 42,
                ),
                itemBuilder: (context, idx) {
                  final ep = visibleEpisodes[idx];
                  final isCurrent = currentEp == ep.number;
                  final isWatched = watchedSet.contains(ep.number);

                  final Color bg;
                  final Color fg;
                  final Color borderColor;
                  if (isCurrent) {
                    bg = scheme.primary;
                    fg = scheme.onPrimary;
                    borderColor = NouveauColors.gold.withValues(alpha: 0.72);
                  } else if (isWatched) {
                    bg = NouveauColors.gold.withValues(alpha: 0.14);
                    fg = scheme.onSurface;
                    borderColor = NouveauColors.gold.withValues(alpha: 0.68);
                  } else {
                    bg = scheme.surfaceContainerLow;
                    fg = scheme.onSurface;
                    borderColor = palette.goldStroke;
                  }

                  return PrismPress(
                    onTap: () => _openTheater(
                      watchUrl: ep.watchUrl,
                      initialProgress: progress,
                      initialAudio:
                          progress?.audio ?? widget.controller.preferredAudio,
                    ),
                    scaleDown: 0.94,
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: borderColor,
                          width: isCurrent || isWatched ? 1.2 : 1.0,
                        ),
                        boxShadow: isCurrent
                            ? [
                                BoxShadow(
                                  color: scheme.primary.withValues(alpha: 0.32),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ]
                            : const [],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (isCurrent) ...[
                            const PlayingWaveBars(
                              color: NouveauColors.gold,
                              size: 11,
                            ),
                            const SizedBox(width: 5),
                          ],
                          Text(
                            '${ep.number}',
                            textAlign: TextAlign.center,
                            style: textTheme.labelMedium?.copyWith(
                              color: fg,
                              fontWeight: isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

class _FactPill extends StatelessWidget {
  const _FactPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.goldStroke, width: 1),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.1,
            ),
      ),
    );
  }
}
