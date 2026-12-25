import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/theme/nouveau_ornaments.dart';
import 'package:shiori/theme/nouveau_palette.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/widgets/anime_poster_card.dart';
import 'package:shiori/ui/widgets/prism_kits.dart';
import 'package:shiori/ui/widgets/prism_press.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen>
    with SingleTickerProviderStateMixin {
  static const List<({String label, String value})> _audioOptions = [
    (label: 'SUB', value: 'sub'),
    (label: 'DUB', value: 'dub'),
  ];

  static const List<({String label, String value})> _typeOptions = [
    (label: 'TV', value: 'tv'),
    (label: '剧场版', value: 'movie'),
    (label: 'OVA', value: 'ova'),
    (label: 'ONA', value: 'ona'),
  ];

  static const List<({String label, String value})> _statusOptions = [
    (label: '连载中', value: 'airing'),
    (label: '已完结', value: 'completed'),
  ];

  static const List<String> _genreOptions = <String>[
    'Action',
    'Adventure',
    'Comedy',
    'Drama',
    'Fantasy',
    'Isekai',
    'Mystery',
    'Romance',
    'Sci-Fi',
    'Slice of Life',
  ];

  final TextEditingController _queryController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _diceController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
  );

  Timer? _debounce;
  BrowseFilter _filter = const BrowseFilter();
  bool _filtersOpen = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _pickingRandom = false;
  int _page = 1;
  int _requestToken = 0;

  List<AnimeCardItem> _results = <AnimeCardItem>[];

  int get _activeFilterCount {
    var count = 0;
    if (_filter.language.isNotEmpty) count++;
    if (_filter.type.isNotEmpty) count++;
    if (_filter.status.isNotEmpty) count++;
    count += _filter.genres.length;
    return count;
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetch(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _diceController.dispose();
    _queryController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || _loadingMore || !_hasMore) return;
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      _fetch(reset: false);
    }
  }

  void _onQueryChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 320), () {
      _fetch(reset: true);
    });
  }

  void _clearQuery() {
    _queryController.clear();
    setState(() {});
    _debounce?.cancel();
    _fetch(reset: true);
  }

  void _resetFilters({bool clearQuery = false}) {
    if (clearQuery) {
      _queryController.clear();
    }
    setState(() => _filter = const BrowseFilter());
    _debounce?.cancel();
    _fetch(reset: true);
  }

  void _toggleFilter(BrowseFilter next) {
    setState(() => _filter = next);
    _debounce?.cancel();
    _fetch(reset: true);
  }

  void _selectRule(int index) {
    widget.controller.selectRule(index);
    _debounce?.cancel();
    _fetch(reset: true);
  }

  bool get _usingCustomRule {
    final rule = widget.controller.activeRule;
    return rule != null && !rule.builtIn;
  }

  Future<void> _fetch({required bool reset}) async {
    final token = ++_requestToken;
    final query = _queryController.text.trim();
    final targetPage = reset ? 1 : _page + 1;

    if (reset) {
      if (mounted) {
        setState(() {
          _loading = true;
          _loadingMore = false;
          _hasMore = true;
          _page = 1;
        });
      }
    } else {
      if (mounted) {
        setState(() => _loadingMore = true);
      }
    }

    try {
      List<AnimeCardItem> fetched;
      final activeRule = widget.controller.activeRule;

      if (activeRule != null && !activeRule.builtIn) {
        if (query.isEmpty) {
          fetched = const <AnimeCardItem>[];
        } else {
          final ruleItems =
              await widget.controller.ruleEngine.search(activeRule, query);
          fetched = ruleItems.map(_mapRuleResult).toList();
        }
      } else if (query.isNotEmpty && !_filter.hasActiveFilters) {
        fetched = await widget.controller.client.search(
          query,
          page: targetPage,
        );
      } else {
        fetched = await widget.controller.client.browse(
          _filter.copyWith(query: query, page: targetPage),
        );
      }

      if (!mounted || token != _requestToken) return;

      setState(() {
        if (reset) {
          _results = fetched;
        } else {
          final seen = _results.map((e) => e.infoUrl).toSet();
          final unique = fetched.where((e) => seen.add(e.infoUrl)).toList();
          _results = <AnimeCardItem>[..._results, ...unique];
        }
        _page = targetPage;
        _hasMore = !_usingCustomRule && fetched.isNotEmpty;
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        if (reset) {
          _results = const <AnimeCardItem>[];
        }
        _hasMore = false;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  AnimeCardItem _mapRuleResult(RuleSearchResult r) {
    final uri = Uri.tryParse(r.url);
    final slug = (uri != null && uri.pathSegments.isNotEmpty)
        ? uri.pathSegments.last
        : r.url;
    return AnimeCardItem(
      slug: slug,
      infoUrl: r.url,
      enTitle: r.title,
      jpTitle: '',
      posterUrl: r.coverUrl,
    );
  }

  Future<void> _openRandomAnime() async {
    if (_pickingRandom) return;
    setState(() => _pickingRandom = true);
    if (!MediaQuery.disableAnimationsOf(context)) {
      _diceController.repeat();
    }
    try {
      final url = await widget.controller.client.fetchRandomAnimeUrl();
      if (!mounted || url.isEmpty) return;
      _diceController.stop();
      _diceController.reset();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailScreen(
            controller: widget.controller,
            infoUrl: url,
          ),
        ),
      );
    } catch (_) {
      // Silently ignore transient network error; user may tap dice again.
    } finally {
      _diceController.stop();
      _diceController.reset();
      if (mounted) {
        setState(() => _pickingRandom = false);
      }
    }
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

  int _columnsForWidth(double width) {
    if (width < 520) return 2;
    if (width < 820) return 3;
    if (width < 1120) return 4;
    return 5;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final activeCount = _activeFilterCount;
    final filtersHighlighted = _filtersOpen || activeCount > 0;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final lang = widget.controller.titleLanguage;
        final rules = widget.controller.rules;
        final activeRuleIndex = widget.controller.activeRuleIndex;
        final topInset = MediaQuery.paddingOf(context).top;

        return LayoutBuilder(
          builder: (context, constraints) {
            final viewportWidth = constraints.maxWidth;
            final headerPad = viewportWidth >= 820 ? 24.0 : 16.0;

            return Column(
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1180),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        headerPad,
                        topInset + 12,
                        headerPad,
                        10,
                      ),
                      child: Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: palette.goldStroke,
                    width: 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: palette.shadowColor,
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 10),
                    Icon(
                      Icons.search_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        onChanged: _onQueryChanged,
                        onSubmitted: (_) {
                          _debounce?.cancel();
                          _fetch(reset: true);
                        },
                        textInputAction: TextInputAction.search,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              fontSize: 15,
                            ),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '搜索番剧名称、罗马音或题材…',
                          hintStyle:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontSize: 14,
                                    color: scheme.onSurfaceVariant
                                        .withValues(alpha: 0.62),
                                  ),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                    if (_queryController.text.isNotEmpty)
                      Tooltip(
                        message: '清除',
                        child: _CapsuleIconButton(
                          icon: Icons.close_rounded,
                          color: scheme.onSurfaceVariant,
                          onTap: _clearQuery,
                        ),
                      ),
                    _FilterCapsuleButton(
                      highlighted: filtersHighlighted,
                      activeCount: activeCount,
                      onTap: () {
                        setState(() => _filtersOpen = !_filtersOpen);
                      },
                    ),
                    const SizedBox(width: 4),
                    Tooltip(
                      message: '随机漫游',
                      child: PrismPress(
                        onTap: _pickingRandom ? null : _openRandomAnime,
                        scaleDown: 0.9,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: NouveauColors.gold.withValues(alpha: 0.16),
                            border: Border.all(
                              color: NouveauColors.gold.withValues(alpha: 0.55),
                              width: 0.9,
                            ),
                          ),
                          child: Center(
                            child: RotationTransition(
                              turns: _diceController,
                              child: const Icon(
                                Icons.casino_rounded,
                                size: 20,
                                color: NouveauColors.gold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: AnimatedSize(
              duration: disableMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 360),
              curve: NouveauMotion.curve,
              alignment: Alignment.topCenter,
              child: _filtersOpen
                  ? _FilterCard(
                      horizontalPadding: headerPad,
                      filter: _filter,
                      audioOptions: _audioOptions,
                      typeOptions: _typeOptions,
                      statusOptions: _statusOptions,
                      genreOptions: _genreOptions,
                      rules: rules,
                      activeRuleIndex: activeRuleIndex,
                      onFilterChanged: _toggleFilter,
                      onRuleSelected: _selectRule,
                      onReset: _filter.hasActiveFilters
                          ? () => _resetFilters()
                          : null,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
        Expanded(
          child: _buildGridArea(context, lang),
        ),
      ],
    );
          },
        );
      },
    );
  }

  Widget _buildGridArea(BuildContext context, TitleLanguage lang) {
    final palette = context.nouveau;

    if (_loading && _results.isEmpty) {
      return const _DiscoverSkeletonGrid();
    }

    if (_results.isEmpty) {
      final hasConstraints =
          _filter.hasActiveFilters || _queryController.text.trim().isNotEmpty;
      return Padding(
        padding: const EdgeInsets.only(bottom: 112),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ShioriCrest(size: 84),
              const SizedBox(height: 16),
              Text(
                '未找到匹配番剧',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: palette.scheme.onSurfaceVariant,
                    ),
              ),
              if (hasConstraints) ...[
                const SizedBox(height: 18),
                NouveauVineButton(
                  onPressed: () => _resetFilters(clearQuery: true),
                  icon: Icons.restart_alt_rounded,
                  label: '重置筛选',
                  secondary: true,
                ),
              ],
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final basePad = width >= 820 ? 24.0 : 16.0;
        final hPad = width > 1180
            ? (width - 1180) / 2 + basePad
            : basePad;
        final gridWidth = math.max(200.0, width - hPad * 2);
        final cols = _columnsForWidth(gridWidth);
        const spacing = 14.0;
        final tileWidth = (gridWidth - (cols - 1) * spacing) / cols;
        final tileHeight = (tileWidth / 0.67) + 52.0;

        return RefreshIndicator(
          color: palette.scheme.primary,
          backgroundColor: palette.scheme.surfaceContainerLow,
          onRefresh: () => _fetch(reset: true),
          child: CustomScrollView(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 0),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final item = _results[index];
                      return AnimePosterCard(
                        item: item,
                        titleLanguage: lang,
                        onTap: () => _openDetail(item),
                      );
                    },
                    childCount: _results.length,
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: spacing,
                    mainAxisSpacing: 16,
                    mainAxisExtent: tileHeight,
                  ),
                ),
              ),
              if (_loadingMore)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 22),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: NouveauColors.gold,
                        ),
                      ),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 112)),
            ],
          ),
        );
      },
    );
  }
}

