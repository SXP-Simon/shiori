import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/home_recommendations.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/home_catalog.dart';
import 'package:shiori/state/home_selection.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/spotlight.dart';
import 'package:shiori/ui/bangumi/up_next.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/home_recommendation_sheet.dart';
import 'package:shiori_recommend/shiori_recommend.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.onNavigateTab,
    this.onSearch,
    this.today,
    this.mainland = false,
    this.offlineNotice,
  });

  final AppController controller;
  final VoidCallback? onNavigateTab;
  final VoidCallback? onSearch;
  final DateTime? today;
  final bool mainland;
  final Widget? offlineNotice;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

enum _Tray { season, trending, updates, allTime }

enum _BangumiShortcut { upNext, ranking, releases, offline }

class _HomeScreenState extends State<HomeScreen> {
  final _random = math.Random();
  late final _scroll = ScrollController()..addListener(_onScroll);
  final Map<String, BuildContext> _cardContexts = {};
  AppController get app => widget.controller;
  bool get mainland => widget.mainland;
  ViewingMode get mode => mainland ? ViewingMode.mainland : ViewingMode.english;
  DateTime get day => widget.today ?? bangumiDay(DateTime.now()).date;
  late HomeSelection _selection;
  Object? _scope, _sources, _preferences, _archive;
  _Tray? _tray;
  String _audio = 'ALL';
  int _roll = 0;
  bool _appending = false;
  bool _exposureCheckPending = false;

  @override
  void dispose() {
    _cardContexts.clear();
    _scroll.dispose();
    super.dispose();
  }

  HomeSelection _newSelection() => HomeSelection(app, mode, day, _random);

  void _sync() {
    final catalog = app.homeCatalog;
    final scope = (
      app,
      mode,
      day,
      app.useBangumi,
      app.useBangumi ? app.bangumi.epoch : app.aniListSession.epoch,
      app.anilistAutoSync,
      app.personalizeHome,
    );
    final sources = (
      mainland ? app.catalog.calendar : app.homeFeed,
      mainland ? app.catalog.trending : null,
      catalog.bangumiSeason,
      catalog.englishSeason,
      app.hiddenRecommendations,
    );
    final archive = (catalog.bangumiArchive, catalog.englishArchive);
    final preferences = (
      catalog.metadata,
      catalog.recent,
      app.preferredAudio,
      app.libraryRevision,
      app.recommendationFlavor,
      app.tasteRevision,
      app.useBangumi ? app.bangumi.collectionRevision : 0,
    );
    if (_scope == scope &&
        _sources == sources &&
        _preferences == preferences &&
        _archive == archive) {
      return;
    }
    final changed = _scope != scope;
    final next = _newSelection();
    if (changed) {
      _tray = null;
      _audio = 'ALL';
    }
    // A returning network response must never move an existing scroll
    // target. Continue from this exact prefix on the next append.
    final scrolling = _scroll.hasClients && _scroll.offset > 0;
    final newPage = _archive != archive && _sources == sources;
    if (!changed &&
        !_selection.empty &&
        ((scrolling && _selection.seasonalBanner) ||
            newPage ||
            _appending ||
            next.samePool(_selection))) {
      next.preserve(
        _selection,
        refreshPicks: !scrolling && !_appending && preferences != _preferences,
      );
      if (newPage &&
          !_appending &&
          (next.picks.isEmpty ||
              scrolling && _scroll.position.extentAfter < 520)) {
        next.append();
      }
    } else {
      next.start();
    }
    _selection = next;
    _sources = sources;
    _archive = archive;
    _preferences = preferences;
    _scope = scope;
    _scheduleViewportExposureCheck();
  }

  void _onScroll() {
    _nearBottom();
    _scheduleViewportExposureCheck();
  }

  void _registerCardContext(String id, BuildContext ctx) {
    _cardContexts[id] = ctx;
  }

  void _unregisterCardContext(String id, BuildContext ctx) {
    if (identical(_cardContexts[id], ctx)) {
      _cardContexts.remove(id);
    }
  }

