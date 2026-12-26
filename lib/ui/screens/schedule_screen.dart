import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _weekdaysZh = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  late final DateTime _jstToday;
  late final List<DateTime> _days;
  int _selectedDayIndex = 1; // Index 1 = Today (Index 0 = Yesterday)
  bool _useLocalClock = false;

  final Map<String, List<ScheduleEntry>> _cache =
      <String, List<ScheduleEntry>>{};
  bool _loading = false;
  bool _hasError = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    final nowJst = DateTime.now().toUtc().add(const Duration(hours: 9));
    // Calendar arithmetic in UTC avoids local daylight saving transitions.
    _jstToday = DateTime.utc(nowJst.year, nowJst.month, nowJst.day);
    _days = List<DateTime>.generate(
      7,
      (i) => _jstToday.add(Duration(days: i - 1)),
    );
    _loadForDay(_days[_selectedDayIndex]);
  }

  String _dateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _dayPillLabel(int index, DateTime day, {required bool compact}) {
    if (index == 0) return context.tr('昨日', compact ? 'Yest.' : 'Yesterday');
    if (index == 1) return context.tr('今日', 'Today');
    return (context.isChinese ? _weekdaysZh : _weekdays)[day.weekday - 1];
  }

  Future<void> _loadForDay(DateTime date, {bool forceRefresh = false}) async {
    final key = _dateKey(date);
    final request = ++_request;
    if (!forceRefresh && _cache.containsKey(key)) {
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
        _cache[key] = entries;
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

  void _selectDay(int index) {
    if (index == _selectedDayIndex) return;
    setState(() => _selectedDayIndex = index);
    _loadForDay(_days[index]);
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

  @override
  Widget build(BuildContext context) {
    final scheme = context.nouveau.scheme;

    final selectedDate = _days[_selectedDayIndex];
    final selectedKey = _dateKey(selectedDate);
    final entries = _cache[selectedKey] ?? const <ScheduleEntry>[];
    final activeIndex = _activeSlotIndex(entries);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final lang = widget.controller.titleLanguage;

        final header = ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
                child: PrismSectionHeader(
                  title: context.tr('每日放送表', 'Airing schedule'),
                  large: true,
                  trailing: PrismSegmentedPill<bool>(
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
                      PillOption(value: true, label: context.tr('本地', 'Local')),
                    ],
                  ),
                ),
              ),
              LayoutBuilder(
                builder: (context, bounds) {
                  final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
                  return NouveauDayPillStrip(
                    height: 66,
                    items: List<NouveauDayPillItem>.generate(
                      _days.length,
                      (i) => NouveauDayPillItem(
                        label: _dayPillLabel(
                          i,
                          _days[i],
                          compact: bounds.maxWidth < 620 * scale,
                        ),
                        isToday: i == 1,
                        dateLabel: _days[i].day.toString().padLeft(2, '0'),
                        semanticLabel: MaterialLocalizations.of(
                          context,
                        ).formatFullDate(_days[i]),
                      ),
                    ),
                    selectedIndex: _selectedDayIndex,
                    onSelect: _selectDay,
                  );
                },
              ),
              const SizedBox(height: 6),
            ],
          ),
        );
        return SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: LayoutBuilder(
                builder: (context, bounds) => RefreshIndicator(
                  color: scheme.primary,
                  backgroundColor: scheme.surfaceContainerLow,
                  onRefresh: () =>
                      _loadForDay(selectedDate, forceRefresh: true),
                  child: CustomScrollView(
                    key: PageStorageKey(selectedKey),
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    slivers: [
                      if (bounds.maxHeight >= 500)
                        PinnedHeaderSliver(child: header)
                      else
                        SliverToBoxAdapter(child: header),
                      if (_hasError && entries.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                            child: PrismListRow(
                              title: context.tr(
                                '无法刷新放送表，正在显示上次排期',
                                'Could not refresh the schedule. Showing previous listings.',
                              ),
                              trailing: const Icon(Icons.refresh_rounded),
                              onTap: () =>
                                  _loadForDay(selectedDate, forceRefresh: true),
                            ),
                          ),
                        ),
                      _timeline(entries, activeIndex, lang),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _timeline(
    List<ScheduleEntry> entries,
    int activeIndex,
    TitleLanguage lang,
  ) {
    if (_loading && entries.isEmpty) {
      return const SliverToBoxAdapter(
        child: NouveauTimelineSkeleton(shrinkWrap: true),
      );
    }
    if (entries.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: NouveauCrestEmptyState(
          title: _hasError
              ? context.tr('暂时无法加载放送表', 'Could not load the schedule')
              : context.tr('当日暂无排期番剧', 'No shows scheduled for this day'),
          bottomPadding: 112,
          actionIcon: Icons.refresh_rounded,
          actionLabel: _hasError ? context.tr('重新加载', 'Retry') : null,
          onAction: _hasError
              ? () => _loadForDay(_days[_selectedDayIndex], forceRefresh: true)
              : null,
        ),
      );
    }

    final nowUtc = DateTime.now().toUtc();
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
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