class _CapsuleIconButton extends StatelessWidget {
  const _CapsuleIconButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PrismPress(
      onTap: onTap,
      scaleDown: 0.9,
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        width: 34,
        height: 34,
        child: Center(
          child: Icon(icon, size: 19, color: color),
        ),
      ),
    );
  }
}

class _FilterCapsuleButton extends StatelessWidget {
  const _FilterCapsuleButton({
    required this.highlighted,
    required this.activeCount,
    required this.onTap,
  });

  final bool highlighted;
  final int activeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return PrismPress(
      onTap: onTap,
      scaleDown: 0.93,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: highlighted
              ? scheme.primary.withValues(alpha: 0.14)
              : scheme.surfaceContainer,
          border: Border.all(
            color: highlighted
                ? NouveauColors.gold.withValues(alpha: 0.6)
                : scheme.outlineVariant.withValues(alpha: 0.55),
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.tune_rounded,
              size: 16,
              color: highlighted ? scheme.primary : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Text(
              '筛选',
              style: textTheme.labelSmall?.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: highlighted ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
            if (activeCount > 0) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$activeCount',
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onPrimary,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FilterCard extends StatelessWidget {
  const _FilterCard({
    required this.horizontalPadding,
    required this.filter,
    required this.audioOptions,
    required this.typeOptions,
    required this.statusOptions,
    required this.genreOptions,
    required this.rules,
    required this.activeRuleIndex,
    required this.onFilterChanged,
    required this.onRuleSelected,
    this.onReset,
  });

  final double horizontalPadding;
  final BrowseFilter filter;
  final List<({String label, String value})> audioOptions;
  final List<({String label, String value})> typeOptions;
  final List<({String label, String value})> statusOptions;
  final List<String> genreOptions;
  final List<KazumiRule> rules;
  final int activeRuleIndex;
  final ValueChanged<BrowseFilter> onFilterChanged;
  final ValueChanged<int> onRuleSelected;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 0, horizontalPadding, 10),
      child: PrismGroupedCard(
        radius: 24,
        children: [
          _LabeledFilterRow(
            label: '音轨',
            children: [
              for (final opt in audioOptions)
                _SelectablePill(
                  label: opt.label,
                  selected: filter.language == opt.value,
                  onTap: () => onFilterChanged(
                    filter.copyWith(
                      language: filter.language == opt.value ? '' : opt.value,
                    ),
                  ),
                ),
            ],
          ),
          _LabeledFilterRow(
            label: '类型',
            children: [
              for (final opt in typeOptions)
                _SelectablePill(
                  label: opt.label,
                  selected: filter.type == opt.value,
                  onTap: () => onFilterChanged(
                    filter.copyWith(
                      type: filter.type == opt.value ? '' : opt.value,
                    ),
                  ),
                ),
            ],
          ),
          _LabeledFilterRow(
            label: '状态',
            children: [
              for (final opt in statusOptions)
                _SelectablePill(
                  label: opt.label,
                  selected: filter.status == opt.value,
                  onTap: () => onFilterChanged(
                    filter.copyWith(
                      status: filter.status == opt.value ? '' : opt.value,
                    ),
                  ),
                ),
            ],
          ),
          _LabeledFilterRow(
            label: '题材',
            children: [
              for (final genre in genreOptions)
                _SelectablePill(
                  label: genre,
                  selected: filter.genres.contains(genre),
                  onTap: () {
                    final nextGenres = Set<String>.from(filter.genres);
                    if (!nextGenres.add(genre)) {
                      nextGenres.remove(genre);
                    }
                    onFilterChanged(filter.copyWith(genres: nextGenres));
                  },
                ),
            ],
          ),
          if (rules.length > 1)
            _LabeledFilterRow(
              label: '规则源',
              children: [
                for (var i = 0; i < rules.length; i++)
                  _SelectablePill(
                    label: rules[i].name,
                    icon: Icons.extension_rounded,
                    selected: i == activeRuleIndex,
                    onTap: () => onRuleSelected(i),
                  ),
              ],
            ),
          if (onReset != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  PrismPress(
                    onTap: onReset,
                    scaleDown: 0.94,
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: scheme.outlineVariant.withValues(alpha: 0.7),
                          width: 0.9,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.restart_alt_rounded,
                            size: 14,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '重置筛选',
                            style: textTheme.labelSmall?.copyWith(
                              color: scheme.primary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LabeledFilterRow extends StatelessWidget {
  const _LabeledFilterRow({
    required this.label,
    required this.children,
  });

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Text(
                label,
                maxLines: 1,
                style: textTheme.labelSmall?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Expanded(
            child: SizedBox(
              height: 32,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.only(right: 14),
                itemCount: children.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, index) => children[index],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectablePill extends StatelessWidget {
  const _SelectablePill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);

    return PrismPress(
      onTap: onTap,
      scaleDown: 0.94,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: disableMotion
            ? Duration.zero
            : const Duration(milliseconds: 280),
        curve: NouveauMotion.curve,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? scheme.primary : scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? NouveauColors.gold.withValues(alpha: 0.65)
                : palette.goldStroke,
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13,
                color: selected ? scheme.onPrimary : NouveauColors.gold,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              maxLines: 1,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: selected ? scheme.onPrimary : scheme.onSurface,
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiscoverSkeletonGrid extends StatelessWidget {
  const _DiscoverSkeletonGrid();

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final fill = palette.scheme.surfaceContainer;
    final border = palette.goldStroke.withValues(alpha: 0.42);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final hPad = width >= 820 ? 24.0 : 16.0;
            final cols = width < 520
                ? 2
                : width < 820
                    ? 3
                    : width < 1120
                        ? 4
                        : 5;
            return GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 112),
              itemCount: cols * 2,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 14,
                mainAxisSpacing: 16,
                childAspectRatio: 0.62,
              ),
              itemBuilder: (_, _) => Container(
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: border, width: 1),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
