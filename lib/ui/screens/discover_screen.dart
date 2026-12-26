import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';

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
                      child: NouveauSearchBar(
                        controller: _queryController,
                        onChanged: _onQueryChanged,
                        onSubmitted: (_) {
                          _debounce?.cancel();
                          _fetch(reset: true);
                        },
                        onClear: _clearQuery,
                        showFilterButton: true,
                        filtersHighlighted: filtersHighlighted,
                        activeFilterCount: activeCount,
                        onToggleFilters: () {
                          setState(() => _filtersOpen = !_filtersOpen);
                        },
                        trailingAction: NouveauGoldSpinActionButton(
                          icon: Icons.casino_rounded,
                          tooltip: '随机漫游',
                          onTap: _pickingRandom ? null : _openRandomAnime,
                          turns: _diceController,
                        ),
                      ),
                    ),
                  ),
                ),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1180),
                    child: NouveauFilterPanel(
                      isOpen: _filtersOpen,
                      horizontalPadding: headerPad,
                      onReset: _filter.hasActiveFilters
                          ? () => _resetFilters()
                          : null,
                      groups: [
                        NouveauFilterGroupData(
                          label: '音轨',
                          options: [
                            for (final opt in _audioOptions)
                              NouveauFilterOption(
                                value: opt.value,
                                label: opt.label,
                              ),
                          ],
                          selectedValues: {
                            if (_filter.language.isNotEmpty) _filter.language,
                          },
                          onToggle: (value) => _toggleFilter(
                            _filter.copyWith(
                              language: _filter.language == value ? '' : value,
                            ),
                          ),
                        ),
                        NouveauFilterGroupData(
                          label: '类型',
                          options: [
                            for (final opt in _typeOptions)
                              NouveauFilterOption(
                                value: opt.value,
                                label: opt.label,
                              ),
                          ],
                          selectedValues: {
                            if (_filter.type.isNotEmpty) _filter.type,
                          },
                          onToggle: (value) => _toggleFilter(
                            _filter.copyWith(
                              type: _filter.type == value ? '' : value,
                            ),
                          ),
                        ),
                        NouveauFilterGroupData(
                          label: '状态',
                          options: [
                            for (final opt in _statusOptions)
                              NouveauFilterOption(
                                value: opt.value,
                                label: opt.label,
                              ),
                          ],
                          selectedValues: {
                            if (_filter.status.isNotEmpty) _filter.status,
                          },
                          onToggle: (value) => _toggleFilter(
                            _filter.copyWith(
                              status: _filter.status == value ? '' : value,
                            ),
                          ),
                        ),
                        NouveauFilterGroupData(
                          label: '题材',
                          options: [
                            for (final genre in _genreOptions)
                              NouveauFilterOption(value: genre, label: genre),
                          ],
                          selectedValues: _filter.genres,
                          onToggle: (genre) {
                            final nextGenres = Set<String>.from(_filter.genres);
                            if (!nextGenres.add(genre)) {
                              nextGenres.remove(genre);
                            }
                            _toggleFilter(_filter.copyWith(genres: nextGenres));
                          },
                        ),
                        if (rules.length > 1)
                          NouveauFilterGroupData(
                            label: '规则源',
                            optionIcon: Icons.extension_rounded,
                            options: [
                              for (var i = 0; i < rules.length; i++)
                                NouveauFilterOption(
                                  value: '$i',
                                  label: rules[i].name,
                                ),
                            ],
                            selectedValues: {'$activeRuleIndex'},
                            onToggle: (value) {
                              final idx = int.tryParse(value);
                              if (idx != null) _selectRule(idx);
                            },
                          ),
                      ],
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
      return const NouveauPosterGridSkeleton();
    }

    if (_results.isEmpty) {
      final hasConstraints =
          _filter.hasActiveFilters || _queryController.text.trim().isNotEmpty;
      return NouveauCrestEmptyState(
        title: '未找到匹配番剧',
        bottomPadding: 112,
        actionIcon: Icons.restart_alt_rounded,
        actionLabel: hasConstraints ? '重置筛选' : null,
        onAction: hasConstraints ? () => _resetFilters(clearQuery: true) : null,
        secondaryAction: true,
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
