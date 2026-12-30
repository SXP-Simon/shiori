import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/widgets/schedule_period_sheet.dart';

enum _ScheduleTab { recent, seasonal }

enum _DayWindow { past7, next7 }

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key, required this.controller, this.today});

  final AppController controller;
  final DateTime? today;

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _weekdaysZh = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  late final DateTime _jstToday;
  _ScheduleTab _tab = _ScheduleTab.recent;
  _DayWindow _window = _DayWindow.next7;
  int _selectedDayIndex = 1; // Index 1 in next7 = Today (Index 0 = Yesterday)
  bool _useLocalClock = false;

  static const _maxDailyCache = 32;
  static const _maxSeasonCache = 24;

  final Map<String, List<ScheduleEntry>> _cache =
      <String, List<ScheduleEntry>>{};
  bool _loading = false;
  bool _hasError = false;
  int _request = 0;

  // Kazumi-style seasonal browser state.
  late SchedulePeriod _period;
  String _seasonSort = 'POPULARITY_DESC';
  final Map<String, ({List<AniListMediaInfo> items, bool offline})>
  _seasonCache = <String, ({List<AniListMediaInfo> items, bool offline})>{};
  bool _seasonLoading = false;
  bool _seasonError = false;
  int _seasonRequest = 0;
  late final NouveauPagerController _dayPager = NouveauPagerController(
    initialPage: _selectedDayIndex,
  );

  @override
  void dispose() {
    _dayPager.dispose();
    super.dispose();
  }

  void _putDailyCache(String key, List<ScheduleEntry> entries) {
    _cache.remove(key);
    _cache[key] = entries;
    while (_cache.length > _maxDailyCache) {
      _cache.remove(_cache.keys.first);
    }
  }

  void _putSeasonCache(
    String key,
    List<AniListMediaInfo> items, {
    bool offline = false,
  }) {
    _seasonCache.remove(key);
    _seasonCache[key] = (items: items, offline: offline);
    while (_seasonCache.length > _maxSeasonCache) {
      _seasonCache.remove(_seasonCache.keys.first);
    }
  }

  @override
  void initState() {
    super.initState();
    final nowJst =
        widget.today ?? DateTime.now().toUtc().add(const Duration(hours: 9));
    // Calendar arithmetic in UTC avoids local daylight saving transitions.
    _jstToday = DateTime.utc(nowJst.year, nowJst.month, nowJst.day);
    _period = SchedulePeriod.current(_jstToday);
    _loadForDay(_activeDays[_selectedDayIndex]);
  }

  /// Animeko-style 15-day coverage: Past 7 days (-7..-1) and Yesterday/Today + Next 7 days (-1..+7).
  List<DateTime> get _activeDays => switch (_window) {
    _DayWindow.past7 => List<DateTime>.generate(
      7,
      (i) => _jstToday.subtract(Duration(days: 7 - i)),
    ),
    _DayWindow.next7 => List<DateTime>.generate(
      9,
      (i) => _jstToday.add(Duration(days: i - 1)),
    ),
  };

  String _dateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _dayPillLabel(DateTime day, {required bool compact}) {
    final diff = day.difference(_jstToday).inDays;
    if (diff == 0) return context.tr('今日', 'Today');
    if (diff == -1) return context.tr('昨日', compact ? 'Yest.' : 'Yesterday');
    if (diff == 1) return context.tr('明日', compact ? 'Tmrw' : 'Tomorrow');
    return (context.isChinese ? _weekdaysZh : _weekdays)[day.weekday - 1];
  }

  String _dateCaption(DateTime day) {
    final diff = day.difference(_jstToday).inDays;
    final wd = (context.isChinese ? _weekdaysZh : _weekdays)[day.weekday - 1];
    final datePart = context.isChinese
        ? '${day.month}月${day.day}日 $wd'
        : '${day.month}/${day.day} $wd';
    if (diff == 0) return context.tr('$datePart · 今日', '$datePart · Today');
    if (diff == -1) {
      return context.tr('$datePart · 昨天', '$datePart · Yesterday');
    }
    if (diff == 1) return context.tr('$datePart · 明天', '$datePart · Tomorrow');
    if (diff < 0) {
      return context.tr('$datePart · ${-diff} 天前', '$datePart · ${-diff}d ago');
    }
    return context.tr('$datePart · $diff 天后', '$datePart · in ${diff}d');
  }

  Future<void> _loadForDay(DateTime date, {bool forceRefresh = false}) async {
    final key = _dateKey(date);
    final request = ++_request;
    if (!forceRefresh && _cache.containsKey(key)) {
      final hit = _cache.remove(key)!;
      _cache[key] = hit;
      if (mounted) {
        setState(() {
          _loading = false;
          _hasError = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _hasError = false;
      });
    }

    try {
      final entries = await widget.controller.client.fetchSchedule(date);
      if (!mounted || request != _request) return;
      setState(() {
        _putDailyCache(key, entries);
        _loading = false;
        _hasError = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _hasError = true;
      });
    }
  }

  String _seasonCacheKey(SchedulePeriod period, String sort) =>
      '${period.startDate}:${period.endDate}:$sort';

  Future<void> _loadSeason({bool forceRefresh = false}) async {
    final period = _period;
    final season = period.season ?? AnimeSeason.fromMonth(period.startMonth);
    final key = _seasonCacheKey(period, _seasonSort);
    final request = ++_seasonRequest;
    if (!forceRefresh && _seasonCache.containsKey(key)) {
      final hit = _seasonCache.remove(key)!;
      _seasonCache[key] = hit;
      if (mounted) {
        setState(() {
          _seasonLoading = false;
          _seasonError = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _seasonLoading = true;
        _seasonError = false;
      });
    }
    try {
      final items = await widget.controller.anilist.browseAnime(
        season: season.aniListName,
        seasonYear: period.startYear,
        sort: _seasonSort,
        perPage: 36,
        token: widget.controller.anilistToken,
      );
      if (!mounted || request != _seasonRequest) return;
      setState(() {
        _putSeasonCache(key, items);
        _seasonLoading = false;
        _seasonError = false;
      });
    } catch (_) {
      // Fall back to the bundled offline TitleIndex so AniList 429 rate-limits
      // or transient network outages still show seasonal anime.
      final localRows = await widget.controller.catalog.index.byDateRangeRows(
        period.startDate,
        period.endDate,
        limit: 60,
      );
      if (!mounted || request != _seasonRequest) return;
      final fallback = <AniListMediaInfo>[];
      final seenIds = <int>{};
      for (final row in localRows) {
        final alId = row.aniList;
        if (alId == null || alId <= 0 || !seenIds.add(alId)) continue;
        final en = row.bestEnglishTitle;
        fallback.add(
          AniListMediaInfo(
            id: alId,
            idMal: row.mal,
            siteUrl: 'https://anilist.co/anime/$alId',
            englishTitle: en,
            romajiTitle: en.isNotEmpty ? en : row.nameNative,
            preferredTitle: en.isNotEmpty
                ? en
                : (row.nameNative.isNotEmpty ? row.nameNative : row.nameCn),
            nativeTitle: row.nameNative.isNotEmpty
                ? row.nameNative
                : row.nameCn,
            format: row.format,
            season: season.aniListName,
            seasonYear: row.year ?? period.startYear,
          ),
        );
      }
      setState(() {
        if (fallback.isNotEmpty) {
          _putSeasonCache(key, fallback, offline: true);
          _seasonError = false;
        } else {
          _seasonError = true;
        }
        _seasonLoading = false;
      });
    }
  }

  void _switchWindow(_DayWindow window) {
    if (window == _window) return;
    setState(() {
      _window = window;
      // Past 7 days focuses Yesterday (index 6); Next 7 days focuses Today (index 1).
      _selectedDayIndex = window == _DayWindow.past7 ? 6 : 1;
    });
    _loadForDay(_activeDays[_selectedDayIndex]);
  }

  void _selectDay(int index) {
    if (index == _selectedDayIndex) return;
    setState(() => _selectedDayIndex = index);
    _loadForDay(_activeDays[index]);
  }

  void _jumpToToday() {
    setState(() {
      _tab = _ScheduleTab.recent;
      _window = _DayWindow.next7;
      _selectedDayIndex = 1;
    });
    _loadForDay(_jstToday);
  }

  void _switchTab(_ScheduleTab tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    if (tab == _ScheduleTab.seasonal) {
      unawaited(_loadSeason());
    }
  }

  void _setPeriod(SchedulePeriod next) {
    if (next == _period) return;
    setState(() => _period = next);
    unawaited(_loadSeason());
  }

  Future<void> _pickPeriod() async {
    final picked = await showSchedulePeriodPicker(
      context,
      current: _period,
      today: _jstToday,
      allowCustomRange: false,
    );
    if (picked != null && mounted) {
      _setPeriod(picked);
    }
  }

  int _activeSlotIndex(List<ScheduleEntry> entries) {
    if (entries.isEmpty) return -1;
    final nowUtc = DateTime.now().toUtc();
    final windowStart = nowUtc.subtract(const Duration(minutes: 25));
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].airingAtUtc.isAfter(windowStart)) {
        return i;
      }
    }
    return -1;
  }

  void _openEntry(ScheduleEntry entry) {
    final initialItem = AnimeCardItem(
      slug: entry.slug,
      infoUrl: entry.infoUrl,
      enTitle: entry.enTitle,
      jpTitle: entry.jpTitle,
      posterUrl: entry.posterUrl,
      latestEp: entry.episode.isNotEmpty ? 'EP ${entry.episode}' : '',
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailScreen(
          controller: widget.controller,
          infoUrl: entry.infoUrl,
          initialItem: initialItem,
        ),
      ),
    );
  }

  void _openAniListMedia(AniListMediaInfo media) {
    final title =
        widget.controller.titleLanguage == TitleLanguage.en &&
            media.englishTitle.isNotEmpty
        ? media.englishTitle
        : (media.romajiTitle.isNotEmpty
              ? media.romajiTitle
              : media.englishTitle);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AniListMediaDetailScreen(
          controller: widget.controller,
          mediaId: media.id,
          initialTitle: title,
          initialCoverUrl: media.coverUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.nouveau.scheme;
    final textTheme = Theme.of(context).textTheme;
    final days = _activeDays;
    final safeIdx = _selectedDayIndex.clamp(0, days.length - 1);
    final selectedDate = days[safeIdx];
    final selectedKey = _dateKey(selectedDate);
    final entries = _cache[selectedKey] ?? const <ScheduleEntry>[];
    final activeIndex = _activeSlotIndex(entries);
    final isTodaySelected = selectedDate == _jstToday;

    final seasonKey = _seasonCacheKey(_period, _seasonSort);
    final seasonSnap = _seasonCache[seasonKey];
    final seasonItems = seasonSnap?.items ?? const <AniListMediaInfo>[];
    final seasonOffline = seasonSnap?.offline == true;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final lang = widget.controller.titleLanguage;
        final zh = context.isChinese;

        final header = ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                child: PrismSectionHeader(
                  title: context.tr('每日放送表', 'Airing schedule'),
                  large: true,
                  trailing: _tab == _ScheduleTab.recent
                      ? PrismSegmentedPill<bool>(
                          adaptToWidth: true,
                          compact: true,
                          selected: _useLocalClock,
                          onChanged: (value) {
                            setState(() => _useLocalClock = value);
                          },
                          options: [
                            PillOption(
                              value: false,
                              label: context.tr('东京 JST', 'Tokyo (JST)'),
                            ),
                            PillOption(
                              value: true,
                              label: context.tr('本地', 'Local'),
                            ),
                          ],
                        )
                      : null,
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    PrismSegmentedPill<_ScheduleTab>(
                      key: const ValueKey('schedule-mode-tabs'),
                      compact: true,
                      selected: _tab,
                      onChanged: _switchTab,
                      options: [
                        PillOption(
                          value: _ScheduleTab.recent,
                          label: context.tr('近期 ±7天', '±7 days'),
                        ),
                        PillOption(
                          value: _ScheduleTab.seasonal,
                          label: context.tr('季度番表', 'Seasons'),
                        ),
                      ],
                    ),
                    if (_tab == _ScheduleTab.recent) ...[
                      const SizedBox(width: 8),
                      PrismSegmentedPill<_DayWindow>(
                        key: const ValueKey('schedule-day-window'),
                        compact: true,
                        selected: _window,
                        onChanged: _switchWindow,
                        options: [
                          PillOption(
                            value: _DayWindow.past7,
                            label: context.tr('前 7 天', 'Past 7d'),
                          ),
                          PillOption(
                            value: _DayWindow.next7,
                            label: context.tr('后 7 天', 'Next 7d'),
                          ),
                        ],
                      ),
                      if (!isTodaySelected) ...[
                        const SizedBox(width: 6),
                        NouveauButton(
                          variant: NouveauButtonVariant.text,
                          onPressed: _jumpToToday,
                          icon: const Icon(Icons.today_rounded, size: 16),
                          label: Text(context.tr('回到今日', 'Today')),
                          size: NouveauControlSize.compact,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              if (_tab == _ScheduleTab.recent) ...[
                LayoutBuilder(
                  builder: (context, bounds) {
                    final scale =
                        MediaQuery.textScalerOf(context).scale(12) / 12;
                    return NouveauDayPillStrip(
                      height: 66,
                      progress: _dayPager,
                      items: List<NouveauDayPillItem>.generate(
                        days.length,
                        (i) => NouveauDayPillItem(
                          label: _dayPillLabel(
                            days[i],
                            compact: bounds.maxWidth < 620 * scale,
                          ),
                          isToday: days[i] == _jstToday,
                          dateLabel: days[i].day.toString().padLeft(2, '0'),
                          semanticLabel: MaterialLocalizations.of(
                            context,
                          ).formatFullDate(days[i]),
                        ),
                      ),
                      selectedIndex: safeIdx,
                      onSelect: _selectDay,
                    );
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                  child: Text(
                    _dateCaption(selectedDate),
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ] else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(
                    children: [
                      NouveauIconButton(
                        tooltip: context.tr('上一季', 'Previous season'),
                        onPressed: () => _setPeriod(_period.previous()),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Expanded(
                        child: Center(
                          child: NouveauButton(
                            variant: NouveauButtonVariant.tonal,
                            key: const ValueKey('schedule-period-button'),
                            onPressed: _pickPeriod,
                            icon: const Icon(
                              Icons.calendar_month_rounded,
                              size: 18,
                            ),
                            label: Text(_period.label(chinese: zh)),
                          ),
                        ),
                      ),
                      NouveauIconButton(
                        tooltip: context.tr('下一季', 'Next season'),
                        onPressed: () => _setPeriod(_period.next()),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final (key, label) in [
                        ('POPULARITY_DESC', context.tr('按人气', 'Popular')),
                        ('SCORE_DESC', context.tr('按评分', 'Top rated')),
                        ('TRENDING_DESC', context.tr('按热度', 'Trending')),
                      ])
                        NouveauSelectablePill(
                          label: label,
                          selected: _seasonSort == key,
                          onTap: () {
                            if (_seasonSort == key) return;
                            setState(() => _seasonSort = key);
                            unawaited(_loadSeason());
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );

        return SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  if (_tab == _ScheduleTab.recent && bounds.maxHeight >= 520) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        header,
                        Expanded(
                          child: NouveauSwipePager(
                            key: ValueKey(_window),
                            controller: _dayPager,
                            count: days.length,
                            index: safeIdx,
                            onBoundarySwipe: (dir) {
                              if (dir < 0 && _window == _DayWindow.next7) {
                                _switchWindow(_DayWindow.past7);
                              } else if (dir > 0 &&
                                  _window == _DayWindow.past7) {
                                _switchWindow(_DayWindow.next7);
                              }
                            },
                            onIndexChanged: _selectDay,
                            itemBuilder: (context, i) {
                              final dayDate = days[i];
                              final dayKey = _dateKey(dayDate);
                              final dayEntries =
                                  _cache[dayKey] ?? const <ScheduleEntry>[];
                              final dayActive = _activeSlotIndex(dayEntries);
                              final isActiveDay = i == safeIdx;
                              return NouveauRefreshIndicator(
                                onRefresh: () =>
                                    _loadForDay(dayDate, forceRefresh: true),
                                child: CustomScrollView(
                                  key: PageStorageKey(dayKey),
                                  physics: const BouncingScrollPhysics(
                                    parent: AlwaysScrollableScrollPhysics(),
                                  ),
                                  slivers: [
                                    if (isActiveDay &&
                                        _hasError &&
                                        dayEntries.isNotEmpty)
                                      SliverToBoxAdapter(
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            8,
                                            16,
                                            0,
                                          ),
                                          child: PrismListRow(
                                            title: context.tr(
                                              '无法刷新放送表，正在显示上次排期',
                                              'Could not refresh the schedule. Showing previous listings.',
                                            ),
                                            trailing: const Icon(
                                              Icons.refresh_rounded,
                                            ),
                                            onTap: () => _loadForDay(
                                              dayDate,
                                              forceRefresh: true,
                                            ),
                                          ),
                                        ),
                                      ),
                                    _timeline(
                                      dayEntries,
                                      dayActive,
                                      lang,
                                      dayDate: dayDate,
                                      isLoading: isActiveDay && _loading,
                                      hasError: isActiveDay && _hasError,
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  }
                  return NouveauRefreshIndicator(
                    onRefresh: _tab == _ScheduleTab.recent
                        ? () => _loadForDay(selectedDate, forceRefresh: true)
                        : () => _loadSeason(forceRefresh: true),
                    child: CustomScrollView(
                      key: PageStorageKey(
                        _tab == _ScheduleTab.recent ? selectedKey : seasonKey,
                      ),
                      physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      slivers: [
                        if (bounds.maxHeight >= 680)
                          PinnedHeaderSliver(child: header)
                        else
                          SliverToBoxAdapter(child: header),
                        if (_tab == _ScheduleTab.recent) ...[
                          if (_hasError && entries.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  16,
                                  0,
                                ),
                                child: PrismListRow(
                                  title: context.tr(
                                    '无法刷新放送表，正在显示上次排期',
                                    'Could not refresh the schedule. Showing previous listings.',
                                  ),
                                  trailing: const Icon(Icons.refresh_rounded),
                                  onTap: () => _loadForDay(
                                    selectedDate,
                                    forceRefresh: true,
                                  ),
                                ),
                              ),
                            ),
                          _timeline(
                            entries,
                            activeIndex,
                            lang,
                            dayDate: selectedDate,
                            isLoading: _loading,
                            hasError: _hasError,
                          ),
                        ] else ...[
                          if (seasonOffline)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  16,
                                  0,
                                ),
                                child: PrismListRow(
                                  title: context.tr(
                                    'AniList 暂时不可用，已切换本地离线番库排期',
                                    'AniList unavailable — showing offline catalog schedule',
                                  ),
                                  trailing: const Icon(Icons.refresh_rounded),
                                  onTap: () => _loadSeason(forceRefresh: true),
                                ),
                              ),
                            ),
                          _seasonGrid(seasonItems, bounds.maxWidth),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _seasonGrid(List<AniListMediaInfo> items, double maxWidth) {
    if (_seasonLoading && items.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: NouveauPosterGridSkeleton(shrinkWrap: true),
        ),
      );
    }
    if (items.isEmpty) {
      return NouveauCrestEmptyState.sliver(
        title: _seasonError
            ? context.tr('暂时无法加载季度番表', 'Could not load seasonal schedule')
            : context.tr('该季度暂无收录番剧', 'No anime found for this season'),
        mascotMood: _seasonError
            ? NouveauMascotMood.oops
            : NouveauMascotMood.curious,
        bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
        actionIcon: Icons.refresh_rounded,
        actionLabel: _seasonError ? context.tr('重新加载', 'Retry') : null,
        onAction: _seasonError ? () => _loadSeason(forceRefresh: true) : null,
      );
    }
    final layout = NouveauPosterLayout.of(context, maxWidth);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        layout.padding,
        10,
        layout.padding,
        NouveauAdaptiveShell.scrollPaddingOf(context),
      ),
      sliver: SliverGrid(
        gridDelegate: layout.grid,
        delegate: SliverChildBuilderDelegate((context, index) {
          final item = items[index];
          final title =
              widget.controller.titleLanguage == TitleLanguage.en &&
                  item.englishTitle.isNotEmpty
              ? item.englishTitle
              : (item.romajiTitle.isNotEmpty
                    ? item.romajiTitle
                    : item.englishTitle);
          return NouveauPosterCard(
            title: title,
            posterUrl: item.coverUrl,
            fallbackUrl: item.bannerUrl,
            badgeFallback: item.averageScore != null
                ? '★ ${(item.averageScore! / 10).toStringAsFixed(1)}'
                : (item.episodes != null ? '${item.episodes} EP' : ''),
            onTap: () => _openAniListMedia(item),
          );
        }, childCount: items.length),
      ),
    );
  }

  Widget _timeline(
    List<ScheduleEntry> entries,
    int activeIndex,
    TitleLanguage lang, {
    required DateTime dayDate,
    required bool isLoading,
    required bool hasError,
  }) {
    if (isLoading && entries.isEmpty) {
      return const SliverToBoxAdapter(
        child: NouveauTimelineSkeleton(shrinkWrap: true),
      );
    }
    if (entries.isEmpty) {
      return NouveauCrestEmptyState.sliver(
        title: hasError
            ? context.tr('暂时无法加载放送表', 'Could not load the schedule')
            : context.tr('当日暂无排期番剧', 'No shows scheduled for this day'),
        mascotMood: hasError
            ? NouveauMascotMood.oops
            : NouveauMascotMood.curious,
        bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
        actionIcon: Icons.refresh_rounded,
        actionLabel: hasError ? context.tr('重新加载', 'Retry') : null,
        onAction: hasError
            ? () => _loadForDay(dayDate, forceRefresh: true)
            : null,
      );
    }

    final nowUtc = DateTime.now().toUtc();
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        NouveauAdaptiveShell.scrollPaddingOf(context),
      ),
      sliver: SliverList.builder(
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final entry = entries[index];
          final isCurrent = index == activeIndex;
          final isAired = !isCurrent && entry.airingAtUtc.isBefore(nowUtc);
          return NouveauVineTimelineRow(
            timeLabel: entry.formattedTime(local: _useLocalClock),
            title: entry.titleFor(lang),
            posterUrl: entry.posterUrl,
            episodeLabel: entry.episode.trim().isNotEmpty
                ? 'EP ${entry.episode.trim()}'
                : null,
            isCurrentSlot: isCurrent,
            currentSlotLabel: entry.airingAtUtc.isAfter(nowUtc)
                ? context.tr('即将播出', 'Up next')
                : context.tr('正在播出', 'Airing now'),
            isAired: isAired,
            isFirst: index == 0,
            isLast: index == entries.length - 1,
            onTap: () => _openEntry(entry),
          );
        },
      ),
    );
  }
}
