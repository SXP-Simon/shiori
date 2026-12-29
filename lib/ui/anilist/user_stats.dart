import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'common.dart';
import 'community.dart';
import 'detail_widgets.dart';
import 'discover.dart';
import 'library.dart';
import 'navigation.dart';

/// Changing profiles or credentials also discards every on-demand ranking.
class AniListUserStats extends StatelessWidget {
  const AniListUserStats({
    super.key,
    required this.controller,
    required this.profile,
    this.initial,
    this.onChanged,
  });

  final AppController controller;
  final AniListUserProfile profile;
  final AniListStatsSelection? initial;
  final ValueChanged<AniListStatsSelection>? onChanged;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.aniListSession,
    builder: (_, _) => _StatsView(
      key: ValueKey((
        controller,
        controller.aniListSession.epoch,
        profile.user.id,
      )),
      controller: controller,
      profile: profile,
      initial: initial,
      onChanged: onChanged,
    ),
  );
}

class _StatsView extends StatefulWidget {
  const _StatsView({
    super.key,
    required this.controller,
    required this.profile,
    this.initial,
    this.onChanged,
  });
  final AppController controller;
  final AniListUserProfile profile;
  final AniListStatsSelection? initial;
  final ValueChanged<AniListStatsSelection>? onChanged;

  @override
  State<_StatsView> createState() => _StatsViewState();
}

enum _Load { missing, retry, refresh }

class _Result<T> {
  T? data;
  Object? error;
  bool busy = false;

  bool needs(_Load mode) =>
      !busy &&
      switch (mode) {
        _Load.missing => data == null && error == null,
        _Load.retry => error != null,
        _Load.refresh => true,
      };
}

