import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mergeSort;
import 'package:flutter/material.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/account.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/bangumi/up_next.dart';
import 'package:shiori_ui/shiori_ui.dart';

enum _Pane { library, discover, favorites, stats, account }

class BangumiHub extends StatefulWidget {
  const BangumiHub({
    super.key,
    required this.controller,
    this.embedded = false,
  });
  final AppController controller;
  final bool embedded;
  @override
  State<BangumiHub> createState() => _BangumiHubState();
}

class _BangumiHubState extends State<BangumiHub> {
  AppController get app => widget.controller;
  BangumiSession get session => app.bangumi;
  late _Pane tab = widget.embedded
      ? (session.viewer != null || session.hasEntries
            ? _Pane.library
            : _Pane.discover)
      : _Pane.account;
  late final visited = <_Pane>{tab};
  late final NouveauPagerController _pager = NouveauPagerController(
    initialPage: tab.index,
  );
  late final NouveauPagerController _favPager = NouveauPagerController();
  bool characters = true;
  _Statistics? _stats;

  @override
  void dispose() {
    _pager.dispose();
    _favPager.dispose();
    super.dispose();
  }

  void _switch(_Pane next) {
    FocusScope.of(context).unfocus();
    setState(() {
      visited.add(next);
      tab = next;
    });
  }

  Widget _connection() => BangumiAccountCard(
    session: session,
    onProfile: session.viewer == null
        ? null
        : () => openBgmUser(context, app, session.viewer!.username),
  );

