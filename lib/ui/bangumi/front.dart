import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/picks.dart';
import 'package:shiori/ui/bangumi/spotlight.dart';
import 'package:shiori/ui/bangumi/up_next.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/schedule_period_sheet.dart';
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
          final date = today ?? bangumiDay(DateTime.now()).date;
          final weekday = date.weekday;
          final airing = data.calendar[weekday] ?? [];
          final progress = app.resumeListFor(mode: ViewingMode.mainland);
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
              cacheExtent: 600,
              addAutomaticKeepAlives: false,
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
                        tooltip: context.tr('追番动漫源', 'Playback sources'),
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
                if (picks.isNotEmpty || data.loading)
                  inset(
                    RepaintBoundary(
                      child: BangumiSpotlight(
                        app: app,
                        items: picks,
                        fromChart: data.trending.isNotEmpty,
                      ),
                    ),
                  ),
                if (data.offline) inset(_OfflineInfo(app: app)),
                if (!data.loading && picks.isEmpty)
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
                    (data.weekLoading && data.calendar.isEmpty)) ...[
                  inset(
                    BgmLabel(
                      data.bundledWeek
                          ? context.tr('内置放送表', 'Local schedule')
                          : context.tr('今日放送', 'Airing today'),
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
                if (data.trending.isNotEmpty || data.trendingLoading) ...[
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
            final watchedAt = entry.formatWatchedAt(chinese: context.isChinese);
            final epLabel = context.isChinese
                ? '第 ${entry.episodeNumber} 集'
                : 'EP ${entry.episodeNumber}';
            final status = [
              '$epLabel · ${entry.formattedProgress}',
              if (watchedAt.isNotEmpty) watchedAt,
            ].join(' · ');
            return ResumeBackdropCard(
              width: width,
              title: entry.titleFor(app.titleLanguage),
              posterUrl: entry.posterUrl,
              backdropUrl: entry.backdropUrl,
              statusLabel: status,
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

enum _BgmCalendarMode { recent, seasonal }

enum _BgmDayWindow { past7, next7 }

typedef _SeasonalSnapshot = ({List<BangumiSubject> items, bool offline});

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
  _BgmCalendarMode _mode = _BgmCalendarMode.recent;
  _BgmDayWindow _window = _BgmDayWindow.next7;
  DateTime? selectedDate;
  bool following = false, byTime = false;

  // Kazumi-style seasonal / custom date-range state.
  late SchedulePeriod _period = SchedulePeriod.current(
    widget.today ?? bangumiDay(DateTime.now()).date,
  );
  int _seasonWeekday = 0; // 0 = All weekdays, 1..7 = Mon..Sun
  String _seasonSort = 'rank'; // 'rank', 'heat', 'date'
  final Map<String, _SeasonalSnapshot> _seasonCache =
      <String, _SeasonalSnapshot>{};
  bool _seasonLoading = false;
  int _seasonRequest = 0;

  @override
  void initState() {
    super.initState();
    data.index.prepare().then((_) {
      if (mounted) setState(() {});
    });
  }

  static const _maxSeasonCache = 24;

  String _seasonKey(SchedulePeriod period, String sort) =>
      '${period.startDate}:${period.endDate}:$sort';

  void _putSeasonCache(String key, _SeasonalSnapshot snap) {
    _seasonCache.remove(key);
    _seasonCache[key] = snap;
    while (_seasonCache.length > _maxSeasonCache) {
      _seasonCache.remove(_seasonCache.keys.first);
    }
  }

  Future<void> _loadSeason({bool forceRefresh = false}) async {
    final period = _period;
    final sort = _seasonSort;
    final key = _seasonKey(period, sort);
    final req = ++_seasonRequest;
    if (!forceRefresh && _seasonCache.containsKey(key)) {
      final hit = _seasonCache.remove(key)!;
      _seasonCache[key] = hit;
      if (mounted) setState(() => _seasonLoading = false);
      return;
    }
    if (mounted) setState(() => _seasonLoading = true);

    final apiSort = sort == 'date' ? 'match' : sort;
    final merged = <int, BangumiSubject>{};
    var offline = false;
    try {
      for (var page = 0; page < 3; page++) {
        if (!mounted || req != _seasonRequest) return;
        final result = await app.bangumi.client.search(
          '',
          sort: apiSort,
          airDates: ['>=${period.startDate}', '<=${period.endDate}'],
          offset: page * 20,
          limit: 20,
        );
        if (!mounted || req != _seasonRequest) return;
        for (final item in result.items) {
          merged.putIfAbsent(item.id, () => item);
        }
        if (result.items.length < 20 || merged.length >= result.total) break;
      }
    } catch (_) {
      offline = true;
    }

    if (!mounted || req != _seasonRequest) return;
    if (merged.isEmpty) {
      final local = await data.index.byDateRange(
        period.startDate,
        period.endDate,
      );
      if (!mounted || req != _seasonRequest) return;
      for (final item in local) {
        merged.putIfAbsent(item.id, () => item);
      }
      if (local.isNotEmpty) offline = true;
    }

    final list = merged.values.toList();
    if (sort == 'date') {
      list.sort((a, b) {
        final cmp = b.date.compareTo(a.date);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    }

    if (!mounted || req != _seasonRequest) return;
    setState(() {
      _putSeasonCache(key, (items: list, offline: offline));
      _seasonLoading = false;
    });
  }

  void _switchMode(_BgmCalendarMode mode) {
    if (mode == _mode) return;
    setState(() => _mode = mode);
    if (mode == _BgmCalendarMode.seasonal) {
      unawaited(_loadSeason());
    }
  }

  void _switchWindow(_BgmDayWindow window, DateTime now) {
    if (window == _window) return;
    setState(() {
      _window = window;
      selectedDate = window == _BgmDayWindow.past7
          ? now.subtract(const Duration(days: 1))
          : null;
    });
  }

  void _setPeriod(SchedulePeriod next) {
    if (next == _period) return;
    setState(() {
      _period = next;
      _seasonWeekday = 0;
    });
    unawaited(_loadSeason());
  }

  Future<void> _pickPeriod(DateTime now) async {
    final picked = await showSchedulePeriodPicker(
      context,
      current: _period,
      today: now,
      allowCustomRange: true,
    );
    if (picked != null && mounted) {
      _setPeriod(picked);
    }
  }

  static int? _weekdayOf(String isoDate) {
    if (isoDate.length < 10) return null;
    return DateTime.tryParse(isoDate.substring(0, 10))?.weekday;
  }

  String _dateCaption(BuildContext context, DateTime date, DateTime now) {
    final diff = date.difference(now).inDays;
    final wd = _day(context, date.weekday);
    final base = context.isChinese
        ? '${date.month}月${date.day}日 $wd'
        : '${date.month}/${date.day} $wd';
    if (diff == 0) return context.tr('$base · 今天', '$base · Today');
    if (diff == -1) return context.tr('$base · 昨天', '$base · Yesterday');
    if (diff == 1) return context.tr('$base · 明天', '$base · Tomorrow');
    if (diff < 0) {
      return context.tr('$base · ${-diff} 天前', '$base · ${-diff}d ago');
    }
    return context.tr('$base · $diff 天后', '$base · in ${diff}d');
  }

  String _pillLabel(BuildContext context, DateTime d, DateTime now) {
    final diff = d.difference(now).inDays;
    if (diff == 0) return context.tr('今天', 'Today');
    if (diff == -1) return context.tr('昨天', 'Yest.');
    return _day(context, d.weekday);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([data, app, app.bangumi]),
    builder: (context, _) {
      final now = widget.today ?? bangumiDay(DateTime.now()).date;
      final x = bgmInset(context);
      final zh = context.isChinese;
      final isRecent = _mode == _BgmCalendarMode.recent;

      // Compute only the active tab's data to avoid wasted sorting/parsing.
      var dates = const <DateTime>[];
      var selected = 0;
      var activeDate = now;
      var isTodaySelected = true;
      var items = const <BangumiSubject>[];
      final times = <int, DateTime>{};
      if (isRecent) {
        dates = _window == _BgmDayWindow.past7
            ? List<DateTime>.generate(
                7,
                (i) => now.subtract(Duration(days: 7 - i)),
              )
            : List<DateTime>.generate(8, (i) => now.add(Duration(days: i)));
        // A chosen date stays selected while it belongs to the active window.
        // When it passes, fall back to Today (index 0 in next7) or Yesterday.
        final defaultIdx = _window == _BgmDayWindow.past7 ? 6 : 0;
        final foundIdx = selectedDate == null
            ? -1
            : dates.indexWhere((v) => v == selectedDate);
        selected = foundIdx >= 0 ? foundIdx : defaultIdx;
        activeDate = dates[selected];
        final day = activeDate.weekday;
        isTodaySelected = _window == _BgmDayWindow.next7 && selected == 0;

        items = (data.calendar[day] ?? const <BangumiSubject>[]).where((s) {
          final status = app.bangumi.entry(s.id)?.status;
          return !following ||
              status == BangumiStatus.watching ||
              status == BangumiStatus.wish;
        }).toList();
        if (byTime) {
          for (final item in items) {
            final time =
                data.index.broadcastForDate(item.id, activeDate) ??
                data.index.broadcast(
                  item.id,
                  day,
                  now.subtract(bangumiJstOffset),
                );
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
      }

      // Seasonal / custom period data (Kazumi-style).
      _SeasonalSnapshot? seasonSnap;
      var filteredByFollow = const <BangumiSubject>[];
      final weekdayCounts = <int, int>{};
      var seasonItems = const <BangumiSubject>[];
      if (!isRecent) {
        seasonSnap = _seasonCache[_seasonKey(_period, _seasonSort)];
        final rawSeasonal = seasonSnap?.items ?? const <BangumiSubject>[];
        filteredByFollow = rawSeasonal.where((s) {
          final status = app.bangumi.entry(s.id)?.status;
          return !following ||
              status == BangumiStatus.watching ||
              status == BangumiStatus.wish;
        }).toList();
        for (final s in filteredByFollow) {
          final wd = _weekdayOf(s.date);
          if (wd != null) weekdayCounts[wd] = (weekdayCounts[wd] ?? 0) + 1;
        }
        seasonItems = _seasonWeekday == 0
            ? filteredByFollow
            : filteredByFollow
                  .where((s) => _weekdayOf(s.date) == _seasonWeekday)
                  .toList();
      }

      return RefreshIndicator(
        onRefresh: _mode == _BgmCalendarMode.recent
            ? app.refreshHome
            : () => _loadSeason(forceRefresh: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: bgmPadding(context, bottom: 8),
                child: PrismSectionHeader(
                  title: _mode == _BgmCalendarMode.recent
                      ? context.tr('每周放送', 'Weekly schedule')
                      : context.tr('季度番表', 'Seasonal schedule'),
                  large: true,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_mode == _BgmCalendarMode.recent)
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
                        onPressed:
                            (_mode == _BgmCalendarMode.recent
                                ? data.loading
                                : _seasonLoading)
                            ? null
                            : (_mode == _BgmCalendarMode.recent
                                  ? app.refreshHome
                                  : () => _loadSeason(forceRefresh: true)),
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.fromLTRB(x, 0, x, 10),
                child: Row(
                  children: [
                    PrismSegmentedPill<_BgmCalendarMode>(
                      key: const ValueKey('bgm-calendar-mode'),
                      compact: true,
                      selected: _mode,
                      onChanged: _switchMode,
                      options: [
                        PillOption(
                          value: _BgmCalendarMode.recent,
                          label: context.tr('近期 ±7天', '±7 days'),
                        ),
                        PillOption(
                          value: _BgmCalendarMode.seasonal,
                          label: context.tr('季度与时间段', 'Seasons'),
                        ),
                      ],
                    ),
                    if (_mode == _BgmCalendarMode.recent) ...[
                      const SizedBox(width: 8),
                      PrismSegmentedPill<_BgmDayWindow>(
                        key: const ValueKey('bgm-day-window'),
                        compact: true,
                        selected: _window,
                        onChanged: (w) => _switchWindow(w, now),
                        options: [
                          PillOption(
                            value: _BgmDayWindow.past7,
                            label: context.tr('前 7 天', 'Past 7d'),
                          ),
                          PillOption(
                            value: _BgmDayWindow.next7,
                            label: context.tr('后 7 天', 'Next 7d'),
                          ),
                        ],
                      ),
                      if (!isTodaySelected) ...[
                        const SizedBox(width: 6),
                        TextButton.icon(
                          onPressed: () => setState(() {
                            _window = _BgmDayWindow.next7;
                            selectedDate = null;
                          }),
                          icon: const Icon(Icons.today_rounded, size: 16),
                          label: Text(context.tr('回到今天', 'Today')),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            if (_mode == _BgmCalendarMode.recent) ...[
              SliverToBoxAdapter(
                child: NouveauDayPillStrip(
                  height: 66,
                  padding: EdgeInsets.symmetric(horizontal: x),
                  items: [
                    for (final d in dates)
                      NouveauDayPillItem(
                        label: _pillLabel(context, d, now),
                        isToday: d == now,
                        dateLabel: d.day.toString().padLeft(2, '0'),
                        semanticLabel: MaterialLocalizations.of(
                          context,
                        ).formatFullDate(d),
                      ),
                  ],
                  selectedIndex: selected,
                  onSelect: (n) => setState(
                    () => selectedDate =
                        (_window == _BgmDayWindow.next7 && n == 0)
                        ? null
                        : dates[n],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: bgmPadding(context, bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: BgmTabs<bool>(
                              selected: following,
                              options: {
                                false: context.tr('全部', 'All'),
                                true: context.tr('在看与想看', 'Watching & planned'),
                              },
                              onSelect: (v) => setState(() => following = v),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${_dateCaption(context, activeDate, now)} · '
                        '${byTime ? context.tr('时刻来自 bangumi-data，实际更新以片源为准', 'Airtimes from bangumi-data; actual release times vary') : context.tr('按日本时间排列 · 覆盖前 7 天至后 7 天', 'JST weekly plan · Covers past 7 to next 7 days')}',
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
                                BgmFace(
                                  url: s.coverUrl,
                                  poster: true,
                                  size: 53,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
              else if (data.weekLoading && data.calendar.isEmpty)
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
            ] else ...[
              // Kazumi-style Year / Season / Custom Date Range controls.
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(x, 0, x, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: context.tr('上一时间段', 'Previous period'),
                            onPressed: () => _setPeriod(_period.previous()),
                            icon: const Icon(Icons.chevron_left_rounded),
                          ),
                          Expanded(
                            child: Center(
                              child: FilledButton.tonalIcon(
                                key: const ValueKey('bgm-period-button'),
                                onPressed: () => _pickPeriod(now),
                                icon: const Icon(
                                  Icons.calendar_month_rounded,
                                  size: 18,
                                ),
                                label: Text(_period.label(chinese: zh)),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: context.tr('下一时间段', 'Next period'),
                            onPressed: () => _setPeriod(_period.next()),
                            icon: const Icon(Icons.chevron_right_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            NouveauSelectablePill(
                              label: context.tr(
                                '全部 (${filteredByFollow.length})',
                                'All (${filteredByFollow.length})',
                              ),
                              selected: _seasonWeekday == 0,
                              onTap: () => setState(() => _seasonWeekday = 0),
                            ),
                            for (var wd = 1; wd <= 7; wd++) ...[
                              const SizedBox(width: 6),
                              NouveauSelectablePill(
                                label: weekdayCounts[wd] != null
                                    ? '${_day(context, wd)} (${weekdayCounts[wd]})'
                                    : _day(context, wd),
                                selected: _seasonWeekday == wd,
                                onTap: () =>
                                    setState(() => _seasonWeekday = wd),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          BgmTabs<bool>(
                            selected: following,
                            options: {
                              false: context.tr('全部', 'All'),
                              true: context.tr('在看与想看', 'Watching & planned'),
                            },
                            onSelect: (v) => setState(() => following = v),
                          ),
                          for (final (sortKey, sortLabel) in [
                            ('rank', context.tr('按评分', 'Top rated')),
                            ('heat', context.tr('按热度', 'Popular')),
                            ('date', context.tr('按开播日', 'Premiere')),
                          ])
                            NouveauSelectablePill(
                              label: sortLabel,
                              selected: _seasonSort == sortKey,
                              onTap: () {
                                if (_seasonSort == sortKey) return;
                                setState(() => _seasonSort = sortKey);
                                unawaited(_loadSeason());
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        seasonSnap?.offline == true
                            ? context.tr(
                                '${_period.startDate} ~ ${_period.endDate} · 当前为离线番库结果',
                                '${_period.startDate} – ${_period.endDate} · Offline index results',
                              )
                            : '${_period.startDate} ~ ${_period.endDate}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              if (_seasonLoading && seasonItems.isEmpty)
                const SliverToBoxAdapter(
                  child: NouveauPosterGridSkeleton(shrinkWrap: true),
                )
              else if (seasonItems.isNotEmpty)
                BgmPosterGrid(
                  controller: app,
                  items: seasonItems,
                  onOpen: (s) => openBgmSubject(context, app, s),
                )
              else
                SliverToBoxAdapter(
                  child: NouveauCrestEmptyState(
                    title: context.tr(
                      '该时间段暂无符合条件的番剧',
                      'No anime found in this period.',
                    ),
                    actionLabel: context.tr('选择其他时间段', 'Pick another period'),
                    onAction: () => _pickPeriod(now),
                  ),
                ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 124)),
          ],
        ),
      );
    },
  );
}