class _StatsViewState extends State<_StatsView> {
  final _summary = _Result<Map<AniListKind, AniListListStats>>();
  final _history = _Result<Map<DateTime, int>>();
  DateTime? _selectedDay;
  final _rankings = <AniListStatRanking, _Result<List<AniListStatPoint>>>{};
  AppController get controller => widget.controller;
  AniListUserProfile get profile => widget.profile;
  AniListKind get _defaultKind =>
      profile.user.animeCount == 0 &&
          profile.animeGenres.isEmpty &&
          (profile.mangaCount > 0 || profile.mangaGenres.isNotEmpty)
      ? AniListKind.manga
      : AniListKind.anime;
  late AniListKind? _kind = widget.initial == null
      ? _defaultKind
      : widget.initial!.kind;
  late AniListStatGroup _group =
      widget.initial?.group ?? AniListStatGroup.genres;
  AniListStatMetric _metric = AniListStatMetric.count;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _StatsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initial == oldWidget.initial) return;
    final kind = widget.initial == null ? _defaultKind : widget.initial!.kind;
    final group = widget.initial?.group ?? AniListStatGroup.genres;
    if (kind == _kind && group == _group) return;
    _kind = kind;
    _group = group;
    _metric = AniListStatMetric.count;
    _load();
  }

  // Keep requests and errors separate. Switching tabs during a slow read must
  // never replace the visible data or start another copy of that request.
  Future<void> _read<T>(_Result<T> result, Future<T> request) async {
    setState(() {
      result.busy = true;
      result.error = null;
    });
    try {
      result.data = await request;
    } catch (error) {
      result.error = error;
    } finally {
      if (mounted) setState(() => result.busy = false);
    }
  }

  Future<void> _load([_Load mode = _Load.missing]) async {
    final userId = profile.user.id;
    final api = controller.anilist;
    final token = controller.anilistToken;
    final kind = _kind;
    final group = _group;
    final metric = _metric;
    if (kind == null) {
      if (!_history.needs(mode)) return;
      await _read(
        _history,
        api.fetchUserActivityHistory(userId: userId, token: token),
      );
      return;
    }
    final key = (kind: kind, group: group, metric: metric);
    final ranking = group.ranked
        ? _rankings.putIfAbsent(key, _Result.new)
        : null;
    final needsRanking = ranking?.needs(mode) == true;
    if (_summary.needs(mode)) {
      final request = api.fetchUserStatistics(
        userId: userId,
        ranking: needsRanking ? key : null,
        token: token,
      );
      await Future.wait([
        _read(_summary, request),
        if (needsRanking)
          _read(
            ranking!,
            request.then(
              (stats) =>
                  stats[kind]?.groups[group] ?? const <AniListStatPoint>[],
            ),
          ),
      ]);
    } else if (needsRanking) {
      await _read(
        ranking!,
        api.fetchUserRanking(
          userId: userId,
          kind: kind,
          group: group,
          metric: metric,
          token: token,
        ),
      );
    }
  }

  void _select(
    AniListKind? kind,
    AniListStatGroup group,
    AniListStatMetric metric,
  ) {
    setState(() {
      _kind = kind;
      _group = kind == AniListKind.manga && group.animeOnly
          ? AniListStatGroup.genres
          : group;
      _metric =
          _group == AniListStatGroup.scores && metric == AniListStatMetric.mean
          ? AniListStatMetric.count
          : metric;
    });
    widget.onChanged?.call((kind: _kind, group: _group));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    final ranking = _rankings[(kind: kind, group: _group, metric: _metric)];
    final busy = kind == null
        ? _history.busy
        : _summary.busy || (ranking?.busy ?? false);
    final error = kind == null
        ? _history.error
        : _summary.error ?? ranking?.error;
    final stats = _summary.data?[kind];
    return LayoutBuilder(
      builder: (context, box) {
        final inset = aniListInset(box.maxWidth);
        final wide =
            box.maxWidth - 2 * inset > 780 &&
            MediaQuery.textScalerOf(context).scale(14) <= 20;
        final controls = Row(
          children: [
            Expanded(
              child: NouveauTabs<AniListKind?>(
                options: {
                  AniListKind.anime: context.tr('动画', 'Anime'),
                  AniListKind.manga: context.tr('漫画', 'Manga'),
                  null: context.tr('活跃日历', 'Calendar'),
                },
                selected: kind,
                onSelect: (next) => _select(next, _group, _metric),
              ),
            ),
            NouveauIconButton(
              tooltip: context.tr('刷新统计', 'Refresh stats'),
              icon: const Icon(Icons.refresh_rounded, size: 20),
              onPressed: busy ? null : () => _load(_Load.refresh),
            ),
          ],
        );
        final pinned = box.maxHeight >= 180;
        final body = NouveauRefreshIndicator(
          onRefresh: () => _load(_Load.refresh),
          child: ListView(
            key: ValueKey(kind),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 34),
            children: [
              if (!pinned) controls,
              // Keep the calendar and expanded charts mounted during refresh.
              SizedBox(
                height: 8,
                child:
                    busy &&
                        (kind == null ? _history.data != null : stats != null)
                    ? const Align(
                        child: NouveauStreamingShimmer(height: 3, radius: 2),
                      )
                    : null,
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: AniListPanel(
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Text(aniListError(context, error)),
                        NouveauSectionLinkPill(
                          label: context.tr('重试', 'Retry'),
                          onTap: () => _load(_Load.retry),
                        ),
                      ],
                    ),
                  ),
                )
              else
                const SizedBox.shrink(),
              if (kind == null) ...[
                if (_history.data != null)
                  _Calendar(
                    days: _history.data!,
                    cursor: _selectedDay,
                    onSelected: (date) => setState(() => _selectedDay = date),
                    controller: controller,
                    userId: profile.user.id,
                  )
                else if (busy)
                  AniListPanel(
                    child: Column(
                      children: [
                        NouveauSkeletonLine(fraction: .5, height: 21),
                        SizedBox(height: 16),
                        for (var i = 0; i < 5; i++)
                          Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: NouveauStreamingShimmer(
                              height: 37,
                              radius: 10,
                            ),
                          ),
                      ],
                    ),
                  ),
              ] else if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: _overview(context, kind, stats)),
                    const SizedBox(width: 22),
                    Expanded(
                      flex: 3,
                      child: _breakdown(context, kind, stats, ranking),
                    ),
                  ],
                )
              else ...[
                _overview(context, kind, stats),
                const SizedBox(height: 20),
                _breakdown(context, kind, stats, ranking),
              ],
            ],
          ),
        );

        if (!pinned) return body;
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: controls,
            ),
            Expanded(child: body),
          ],
        );
      },
    );
  }

  Widget _overview(
    BuildContext context,
    AniListKind kind,
    AniListListStats? data,
  ) {
    final user = profile.user;
    final anime = kind == AniListKind.anime;
    final count = data?.count ?? (anime ? user.animeCount : profile.mangaCount);
    final mean = data?.mean ?? (anime ? user.meanScore : profile.mangaScore);
    final minutes = data?.minutes ?? user.minutesWatched;
    void library([AniListMediaStatus? status]) => pushAniListPage(
      context,
      AniListPageScaffold(
        title: user.name,
        child: AniListLibrary(
          controller: controller,
          userId: user.id,
          initialManga: !anime,
          initialStatus: status,
        ),
      ),
    );
    return NouveauVineCard(
      padding: const EdgeInsets.fromLTRB(18, 24, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PrismSectionHeader(
            title: context.isChinese
                ? '$count 部${kind.label}'
                : '$count ${count == 1 ? 'title' : 'titles'}',
            trailing: NouveauSectionLinkPill(
              label: context.tr('查看列表', 'Open list'),
              onTap: library,
            ),
          ),
          const SizedBox(height: 12),
          AniListFacts({
            if (anime) ...{
              context.tr('已看集数', 'Episodes'):
                  '${data?.episodes ?? user.episodesWatched}',
              context.tr('观看时长', 'Watch time'): _time(context, minutes),
            } else ...{
              context.tr('已读话数', 'Chapters'):
                  '${data?.chapters ?? profile.chapters}',
              context.tr('已读卷数', 'Volumes'): data == null
                  ? '—'
                  : '${data.volumes}',
            },
            context.tr('均分（百分制）', 'Mean score / 100'): mean > 0
                ? mean.toStringAsFixed(1)
                : '—',
            context.tr('已评分作品', 'Rated titles'):
                data?.ratedCount?.toString() ?? '—',
          }),
          if (data?.statuses.isNotEmpty == true)
            _StatusLegend(kind: kind, statuses: data!.statuses, open: library)
          else if (data == null && _summary.busy) ...[
            const SizedBox(height: 20),
            const NouveauSkeletonLine(height: 8),
            const SizedBox(height: 12),
            const NouveauSkeletonLine(fraction: .8),
          ],
        ],
      ),
    );
  }

  Widget _breakdown(
    BuildContext context,
    AniListKind kind,
    AniListListStats? data,
    _Result<List<AniListStatPoint>>? ranking,
  ) {
    final anime = kind == AniListKind.anime;
    final groups = {
      AniListStatGroup.genres: context.tr('题材', 'Genres'),
      AniListStatGroup.formats: context.tr('类型', 'Formats'),
      AniListStatGroup.scores: context.tr('评分', 'Scores'),
      AniListStatGroup.tags: context.tr('标签', 'Tags'),
      if (anime) ...{
        AniListStatGroup.studios: context.tr('制作公司', 'Studios'),
        AniListStatGroup.voiceActors: context.tr('声优', 'Voice actors'),
      },
      AniListStatGroup.staff: context.tr('制作人员', 'Staff'),
      AniListStatGroup.countries: context.tr('地区', 'Countries'),
      AniListStatGroup.releaseYears: context.tr('发行年份', 'Release years'),
      AniListStatGroup.startYears: context.tr('开始年份', 'Start years'),
      AniListStatGroup.lengths: anime
          ? context.tr('集数', 'Episodes')
          : context.tr('话数', 'Chapters'),
    };
    final metrics = {
      AniListStatMetric.count: context.tr('作品数', 'Titles'),
      AniListStatMetric.progress: anime
          ? context.tr('观看时长', 'Watch time')
          : context.tr('阅读话数', 'Chapters read'),
      if (_group != AniListStatGroup.scores)
        AniListStatMetric.mean: context.tr('平均分', 'Mean score'),
    };
    final known = anime ? profile.animeGenres : profile.mangaGenres;
    final source = _group.ranked ? ranking?.data : data?.groups[_group];
    final pending = _group.ranked ? ranking?.busy == true : _summary.busy;
    final failed = (_group.ranked ? ranking?.error : _summary.error) != null;
    final points = [
      if (source != null)
        ...source
      else if (_group == AniListStatGroup.genres &&
          _metric == AniListStatMetric.count)
        for (final entry in known.entries)
          if (entry.key.isNotEmpty && entry.value > 0)
            AniListStatPoint(entry.key, entry.value),
    ]..removeWhere((p) => p.value(_metric) <= 0);
    points.sort((a, b) {
      final diff = b.value(_metric).compareTo(a.value(_metric));
      return diff == 0 ? a.label.compareTo(b.label) : diff;
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PrismSectionHeader(
          icon: Icons.bar_chart_rounded,
          title: context.tr('偏好分布', 'Breakdown'),
          trailing: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              NouveauOptionPicker<String>(
                title: context.tr('统计类别', 'Group by'),
                options: {for (final g in groups.entries) g.key.name: g.value},
                icon: Icons.category_outlined,
                selected: _group.name,
                onSelect: (value) => _select(
                  kind,
                  AniListStatGroup.values.byName(value),
                  _metric,
                ),
              ),
              NouveauOptionPicker<String>(
                title: context.tr('统计指标', 'Measure'),
                options: {for (final m in metrics.entries) m.key.name: m.value},
                selected: _metric.name,
                onSelect: (value) => _select(
                  kind,
                  _group,
                  AniListStatMetric.values.byName(value),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (points.isNotEmpty)
          _Distribution(
            key: ValueKey((kind, _group, _metric)),
            controller: controller,
            kind: kind,
            group: _group,
            metric: _metric,
            points: points,
          )
        else if (pending)
          const AniListSkeleton.distribution()
        else if (!failed)
          AniListPanel(
            child: Text(context.tr('暂无这项统计', 'No data for this breakdown.')),
          ),
      ],
    );
  }
}

String _time(BuildContext context, int minutes) {
  if (minutes < 60) return context.tr('$minutes 分钟', '$minutes min');
  if (minutes < 1440) {
    final hours = (minutes / 60).toStringAsFixed(1);
    return context.tr('$hours 小时', '$hours h');
  }
  final days = (minutes / 1440).toStringAsFixed(1);
  return context.tr('$days 天', '$days d');
}

class _StatusLegend extends StatelessWidget {
  const _StatusLegend({
    required this.kind,
    required this.statuses,
    required this.open,
  });
  final AniListKind kind;
  final Map<AniListMediaStatus, int> statuses;
  final ValueChanged<AniListMediaStatus> open;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    Color color(AniListMediaStatus status) => switch (status) {
      AniListMediaStatus.current => palette.compositionAnchor,
      AniListMediaStatus.planning => palette.compositionSpark,
      AniListMediaStatus.completed => palette.compositionMomentum,
      AniListMediaStatus.paused => palette.compositionSupport,
      AniListMediaStatus.dropped => scheme.error.withValues(alpha: 0.78),
      AniListMediaStatus.repeating => Color.lerp(
        palette.compositionAnchor,
        palette.compositionSpark,
        0.42,
      )!,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: NouveauStatusLegend(
        gap: 2.5,
        segments: [
          for (final row in statuses.entries)
            NouveauStatusSegment(
              label:
                  '${row.key.labelFor(kind, chinese: context.isChinese)} · ${row.value}',
              value: row.value,
              color: color(row.key),
              onTap: () => open(row.key),
            ),
        ],
      ),
    );
  }
}

class _Distribution extends StatefulWidget {
  const _Distribution({
    super.key,
    required this.controller,
    required this.kind,
    required this.group,
    required this.metric,
    required this.points,
  });

  final AppController controller;
  final AniListKind kind;
  final AniListStatGroup group;
  final AniListStatMetric metric;
  final List<AniListStatPoint> points;

  @override
  State<_Distribution> createState() => _DistributionState();
}

class _DistributionState extends State<_Distribution> {
  int _visible = 10;

  @override
  Widget build(BuildContext context) {
    if (widget.group == AniListStatGroup.scores &&
        widget.metric == AniListStatMetric.count) {
      final sorted = widget.points.toList()
        ..sort((a, b) {
          final ai = int.tryParse(a.label) ?? -1;
          final bi = int.tryParse(b.label) ?? -1;
          return bi.compareTo(ai);
        });
      return AniListPanel(
        child: NouveauScoreHistogram(
          buckets: [
            for (final point in sorted)
              NouveauScoreBucket(
                label: point.label == '0' ? '—' : point.label,
                detailLabel: point.label == '0'
                    ? context.tr('未评分', 'Unrated')
                    : context.tr('${point.label} 分', 'Score ${point.label}'),
                count: point.count,
              ),
          ],
        ),
      );
    }
    final max = widget.points.first.value(widget.metric);
    return AniListPanel(
      child: Column(
        children: [
          for (final point in widget.points.take(_visible))
            _row(context, point, max),
          if (widget.points.length > _visible)
            NouveauSectionLinkPill(
              label: context.tr('显示更多', 'Show more'),
              onTap: () => setState(() => _visible += 10),
            ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, AniListStatPoint point, num max) {
    final group = widget.group;
    final credit = point.credit;
    final key = point.label;
    final country = switch (key) {
      'JP' => context.tr('日本', 'Japan'),
      'KR' => context.tr('韩国', 'South Korea'),
      'CN' => context.tr('中国', 'China'),
      'TW' => context.tr('中国台湾', 'Taiwan'),
      _ => null,
    };
    final label = switch (group) {
      AniListStatGroup.genres ||
      AniListStatGroup.formats => aniListLabel(key, chinese: context.isChinese),
      AniListStatGroup.scores =>
        key == '0'
            ? context.tr('未评分', 'Unrated')
            : context.tr('$key 分', 'Score $key'),
      AniListStatGroup.countries => country ?? key,
      _ => key,
    };
    final filter = switch (group) {
      AniListStatGroup.genres => 'genre',
      AniListStatGroup.tags => 'tag',
      AniListStatGroup.formats => 'format',
      AniListStatGroup.countries when country != null => 'country',
      AniListStatGroup.releaseYears when key.length == 4 => 'year',
      _ => null,
    };
    final controller = widget.controller;
    final action = credit != null
        ? () => openAniListRef(context, controller, credit)
        : filter == null
        ? null
        : () => pushAniListPage(
            context,
            AniListPageScaffold(
              title: label,
              child: AniListDiscover(
                controller: controller,
                initialKind: widget.kind,
                initialQuery: {filter: key},
              ),
            ),
          );
    final value = switch (widget.metric) {
      AniListStatMetric.count => '${point.count}',
      AniListStatMetric.mean => point.mean.toStringAsFixed(1),
      AniListStatMetric.progress =>
        widget.kind == AniListKind.anime
            ? _time(context, point.progress)
            : context.tr('${point.progress} 话', '${point.progress} ch'),
    };
    return NouveauDistributionRow(
      label: label,
      secondaryLabel: group == AniListStatGroup.genres && label != key
          ? key
          : null,
      value: value,
      fraction: max > 0 ? point.value(widget.metric) / max : 0,
      leading: credit == null
          ? null
          : AniListPortrait(credit, width: 38, height: 42),
      onTap: action,
    );
  }
}

/// AniList supplies UTC day keys. Use the original key for feed filtering.
class _Calendar extends StatelessWidget {
  const _Calendar({
    required this.days,
    required this.cursor,
    required this.onSelected,
    required this.controller,
    required this.userId,
  });

  final Map<DateTime, int> days;
  final DateTime? cursor;
  final ValueChanged<DateTime> onSelected;
  final AppController controller;
  final int userId;

  @override
  Widget build(BuildContext context) => NouveauActivityCalendar(
    days: days,
    selected: cursor,
    onSelected: onSelected,
    empty: NouveauCrestEmptyState(
      title: context.tr('近六个月暂无活跃记录', 'No activity in the past six months'),
      bottomPadding: 0,
      crestSize: 56,
    ),
    actionBuilder: (context, selected) => NouveauSectionLinkPill(
      label: context.tr('查看公开动态', 'View public posts'),
      onTap: () => pushAniListPage(
        context,
        AniListPageScaffold(
          title: MaterialLocalizations.of(context).formatShortDate(selected),
          child: AniListFeed(
            controller: controller,
            userId: userId,
            day: selected,
          ),
        ),
      ),
    ),
    footnote: context.tr(
      '近六个月 · UTC。AniList 定期汇总，公开动态数可能不同。',
      'Past six months in UTC. AniList updates periodically. Public post counts may differ.',
    ),
  );
}
