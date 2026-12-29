import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/account.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/picks.dart';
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
      ? (session.viewer != null || session.entries.isNotEmpty
            ? _Pane.library
            : _Pane.discover)
      : _Pane.account;
  late final visited = <_Pane>{tab};
  bool characters = true;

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
      _Pane.stats => _Statistics(app: app),
      _Pane.account => ListView(
        padding: bgmPadding(context),
        children: [
          _connection(),
          if (user != null)
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: Text(context.tr('我的主页', 'My profile')),
              subtitle: Text(user.displayName),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openBgmUser(context, app, user.username),
            ),
          ListTile(
            leading: const Icon(Icons.auto_stories_rounded),
            title: Text(context.tr('我的收藏', 'My collection')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _switch(_Pane.library),
          ),
          BgmGroupsTile(controller: app),
          ListTile(
            leading: const Icon(Icons.insights_rounded),
            title: Text(context.tr('本机统计', 'On-device stats')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _switch(_Pane.stats),
          ),
          ListTile(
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
            : BgmPaged<BangumiPerson>(
                identity: (session.epoch, characters),
                request: (offset) => session.client.favorites(
                  user.username,
                  isCharacter: characters,
                  offset: offset,
                ),
                itemKey: (v) => v.id,
                before: [
                  Padding(
                    padding: bgmPadding(context, bottom: 4),
                    child: NouveauTabs<bool>.segmented(
                      options: {
                        true: context.tr('角色', 'Characters'),
                        false: context.tr('人物', 'People'),
                      },
                      selected: characters,
                      onSelect: (v) => setState(() => characters = v),
                    ),
                  ),
                ],
                sliver: (items) => BgmPeopleList(controller: app, items: items),
                loading: Padding(
                  padding: bgmPadding(context),
                  child: const NouveauParagraphSkeleton(),
                ),
              ),
    };
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final x = bgmInset(context);
      final actions = <Widget>[
        IconButton(
          tooltip: context.tr('为我推荐', 'For you'),
          icon: const Icon(Icons.auto_awesome_rounded),
          onPressed: () => pushBgm<void>(context, BgmPicksPage(app: app)),
        ),
        IconButton(
          tooltip: context.tr('搜索 Bangumi', 'Search Bangumi'),
          icon: const Icon(Icons.search_rounded),
          onPressed: () => openBangumiSearch(context, app),
        ),
        IconButton(
          tooltip: context.tr('账号与同步', 'Account and sync'),
          icon: Badge.count(
            count: session.pendingCount,
            isLabelVisible: session.pendingCount > 0,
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
                child: IndexedStack(
                  key: ValueKey((session, session.epoch)),
                  index: tab.index,
                  sizing: StackFit.expand,
                  children: [
                    for (final pane in _Pane.values)
                      if (visited.contains(pane))
                        TickerMode(
                          enabled: tab == pane,
                          child: ExcludeFocus(
                            excluding: tab != pane,
                            child: _pane(pane),
                          ),
                        )
                      else
                        const SizedBox.shrink(),
                  ],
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

  Widget _metadata(String text, {required String? hint}) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    final line = Text(text, style: style);
    if (hint == null) return line;
    return Wrap(
      spacing: 6,
      children: [
        line,
        Text(hint, style: style?.copyWith(color: theme.colorScheme.primary)),
      ],
    );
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
      items.sort(
        (a, b) => a.rate == b.rate
            ? b.updatedAt.compareTo(a.updatedAt)
            : b.rate.compareTo(a.rate),
      );
    }
    late final hints = _titleHints(items);
    final x = bgmInset(context);
    final more = session.hasMoreFor(type);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(x, 8, x, 132),
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: items.length + 2,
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
                    Container(
                      width: 1,
                      height: 16,
                      color: context.nouveau.hairline,
                    ),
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
                      child: TextField(
                        controller: _filterText,
                        onChanged: (v) =>
                            setState(() => filter = v.trim().toLowerCase()),
                        style: Theme.of(context).textTheme.bodyMedium,
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          suffixIconConstraints: const BoxConstraints(
                            minHeight: 36,
                          ),
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 19,
                          ),
                          hintText: more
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
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: context.tr('清空', 'Clear'),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                  onPressed: () {
                                    _filterText.clear();
                                    setState(() => filter = '');
                                  },
                                ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: highScore
                                    ? context.tr(
                                        '按最近更新排序',
                                        'Sort by update time',
                                      )
                                    : context.tr(
                                        '按我的评分排序',
                                        'Sort by my rating',
                                      ),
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
                    ),
                    if (hasUpNext) ...[
                      const SizedBox(width: 6),
                      narrow
                          ? IconButton.filledTonal(
                              visualDensity: VisualDensity.compact,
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
                if (session.syncing) const LinearProgressIndicator(),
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
          if (i > items.length) {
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
                  TextButton.icon(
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
                  OutlinedButton.icon(
                    icon: const Icon(Icons.search_rounded),
                    onPressed: () =>
                        openBangumiSearch(context, app, type: type),
                    label: Text(context.tr('查找作品', 'Find titles')),
                  ),
              ],
            );
          }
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
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => openBgmSubject(context, app, subject),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 10, 2, 10),
                  child: Row(
                    children: [
                      BgmFace(url: subject.coverUrl, size: 57, poster: true),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 4),
                            _metadata(
                              [
                                bangumiStatusLabel(
                                  context,
                                  entry.status,
                                  type: type,
                                ),
                                if (completedOnly && count > 0)
                                  context.tr(
                                    '全 $count 话',
                                    count == 1 ? '1 ep' : '$count eps',
                                  )
                                else if (!completedOnly &&
                                    (progress > 0 || count > 0))
                                  '$progress / ${count == 0 ? '—' : count}',
                                if (entry.rate > 0) '★ ${entry.rate}',
                                if (session.viewer != null && entry.isPrivate)
                                  context.tr('私密', 'Private'),
                              ].join(' · '),
                              hint: hint,
                            ),
                            if (!completedOnly && count > 0) ...[
                              const SizedBox(height: 8),
                              LinearProgressIndicator(
                                value: (progress / count).clamp(0.0, 1.0),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ],
                            if (entry.comment.isNotEmpty &&
                                filter.isNotEmpty &&
                                entry.comment.toLowerCase().contains(filter))
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  entry.comment,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            if (entry.tags.isNotEmpty)
                              Text(
                                entry.tags.join(' · '),
                                style: Theme.of(context).textTheme.labelSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: context.tr('编辑收藏', 'Edit collection'),
                        icon: Icon(
                          pending
                              ? Icons.cloud_upload_outlined
                              : Icons.edit_outlined,
                          size: 20,
                        ),
                        onPressed: () =>
                            showBangumiTracking(context, session, subject),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Statistics extends StatelessWidget {
  const _Statistics({required this.app});
  final AppController app;
  @override
  Widget build(BuildContext context) {
    final entries = app.bangumi.entries;
    final rated = entries.where((e) => e.rate > 0).toList();
    final mean = rated.isEmpty
        ? '—'
        : (rated.fold<int>(0, (n, e) => n + e.rate) / rated.length)
              .toStringAsFixed(2);
    final episodes = entries
        .where((v) => v.subject.type == 2)
        .fold<int>(0, (n, e) => n + e.progress);
    final scores = <int, int>{}, tags = <String, int>{};
    for (final e in entries) {
      if (e.rate > 0) scores.update(e.rate, (n) => n + 1, ifAbsent: () => 1);
      for (final tag in e.tags.toSet()) {
        tags.update(tag, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final labels = tags.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ListView(
      padding: bgmPadding(context),
      children: [
        BgmMessage(
          context.tr('仅统计已载入本机的收藏', 'Based on entries loaded on this device.'),
          icon: Icons.insights_outlined,
        ),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final row in [
              (context.tr('收藏数', 'Titles'), '${entries.length}'),
              (context.tr('标记集数', 'Episodes marked'), '$episodes'),
              (context.tr('平均分', 'Mean score'), mean),
            ])
              NouveauVineCard(
                showVine: false,
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(row.$2, style: Theme.of(context).textTheme.titleLarge),
                    Text(row.$1),
                  ],
                ),
              ),
          ],
        ),
        BgmLabel(context.tr('收藏状态', 'Collection status')),
        for (final s in BangumiStatus.values)
          _CountBar(
            label: bangumiStatusLabel(context, s),
            value: entries.where((e) => e.status == s).length,
            total: entries.length,
          ),
        if (rated.isNotEmpty) ...[
          BgmLabel(context.tr('我的评分', 'My ratings'), count: rated.length),
          BgmScoreBars(ratings: scores),
        ],
        if (labels.isNotEmpty) ...[
          BgmLabel(context.tr('常用标签', 'Most used tags')),
          Wrap(
            spacing: 6,
            children: [
              for (final e in labels.take(20))
                Chip(label: Text('${e.key} · ${e.value}')),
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
    int peak = 0;
    for (final n in ratings.values) {
      if (n > peak) peak = n;
    }
    return Column(
      children: [
        for (int i = 10; i >= 1; i--)
          _CountBar(label: '$i', value: ratings[i] ?? 0, total: peak),
      ],
    );
  }
}

class _CountBar extends StatelessWidget {
  const _CountBar({
    required this.label,
    required this.value,
    required this.total,
  });
  final String label;
  final int value, total;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            flex: 5,
            child: ExcludeSemantics(
              child: LinearProgressIndicator(
                minHeight: 7,
                value: total > 0 ? (value / total).clamp(0.0, 1.0) : 0,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Text(
              '$value',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}
