import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/bangumi_calendar_filter.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/home_screen.dart';
import 'package:shiori/ui/widgets/schedule_period_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

export 'package:shiori/data/bangumi_airing.dart' show bangumiDay;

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
  Widget build(BuildContext context) => HomeScreen(
    controller: controller,
    today: today,
    mainland: true,
    onNavigateTab: onHistory,
    onSearch: onSearch,
    offlineNotice: _OfflineInfo(app: controller),
  );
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
  bool following = false;
  BangumiCalendarSort _calendarSort = BangumiCalendarSort.popularity;
  bool _hideDropped = true;
  bool _hideWatched = false;
  bool _hideLowActivity = true;

  bool get _byTime => _calendarSort == BangumiCalendarSort.airtime;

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
  late final NouveauPagerController _dayPager = NouveauPagerController();

  @override
  void initState() {
    super.initState();
    data.index.prepare().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _dayPager.dispose();
    super.dispose();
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
    final wd = bgmWeekday(context, date.weekday);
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
    return bgmWeekday(context, d.weekday);
  }

  int get _activeFilterCount => [
    _hideDropped,
    _hideWatched,
    if (!following) _hideLowActivity,
  ].where((v) => v).length;

  Future<void> _openFilterSheet() async {
    await showNouveauModalSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          void toggle(VoidCallback mutate) {
            setState(mutate);
            setSheetState(() {});
          }

          return NouveauGlassBottomSheet(
            title: ctx.tr('放送表筛选', 'Schedule filters'),
            titleIcon: Icons.tune_rounded,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NouveauSwitchTile(
                  title: Text(ctx.tr('隐藏已抛弃', 'Hide dropped')),
                  subtitle: Text(
                    ctx.tr('不显示你已标记为「抛弃」的番剧', 'Hide titles marked as dropped'),
                  ),
                  value: _hideDropped,
                  onChanged: (v) => toggle(() => _hideDropped = v),
                ),
                NouveauSwitchTile(
                  title: Text(ctx.tr('隐藏已看过', 'Hide watched')),
                  subtitle: Text(
                    ctx.tr(
                      '不显示你已标记为「看过」的番剧',
                      'Hide titles marked as completed',
                    ),
                  ),
                  value: _hideWatched,
                  onChanged: (v) => toggle(() => _hideWatched = v),
                ),
                NouveauSwitchTile(
                  title: Text(ctx.tr('精简冷门杂项', 'Filter low-activity noise')),
                  subtitle: Text(
                    ctx.tr(
                      '隐藏零热度或无封面的杂项条目（已追番不受影响）',
                      'Hide zero-activity or coverless noise (tracked shows stay visible)',
                    ),
                  ),
                  value: _hideLowActivity,
                  onChanged: (v) => toggle(() => _hideLowActivity = v),
                ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      ),
    );
  }

  ({List<BangumiSubject> items, int hiddenCount, Map<int, DateTime> times})
  _resolveDay(DateTime date, DateTime now) {
    final day = date.weekday;
    final rawDay = data.calendar[day] ?? const <BangumiSubject>[];
    final times = <int, DateTime>{};
    if (_byTime) {
      for (final item in rawDay) {
        final time =
            data.index.broadcastForDate(item.id, date) ??
            data.index.broadcast(item.id, day, now.subtract(bangumiJstOffset));
        if (time != null) times[item.id] = time;
      }
    }
    final filtered = filterBangumiCalendarItems(
      items: rawDay,
      statusOf: (id) => app.bangumi.entry(id)?.status,
      onlyFollowing: following,
      hideDropped: _hideDropped,
      hideWatched: _hideWatched,
      hideLowActivity: _hideLowActivity,
      sort: _calendarSort,
      times: times,
    );
    return (
      items: filtered.items,
      hiddenCount: filtered.hiddenCount,
      times: times,
    );
  }

  List<Widget> _buildDaySlivers({
    required BuildContext context,
    required double x,
    required List<BangumiSubject> items,
    required Map<int, DateTime> times,
    required bool loading,
  }) {
    final zh = context.isChinese;
    return [
      if (items.isNotEmpty && _byTime)
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: x, vertical: 8),
          sliver: SliverList.separated(
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final s = items[i], time = times[s.id];
              final status = app.bangumi.entry(s.id)?.status;
              final doing = s.collection['doing'] ?? 0;
              final parts = <String>[
                if (status != null) bangumiStatusLabel(context, status),
                if (s.score > 0 && s.votes > 0)
                  context.tr(
                    '${s.score.toStringAsFixed(1)} 分',
                    s.score.toStringAsFixed(1),
                  ),
                if (doing > 0) zh ? '$doing 人在看' : '$doing watching',
                if (time == null) context.tr('时刻待定', 'Time unavailable'),
              ];
              return NouveauCatalogTile(
                onTap: () => openBgmSubject(context, app, s),
                leading: BgmFace(url: s.coverUrl, poster: true, size: 53),
                title: bgmTitle(app, s),
                titleLines: 2,
                subtitle: parts.join(' · '),
                accent: time == null ? '' : bgmBroadcastTime(context, time),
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
      else if (loading)
        const SliverToBoxAdapter(
          child: NouveauPosterGridSkeleton(shrinkWrap: true),
        )
      else
        NouveauCrestEmptyState.sliver(
          bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
          title: following
              ? context.tr('这天没有追看的作品', 'Nothing on your list this day.')
              : context.tr('这天还没有排期', 'No shows scheduled this day.'),
          actionLabel: context.tr('查找动画', 'Find anime'),
          onAction: () => openBangumiSearch(context, app),
        ),
      if (loading || items.isNotEmpty)
        SliverToBoxAdapter(
          child: SizedBox(
            height: NouveauAdaptiveShell.scrollPaddingOf(context),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([data, app, app.bangumi]),
    builder: (context, _) {
      final now = widget.today ?? bangumiDay(DateTime.now()).date;
      final x = bgmInset(context);
      final zh = context.isChinese;
      final isRecent = _mode == _BgmCalendarMode.recent;

      var dates = const <DateTime>[];
      var selected = 0;
      var activeDate = now;
      var isTodaySelected = true;
      var activeDay = (
        items: const <BangumiSubject>[],
        hiddenCount: 0,
        times: const <int, DateTime>{},
      );
      if (isRecent) {
        dates = _window == _BgmDayWindow.past7
            ? List<DateTime>.generate(
                7,
                (i) => now.subtract(Duration(days: 7 - i)),
              )
            : List<DateTime>.generate(8, (i) => now.add(Duration(days: i)));
        final defaultIdx = _window == _BgmDayWindow.past7 ? 6 : 0;
        final foundIdx = selectedDate == null
            ? -1
            : dates.indexWhere((v) => v == selectedDate);
        selected = foundIdx >= 0 ? foundIdx : defaultIdx;
        activeDate = dates[selected];
        isTodaySelected = _window == _BgmDayWindow.next7 && selected == 0;
        activeDay = _resolveDay(activeDate, now);
      }

      // Seasonal / custom period data (Kazumi-style).
      _SeasonalSnapshot? seasonSnap;
      var filteredByFollow = const <BangumiSubject>[];
      var seasonHiddenCount = 0;
      final weekdayCounts = <int, int>{};
      var seasonItems = const <BangumiSubject>[];
      if (!isRecent) {
        seasonSnap = _seasonCache[_seasonKey(_period, _seasonSort)];
        final rawSeasonal = seasonSnap?.items ?? const <BangumiSubject>[];
        final filteredSeason = filterBangumiCalendarItems(
          items: rawSeasonal,
          statusOf: (id) => app.bangumi.entry(id)?.status,
          onlyFollowing: following,
          hideDropped: _hideDropped,
          hideWatched: _hideWatched,
          hideLowActivity: _hideLowActivity,
          sort: _seasonSort == 'rank'
              ? BangumiCalendarSort.rating
              : BangumiCalendarSort.popularity,
        );
        final hasActivity = rawSeasonal.any((s) => bangumiSubjectHeat(s) > 0);
        filteredByFollow = _seasonSort == 'date'
            ? (rawSeasonal.where((s) {
                final status = app.bangumi.entry(s.id)?.status;
                if (following &&
                    status != BangumiStatus.watching &&
                    status != BangumiStatus.wish) {
                  return false;
                }
                if (_hideDropped && status == BangumiStatus.dropped) {
                  return false;
                }
                if (_hideWatched && status == BangumiStatus.completed) {
                  return false;
                }
                if (_hideLowActivity &&
                    !following &&
                    status == null &&
                    (s.nsfw || (hasActivity && isBangumiCalendarNoise(s)))) {
                  return false;
                }
                return true;
              }).toList())
            : filteredSeason.items;
        seasonHiddenCount = filteredSeason.hiddenCount;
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

      final loading = isRecent
          ? data.weekLoading && data.calendar.isEmpty
          : _seasonLoading;
      final filterCount = _activeFilterCount;
      final filterLabel = filterCount > 0
          ? context.tr('筛选 · $filterCount', 'Filter · $filterCount')
          : context.tr('筛选', 'Filter');

      final headerSection = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: bgmPadding(context, bottom: 8),
            child: PrismSectionHeader(
              title: isRecent
                  ? context.tr('每周放送', 'Weekly schedule')
                  : context.tr('季度番表', 'Seasonal schedule'),
              large: true,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isRecent)
                    NouveauIconButton(
                      tooltip: _byTime
                          ? context.tr('查看封面', 'Show posters')
                          : context.tr('查看放送时刻', 'Show airtimes'),
                      onPressed: () => setState(
                        () => _calendarSort = _byTime
                            ? BangumiCalendarSort.popularity
                            : BangumiCalendarSort.airtime,
                      ),
                      icon: Icon(
                        _byTime
                            ? Icons.grid_view_rounded
                            : Icons.schedule_rounded,
                      ),
                    ),
                  NouveauIconButton(
                    tooltip: context.tr('刷新', 'Refresh'),
                    onPressed: (isRecent ? data.loading : _seasonLoading)
                        ? null
                        : (isRecent
                              ? app.refreshHome
                              : () => _loadSeason(forceRefresh: true)),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
          ),
          SingleChildScrollView(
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
                if (isRecent) ...[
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
                    NouveauButton(
                      variant: NouveauButtonVariant.text,
                      onPressed: () => setState(() {
                        _window = _BgmDayWindow.next7;
                        selectedDate = null;
                      }),
                      icon: const Icon(Icons.today_rounded, size: 16),
                      label: Text(context.tr('回到今天', 'Today')),
                      size: NouveauControlSize.compact,
                    ),
                  ],
                ],
              ],
            ),
          ),
          if (isRecent) ...[
            NouveauDayPillStrip(
              height: 64,
              padding: EdgeInsets.symmetric(horizontal: x),
              progress: _dayPager,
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
                () => selectedDate = (_window == _BgmDayWindow.next7 && n == 0)
                    ? null
                    : dates[n],
              ),
            ),
            const SizedBox(height: 8),
            NouveauScrollStrip(
              padding: EdgeInsets.symmetric(horizontal: x),
              spacing: 8,
              children: [
                NouveauTabs<bool>.segmented(
                  selected: following,
                  options: {
                    false: context.tr('全部', 'All'),
                    true: context.tr('在看与想看', 'Watching & planned'),
                  },
                  onSelect: (v) => setState(() => following = v),
                ),
                NouveauSelectPill<BangumiCalendarSort>(
                  icon: Icons.sort_rounded,
                  selected: _calendarSort,
                  highlighted: _calendarSort != BangumiCalendarSort.popularity,
                  options: {
                    BangumiCalendarSort.popularity: context.tr('热度', 'Popular'),
                    BangumiCalendarSort.rating: context.tr('评分', 'Top rated'),
                    BangumiCalendarSort.airtime: context.tr('时刻', 'Airtime'),
                  },
                  onSelect: (sort) => setState(() => _calendarSort = sort),
                ),
                NouveauSelectablePill(
                  label: filterLabel,
                  selected: filterCount > 0,
                  onTap: _openFilterSheet,
                ),
              ],
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(x, 6, x, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      _dateCaption(context, activeDate, now),
                      if (_byTime)
                        context.tr(
                          '时刻来自 bangumi-data，实际更新以片源为准',
                          'Airtimes from bangumi-data; actual release times vary',
                        )
                      else if (_calendarSort == BangumiCalendarSort.rating)
                        context.tr('按评分排序', 'Sorted by rating')
                      else
                        context.tr(
                          '按热度排序 · 日本时间',
                          'Sorted by popularity · JST',
                        ),
                      if (activeDay.hiddenCount > 0)
                        context.tr(
                          '已过滤 ${activeDay.hiddenCount} 项',
                          '${activeDay.hiddenCount} filtered',
                        ),
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (data.weekOffline) _OfflineInfo(app: app),
                ],
              ),
            ),
          ],
        ],
      );

      if (isRecent) {
        return LayoutBuilder(
          builder: (context, bounds) {
            if (bounds.maxHeight >= 520) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  headerSection,
                  Expanded(
                    child: NouveauSwipePager(
                      key: ValueKey(_window),
                      controller: _dayPager,
                      count: dates.length,
                      index: selected,
                      onBoundarySwipe: (dir) {
                        if (dir < 0 && _window == _BgmDayWindow.next7) {
                          _switchWindow(_BgmDayWindow.past7, now);
                        } else if (dir > 0 && _window == _BgmDayWindow.past7) {
                          _switchWindow(_BgmDayWindow.next7, now);
                        }
                      },
                      onIndexChanged: (n) => setState(
                        () => selectedDate =
                            (_window == _BgmDayWindow.next7 && n == 0)
                            ? null
                            : dates[n],
                      ),
                      itemBuilder: (context, i) {
                        final dayData = _resolveDay(dates[i], now);
                        return NouveauRefreshIndicator(
                          onRefresh: app.refreshHome,
                          child: CustomScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: _buildDaySlivers(
                              context: context,
                              x: x,
                              items: dayData.items,
                              times: dayData.times,
                              loading: loading,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            }
            return NouveauRefreshIndicator(
              onRefresh: app.refreshHome,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: headerSection),
                  ..._buildDaySlivers(
                    context: context,
                    x: x,
                    items: activeDay.items,
                    times: activeDay.times,
                    loading: loading,
                  ),
                ],
              ),
            );
          },
        );
      }

      return NouveauRefreshIndicator(
        onRefresh: () => _loadSeason(forceRefresh: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: headerSection),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(x, 0, x, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        NouveauIconButton(
                          tooltip: context.tr('上一时间段', 'Previous period'),
                          onPressed: () => _setPeriod(_period.previous()),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Expanded(
                          child: Center(
                            child: NouveauButton(
                              variant: NouveauButtonVariant.tonal,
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
                        NouveauIconButton(
                          tooltip: context.tr('下一时间段', 'Next period'),
                          onPressed: () => _setPeriod(_period.next()),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    NouveauScrollStrip(
                      spacing: 6,
                      children: [
                        NouveauSelectablePill(
                          label: context.tr(
                            '全部 (${filteredByFollow.length})',
                            'All (${filteredByFollow.length})',
                          ),
                          selected: _seasonWeekday == 0,
                          onTap: () => setState(() => _seasonWeekday = 0),
                        ),
                        for (var wd = 1; wd <= 7; wd++)
                          NouveauSelectablePill(
                            label: weekdayCounts[wd] != null
                                ? '${bgmWeekday(context, wd)} (${weekdayCounts[wd]})'
                                : bgmWeekday(context, wd),
                            selected: _seasonWeekday == wd,
                            onTap: () => setState(() => _seasonWeekday = wd),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    NouveauScrollStrip(
                      spacing: 8,
                      children: [
                        NouveauTabs<bool>.segmented(
                          selected: following,
                          options: {
                            false: context.tr('全部', 'All'),
                            true: context.tr('在看与想看', 'Watching & planned'),
                          },
                          onSelect: (v) => setState(() => following = v),
                        ),
                        NouveauSelectPill<String>(
                          icon: Icons.sort_rounded,
                          selected: _seasonSort,
                          highlighted: _seasonSort != 'rank',
                          options: {
                            'rank': context.tr('按评分', 'Top rated'),
                            'heat': context.tr('按热度', 'Popular'),
                            'date': context.tr('按开播日', 'Premiere'),
                          },
                          onSelect: (sortKey) {
                            if (_seasonSort == sortKey) return;
                            setState(() => _seasonSort = sortKey);
                            unawaited(_loadSeason());
                          },
                        ),
                        NouveauSelectablePill(
                          label: filterLabel,
                          selected: filterCount > 0,
                          onTap: _openFilterSheet,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        seasonSnap?.offline == true
                            ? context.tr(
                                '${_period.startDate} ~ ${_period.endDate} · 当前为离线番库结果',
                                '${_period.startDate} – ${_period.endDate} · Offline index results',
                              )
                            : '${_period.startDate} ~ ${_period.endDate}',
                        if (seasonHiddenCount > 0)
                          context.tr(
                            '已过滤 $seasonHiddenCount 项',
                            '$seasonHiddenCount filtered',
                          ),
                      ].join(' · '),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            if (loading && seasonItems.isEmpty)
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
              NouveauCrestEmptyState.sliver(
                bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
                title: context.tr(
                  '该时间段暂无符合条件的番剧',
                  'No anime found in this period.',
                ),
                actionLabel: context.tr('选择其他时间段', 'Pick another period'),
                onAction: () => _pickPeriod(now),
              ),
            if (loading || seasonItems.isNotEmpty)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: NouveauAdaptiveShell.scrollPaddingOf(context),
                ),
              ),
          ],
        ),
      );
    },
  );
}
