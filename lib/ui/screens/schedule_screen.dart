import 'package:flutter/material.dart';

import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/theme/nouveau_ornaments.dart';
import 'package:shiori/theme/nouveau_palette.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/widgets/nouveau_network_image.dart';
import 'package:shiori/ui/widgets/prism_kits.dart';
import 'package:shiori/ui/widgets/prism_press.dart';
import 'package:shiori/ui/widgets/prism_segmented_pill.dart';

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
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);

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
                child: SizedBox(
                  height: 38,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _days.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                  final day = _days[index];
                  final isToday = index == 1;
                  final selected = index == _selectedDayIndex;
                  final label = _dayPillLabel(index, day);

                  return PrismPress(
                    onTap: () => _selectDay(index),
                    scaleDown: 0.94,
                    borderRadius: BorderRadius.circular(999),
                    child: AnimatedContainer(
                      duration: disableMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 340),
                      curve: NouveauMotion.curve,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primary
                            : scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: selected
                              ? NouveauColors.gold.withValues(alpha: 0.65)
                              : palette.goldStroke,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isToday) ...[
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: selected
                                    ? NouveauColors.softIvory
                                    : NouveauColors.gold,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            label,
                            maxLines: 1,
                            style: textTheme.labelMedium?.copyWith(
                              color: selected
                                  ? scheme.onPrimary
                                  : scheme.onSurface,
                              fontWeight: selected || isToday
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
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
      return const _ScheduleSkeletonList();
    }

    if (entries.isEmpty) {
      final scheme = context.nouveau.scheme;
      final textTheme = Theme.of(context).textTheme;
      return CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 112),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const ShioriCrest(size: 84),
                    const SizedBox(height: 16),
                    Text(
                      _hasError ? '暂时无法加载放送表' : '当日暂无排期番剧',
                      style: textTheme.titleMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (_hasError) ...[
                      const SizedBox(height: 18),
                      NouveauVineButton(
                        onPressed: () => _loadForDay(
                          _days[_selectedDayIndex],
                          forceRefresh: true,
                        ),
                        icon: Icons.refresh_rounded,
                        label: '重新加载',
                      ),
                    ],
                  ],
                ),
              ),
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
            return _VineTimelineRow(
              entry: entry,
              timeLabel: entry.formattedTime(local: _useLocalClock),
              titleLanguage: lang,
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

class _VineTimelineRow extends StatelessWidget {
  const _VineTimelineRow({
    required this.entry,
    required this.timeLabel,
    required this.titleLanguage,
    required this.isCurrentSlot,
    required this.isAired,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  final ScheduleEntry entry;
  final String timeLabel;
  final TitleLanguage titleLanguage;
  final bool isCurrentSlot;
  final bool isAired;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;
    final stemColor = NouveauColors.gold.withValues(alpha: 0.48);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 52,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                timeLabel,
                maxLines: 1,
                style: textTheme.labelMedium?.copyWith(
                  fontFamily: 'PlayfairDisplay',
                  fontSize: 13.5,
                  fontWeight:
                      isCurrentSlot ? FontWeight.w700 : FontWeight.w500,
                  color: isCurrentSlot
                      ? NouveauColors.gold
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 24,
            child: Column(
              children: [
                Expanded(
                  child: Container(
                    width: 1,
                    color: isFirst ? Colors.transparent : stemColor,
                  ),
                ),
                if (isCurrentSlot)
                  Container(
                    width: 15,
                    height: 15,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: palette.blossomFill,
                      border: Border.all(
                        color: NouveauColors.gold,
                        width: 1.6,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: NouveauColors.gold.withValues(alpha: 0.55),
                          blurRadius: 10,
                          spreadRadius: 1.5,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Container(
                        width: 4,
                        height: 4,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: NouveauColors.gold,
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isAired
                          ? NouveauColors.gold.withValues(alpha: 0.65)
                          : scheme.surfaceContainerLow,
                      border: Border.all(
                        color: NouveauColors.gold.withValues(alpha: 0.72),
                        width: 1.2,
                      ),
                    ),
                  ),
                Expanded(
                  child: Container(
                    width: 1,
                    color: isLast ? Colors.transparent : stemColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: PrismPress(
                onTap: onTap,
                scaleDown: 0.985,
                child: NouveauVineCard(
                  showVine: isCurrentSlot,
                  radius: 22,
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 66,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: palette.goldStroke,
                            width: 0.8,
                          ),
                        ),
                        child: NouveauNetworkImage(
                          url: entry.posterUrl,
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              entry.titleFor(titleLanguage),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                fontSize: 15.5,
                              ),
                            ),
                            const SizedBox(height: 7),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (entry.episode.trim().isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainer,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: palette.goldStroke,
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Text(
                                      'EP ${entry.episode.trim()}',
                                      maxLines: 1,
                                      style: textTheme.labelSmall?.copyWith(
                                        color: scheme.onSurface,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                if (isCurrentSlot)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: NouveauColors.gold.withValues(
                                        alpha: 0.18,
                                      ),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: NouveauColors.gold.withValues(
                                          alpha: 0.65,
                                        ),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const PlayingWaveBars(
                                          color: NouveauColors.gold,
                                          size: 9,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          '即将播出',
                                          maxLines: 1,
                                          style: textTheme.labelSmall?.copyWith(
                                            color: NouveauColors.gold,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else if (isAired)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.primary.withValues(
                                        alpha: 0.11,
                                      ),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: scheme.primary.withValues(
                                          alpha: 0.28,
                                        ),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Text(
                                      '已播出',
                                      maxLines: 1,
                                      style: textTheme.labelSmall?.copyWith(
                                        color: scheme.primary,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleSkeletonList extends StatelessWidget {
  const _ScheduleSkeletonList();

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final fill = palette.scheme.surfaceContainer;
    final border = palette.goldStroke.withValues(alpha: 0.4);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView.separated(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
          itemCount: 6,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, _) {
            return Row(
              children: [
                Container(
                  width: 44,
                  height: 14,
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Container(
                    height: 86,
                    decoration: BoxDecoration(
                      color: fill,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: border, width: 1),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
