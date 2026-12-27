import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'common.dart';
import 'navigation.dart';

class AniListAiringScreen extends StatelessWidget {
  const AniListAiringScreen({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.aniListSession,
    builder: (_, _) => _Calendar(
      key: ValueKey((
        controller,
        controller.aniListSession.epoch,
        controller.anilistUser?.id,
      )),
      controller: controller,
    ),
  );
}

class _Calendar extends StatefulWidget {
  const _Calendar({super.key, required this.controller});
  final AppController controller;

  @override
  State<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends State<_Calendar> with WidgetsBindingObserver {
  final _items = <(int, int), AniListAiring>{};
  AppController get controller => widget.controller;
  AniListMediaStatus? _filter;
  DateTime _anchor = DateTime.now();
  Timer? _boundary;
  int _page = 0;
  bool _more = false;
  bool _busy = false;
  bool _reset = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _boundary?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _boundary?.cancel();
    if (state == AppLifecycleState.resumed) _updateClock();
  }

  // Recompute local labels at midnight and remove aired episodes while the
  // page is visible. Never poll AniList or run a background service.
  void _updateClock() {
    _boundary?.cancel();
    setState(() {});
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final now = DateTime.now();
    final midnight = DateTime(now.year, now.month, now.day + 1);
    DateTime? next;
    for (final item in _items.values) {
      final time = item.localTime;
      if (time.isAfter(now) && (next == null || time.isBefore(next))) {
        next = time.isBefore(midnight) ? time : midnight;
      }
    }
    if (next != null) _boundary = Timer(next.difference(now), _updateClock);
  }

