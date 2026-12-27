import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/picks.dart';
import 'package:shiori/ui/bangumi/up_next.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

export 'package:shiori/data/bangumi_airing.dart' show bangumiDay;

String _day(BuildContext context, int weekday) => (context.isChinese
    ? const ['周一', '周二', '周三', '周四', '周五', '周六', '周日']
    : const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])[weekday - 1];

class BangumiFront extends StatelessWidget {
  const BangumiFront({
    super.key,
    required this.controller,
    required this.onHistory,
    required this.onSearch,
    this.today,
  });
  final AppController controller;
  final VoidCallback onHistory, onSearch;
  final DateTime? today;
  @override
  Widget build(BuildContext context) {
    final app = controller;
    final data = app.catalog;
    return ListenableBuilder(
      listenable: Listenable.merge([app, data, app.bangumi]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, bounds) {
          final loading = data.loading && data.empty;
          final date = today ?? bangumiDay(DateTime.now()).date;
          final weekday = date.weekday;
          final airing = data.calendar[weekday] ?? [];
          final progress = app.resumeList
              .where((v) => bangumiIdFromSlug(v.slug) != null)
              .toList();
          final library = app.bangumi.entriesFor(2);
          final following = library
              .where((v) => v.status == BangumiStatus.watching)
              .map((v) => v.subject)
              .toList();
          final wishes = library
              .where((v) => v.status == BangumiStatus.wish)
              .map((v) => v.subject)
              .toList();
          final picks = (data.trending.isNotEmpty ? data.trending : airing)
              .take(5)
              .toList();
          final x = math.max(16.0, (bounds.maxWidth - 1080) / 2);
          final trayWidth = bounds.maxWidth - 2 * x;
          final brand =
              bounds.maxWidth < NouveauAdaptiveShell.railBreakpoint &&
              MediaQuery.sizeOf(context).width <
                  NouveauAdaptiveShell.railBreakpoint;
          Widget inset(Widget child) => Padding(
            padding: EdgeInsets.symmetric(horizontal: x),
            child: child,
          );
          Widget shelf(List<BangumiSubject> items, {bool loading = false}) =>
              BgmShelf(
                controller: app,
                items: items,
                loading: loading,
                inset: x,
                onOpen: (s) => openBgmSubject(context, app, s),
              );
          return RefreshIndicator(
            onRefresh: app.refreshHome,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 10, bottom: 124),
              children: [
                inset(
                  Row(
                    children: [
                      if (brand)
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ViewingBrand(controller: app),
                          ),
                        )
                      else
                        Expanded(
                          child: Text(
                            context.tr('大陆追番', 'Mainland catalog'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                      IconButton(
                        tooltip: context.tr('聚合片源', 'Playback sources'),
                        icon: const Icon(Icons.dynamic_feed_rounded),
                        onPressed: () => openSources(context, app),
                      ),
                      IconButton(
                        tooltip: context.tr('观看历史', 'Watch history'),
                        icon: const Icon(Icons.history_rounded),
                        onPressed: onHistory,
                      ),
                      IconButton.filledTonal(
                        tooltip: context.tr('搜索番剧', 'Search anime'),
                        icon: const Icon(Icons.search_rounded),
                        onPressed: onSearch,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (picks.isNotEmpty || loading)
                  inset(
                    _Spotlight(
                      app: app,
                      items: picks,
                      fromChart: data.trending.isNotEmpty,
                    ),
                  ),
                if (data.offline) inset(_OfflineInfo(app: app)),
                if (!loading && data.empty)
                  inset(
                    NouveauCrestEmptyState(
                      title: context.tr(
                        '现在可以查离线番库',
                        'Explore the offline catalog',
                      ),
                      actionIcon: Icons.manage_search_rounded,
                      actionLabel: context.tr('查找动画', 'Browse anime'),
                      onAction: () =>
                          openBangumiSearch(context, app, offline: true),
                      bottomPadding: 8,
                    ),
                  ),
                if (progress.isNotEmpty) ...[
                  inset(
                    BgmLabel(
                      context.tr('继续观看', 'Continue watching'),
                      icon: Icons.play_circle_outline_rounded,
                      trailing: IconButton(
                        tooltip: context.tr('观看历史', 'Watch history'),
                        icon: const Icon(Icons.chevron_right_rounded),
                        onPressed: onHistory,
                      ),
                    ),
                  ),
                  _Resume(
                    app: app,
                    items: progress.take(16).toList(),
                    inset: x,
                    available: trayWidth,
                  ),
                ],
                if (following.isNotEmpty) ...[
                  inset(
                    BgmLabel(
                      context.tr('我的在看', 'Watching'),
                      icon: Icons.bookmark_added_outlined,
                      count: following.length,
                      trailing: TextButton.icon(
                        onPressed: () =>
                            pushBgm<void>(context, BgmUpNextPage(app: app)),
                        icon: const Icon(Icons.upcoming_outlined, size: 19),
                        label: Text(context.tr('追番更新', 'Up next')),
                      ),
                    ),
                  ),
                  shelf(following),
                ],
                if (airing.isNotEmpty ||
                    (data.loading && data.calendar.isEmpty)) ...[
                  inset(
                    BgmLabel(
                      context.tr('今日放送', 'Airing today'),
                      icon: Icons.event_available_rounded,
                      trailing: Text(
                        '${_day(context, weekday)} · JST',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                  ),
                  shelf(airing, loading: airing.isEmpty),
                ],
                inset(
                  BgmLabel(
                    context.tr('发现新番', 'Discover anime'),
                    icon: Icons.local_florist_outlined,
                  ),
                ),
                BgmStrip(
                  padding: EdgeInsets.symmetric(horizontal: x),
                  children: [
                    for (final (label, icon, action)
                        in <(String, IconData, VoidCallback)>[
                          if (following.isNotEmpty ||
                              library.any(
                                (e) => e.status == BangumiStatus.completed,
                              ))
                            (
                              context.tr('为我推荐', 'For you'),
                              Icons.auto_awesome_rounded,
                              () => pushBgm<void>(
                                context,
                                BgmPicksPage(app: app),
                              ),
                            ),
                          (
                            context.tr('排行榜', 'Top rated'),
                            Icons.leaderboard_outlined,
                            () => openBangumiSearch(context, app, focus: false),
                          ),
                          (
                            context.tr('新作', 'New releases'),
                            Icons.calendar_month_rounded,
                            () => openBangumiSearch(
                              context,
                              app,
                              focus: false,
                              year: date.year,
                              sort: 'date',
                            ),
                          ),
                          (
                            context.tr('离线番库', 'Offline catalog'),
                            Icons.offline_bolt_outlined,
                            () =>
                                openBangumiSearch(context, app, offline: true),
                          ),
                          for (final (tag, en) in [
                            ('日常', 'Everyday life'),
                            ('治愈', 'Healing'),
                            ('恋爱', 'Romance'),
                            ('奇幻', 'Fantasy'),
                            ('科幻', 'Sci-fi'),
                            ('悬疑', 'Mystery'),
                            ('运动', 'Sports'),
                          ])
                            (
                              context.tr(tag, en),
                              Icons.sell_outlined,
                              () => openBangumiSearch(
                                context,
                                app,
                                tag: tag,
                                focus: false,
                              ),
                            ),
                        ])
                      ActionChip(
                        avatar: Icon(icon, size: 16),
                        label: Text(label),
                        onPressed: action,
                      ),
                  ],
                ),
                if (data.trending.isNotEmpty ||
                    (data.loading && !data.trendingOffline)) ...[
                  inset(
                    BgmLabel(
                      context.tr('热门动画', 'Trending anime'),
                      icon: Icons.whatshot_outlined,
                      trailing: IconButton(
                        tooltip: context.tr('查看全部', 'View all'),
                        icon: const Icon(Icons.chevron_right_rounded),
                        onPressed: () => openBangumiSearch(
                          context,
                          app,
                          sort: 'trend',
                          focus: false,
                        ),
                      ),
                    ),
                  ),
                  shelf(data.trending, loading: data.trending.isEmpty),
                ],
                if (wishes.isNotEmpty) ...[
                  inset(
                    BgmLabel(
                      context.tr('稍后想看', 'Plan to watch'),
                      icon: Icons.watch_later_outlined,
                      count: wishes.length,
                    ),
                  ),
                  shelf(wishes),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Spotlight extends StatefulWidget {
  const _Spotlight({
    required this.app,
    required this.items,
    required this.fromChart,
  });
  final AppController app;
  final List<BangumiSubject> items;
  final bool fromChart;
  @override
  State<_Spotlight> createState() => _SpotlightState();
}

class _SpotlightState extends State<_Spotlight> {
  final pages = PageController();
  int current = 0;
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_Spotlight old) {
    super.didUpdateWidget(old);
    if (current >= widget.items.length || old.fromChart != widget.fromChart) {
      current = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && pages.hasClients) pages.jumpToPage(0);
      });
    }
  }

  void _move(int index) {
    if (!pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(index);
    } else {
      pages.animateToPage(
        index,
        duration: NouveauMotion.quick,
        curve: NouveauMotion.curve,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final theme = Theme.of(context), colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (ctx, bounds) {
        final wide = bounds.maxWidth >= 620;
        final poster = (bounds.maxWidth * .32).clamp(
          76.0,
          wide ? 172.0 : 132.0,
        );
        final scale = MediaQuery.textScalerOf(context);
        final height = math.max(
          poster * 1.4 + 36,
          (wide ? 100.0 : 64.0) + scale.scale(22) * 3.9 + scale.scale(13) * 3.2,
        );
        Widget panel(BangumiSubject? s) {
          final title = s == null ? '' : bgmTitle(widget.app, s);
          final tags = [
            if (s != null && s.score > 0) '★ ${s.score.toStringAsFixed(1)}',
            if (s != null && s.platform.isNotEmpty) s.platform,
            if (s != null && s.year > 0) '${s.year}',
          ];
          final padding = wide ? 28.0 : 16.0;
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: s == null
                  ? null
                  : () => openBgmSubject(context, widget.app, s),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: padding),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (s == null) ...[
                            const NouveauSkeletonLine(
                              fraction: .57,
                              height: 11,
                            ),
                            const SizedBox(height: 18),
                            const NouveauSkeletonLine(
                              fraction: .92,
                              height: 20,
                              emphasized: true,
                            ),
                            const SizedBox(height: 9),
                            const NouveauSkeletonLine(
                              fraction: .73,
                              height: 20,
                              emphasized: true,
                            ),
                            const SizedBox(height: 16),
                            const NouveauSkeletonLine(
                              fraction: .55,
                              height: 12,
                            ),
                          ] else ...[
                            Text(
                              widget.fromChart
                                  ? context.tr('人气精选', 'TRENDING')
                                  : context.tr('今日放送', 'TODAY'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.primary,
                                letterSpacing: 1.6,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              title,
                              maxLines: wide ? 2 : 3,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  (wide
                                          ? theme.textTheme.headlineMedium
                                          : theme.textTheme.titleLarge)
                                      ?.copyWith(
                                        height: 1.17,
                                        fontWeight: FontWeight.w700,
                                      ),
                            ),
                            if (wide &&
                                s.name.isNotEmpty &&
                                s.name != title) ...[
                              const SizedBox(height: 4),
                              Text(
                                s.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium,
                              ),
                            ],
                            if (tags.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                tags.join('   ·   '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium,
                              ),
                            ],
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    context.tr('查看详情', 'View details'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: colors.primary,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 17,
                                  color: colors.primary,
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    SizedBox(width: padding),
                    NouveauArchFrame(
                      width: poster,
                      height: poster * 1.4,
                      child: s == null
                          ? const NouveauStreamingShimmer()
                          : NouveauNetworkImage(
                              url: s.coverUrl,
                              decodeToDisplaySize: true,
                              placeholder: const Center(
                                child: ShioriCrest(size: 54),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final radius = BorderRadius.circular(26);
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: colors.primary.withValues(alpha: .11)),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  colors.primary.withValues(alpha: .078),
                  colors.surface,
                ),
                colors.surfaceContainerLow,
                Color.alphaBlend(
                  colors.tertiary.withValues(alpha: .11),
                  colors.surface,
                ),
              ],
            ),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              children: [
                const Positioned(
                  bottom: -54,
                  right: -28,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: .35,
                      child: SizedBox(
                        width: 255,
                        height: 260,
                        child: NouveauSprig(),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: height,
                  child: items.isEmpty
                      ? panel(null)
                      : NouveauDragScroll(
                          child: PageView.builder(
                            controller: pages,
                            onPageChanged: (n) => setState(() => current = n),
                            itemCount: items.length,
                            itemBuilder: (_, i) => panel(items[i]),
                          ),
                        ),
                ),
                if (items.length > 1)
                  Positioned(
                    bottom: 0,
                    left: wide ? 22 : 10,
                    child: Row(
                      children: [
                        for (int i = 0; i < items.length; i++)
                          Semantics(
                            button: true,
                            selected: current == i,
                            label: '${i + 1} / ${items.length}',
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _move(i),
                              child: SizedBox(
                                width: 22,
                                height: 26,
                                child: Center(
                                  child: AnimatedContainer(
                                    duration:
                                        MediaQuery.disableAnimationsOf(context)
                                        ? Duration.zero
                                        : NouveauMotion.quick,
                                    width: i == current ? 16 : 5,
                                    height: 5,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(9),
                                      color: colors.primary.withValues(
                                        alpha: i == current ? .85 : .23,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Resume extends StatelessWidget {
  const _Resume({
    required this.app,
    required this.items,
    required this.available,
    required this.inset,
  });
  final AppController app;
  final List<WatchProgress> items;
  final double available, inset;
  @override
  Widget build(BuildContext context) {
    final width = math.min(238.0, available * .74);
    return SizedBox(
      height:
          width * 9 / 16 +
          MediaQuery.textScalerOf(context).scale(15) * 1.33 +
          14,
      child: NouveauDragScroll(
        child: ListView.separated(
          padding: EdgeInsets.symmetric(horizontal: inset),
          primary: false,
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (context, i) {
            final entry = items[i];
            return ResumeBackdropCard(
              width: width,
              title: entry.titleFor(app.titleLanguage),
              posterUrl: entry.posterUrl,
              backdropUrl: entry.backdropUrl,
              statusLabel:
                  'EP ${entry.episodeNumber} · ${entry.formattedPosition}',
              progressRatio: entry.progressRatio,
              onTap: () => pushBgm<void>(
                context,
                TheaterScreen(
                  controller: app,
                  watchUrl: entry.episodeWatchUrl,
                  infoUrl: entry.infoUrl,
                  initialAudio: entry.audio,
                  initialProgress: entry,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _OfflineInfo extends StatelessWidget {
  const _OfflineInfo({required this.app});
  final AppController app;
  @override
  Widget build(BuildContext context) {
    final data = app.catalog;
    final stamp = data.lastUpdated?.toLocal();
    final label = stamp == null
        ? context.tr('离线番库', 'Offline catalog')
        : '${stamp.month}/${stamp.day} · ${TimeOfDay.fromDateTime(stamp).format(context)}';
    return BgmMessage(
      context.tr('部分资料未更新 · $label', 'Some data could not refresh · $label'),
      icon: Icons.cloud_off_rounded,
      retry: () => openConnections(context, app),
      action: context.tr('检查', 'Check'),
    );
  }
}

class BangumiCalendar extends StatefulWidget {
  const BangumiCalendar({super.key, required this.controller, this.today});
  final AppController controller;
  final DateTime? today;
  @override
  State<BangumiCalendar> createState() => _BangumiCalendarState();
}

class _BangumiCalendarState extends State<BangumiCalendar> {
  AppController get app => widget.controller;
  BangumiCatalog get data => app.catalog;
  DateTime? selectedDate;
  bool following = false, byTime = false;
  @override
  void initState() {
    super.initState();
    data.index.prepare().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([data, app, app.bangumi]),
    builder: (context, _) {
      final now = widget.today ?? bangumiDay(DateTime.now()).date;
      final dates = List.generate(7, (i) => now.add(Duration(days: i)));
      // A chosen date stays selected while it belongs to this week. When
      // it passes, fall back to today instead of jumping ahead seven days.
      final selected = math.max(0, dates.indexWhere((v) => v == selectedDate));
      final day = dates[selected].weekday;
      final items = (data.calendar[day] ?? const <BangumiSubject>[]).where((s) {
        final status = app.bangumi.entry(s.id)?.status;
        return !following ||
            status == BangumiStatus.watching ||
            status == BangumiStatus.wish;
      }).toList();
      final x = bgmInset(context);
      final times = <int, DateTime>{};
      if (byTime) {
        final instant = now.subtract(bangumiJstOffset);
        for (final item in items) {
          final time = data.index.broadcast(item.id, day, instant);
          if (time != null) times[item.id] = time;
        }
        items.sort((a, b) {
          final ta = times[a.id], tb = times[b.id];
          if (ta == null && tb == null) return a.id.compareTo(b.id);
          if (ta == null) return 1;
          if (tb == null) return -1;
          return ta.compareTo(tb);
        });
      }
      return RefreshIndicator(
        onRefresh: app.refreshHome,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: bgmPadding(context, bottom: 10),
                child: PrismSectionHeader(
                  title: context.tr('每周放送', 'Weekly schedule'),
                  large: true,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: byTime
                            ? context.tr('查看封面', 'Show posters')
                            : context.tr('查看放送时刻', 'Show airtimes'),
                        onPressed: () => setState(() => byTime = !byTime),
                        icon: Icon(
                          byTime
                              ? Icons.grid_view_rounded
                              : Icons.schedule_rounded,
                        ),
                      ),
                      IconButton(
                        tooltip: context.tr('刷新', 'Refresh'),
                        onPressed: data.loading ? null : app.refreshHome,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: NouveauDayPillStrip(
                height: 66,
                padding: EdgeInsets.symmetric(horizontal: x),
                items: [
                  for (final (i, d) in dates.indexed)
                    NouveauDayPillItem(
                      label: i == 0
                          ? context.tr('今天', 'Today')
                          : _day(context, d.weekday),
                      isToday: i == 0,
                      dateLabel: d.day.toString().padLeft(2, '0'),
                      semanticLabel: MaterialLocalizations.of(
                        context,
                      ).formatFullDate(d),
                    ),
                ],
                selectedIndex: selected,
                onSelect: (n) =>
                    setState(() => selectedDate = n == 0 ? null : dates[n]),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: bgmPadding(context, bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    BgmTabs<bool>(
                      selected: following,
                      options: {
                        false: context.tr('全部', 'All'),
                        true: context.tr('在看与想看', 'Watching & planned'),
                      },
                      onSelect: (v) => setState(() => following = v),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      byTime
                          ? context.tr(
                              '按日本日期分组，时刻来自 bangumi-data。仅供参考，实际更新以片源为准。',
                              'Grouped by date in Japan. Airtimes from bangumi-data may differ from releases on each site.',
                            )
                          : context.tr(
                              '按日本时间排列 · 每周计划，实际更新以片源为准',
                              'Weekly schedule in JST · Actual release times vary by source.',
                            ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (data.weekOffline) _OfflineInfo(app: app),
                  ],
                ),
              ),
            ),
            if (items.isNotEmpty && byTime)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: x, vertical: 8),
                sliver: SliverList.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final s = items[i], time = times[s.id];
                    return Card(
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => openBgmSubject(context, app, s),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              BgmFace(url: s.coverUrl, poster: true, size: 53),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      bgmTitle(app, s),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      time == null
                                          ? context.tr(
                                              '时刻待定',
                                              'Time unavailable',
                                            )
                                          : bgmBroadcastTime(context, time),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: time == null
                                                ? null
                                                : Theme.of(
                                                    context,
                                                  ).colorScheme.primary,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right_rounded),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              )
            else if (items.isNotEmpty)
              BgmPosterGrid(
                controller: app,
                items: items,
                onOpen: (s) => openBgmSubject(context, app, s),
              )
            else if (data.loading)
              const SliverToBoxAdapter(
                child: NouveauPosterGridSkeleton(shrinkWrap: true),
              )
            else
              SliverToBoxAdapter(
                child: NouveauCrestEmptyState(
                  title: following
                      ? context.tr(
                          '这天没有追看的作品',
                          'Nothing on your list this day.',
                        )
                      : context.tr('这天还没有排期', 'No shows scheduled this day.'),
                  actionLabel: context.tr('查找动画', 'Find anime'),
                  onAction: () => openBangumiSearch(context, app),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 124)),
          ],
        ),
      );
    },
  );
}