  Widget _pane(_Pane pane) {
    final user = session.viewer;
    return switch (pane) {
      _Pane.library => _Library(app: app, active: tab == _Pane.library),
      _Pane.discover => BgmBrowse(controller: app),
      _Pane.stats => _stats ?? const SizedBox.shrink(),
      _Pane.account => ListView(
        padding: bgmPadding(context),
        children: [
          _connection(),
          if (user != null)
            NouveauListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: Text(context.tr('我的主页', 'My profile')),
              subtitle: Text(user.displayName),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openBgmUser(context, app, user.username),
            ),
          NouveauListTile(
            leading: const Icon(Icons.auto_stories_rounded),
            title: Text(context.tr('我的收藏', 'My collection')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _switch(_Pane.library),
          ),
          BgmGroupsTile(controller: app),
          NouveauListTile(
            leading: const Icon(Icons.insights_rounded),
            title: Text(context.tr('本机统计', 'On-device stats')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _switch(_Pane.stats),
          ),
          NouveauListTile(
            leading: const Icon(Icons.manage_search_rounded),
            title: Text(context.tr('探索条目与用户', 'Explore titles and users')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openBangumiSearch(context, app),
          ),
          const SizedBox(height: 8),
          Text(
            context.tr(
              '没有账号也能收藏和记录单集进度。令牌只用于直连 Bangumi 官方 API。登录后，本机收藏可按需导入。',
              'Save titles and episodes locally without an account. Tokens go only to the official Bangumi API. You can import local titles after signing in.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      _Pane.favorites =>
        user == null
            ? ListView(
                padding: bgmPadding(context),
                children: [
                  _connection(),
                  BgmMessage(
                    context.tr(
                      '登录后查看收藏的角色和人物',
                      'Sign in to see your favorite characters and people.',
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: bgmPadding(context, bottom: 4),
                    child: NouveauTabs<bool>.segmented(
                      progress: _favPager,
                      options: {
                        true: context.tr('角色', 'Characters'),
                        false: context.tr('人物', 'People'),
                      },
                      selected: characters,
                      onSelect: (v) => setState(() => characters = v),
                    ),
                  ),
                  Expanded(
                    child: NouveauSwipePager(
                      key: ValueKey(('bgm-fav', session.epoch)),
                      controller: _favPager,
                      count: 2,
                      index: characters ? 0 : 1,
                      onIndexChanged: (i) =>
                          setState(() => characters = i == 0),
                      itemBuilder: (context, i) {
                        final isChar = i == 0;
                        return BgmPaged<BangumiPerson>(
                          identity: (session.epoch, isChar),
                          request: (offset) => session.client.favorites(
                            user.username,
                            isCharacter: isChar,
                            offset: offset,
                          ),
                          itemKey: (v) => v.id,
                          sliver: (items) =>
                              BgmPeopleList(controller: app, items: items),
                          loading: Padding(
                            padding: bgmPadding(context),
                            child: const NouveauParagraphSkeleton(),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
    };
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      // Keep the mounted scrollable while hidden and defer shelf changes
      // until it is visible in both the hub and the outer navigation.
      if (_stats?.session != session || _stats?.epoch != session.epoch) {
        _stats = null;
      }
      if (tab == _Pane.stats &&
          _stats?.revision != session.collectionRevision &&
          Visibility.of(context)) {
        _stats = _Statistics(session);
      }
      final x = bgmInset(context);
      final actions = <Widget>[
        NouveauIconButton(
          tooltip: context.tr('搜索 Bangumi', 'Search Bangumi'),
          icon: const Icon(Icons.search_rounded),
          onPressed: () => openBangumiSearch(context, app),
        ),
        NouveauIconButton(
          tooltip: context.tr('账号与同步', 'Account and sync'),
          icon: NouveauBadge(
            count: session.pendingCount,

            child: session.viewer == null
                ? const Icon(Icons.account_circle_outlined)
                : BgmFace(url: session.viewer!.avatarUrl, size: 27),
          ),
          onPressed: () => showBangumiAccount(context, session),
        ),
      ];
      final content = LayoutBuilder(
        builder: (ctx, bounds) {
          final compact = bounds.maxHeight < 296;
          return Column(
            children: [
              if (widget.embedded && !compact)
                Padding(
                  padding: EdgeInsets.fromLTRB(x, 4, x, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Bangumi',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                      ...actions,
                    ],
                  ),
                ),
              if (!compact || tab != _Pane.discover)
                NouveauTabs<_Pane>.underlined(
                  padding: EdgeInsets.symmetric(
                    horizontal: x > 10 ? x - 10 : 6,
                  ),
                  progress: _pager,
                  options: {
                    _Pane.library: context.tr('收藏', 'Library'),
                    _Pane.discover: context.tr('探索', 'Explore'),
                    _Pane.favorites: context.tr('人物', 'Favorites'),
                    _Pane.stats: context.tr('统计', 'Stats'),
                    _Pane.account: context.tr('账号', 'Account'),
                  },
                  selected: tab,
                  onSelect: _switch,
                ),
              Expanded(
                child: NouveauSwipePager(
                  key: ValueKey((session, session.epoch)),
                  controller: _pager,
                  count: _Pane.values.length,
                  index: tab.index,
                  onIndexChanged: (i) => _switch(_Pane.values[i]),
                  itemBuilder: (context, i) => _pane(_Pane.values[i]),
                ),
              ),
            ],
          );
        },
      );
      return widget.embedded
          ? content
          : BgmScaffold(title: 'Bangumi', actions: actions, child: content);
    },
  );
}

class _Library extends StatefulWidget {
  const _Library({required this.app, required this.active});
  final AppController app;
  final bool active;
  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  int type = 2;
  int status = 0;
  final _filterText = TextEditingController();
  late final _titles = BgmTitleLookup(_titlesReady);
  String filter = '';
  bool highScore = false;
  BangumiSession get session => widget.app.bangumi;
  late final int _epoch;
  BangumiSession? _waiting;

  @override
  void dispose() {
    _waiting?.removeListener(_loadSelected);
    _filterText.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _epoch = session.epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSelected());
  }

  @override
  void didUpdateWidget(_Library oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadSelected());
    }
  }

  // A sync can already be in progress when this tab opens. Re-evaluate only
  // the final choice; never queue requests for categories the user left.
  void _loadSelected() {
    if (!mounted) return;
    final needed =
        widget.active &&
        session.epoch == _epoch &&
        session.authenticated &&
        session.autoSync &&
        !session.loadedFor(type) &&
        ModalRoute.of(context)?.isActive != false;
    if (needed && session.syncing) {
      if (_waiting == null) {
        _waiting = session;
        session.addListener(_loadSelected);
      }
      return;
    }
    _waiting?.removeListener(_loadSelected);
    _waiting = null;
    if (needed) unawaited(_load());
  }

  Future<void> _load({bool next = false}) async {
    if (!session.authenticated || session.syncing) return;
    await bgmAction(
      context,
      () => next ? session.loadMore(type: type) : session.loadCollection(type),
    );
  }

  void _titlesReady(TitleIndex index) {
    // Rebuild with the current filter, never the query that started the load.
    if (mounted && widget.app.catalog.index == index && type == 2) {
      setState(() {});
    }
  }

  // A localized title can hide the distinction between parts or seasons.
  Map<int, String> _titleHints(List<BangumiEntry> items) {
    final first = <String, BangumiSubject>{};
    final groups = <String, List<BangumiSubject>>{};
    for (final item in items) {
      final subject = item.subject;
      final title = bgmTitle(widget.app, subject);
      final previous = first[title];
      if (previous == null) {
        first[title] = subject;
      } else {
        (groups[title] ??= [previous]).add(subject);
      }
    }
    if (groups.isEmpty) return const {};
    final hints = <int, String>{};
    for (final group in groups.entries) {
      final names = {for (final item in group.value) item.nameCn.trim()};
      if (names.length != group.value.length ||
          names.contains('') ||
          names.contains(group.key)) {
        continue;
      }
      // Drop only a shared prefix at a space. Never infer a season number.
      var shared = names.first;
      while (shared.isNotEmpty &&
          names.any((name) => name != shared && !name.startsWith('$shared '))) {
        final split = shared.lastIndexOf(' ');
        shared = split < 0 ? '' : shared.substring(0, split);
      }
      for (final subject in group.value) {
        final name = subject.nameCn.trim();
        if (name == shared) continue;
        hints[subject.id] = shared.isEmpty
            ? name
            : name.substring(shared.length + 1);
      }
    }
    return hints;
  }

  void _type(int value) {
    setState(() {
      type = value;
      status = 0;
    });
    _loadSelected();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final loaded = session.entriesFor(type);
    final index = app.catalog.index;
    final anime = type == 2 && loaded.isNotEmpty;
    final local = anime && TitleIndex.hasHanPair(filter);
    final matches = anime ? _titles.fallback(index, filter, han: local) : null;
    final items = loaded.where((v) {
      if (status > 0 && v.status.code != status) return false;
      if (bgmMatchesTitle(app, v.subject, filter) ||
          v.comment.toLowerCase().contains(filter) ||
          v.tags.any((s) => s.toLowerCase().contains(filter))) {
        return true;
      }
      return matches?.call(v.subjectId) == true;
    }).toList();
    final loading = anime && items.isEmpty ? _titles.loading(context) : null;
    if (highScore) {
      final firstRate = items.firstOrNull?.rate;
      if (items.any((item) => item.rate != firstRate)) {
        // Keep the shelf's update order for equal ratings.
        mergeSort(items, compare: (a, b) => b.rate.compareTo(a.rate));
      }
    }
    late final hints = _titleHints(items);
    final x = bgmInset(context);
    final more = session.hasMoreFor(type);
    final empty = items.isEmpty && loading == null && !session.syncing;
    Widget footer() {
      if (loading != null) return loading;
      return Column(
        children: [
          if (items.isEmpty && !session.syncing)
            BgmMessage(
              more
                  ? context.tr(
                      '当前已加载部分没有匹配项',
                      'No matching entries loaded yet.',
                    )
                  : context.tr('这里还没有匹配的收藏', 'No matching titles.'),
            ),
          if (more)
            NouveauButton(
              variant: NouveauButtonVariant.text,
              icon: const Icon(Icons.cloud_download_outlined),
              onPressed: session.syncing
                  ? null
                  : () => _load(next: session.loadedFor(type)),
              label: Text(
                session.loadedFor(type)
                    ? context.tr('加载更多', 'Load more')
                    : context.tr('载入云端收藏', 'Load from Bangumi'),
              ),
            ),
          if (items.isEmpty && !more)
            NouveauButton(
              variant: NouveauButtonVariant.outlined,
              icon: const Icon(Icons.search_rounded),
              onPressed: () => openBangumiSearch(context, app, type: type),
              label: Text(context.tr('查找作品', 'Find titles')),
            ),
        ],
      );
    }

    // Keep the filter field mounted as the last result disappears.
    final rows = SliverPadding(
      padding: EdgeInsets.fromLTRB(
        x,
        8,
        x,
        empty ? 0 : NouveauAdaptiveShell.scrollPaddingOf(context),
      ),
      sliver: SliverList.builder(
        itemCount: items.length + (empty ? 1 : 2),
        itemBuilder: (context, i) {
          if (i == 0) {
            final hasUpNext =
                type == 2 &&
                loaded.any((e) => e.status == BangumiStatus.watching);
            final narrow = MediaQuery.sizeOf(context).width < 320;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NouveauScrollStrip(
                  key: const ValueKey('bgm-library-filter-strip'),
                  children: [
                    NouveauSelectPill<int>(
                      key: const ValueKey('bgm-library-type-picker'),
                      options: {
                        for (final v in [2, 1, 3, 4, 6]) v: bgmType(context, v),
                      },
                      selected: type,
                      highlighted: type != 2,
                      onSelect: _type,
                    ),
                    const NouveauFilterDivider(),
                    NouveauSelectablePill(
                      label: context.tr('全部', 'All'),
                      selected: status == 0,
                      onTap: () => setState(() => status = 0),
                    ),
                    for (final s in BangumiStatus.values)
                      NouveauSelectablePill(
                        label: bangumiStatusLabel(context, s, type: type),
                        selected: status == s.code,
                        onTap: () => setState(() => status = s.code),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: NouveauTextField(
                        controller: _filterText,
                        onChanged: (v) =>
                            setState(() => filter = v.trim().toLowerCase()),
                        style: Theme.of(context).textTheme.bodyMedium,
                        size: NouveauControlSize.compact,
                        prefixIcon: const Icon(Icons.search_rounded, size: 19),
                        hint: more
                            ? context.tr(
                                '筛选已载入片名、标签或短评',
                                'Filter loaded titles or tags',
                              )
                            : context.tr(
                                '筛选片名、标签或短评',
                                'Filter titles, tags or notes',
                              ),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (filter.isNotEmpty)
                              NouveauIconButton(
                                size: NouveauControlSize.compact,
                                tooltip: context.tr('清空', 'Clear'),
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  _filterText.clear();
                                  setState(() => filter = '');
                                },
                              ),
                            NouveauIconButton(
                              size: NouveauControlSize.compact,
                              tooltip: highScore
                                  ? context.tr('按最近更新排序', 'Sort by update time')
                                  : context.tr('按我的评分排序', 'Sort by my rating'),
                              icon: Icon(
                                highScore
                                    ? Icons.star_rounded
                                    : Icons.update_rounded,
                                size: 19,
                              ),
                              onPressed: () =>
                                  setState(() => highScore = !highScore),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (hasUpNext) ...[
                      const SizedBox(width: 6),
                      narrow
                          ? NouveauIconButton(
                              tonal: true,
                              size: NouveauControlSize.compact,
                              tooltip: context.tr('追番更新', 'Up next'),
                              onPressed: () => pushBgm<void>(
                                context,
                                BgmUpNextPage(app: app),
                              ),
                              icon: const Icon(
                                Icons.subscriptions_outlined,
                                size: 19,
                              ),
                            )
                          : NouveauSelectablePill(
                              icon: Icons.subscriptions_outlined,
                              label: context.tr('追番更新', 'Up next'),
                              selected: false,
                              onTap: () => pushBgm<void>(
                                context,
                                BgmUpNextPage(app: app),
                              ),
                            ),
                    ],
                  ],
                ),
                if (session.viewer == null)
                  BgmMessage(
                    context.tr(
                      '收藏与进度仅保存在本机',
                      'Your collection stays on this device.',
                    ),
                    retry: () => showBangumiAccount(context, session),
                    action: context.tr('连接', 'Connect'),
                    icon: Icons.offline_pin_outlined,
                  ),
                if (session.syncing) const NouveauProgressBar(),
                if (session.lastError != null && !session.syncing)
                  BgmMessage(
                    bgmError(context, session.lastError),
                    retry: () => showBangumiAccount(context, session),
                    action: context.tr('查看', 'Review'),
                  ),
                const SizedBox(height: 8),
              ],
            );
          }
          if (i > items.length) return footer();
          final entry = items[i - 1], subject = entry.subject;
          final progress = entry.progress;
          // total_episodes can include specials. A series-level completion
          // does not tell us which episodes were marked.
          final completedOnly =
              subject.type == 2 &&
              entry.status == BangumiStatus.completed &&
              progress == 0;
          final count = completedOnly ? subject.eps : subject.episodeCount;
          final pending = session.pending(subject.id);
          final title = bgmTitle(app, subject);
          final hint = local && items.length > 1 && title != subject.nameCn
              ? hints[subject.id]
              : null;
          final metadata = [
            bangumiStatusLabel(context, entry.status, type: type),
            if (completedOnly && count > 0)
              context.tr('全 $count 话', count == 1 ? '1 ep' : '$count eps')
            else if (!completedOnly && (progress > 0 || count > 0))
              '$progress / ${count == 0 ? '—' : count}',
            if (entry.rate > 0) '★ ${entry.rate}',
            if (session.viewer != null && entry.isPrivate)
              context.tr('私密', 'Private'),
          ].join(' · ');
          final showMatch =
              entry.comment.isNotEmpty &&
              filter.isNotEmpty &&
              entry.comment.toLowerCase().contains(filter);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: NouveauCollectionCard(
              artwork: BgmFace(url: subject.coverUrl, size: 57, poster: true),
              title: title,
              metadata: metadata,
              hint: hint,
              progress: !completedOnly && count > 0
                  ? (progress / count).clamp(0.0, 1.0)
                  : null,
              excerpt: showMatch ? entry.comment : null,
              tags: entry.tags.join(' · '),
              onOpen: () => openBgmSubject(context, app, subject),
              editLabel: context.tr('编辑收藏', 'Edit collection'),
              editIcon: pending
                  ? Icons.cloud_upload_outlined
                  : Icons.edit_outlined,
              onEdit: () => showBangumiTracking(context, session, subject),
            ),
          );
        },
      ),
    );
    return NouveauRefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          rows,
          if (empty)
            NouveauSliverRemainingSpace(
              horizontalPadding: x,
              bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
              child: footer(),
            ),
        ],
      ),
    );
  }
}

class _Statistics extends StatelessWidget {
  _Statistics(this.session)
    : epoch = session.epoch,
      revision = session.collectionRevision;

  final BangumiSession session;
  final int epoch, revision;

  @override
  Widget build(BuildContext context) {
    final entries = session.entries;
    var rated = 0, sum = 0, episodes = 0;
    final statuses = List<int>.filled(BangumiStatus.values.length, 0);
    final scores = <int, int>{}, tags = <String, int>{};
    for (final e in entries) {
      statuses[e.status.index]++;
      if (e.subject.type == 2) episodes += e.progress;
      if (e.rate > 0) {
        rated++;
        sum += e.rate;
        scores[e.rate] = (scores[e.rate] ?? 0) + 1;
      }
      for (final tag in e.tags.length < 2 ? e.tags : e.tags.toSet()) {
        tags[tag] = (tags[tag] ?? 0) + 1;
      }
    }
    final mean = rated == 0 ? '—' : (sum / rated).toStringAsFixed(2);
    final labels = tags.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ListView(
      padding: bgmPadding(context),
      children: [
        BgmMessage(
          context.tr('仅统计已载入本机的收藏', 'Based on entries loaded on this device.'),
          icon: Icons.insights_outlined,
        ),
        NouveauFactHighlights(
          facts: [
            (label: context.tr('收藏数', 'Titles'), value: '${entries.length}'),
            (label: context.tr('标记集数', 'Episodes marked'), value: '$episodes'),
            (label: context.tr('平均分', 'Mean score'), value: mean),
          ],
        ),
        BgmLabel(context.tr('收藏状态', 'Collection status')),
        Builder(
          builder: (context) {
            final palette = context.nouveau;
            final scheme = palette.scheme;
            Color statusColor(BangumiStatus status) => switch (status) {
              BangumiStatus.watching => palette.compositionAnchor,
              BangumiStatus.completed => palette.compositionMomentum,
              BangumiStatus.wish => palette.compositionSpark,
              BangumiStatus.onHold => palette.compositionSupport,
              BangumiStatus.dropped => scheme.error.withValues(alpha: 0.78),
            };
            return NouveauStatusLegend(
              gap: 2.5,
              segments: [
                for (final s in BangumiStatus.values)
                  NouveauStatusSegment(
                    label:
                        '${bangumiStatusLabel(context, s)} · ${statuses[s.index]}',
                    value: statuses[s.index],
                    color: statusColor(s),
                  ),
              ],
            );
          },
        ),
        if (rated > 0) ...[
          BgmLabel(context.tr('我的评分', 'My ratings'), count: rated),
          BgmScoreBars(ratings: scores),
        ],
        if (labels.isNotEmpty) ...[
          BgmLabel(context.tr('常用标签', 'Most used tags')),
          Wrap(
            spacing: 6,
            children: [
              for (final e in labels.take(20))
                NouveauTokenPill(label: '${e.key} · ${e.value}'),
            ],
          ),
        ],
      ],
    );
  }
}

class BgmScoreBars extends StatelessWidget {
  const BgmScoreBars({super.key, required this.ratings});
  final Map<int, int> ratings;

  @override
  Widget build(BuildContext context) {
    var total = 0;
    var weighted = 0.0;
    for (var i = 10; i >= 1; i--) {
      final n = ratings[i] ?? 0;
      if (n <= 0) continue;
      total += n;
      weighted += i * n;
    }
    double? sd;
    if (total >= 5) {
      final mean = weighted / total;
      var variance = 0.0;
      for (var i = 10; i >= 1; i--) {
        final n = ratings[i] ?? 0;
        if (n <= 0) continue;
        final diff = i - mean;
        variance += n * diff * diff;
      }
      sd = math.sqrt(variance / total);
    }

    return NouveauScoreHistogram(
      trailingLabel: sd == null
          ? null
          : context.tr(
              '标准差 ${sd.toStringAsFixed(2)}',
              'SD ${sd.toStringAsFixed(2)}',
            ),
      summaryBuilder: (bucket, share, isPeak) => context.tr(
        '${isPeak ? "最多 " : ""}${bucket.detailLabel ?? bucket.label} · ${bucket.count} 人 (${(share * 100).toStringAsFixed(1)}%)',
        '${isPeak ? "Peak " : ""}${bucket.detailLabel ?? bucket.label} · ${bucket.count} (${(share * 100).toStringAsFixed(1)}%)',
      ),
      buckets: [
        for (var i = 10; i >= 1; i--)
          NouveauScoreBucket(
            label: '$i',
            detailLabel: context.tr('$i 分', 'Score $i'),
            count: ratings[i] ?? 0,
          ),
      ],
    );
  }
}