  Future<void> _load({bool reset = true}) async {
    if (_busy) return;
    final epoch = controller.aniListSession.epoch;
    final id = controller.anilistUser?.id;
    final page = reset ? 1 : _page + 1;
    final from = reset ? DateTime.now() : _anchor;
    setState(() {
      _busy = true;
      _reset = reset;
      _error = null;
    });
    try {
      final result = await controller.anilist.fetchAiringCalendar(
        userId: id,
        page: page,
        from: from,
        token: controller.anilistToken,
      );
      if (!mounted || controller.aniListSession.epoch != epoch) return;
      if (reset) _items.clear();
      for (final item in result.items) {
        _items[item.key] = item;
      }
      _page = page;
      _anchor = from;
      _more = result.hasNext;
    } catch (e) {
      if (!mounted || controller.aniListSession.epoch != epoch) return;
      _error = e;
      if (reset && _items.isNotEmpty) {
        aniListToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted) {
        _busy = false;
        _updateClock();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final rows = <(AniListAiring, AniListListItem?)>[];
    for (final item in _items.values) {
      if (!item.localTime.isAfter(now)) continue;
      final original = item.entry;
      if (original == null) {
        rows.add((item, null));
        continue;
      }
      final entry = controller.aniListSession.listItem(original);
      if (entry == null || !AniListAiring.tracking.contains(entry.status)) {
        continue;
      }
      if (_filter == null || _filter == entry.status) rows.add((item, entry));
    }
    rows.sort((a, b) => AniListAiring.compare(a.$1, b.$1));
    return AniListPageScaffold(
      title: context.tr('追番日程', 'Airing calendar'),
      actions: [
        IconButton(
          tooltip: context.tr('刷新日程', 'Refresh calendar'),
          icon: const Icon(Icons.refresh_rounded),
          onPressed: _busy ? null : _load,
        ),
      ],
      child: LayoutBuilder(
        builder: (context, box) {
          final inset = math.max(
            aniListInset(box.maxWidth),
            (box.maxWidth - 800) / 2,
          );
          return RefreshIndicator(
            onRefresh: _load,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(inset, 6, inset, 32),
              itemCount: rows.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) return _header(context, now);
                if (index > rows.length) return _footer(context, rows.isEmpty);
                final (item, entry) = rows[index - 1];
                final time = item.localTime;
                final first =
                    index == 1 ||
                    !DateUtils.isSameDay(rows[index - 2].$1.localTime, time);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (first)
                      Padding(
                        padding: const EdgeInsets.only(top: 22, bottom: 10),
                        child: Semantics(
                          header: true,
                          child: Text(
                            _day(context, time, now),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      )
                    else
                      const SizedBox(height: 10),
                    _episode(context, item, entry, time, now),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _header(BuildContext context, DateTime now) {
    final user = controller.anilistUser;
    final zone = _zone(now);
    final label = user == null
        ? context.tr('公开放送表', 'Public schedule')
        : context.tr('每部只列下一集', 'Next episode per title');
    return NouveauVineCard(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PrismSectionHeader(
            title: user?.name ?? context.tr('未来七天', 'Next seven days'),
            trailing: user == null
                ? NouveauSectionLinkPill(
                    label: context.tr('关联账号', 'Connect'),
                    onTap: () => requireAniListAccount(context, controller),
                  )
                : null,
          ),
          const SizedBox(height: 6),
          Text(
            '$label · ${context.tr('本地时间', 'Local time')} $zone',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.nouveau.scheme.onSurfaceVariant,
            ),
          ),
          if (user != null) ...[
            const SizedBox(height: 12),
            AniListTabs<AniListMediaStatus?>(
              values: {
                null: context.tr('全部', 'All'),
                AniListMediaStatus.current: context.tr('在看', 'Watching'),
                AniListMediaStatus.repeating: context.tr('重温', 'Rewatch'),
                AniListMediaStatus.planning: context.tr('想看', 'Planned'),
              },
              value: _filter,
              onChanged: (value) => setState(() => _filter = value),
            ),
          ],
          if (_busy && _items.isNotEmpty && _reset) ...[
            const SizedBox(height: 10),
            const NouveauStreamingShimmer(height: 3, radius: 2),
          ],
        ],
      ),
    );
  }

  Widget _footer(BuildContext context, bool empty) {
    if (_busy) {
      if (_reset && !empty) return const SizedBox.shrink();
      return Column(
        children: [
          const SizedBox(height: 20),
          const NouveauSkeletonLine(fraction: .4, height: 18),
          for (var i = 0; i < (empty ? 4 : 1); i++)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: AniListSkeleton.library(),
            ),
        ],
      );
    }
    if (_error != null) {
      return AniListFailure(_error!, retry: () => _load(reset: _reset));
    }
    if (_more) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.only(top: 18),
          child: NouveauSectionLinkPill(
            label: context.tr('加载更多日程', 'Load more airings'),
            onTap: () => _load(reset: false),
          ),
        ),
      );
    }
    if (!empty) return const SizedBox.shrink();
    return NouveauCrestEmptyState(
      title: context.tr('暂无已公布的播出时间', 'No upcoming airings announced'),
      subtitle: context.tr(
        'AniList 公布具体时间后，刷新即可查看。',
        'Refresh after AniList publishes the air dates.',
      ),
      bottomPadding: 0,
      crestSize: 56,
    );
  }

  Widget _episode(
    BuildContext context,
    AniListAiring item,
    AniListListItem? entry,
    DateTime time,
    DateTime now,
  ) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final clock = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(time),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return AniListPanel(
      onTap: () => openAniListRef(context, controller, item.media),
      child: Row(
        children: [
          AniListPortrait(item.media, width: 50, height: 70),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      clock,
                      style: text.titleMedium?.copyWith(color: scheme.primary),
                    ),
                    if (time.timeZoneOffset != now.timeZoneOffset)
                      Text(_zone(time), style: text.labelSmall),
                    Text(
                      context.tr(
                        '第 ${item.episode} 集',
                        'Episode ${item.episode}',
                      ),
                      style: text.labelMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  item.media.name,
                  style: text.titleSmall,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                if (entry != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    [
                      entry.status.labelFor(
                        AniListKind.anime,
                        chinese: context.isChinese,
                      ),
                      if (entry.progress > 0)
                        context.tr(
                          '已看 ${entry.progress} 集',
                          '${entry.progress} watched',
                        ),
                      if (entry.isPrivate) context.tr('私密', 'Private'),
                    ].join(' · '),
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _day(BuildContext context, DateTime date, DateTime now) {
  final loc = MaterialLocalizations.of(context);
  final label = now.year == date.year
      ? loc.formatMediumDate(date)
      : loc.formatFullDate(date);
  if (DateUtils.isSameDay(date, now)) {
    return context.tr('今天 · $label', 'Today · $label');
  }
  if (DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day + 1))) {
    return context.tr('明天 · $label', 'Tomorrow · $label');
  }
  return label;
}

String _zone(DateTime date) {
  final offset = date.timeZoneOffset.inMinutes;
  String pad(int n) => n.toString().padLeft(2, '0');
  return "UTC${offset < 0 ? '-' : '+'}${pad(offset.abs() ~/ 60)}:${pad(offset.abs() % 60)}";
}
