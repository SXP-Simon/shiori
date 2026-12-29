import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/ui/bangumi/routes.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/discover.dart' show AniListSearchNotice;
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/scene_search_screen.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    required this.controller,
    this.searchFocus,
    this.showBackButton = false,
    this.initialQuery = '',
    this.initialFilter = const BrowseFilter(),
    this.aniListOrigin,
  });

  final AppController controller;
  final FocusNode? searchFocus;
  final bool showBackButton;
  final String initialQuery;
  final BrowseFilter initialFilter;
  final ({int id, int? malId})? aniListOrigin;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

enum _SearchFailure { refresh, append }

typedef _SearchSelection = ({
  String? query,
  BrowseFilter filter,
  KazumiRule? rule,
});

class _DiscoverScreenState extends State<DiscoverScreen>
    with SingleTickerProviderStateMixin {
  static const List<({String label, String value})> _audioOptions = [
    (label: 'SUB', value: 'sub'),
    (label: 'DUB', value: 'dub'),
  ];

  List<({String label, String value})> get _typeOptions => [
    (label: 'TV', value: 'tv'),
    (label: context.tr('剧场版', 'Movie'), value: 'movie'),
    (label: 'OVA', value: 'ova'),
    (label: 'ONA', value: 'ona'),
  ];

  List<({String label, String value})> get _statusOptions => [
    (label: context.tr('连载中', 'Airing'), value: 'airing'),
    (label: context.tr('已完结', 'Finished'), value: 'completed'),
  ];

  // Always submit the source's genre key, regardless of the interface language.
  static const _genreOptions = {
    'Action': '动作',
    'Adventure': '冒险',
    'Comedy': '喜剧',
    'Drama': '剧情',
    'Fantasy': '奇幻',
    'Isekai': '异世界',
    'Mystery': '悬疑',
    'Romance': '恋爱',
    'Sci-Fi': '科幻',
    'Slice of Life': '日常',
  };

  final TextEditingController _queryController = TextEditingController();
  late AniListSearchInput _input;
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _diceController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
  );

  Timer? _debounce;
  late BrowseFilter _filter = widget.initialFilter;
  bool _filtersOpen = false;
  bool _loading = false;
  bool _loadingMore = false;
  _SearchFailure? _failure;
  _SearchSelection? _displayed;
  KazumiRule? _activeRule;
  bool _hasMore = true;
  bool _pickingRandom = false;
  int _page = 1;
  int _requestToken = 0;

  final _results = <AnimeCardItem>[];
  final _seenInfoUrls = <String>{};
  String? _bridgedFromQuery;
  String? _bridgedToQuery;

  int get _activeFilterCount {
    var count = 0;
    if (_filter.season.isNotEmpty || _filter.year.isNotEmpty) count++;
    if (_filter.sort.isNotEmpty) count++;
    if (_filter.language.isNotEmpty) count++;
    if (_filter.type.isNotEmpty) count++;
    if (_filter.status.isNotEmpty) count++;
    count += _filter.genres.length;
    return count;
  }

  String? _seasonLabel(BuildContext context) {
    final season = AnimeSeason.values
        .where((s) => s.aniListName == _filter.season)
        .firstOrNull;
    if (season != null && _filter.year.isNotEmpty) {
      return context.tr(
        '${_filter.year} 年 ${season.startMonth} 月新番',
        '${season.label(chinese: false)} ${_filter.year}',
      );
    }
    return null;
  }

  String _heading(BuildContext context) =>
      _seasonLabel(context) ??
      switch (_filter.sort) {
        'popularity' => context.tr('人气榜', 'Popular'),
        'rating' => context.tr('评分榜', 'Top rated'),
        'latest' => context.tr('最新更新', 'Latest updates'),
        _ => context.tr('探索番剧', 'Discover anime'),
      };

  @override
  void initState() {
    super.initState();
    _input = AniListSearchInput.parse(widget.initialQuery);
    if (!_input.sensitive) _queryController.text = widget.initialQuery.trim();
    _activeRule = widget.controller.activeRule;
    widget.controller.addListener(_sourceChanged);
    _scrollController.addListener(_onScroll);
    _fetch(reset: true);
  }

  @override
  void didUpdateWidget(covariant DiscoverScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller.removeListener(_sourceChanged);
      _activeRule = widget.controller.activeRule;
      widget.controller.addListener(_sourceChanged);
      _stopSourceSearch();
      _debounce?.cancel();
      _fetch(reset: true);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_sourceChanged);
    _diceController.dispose();
    _queryController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading ||
        _loadingMore ||
        !_hasMore ||
        _failure != null ||
        (_debounce?.isActive ?? false)) {
      return;
    }
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      _fetch(reset: false);
    }
  }

  void _onQueryChanged(String value) {
    final previous = _input.keyword;
    _input = AniListSearchInput.parse(value);
    if (_input.keyword != null && _input.keyword == previous) return;
    // Keep the current grid steady while typing. A tap still belongs to
    // the displayed search, even when the next request is in flight.
    _requestToken++;
    _debounce?.cancel();
    if (_input.keyword == null) {
      if (_input.sensitive) _queryController.clear();
      setState(_stopSourceSearch);
      return;
    }
    setState(() {
      _failure = null;
      _loadingMore = false;
      _loading = true;
    });
    _debounce = Timer(const Duration(milliseconds: 320), () {
      _fetch(reset: true);
    });
  }

  void _submitQuery() {
    _debounce?.cancel();
    if (_input.keyword == null) {
      _requestToken++;
      FocusScope.of(context).unfocus();
      setState(_stopSourceSearch);
      final bgm = BangumiLink.fromText(_queryController.text);
      if (bgm != null) {
        pushAniListPage(context, bangumiPage(widget.controller, bgm));
        return;
      }
      final link = _input.link;
      if (link != null) {
        pushAniListPage(context, aniListLinkPage(widget.controller, link));
      }
      return;
    }
    _fetch(reset: true);
  }

  void _clearResults() {
    _results.clear();
    _seenInfoUrls.clear();
  }

  void _stopSourceSearch() {
    _clearResults();
    _displayed = null;
    _failure = null;
    _loading = _loadingMore = _hasMore = false;
  }

  void _clearQuery() {
    _queryController.clear();
    _input = AniListSearchInput.parse('');
    _debounce?.cancel();
    _fetch(reset: true);
  }

  void _resetFilters({bool clearQuery = false}) {
    if (clearQuery) {
      _queryController.clear();
      _input = AniListSearchInput.parse('');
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

  void _selectRule(int index) => widget.controller.selectRule(index);

  void _sourceChanged() {
    final rule = widget.controller.activeRule;
    if (rule == _activeRule) return;
    _activeRule = rule;
    _debounce?.cancel();
    _fetch(reset: true);
  }

  // A chart opened from Home belongs to its built-in catalog. Keep the
  // viewer's chosen source for keyword searches, including on this route.
  bool get _homeListing =>
      widget.initialFilter.hasActiveFilters && _input.keyword == '';

  _SearchSelection get _selection =>
      (query: _input.keyword, filter: _filter, rule: _activeRule);

  Future<void> _fetch({required bool reset}) async {
    if (!reset && (_loading || _loadingMore || !_hasMore)) return;
    final token = ++_requestToken;
    final selection = _selection;
    final (:query, :filter, rule: activeRule) = selection;
    // Never pass AniList links (including private message IDs) to a source.
    if (query == null) {
      setState(_stopSourceSearch);
      return;
    }
    final changed = selection != _displayed;
    final restart = reset || changed;
    final targetPage = restart ? 1 : _page + 1;

    setState(() {
      // Cross-source and filter changes invalidate the cards immediately.
      // For a new keyword on the same source, replace the grid atomically.
      if (_displayed?.rule != activeRule || _displayed?.filter != filter) {
        _clearResults();
        _displayed = null;
        _hasMore = false;
      }
      _loading = restart;
      _loadingMore = !restart;
      _failure = null;
    });
    if (changed &&
        _scrollController.hasClients &&
        _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }

    try {
      if (restart) {
        _bridgedFromQuery = null;
        _bridgedToQuery = null;
      }
      List<AnimeCardItem> fetched;
      String? bridgedFrom;
      String? bridgedTo;
      final effectiveQuery =
          !restart &&
              _bridgedFromQuery == query &&
              _bridgedToQuery != null &&
              _bridgedToQuery!.isNotEmpty
          ? _bridgedToQuery!
          : query;

      final custom = !_homeListing && activeRule != null && !activeRule.builtIn;
      if (custom) {
        if (effectiveQuery.isEmpty) {
          fetched = const <AnimeCardItem>[];
        } else {
          final ruleItems = await widget.controller.ruleEngine.search(
            activeRule,
            effectiveQuery,
          );
          fetched = ruleItems.map(_mapRuleResult).toList();
        }
      } else if (effectiveQuery.isNotEmpty && !filter.hasActiveFilters) {
        fetched = await widget.controller.client.search(
          effectiveQuery,
          page: targetPage,
        );
      } else {
        fetched = await widget.controller.client.browse(
          filter.copyWith(query: effectiveQuery, page: targetPage),
        );
      }

      // CJK -> English local bridge: when searching the built-in English source
      // with Chinese/Japanese keywords returns 0 hits on page 1, look up the
      // local TitleIndex for an English title (or fall back to AniList by exact
      // aniListId for new-season gaps) and retry transparently.
      if (restart &&
          fetched.isEmpty &&
          query.isNotEmpty &&
          (activeRule == null || activeRule.builtIn) &&
          RegExp(r'[\u3040-\u30ff\u3400-\u9fff]').hasMatch(query)) {
        final localRows = await widget.controller.catalog.index.searchRows(
          query,
          limit: 8,
        );
        if (!mounted || token != _requestToken || selection != _selection) {
          return;
        }
        String translated = '';
        if (localRows.isNotEmpty) {
          final top = localRows.first;
          translated = top.bestEnglishTitle;
          // Option-1 runtime fallback: when the top local match carries an
          // exact AniList ID without a bundled English title yet, look up the
          // official English/Romaji title from AniList before falling back to
          // secondary partial matches (e.g. a sequel).
          if (translated.isEmpty && top.aniList != null && top.aniList! > 0) {
            try {
              final media = await widget.controller.anilist.fetchMedia(
                id: top.aniList,
                token: widget.controller.anilistToken.isNotEmpty
                    ? widget.controller.anilistToken
                    : null,
              );
              if (!mounted ||
                  token != _requestToken ||
                  selection != _selection) {
                return;
              }
              if (media != null) {
                final en = media.englishTitle.trim();
                final romaji = media.romajiTitle.trim();
                translated = en.isNotEmpty ? en : romaji;
              }
            } catch (_) {
              // Soft degradation on AniList 429 / weak network.
            }
          }
          if (translated.isEmpty) {
            for (final row in localRows.skip(1)) {
              final candidate = row.bestEnglishTitle;
              if (candidate.isNotEmpty) {
                translated = candidate;
                break;
              }
            }
          }
        }
        if (translated.isNotEmpty &&
            translated.toLowerCase() != query.toLowerCase()) {
          final retried = !filter.hasActiveFilters
              ? await widget.controller.client.search(translated, page: 1)
              : await widget.controller.client.browse(
                  filter.copyWith(query: translated, page: 1),
                );
          if (!mounted || token != _requestToken || selection != _selection) {
            return;
          }
          if (retried.isNotEmpty) {
            fetched = retried;
            bridgedFrom = query;
            bridgedTo = translated;
          }
        }
      }

      if (!mounted || token != _requestToken || selection != _selection) return;

      setState(() {
        if (restart) _clearResults();
        if (bridgedTo != null) {
          _bridgedFromQuery = bridgedFrom;
          _bridgedToQuery = bridgedTo;
        }
        _displayed = selection;
        final previousLength = _results.length;
        for (final item in fetched) {
          if (_seenInfoUrls.add(item.infoUrl)) _results.add(item);
        }
        _page = targetPage;
        // Some sources repeat the last page instead of returning an empty list.
        _hasMore = !custom && _results.length > previousLength;
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || token != _requestToken || selection != _selection) return;
      setState(() {
        if (changed) {
          _clearResults();
          _displayed = null;
          _hasMore = false;
        }
        _failure = restart ? _SearchFailure.refresh : _SearchFailure.append;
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
          builder: (_) =>
              AnimeDetailScreen(controller: widget.controller, infoUrl: url),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr(
                '暂时无法随机选片，请稍后再试',
                'Could not pick a random show. Try again later.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        _diceController.stop();
        _diceController.reset();
        setState(() => _pickingRandom = false);
      }
    }
  }

  void _openDetail(AnimeCardItem item) {
    if (_displayed?.rule != _activeRule || !_results.contains(item)) return;
    final origin =
        _displayed?.query ==
            AniListSearchInput.parse(widget.initialQuery).keyword
        ? widget.aniListOrigin
        : null;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailScreen(
          controller: widget.controller,
          infoUrl: item.infoUrl,
          initialItem: item,
          aniListOrigin: origin,
        ),
      ),
    );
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
            final headerPad = NouveauPosterLayout.inset(viewportWidth);
            final showTitle = constraints.maxHeight > 480;
            final wide = viewportWidth >= 760;

            return Column(
              children: [
                if (!wide && showTitle)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      widget.showBackButton
                          ? math.max(4.0, headerPad - 12)
                          : headerPad,
                      topInset + 16,
                      headerPad,
                      12,
                    ),
                    child: Row(
                      children: [
                        if (widget.showBackButton)
                          IconButton(
                            tooltip: MaterialLocalizations.of(
                              context,
                            ).backButtonTooltip,
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(Icons.arrow_back_rounded),
                          ),
                        Expanded(
                          child: PrismSectionHeader(
                            title: _heading(context),
                            large: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                // The heading disappears when the keyboard shortens the
                // viewport. Keep the same EditableText and IME connection.
                Padding(
                  key: const ValueKey('search-row'),
                  padding: EdgeInsets.fromLTRB(
                    headerPad,
                    !wide && showTitle ? 0 : topInset + (wide ? 24 : 10),
                    headerPad,
                    14,
                  ),
                  child: Row(
                    children: [
                      if (widget.showBackButton && (wide || !showTitle)) ...[
                        IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const SizedBox(width: 4),
                      ],
                      if (wide && showTitle) ...[
                        Expanded(
                          child: PrismSectionHeader(
                            title: _heading(context),
                            large: true,
                          ),
                        ),
                        const SizedBox(width: 24),
                      ],
                      Expanded(
                        key: const ValueKey('search-input'),
                        flex: wide ? 2 : 1,
                        child: NouveauSearchBar(
                          controller: _queryController,
                          leadingAction: SceneSearchButton(
                            controller: widget.controller,
                          ),
                          focusNode: widget.searchFocus,
                          hintText: context.tr(
                            '搜片名或粘贴 AniList 链接',
                            'Title or AniList link',
                          ),
                          onChanged: _onQueryChanged,
                          onSubmitted: (_) => _submitQuery(),
                          onClear: _clearQuery,
                          showFilterButton: true,
                          filtersHighlighted: filtersHighlighted,
                          activeFilterCount: activeCount,
                          onToggleFilters: () {
                            FocusScope.of(context).unfocus();
                            setState(() => _filtersOpen = !_filtersOpen);
                          },
                          trailingAction: NouveauGoldSpinActionButton(
                            icon: Icons.casino_rounded,
                            tooltip: context.tr('随机漫游', 'Pick a random show'),
                            onTap: _pickingRandom ? null : _openRandomAnime,
                            turns: _diceController,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(
                      0.0,
                      constraints.maxHeight - topInset - (wide ? 114 : 160),
                    ),
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    child: NouveauFilterPanel(
                      isOpen: _filtersOpen,
                      horizontalPadding: headerPad,
                      onReset: _filter.hasActiveFilters
                          ? () => _resetFilters()
                          : null,
                      groups: [
                        if (_seasonLabel(context) case final label?)
                          NouveauFilterGroupData(
                            label: context.tr('季度', 'Season'),
                            options: [
                              NouveauFilterOption(
                                value: 'season',
                                label: label,
                              ),
                            ],
                            selectedValues: const {'season'},
                            onToggle: (_) => _toggleFilter(
                              _filter.copyWith(year: '', season: ''),
                            ),
                          ),
                        if (widget.initialFilter.sort.isNotEmpty)
                          NouveauFilterGroupData(
                            label: context.tr('排序', 'Sort'),
                            options: [
                              NouveauFilterOption(
                                value: 'popularity',
                                label: context.tr('人气', 'Popularity'),
                              ),
                              NouveauFilterOption(
                                value: 'rating',
                                label: context.tr('评分', 'Rating'),
                              ),
                              NouveauFilterOption(
                                value: 'latest',
                                label: context.tr('最新', 'Latest'),
                              ),
                            ],
                            selectedValues: {_filter.sort},
                            onToggle: (sort) => _toggleFilter(
                              _filter.copyWith(
                                sort: _filter.sort == sort ? '' : sort,
                              ),
                            ),
                          ),
                        NouveauFilterGroupData(
                          label: context.tr('音轨', 'Audio'),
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
                          label: context.tr('类型', 'Format'),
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
                          label: context.tr('状态', 'Status'),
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
                          label: context.tr('题材', 'Genre'),
                          options: [
                            for (final genre in _genreOptions.entries)
                              NouveauFilterOption(
                                value: genre.key,
                                label: context.tr(genre.value, genre.key),
                              ),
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
                        if (rules.length > 1 && !_homeListing)
                          NouveauFilterGroupData(
                            label: context.tr('规则源', 'Source'),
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
                if (_bridgedToQuery case final bridged?)
                  Padding(
                    padding: EdgeInsets.fromLTRB(headerPad, 4, headerPad, 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: context.nouveau.scheme.secondaryContainer
                            .withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.translate_rounded,
                            size: 15,
                            color: context.nouveau.scheme.onSecondaryContainer,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              context.tr(
                                '已通过本地番库匹配英文名：$bridged',
                                'Matched English title locally: $bridged',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: context
                                        .nouveau
                                        .scheme
                                        .onSecondaryContainer,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildGridArea(context, lang),
                      if (_loading && _results.isNotEmpty)
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          child: Semantics(
                            container: true,
                            liveRegion: true,
                            label: context.tr(
                              '正在更新搜索结果',
                              'Updating search results',
                            ),
                            child: const RepaintBoundary(
                              child: NouveauStreamingShimmer(
                                height: 2,
                                emphasized: true,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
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

    if (_input.keyword == null &&
        BangumiLink.fromText(_queryController.text) != null) {
      return NouveauCrestEmptyState(
        title: context.tr('已识别 Bangumi 链接', 'Bangumi link detected'),
        actionIcon: Icons.open_in_new_rounded,
        actionLabel: context.tr('在 Shiori 中打开', 'Open in Shiori'),
        onAction: _submitQuery,
      );
    }
    if (_input.issue case final issue?) {
      return AniListSearchNotice(issue: issue, onReset: _clearQuery);
    }
    if (_input.link != null) {
      return NouveauCrestEmptyState(
        title: context.tr('已识别 AniList 链接', 'AniList link detected'),
        actionIcon: Icons.open_in_new_rounded,
        actionLabel: context.tr('在 Shiori 中打开', 'Open in Shiori'),
        onAction: _submitQuery,
      );
    }

    if (_loading && _results.isEmpty) {
      return const NouveauPosterGridSkeleton();
    }

    if (_failure != null && _results.isEmpty) {
      return NouveauCrestEmptyState(
        title: context.tr('暂时无法加载番剧', 'Could not load anime'),
        actionIcon: Icons.refresh_rounded,
        actionLabel: context.tr('重新加载', 'Retry'),
        onAction: () => _fetch(reset: true),
      );
    }
    if (_results.isEmpty) {
      final hasConstraints =
          _filter.hasActiveFilters || _queryController.text.trim().isNotEmpty;
      return NouveauCrestEmptyState(
        title: context.tr('未找到匹配番剧', 'No matching anime'),
        bottomPadding: 112,
        actionIcon: Icons.restart_alt_rounded,
        actionLabel: hasConstraints
            ? context.tr('重置筛选', 'Reset filters')
            : null,
        onAction: hasConstraints ? () => _resetFilters(clearQuery: true) : null,
        secondaryAction: true,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = NouveauPosterLayout.of(context, constraints.maxWidth);
        final hPad = layout.padding;
        return RefreshIndicator(
          color: palette.scheme.primary,
          backgroundColor: palette.scheme.surfaceContainerLow,
          onRefresh: () => _fetch(reset: true),
          child: CustomScrollView(
            controller: _scrollController,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              if (_failure == _SearchFailure.refresh)
                SliverToBoxAdapter(
                  child: _retryRow(
                    hPad,
                    context.tr(
                      '无法刷新，正在显示上次结果',
                      'Could not refresh. Showing previous results.',
                    ),
                    reset: true,
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 0),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      if (index >= _results.length) {
                        return NouveauPosterSkeleton(index: index);
                      }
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
                    childCount:
                        _results.length +
                        (_loadingMore ? layout.grid.crossAxisCount : 0),
                  ),
                  gridDelegate: layout.grid,
                ),
              ),
              if (_failure == _SearchFailure.append)
                SliverToBoxAdapter(
                  child: _retryRow(
                    hPad,
                    context.tr('无法加载更多番剧', 'Could not load more anime'),
                    reset: false,
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 112)),
            ],
          ),
        );
      },
    );
  }

  Widget _retryRow(double inset, String label, {required bool reset}) =>
      Padding(
        padding: EdgeInsets.symmetric(horizontal: inset, vertical: 8),
        child: PrismListRow(
          title: label,
          trailing: const Icon(Icons.refresh_rounded),
          onTap: () => _fetch(reset: reset),
        ),
      );
}