  void _scheduleViewportExposureCheck() {
    if (_exposureCheckPending ||
        !app.personalizeHome ||
        _selection.picks.isEmpty) {
      return;
    }
    _exposureCheckPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _exposureCheckPending = false;
      if (!mounted ||
          !app.personalizeHome ||
          ModalRoute.of(context)?.isCurrent == false ||
          !_scroll.hasClients ||
          _cardContexts.isEmpty) {
        return;
      }
      final viewportObject = _scroll.position.context.storageContext
          .findRenderObject();
      if (viewportObject is! RenderBox || !viewportObject.attached) return;
      final viewportOrigin = viewportObject.localToGlobal(Offset.zero);
      final viewportTop = viewportOrigin.dy;
      final viewportBottom = viewportTop + viewportObject.size.height;
      final byId = {for (final item in _selection.picks) item.id: item};
      final visible = <RecommendCandidate>[];
      for (final entry in _cardContexts.entries.toList(growable: false)) {
        final ctx = entry.value;
        if (!ctx.mounted) {
          _cardContexts.remove(entry.key);
          continue;
        }
        final box = ctx.findRenderObject();
        if (box is! RenderBox || !box.attached || !box.hasSize) continue;
        final cardHeight = box.size.height;
        if (cardHeight <= 0) continue;
        final top = box.localToGlobal(Offset.zero).dy;
        final bottom = top + cardHeight;
        final overlap =
            math.min(bottom, viewportBottom) - math.max(top, viewportTop);
        if (overlap >= cardHeight * 0.55) {
          final match = byId[entry.key];
          if (match != null) visible.add(match.candidate);
        }
      }
      if (visible.isNotEmpty) {
        app.recordHomeExposures(visible);
      }
    });
  }

  void _shuffle() {
    setState(() {
      _selection.start(shuffle: true);
      _roll++;
    });
    app.homeCatalog.primeArchive();
    _scheduleViewportExposureCheck();
  }

  Future<void> _refresh() async {
    _shuffle();
    await app.refreshHome();
  }

  void _nearBottom() {
    if (_scroll.offset <= 0 || _appending || app.homeCatalog.failedMore) {
      return;
    }
    if (_scroll.position.extentAfter > 520) {
      if (_scroll.offset > 180) app.homeCatalog.primeArchive();
      return;
    }
    unawaited(_append());
  }

  Future<void> _append() async {
    if (_appending) return;
    final archive = app.homeCatalog;
    final scope = _scope;
    final available = _selection.canAppend;
    if (!available && !archive.hasMore) return;
    _appending = true;
    try {
      if (available) setState(() => _selection.append());
      if (archive.hasMore &&
          (archive.failedMore ||
              archive.bangumiArchive.isEmpty &&
                  archive.englishArchive.isEmpty ||
              !_selection.canAppend)) {
        await archive.more();
        if (!mounted || scope != _scope) return;
        _sync();
        if (!available && _selection.canAppend) {
          setState(() => _selection.append());
        }
      }
    } finally {
      _appending = false;
    }
  }

  void _detail(HomeCandidate item, {bool recommended = false}) {
    if (recommended) {
      app.recordHomeClick(
        item.candidate,
        driver: _selection.breakdownFor(item.id)?.dominantComponent,
      );
    }
    if (item.subject case final subject?) {
      openBgmSubject(context, app, subject);
    } else if (item.aniList case final media?) {
      openAniListRef(context, app, media.ref);
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailScreen(
            controller: app,
            infoUrl: item.card.infoUrl.isEmpty
                ? '${NineAnimeClient.baseUrl}/info/${item.card.slug}'
                : item.card.infoUrl,
            initialItem: item.card,
          ),
        ),
      );
    }
  }

  void _watch(HomeCandidate item, {bool recommended = false}) {
    if (recommended) {
      app.recordHomeClick(
        item.candidate,
        driver: _selection.breakdownFor(item.id)?.dominantComponent,
      );
    }
    if (item.aniList case final media?) {
      pushAniListPage(
        context,
        NouveauPage(
          body: SafeArea(
            bottom: false,
            child: DiscoverScreen(
              controller: app,
              showBackButton: true,
              initialQuery: media.bestTitle,
              aniListOrigin: (id: media.id, malId: media.idMal),
            ),
          ),
        ),
      );
      return;
    }
    final card = item.card;
    if (card.directWatchUrl.trim().isEmpty) {
      return _detail(item, recommended: false);
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TheaterScreen(
          controller: app,
          watchUrl: card.directWatchUrl,
          infoUrl: card.infoUrl,
          initialAudio: app.preferredAudio,
        ),
      ),
    );
  }

  void _explore() {
    if (mainland || app.useBangumi) {
      openBangumiSearch(context, app, focus: false);
    } else {
      pushAniListPage(
        context,
        AniListPageScaffold(
          title: context.tr('探索 AniList', 'Discover on AniList'),
          child: AniListDiscover(
            controller: app,
            initialSection: 'this-season',
          ),
        ),
      );
    }
  }

  void _all(_Tray tray) {
    final period = _selection.period;
    if (mainland) {
      if (tray == _Tray.season) {
        openBangumiSearch(
          context,
          app,
          focus: false,
          sort: 'heat',
          year: period.startYear,
          season: period.season!.index + 1,
        );
      } else {
        openBangumiSearch(
          context,
          app,
          focus: false,
          sort: tray == _Tray.trending ? 'trend' : 'rank',
        );
      }
      return;
    }
    if (tray == _Tray.season &&
        app.homeCatalog.englishSeason.isEmpty &&
        !app.useBangumi) {
      _explore();
      return;
    }
    final filter = switch (tray) {
      _Tray.season => HomeCatalog.seasonFilter(period),
      _Tray.trending => const BrowseFilter(sort: 'popularity'),
      _Tray.allTime => const BrowseFilter(sort: 'rating'),
      _Tray.updates => BrowseFilter(
        sort: 'latest',
        language: _audio == 'ALL' ? '' : _audio.toLowerCase(),
      ),
    };
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NouveauPage(
          body: SafeArea(
            bottom: false,
            child: DiscoverScreen(
              controller: app,
              showBackButton: true,
              initialFilter: filter,
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(double width) {
    final showBrand =
        MediaQuery.sizeOf(context).width < NouveauAdaptiveShell.railBreakpoint;
    final label = mainland || app.useBangumi
        ? context.tr('探索 Bangumi', 'Explore Bangumi')
        : context.tr('探索 AniList', 'Discover on AniList');
    final compact =
        width < 335 || MediaQuery.textScalerOf(context).scale(14) > 19;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 9),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: showBrand
                  ? ViewingBrand(controller: app)
                  : Text(
                      context.tr('发现', 'Discover'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
            ),
          ),
          if (compact)
            NouveauIconButton(
              tooltip: label,
              icon: const Icon(Icons.explore_outlined),
              onPressed: _explore,
            )
          else
            NouveauTooltip(
              message: label,
              child: NouveauButton(
                variant: NouveauButtonVariant.text,
                icon: const Icon(Icons.explore_outlined, size: 20),
                label: Text(context.tr('探索', 'Explore')),
                onPressed: _explore,
              ),
            ),
          if (mainland)
            NouveauIconButton(
              tooltip: context.tr('追番动漫源', 'Playback sources'),
              icon: const Icon(Icons.dynamic_feed_rounded),
              onPressed: () => openSources(context, app),
            ),
          if (widget.onNavigateTab != null)
            NouveauIconButton(
              tooltip: context.tr('观看历史', 'Watch history'),
              onPressed: widget.onNavigateTab,
              icon: const Icon(Icons.history_rounded),
            ),
          if (widget.onSearch != null)
            NouveauIconButton(
              tonal: true,
              tooltip: context.tr('搜索番剧', 'Search anime'),
              onPressed: widget.onSearch,
              icon: const Icon(Icons.search_rounded),
            ),
        ],
      ),
    );
  }

  Widget _hero(double width) {
    final items = _selection.spotlight;
    final period = _selection.period;
    final label = _selection.seasonalBanner
        ? context.tr(
            '${period.startMonth} 月新番',
            '${period.season!.label(chinese: false)} ${period.startYear}',
          )
        : null;
    if (mainland) {
      return BangumiSpotlight(
        key: ValueKey(_roll),
        app: app,
        items: [for (final item in items) item.subject!],
        fromChart: label == null && _selection.trending.isNotEmpty,
        seasonLabel: label,
      );
    }
    if (items.isEmpty) return const NouveauHomeSkeleton.spotlight();
    NouveauHeroSlide slide(HomeCandidate item) {
      final card = item.card;
      final counts = [
        if (card.subCount > 0) 'SUB ${card.subCount}',
        if (card.dubCount > 0) 'DUB ${card.dubCount}',
      ].join(' / ');
      return NouveauHeroSlide(
        subtitle: card.jpTitle.isEmpty || card.jpTitle == card.enTitle
            ? null
            : app.titleLanguage == TitleLanguage.jp
            ? card.enTitle
            : card.jpTitle,
        title: card.titleFor(app.titleLanguage),
        backdropUrl: item.banner.isEmpty ? card.backdropUrl : item.banner,
        posterUrl: card.posterUrl,
        badgeText: [
          label ?? context.tr('精选推荐', 'Featured'),
          if (counts.isNotEmpty)
            counts
          else if (card.latestEp.isNotEmpty)
            card.latestEp,
        ].join(' · '),
        compactBadgeText: label ?? counts,
      );
    }

    return NouveauHeroSpotlightCarousel(
      key: ValueKey('home-spotlight-$_roll'),
      slides: items.map(slide).toList(),
      primaryActionLabel: items.any((item) => item.aniList != null)
          ? context.tr('搜索片源', 'Find a source')
          : null,
      height: NouveauPosterLayout.spotlightHeight(
        width,
        textScaler: MediaQuery.textScalerOf(context),
      ),
      onWatch: (i) => _watch(items[i]),
      onDetail: (i) => _detail(items[i]),
    );
  }

  Widget _poster(HomeCandidate item, double width, {bool recommended = false}) {
    final card = item.card;
    final subject = item.subject;
    final title = subject == null
        ? card.titleFor(app.titleLanguage)
        : bgmTitle(app, subject);
    return NouveauPosterCard(
      key: ValueKey(recommended ? 'recommended-${item.id}' : item.id),
      title: title,
      posterUrl: subject == null
          ? card.posterUrl
          : bangumiCoverAt(
              card.posterUrl,
              width *
                  math.max(1.5, MediaQuery.devicePixelRatioOf(context) * 1.2),
            ),
      fallbackUrl: subject == null ? card.backdropUrl : card.posterUrl,
      subCount: card.subCount,
      dubCount: card.dubCount,
      badgeFallback: subject == null
          ? card.latestEp
          : subject.score > 0
          ? '★ ${subject.score.toStringAsFixed(1)}'
          : subject.platform,
      onTap: () => _detail(item, recommended: recommended),
      secondaryActionLabel: recommended
          ? context.tr('推荐偏好', 'Recommendation preferences')
          : null,
      onSecondaryAction: recommended
          ? () => showHomeRecommendationSheet(
              context,
              app,
              id: item.id,
              title: title,
              candidate: item,
              breakdown: _selection.breakdownFor(item.id),
              portraitBuilder: () => _selection.buildPortrait(),
            )
          : null,
    );
  }

  Widget _shelf(double padding, bool loading) {
    final categories = <_Tray, String>{
      if (_selection.season.isNotEmpty || loading)
        _Tray.season: context.tr('当季新番', 'This season'),
      if (_selection.trending.isNotEmpty)
        _Tray.trending: mainland
            ? context.tr('热门番剧', 'Trending')
            : context.tr('本周热门', 'This week'),
      if (_selection.updates.isNotEmpty || !mainland && loading)
        _Tray.updates: mainland
            ? app.catalog.bundledWeek
                  ? context.tr('内置放送表', 'Local schedule')
                  : context.tr('今日放送', 'Airing today')
            : context.tr('最新更新', 'Latest updates'),
      if (_selection.allTime.isNotEmpty)
        _Tray.allTime: context.tr('总榜', 'All time'),
    };
    if (categories.isEmpty) return const SizedBox.shrink();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final active = categories.containsKey(_tray)
        ? _tray!
        : _selection.season.isEmpty && _selection.updates.isNotEmpty
        ? _Tray.updates
        : categories.keys.first;
    final isFresh = active == _Tray.updates && !mainland;
    final items = switch (active) {
      _Tray.season => _selection.season,
      _Tray.trending => _selection.trending,
      _Tray.allTime => _selection.allTime,
      _Tray.updates =>
        _selection.updates
            .where(
              (r) =>
                  !isFresh ||
                  _audio == 'ALL' ||
                  (_audio == 'SUB' ? r.card.subCount > 0 : r.card.dubCount > 0),
            )
            .toList(),
    };
    final width = screenWidth >= 780 ? 152.0 : 112.0;
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            screenWidth <= 340 && padding > 12 ? 12 : padding,
            8,
            screenWidth <= 340 && padding > 12 ? 12 : padding,
            6,
          ),
          child: _shelfHeading(categories, active, loading),
        ),
        if (isFresh)
          Padding(
            padding: EdgeInsets.fromLTRB(padding, 0, padding, 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: PrismSegmentedPill<String>(
                compact: true,
                selected: _audio,
                onChanged: (value) => setState(() => _audio = value),
                options: [
                  PillOption(value: 'ALL', label: context.tr('全部', 'All')),
                  PillOption(value: 'SUB', label: context.tr('字幕', 'Sub')),
                  PillOption(value: 'DUB', label: context.tr('配音', 'Dub')),
                ],
              ),
            ),
          ),
        if (items.isEmpty && !loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(context.tr('当前筛选暂无更新', 'No updates for this filter')),
          )
        else
          SizedBox(
            height: width / .67 + NouveauPosterLayout.captionHeight(context),
            child: NouveauDragScroll(
              child: ListView.separated(
                key: ValueKey((active, _audio, _roll)),
                padding: EdgeInsets.symmetric(horizontal: padding),
                scrollDirection: Axis.horizontal,
                primary: false,
                cacheExtent: 280,
                addAutomaticKeepAlives: false,
                itemCount: items.isEmpty ? 6 : items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) => SizedBox(
                  width: width,
                  child: items.isEmpty
                      ? NouveauPosterSkeleton(index: i)
                      : _poster(items[i], width),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _shelfHeading(
    Map<_Tray, String> categories,
    _Tray active,
    bool loading,
  ) => NouveauHeadingBar<_Tray, _BangumiShortcut>(
    options: categories,
    selected: active,
    onSelect: (value) => setState(() => _tray = value),
    shortLabels: {
      if (mainland) ...{
        _Tray.season: context.tr('新番', 'Season'),
        _Tray.trending: context.tr('热门', 'Trending'),
        _Tray.updates: app.catalog.bundledWeek
            ? context.tr('内置', 'Local')
            : context.tr('今日', 'Today'),
      } else if (!context.isChinese && categories.length >= 3) ...{
        _Tray.season: 'Season',
        _Tray.trending: 'Weekly',
        _Tray.updates: 'Latest',
        _Tray.allTime: 'All time',
      },
    },
    actions: mainland && !loading ? _shortcuts() : const [],
    actionsTooltip: context.tr('Bangumi 快捷入口', 'Bangumi shortcuts'),
    onAction: _openShortcut,
    onViewAll: _all,
    trailingLabels: {
      if (mainland && categories.containsKey(_Tray.updates))
        _Tray.updates: '${bgmWeekday(context, day.weekday)} · JST',
    },
  );

  List<NouveauMenuItem<_BangumiShortcut>> _shortcuts() => [
    if (_selection.watching)
      NouveauMenuItem(
        value: _BangumiShortcut.upNext,
        label: context.tr('追番更新', 'Up next'),
        icon: Icons.upcoming_rounded,
      ),
    NouveauMenuItem(
      value: _BangumiShortcut.ranking,
      label: context.tr('排行榜', 'Top rated'),
      icon: Icons.leaderboard_outlined,
    ),
    NouveauMenuItem(
      value: _BangumiShortcut.releases,
      label: context.tr('新作', 'New releases'),
      icon: Icons.calendar_month_rounded,
    ),
    NouveauMenuItem(
      value: _BangumiShortcut.offline,
      label: context.tr('离线番库', 'Offline catalog'),
      icon: Icons.offline_bolt_outlined,
    ),
  ];

  void _openShortcut(_BangumiShortcut shortcut) {
    switch (shortcut) {
      case _BangumiShortcut.upNext:
        pushBgm<void>(context, BgmUpNextPage(app: app));
      case _BangumiShortcut.ranking:
        _all(_Tray.allTime);
      case _BangumiShortcut.releases:
        openBangumiSearch(
          context,
          app,
          focus: false,
          year: day.year,
          sort: 'date',
        );
      case _BangumiShortcut.offline:
        openBangumiSearch(context, app, offline: true);
    }
  }

  Widget _empty(double padding) => NouveauCrestEmptyState.sliver(
    title: mainland
        ? context.tr('现在可以查离线番库', 'Explore the offline catalog')
        : context.tr('暂时无法加载首页内容', 'Could not load the home feed'),
    actionIcon: mainland ? Icons.manage_search_rounded : Icons.refresh_rounded,
    actionLabel: mainland
        ? context.tr('查找动画', 'Browse anime')
        : context.tr('重新加载', 'Retry'),
    onAction: mainland
        ? () => openBangumiSearch(context, app, offline: true)
        : app.refreshHome,
    bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
    horizontalPadding: padding,
    footer: mainland
        ? NouveauActionButtons<_BangumiShortcut>(
            alignment: WrapAlignment.center,
            items: _shortcuts(),
            onSelect: _openShortcut,
          )
        : Wrap(
            alignment: WrapAlignment.center,
            children: [
              NouveauButton(
                variant: NouveauButtonVariant.text,
                onPressed: () => showViewingPreferences(context, app),
                icon: const Icon(Icons.swap_horiz_rounded),
                label: Text(context.tr('切换追番模式', 'Switch viewing mode')),
              ),
              NouveauButton(
                variant: NouveauButtonVariant.text,
                onPressed: () => openConnections(context, app),
                icon: const Icon(Icons.network_check_rounded),
                label: Text(context.tr('连接与诊断', 'Connections')),
              ),
            ],
          ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      app,
      app.homeCatalog,
      if (mainland) app.catalog,
      if (app.useBangumi || mainland) app.bangumi,
    ]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, constraints) {
        _sync();
        final layout = NouveauPosterLayout.of(context, constraints.maxWidth);
        final padding = layout.padding;
        final width = layout.contentWidth;
        final extra = app.homeCatalog;
        final loading =
            _selection.empty &&
            ((mainland ? app.catalog.loading : app.homeLoading) ||
                extra.loading);
        final rows = _selection.picks;
        final empty = !loading && _selection.empty;
        Widget block(Widget child, {bool inset = true}) => SliverToBoxAdapter(
          child: inset
              ? Padding(
                  padding: EdgeInsets.symmetric(horizontal: padding),
                  child: child,
                )
              : child,
        );
        return NouveauRefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(
            key: const ValueKey('home-content'),
            controller: _scroll,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              block(_header(width)),
              if (mainland &&
                  app.catalog.offline &&
                  widget.offlineNotice != null)
                block(widget.offlineNotice!),
              if (!mainland && app.homeError != null && !_selection.empty)
                block(
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: NouveauNoticeBanner(
                      showLeading: false,
                      message: context.tr(
                        '无法刷新首页，正在显示上次内容',
                        'Could not refresh Home. Showing previous content.',
                      ),
                      actionTooltip: context.tr('重试', 'Retry'),
                      onTap: app.refreshHome,
                    ),
                  ),
                ),
              if (loading || _selection.spotlight.isNotEmpty)
                block(RepaintBoundary(child: _hero(width))),
              if (empty)
                _empty(padding)
              else
                block(_shelf(padding, loading), inset: false),
              if (rows.isNotEmpty ||
                  !_selection.empty &&
                      (extra.hasMore ||
                          app.hiddenRecommendations.isNotEmpty)) ...[
                block(
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: PrismSectionHeader(
                      title: app.personalizeHome
                          ? context.tr('猜你喜欢', 'For you')
                          : context.tr('随便看看', 'Discover more'),
                      icon: Icons.auto_awesome_rounded,
                      trailing: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          NouveauIconButton(
                            tooltip: context.tr(
                              '推荐偏好',
                              'Recommendation preferences',
                            ),
                            onPressed: () => showHomeRecommendationSheet(
                              context,
                              app,
                              portraitBuilder: () => _selection.buildPortrait(),
                            ),
                            icon: const Icon(Icons.tune_rounded, size: 20),
                          ),
                          NouveauButton(
                            variant: NouveauButtonVariant.text,
                            key: const ValueKey('home-shuffle'),
                            onPressed: _shuffle,
                            icon: const Icon(Icons.shuffle_rounded, size: 18),
                            label: Text(context.tr('换一批', 'Shuffle')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: padding),
                  sliver: SliverGrid.builder(
                    gridDelegate: layout.grid,
                    addAutomaticKeepAlives: false,
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final item = rows[i];
                      return _TrackedPosterTile(
                        id: item.id,
                        onRegister: _registerCardContext,
                        onUnregister: _unregisterCardContext,
                        child: _poster(
                          item,
                          layout.cardWidth,
                          recommended: true,
                        ),
                      );
                    },
                  ),
                ),
                if (extra.loadingMore)
                  block(
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: NouveauSpinner(size: 20),
                      ),
                    ),
                  )
                else if (extra.failedMore ||
                    extra.hasMore ||
                    _selection.canAppend)
                  block(
                    Center(
                      child: NouveauButton(
                        variant: NouveauButtonVariant.text,
                        onPressed: _append,
                        icon: Icon(
                          extra.failedMore
                              ? Icons.refresh_rounded
                              : Icons.expand_more_rounded,
                        ),
                        label: Text(
                          extra.failedMore
                              ? context.tr(
                                  '加载失败，点按重试',
                                  'Could not load more. Retry',
                                )
                              : context.tr('更多推荐', 'More recommendations'),
                        ),
                      ),
                    ),
                  ),
              ],
              if (!empty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: NouveauAdaptiveShell.scrollPaddingOf(context),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _TrackedPosterTile extends StatefulWidget {
  const _TrackedPosterTile({
    required this.id,
    required this.onRegister,
    required this.onUnregister,
    required this.child,
  });

  final String id;
  final void Function(String id, BuildContext context) onRegister;
  final void Function(String id, BuildContext context) onUnregister;
  final Widget child;

  @override
  State<_TrackedPosterTile> createState() => _TrackedPosterTileState();
}

class _TrackedPosterTileState extends State<_TrackedPosterTile> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.onRegister(widget.id, context);
  }

  @override
  void didUpdateWidget(covariant _TrackedPosterTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      oldWidget.onUnregister(oldWidget.id, context);
    }
    widget.onRegister(widget.id, context);
  }

  @override
  void dispose() {
    widget.onUnregister(widget.id, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
