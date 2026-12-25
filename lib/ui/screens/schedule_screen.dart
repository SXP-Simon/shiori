import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  static const List<String> _weekdayNames = <String>[
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];

  late final DateTime _jstToday;
  late final List<DateTime> _days;
  int _selectedDayIndex = 1; // Index 1 = Today (Index 0 = Yesterday)
  bool _useLocalClock = false;

  final Map<String, List<ScheduleEntry>> _cache =
      <String, List<ScheduleEntry>>{};
  bool _loading = false;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    final nowJst = DateTime.now().toUtc().add(const Duration(hours: 9));
    _jstToday = DateTime(nowJst.year, nowJst.month, nowJst.day);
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

  String _dayPillLabel(int index, DateTime day) {
    if (index == 0) return '昨日';
    if (index == 1) return '今日';
    final wd = _weekdayNames[(day.weekday - 1).clamp(0, 6)];
    return '$wd ${day.day}';
  }

  Future<void> _loadForDay(DateTime date, {bool forceRefresh = false}) async {
    final key = _dateKey(date);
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
      if (!mounted) return;
      setState(() {
        _cache[key] = entries;
        _loading = false;
        _hasError = false;
      });
    } catch (_) {
      if (!mounted) return;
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
        final topInset = MediaQuery.paddingOf(context).top;

        return Column(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, topInset + 14, 16, 12),
                  child: PrismSectionHeader(
                    title: '每日放送表',
                    icon: Icons.schedule_rounded,
                    trailing: PrismSegmentedPill<bool>(
                      compact: true,
                      selected: _useLocalClock,
                      onChanged: (value) {
                        setState(() => _useLocalClock = value);
                      },
                      options: const [
                        PillOption(value: false, label: '东京 JST'),
                        PillOption(value: true, label: '本地'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: NouveauDayPillStrip(
                  height: 38,
                  items: List<NouveauDayPillItem>.generate(
                    _days.length,
                    (i) => NouveauDayPillItem(
                      label: _dayPillLabel(i, _days[i]),
                      isToday: i == 1,
                    ),
                  ),
                  selectedIndex: _selectedDayIndex,
                  onSelect: _selectDay,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: NouveauWaveDivider(height: 16, blossom: false),
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                color: scheme.primary,
                backgroundColor: scheme.surfaceContainerLow,
                onRefresh: () => _loadForDay(selectedDate, forceRefresh: true),
                child: _buildBody(
                  context,
                  entries: entries,
                  activeIndex: activeIndex,
                  lang: lang,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required List<ScheduleEntry> entries,
    required int activeIndex,
    required TitleLanguage lang,
  }) {
    if (_loading && entries.isEmpty) {
      return const NouveauTimelineSkeleton();
    }

    if (entries.isEmpty) {
      return CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: NouveauCrestEmptyState(
              title: _hasError ? '暂时无法加载放送表' : '当日暂无排期番剧',
              bottomPadding: 112,
              actionIcon: Icons.refresh_rounded,
              actionLabel: _hasError ? '重新加载' : null,
              onAction: _hasError
                  ? () => _loadForDay(
                        _days[_selectedDayIndex],
                        forceRefresh: true,
                      )
                  : null,
            ),
          ),
        ],
      );
    }

    final nowUtc = DateTime.now().toUtc();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final hPad = width > 880 ? (width - 880) / 2 + 16.0 : 16.0;
        return ListView.builder(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 112),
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
              isAired: isAired,
              isFirst: index == 0,
              isLast: index == entries.length - 1,
              onTap: () => _openEntry(entry),
            );
          },
        );
      },
    );
  }
}
