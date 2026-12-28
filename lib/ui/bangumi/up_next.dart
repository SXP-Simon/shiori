import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori_ui/shiori_ui.dart';

class BgmUpNextPage extends StatelessWidget {
  const BgmUpNextPage({super.key, required this.app, this.now = DateTime.now});
  final AppController app;
  final DateTime Function() now;

  void _explain(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(context.tr('排期与隐私', 'Schedule and privacy')),
        content: Text(
          context.tr(
            '待看只计算已过日本播出日、还未标记的正片。今天排期和下次排期来自 Bangumi 的分集日期，实际上架时间以片源为准。\n\n'
                '这里只列出本机已载入的在看。点击更新才会逐部向 Bangumi 官网查询本页的分集和账号标记，不向片源或其他第三方发送收藏。私密收藏需主动纳入，待同步的修改以本机为准。',
            'Catch up only counts unmarked regular episodes past their air date in Japan. Dates come from Bangumi. Streaming availability may vary.\n\n'
                'This page lists shows loaded on this device. When you check for updates, Shiori requests episodes and watch marks directly from Bangumi for each show on this page. It never shares your list with streaming sources or other third parties. Private account entries require your opt-in. Pending edits stay local.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('知道了', 'Got it')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => BgmScaffold(
    title: context.tr('追番更新', 'Up next'),
    actions: [
      IconButton(
        tooltip: context.tr('更新说明', 'About updates'),
        onPressed: () => _explain(context),
        icon: const Icon(Icons.info_outline_rounded),
      ),
    ],
    child: ListenableBuilder(
      listenable: Listenable.merge([
        app.bangumi,
        app,
        app.catalog.recordChanges,
      ]),
      builder: (context, _) => _Watching(
        key: ValueKey((app, app.bangumi.epoch)),
        app: app,
        now: now,
        entries: app.bangumi.entriesFor(2).where(_watching).toList(),
      ),
    ),
  );
}

bool _watching(BangumiEntry e) =>
    e.status == BangumiStatus.watching &&
    e.subject.type == 2 &&
    e.subjectId > 0 &&
    !e.subject.nsfw &&
    !e.subject.locked;

class _Watching extends StatefulWidget {
  const _Watching({
    super.key,
    required this.app,
    required this.now,
    required this.entries,
  });
  final AppController app;
  final DateTime Function() now;
  final List<BangumiEntry> entries;
  @override
  State<_Watching> createState() => _WatchingState();
}

class _WatchingState extends State<_Watching> with WidgetsBindingObserver {
  static const _size = 10;
  AppController get app => widget.app;
  BangumiSession get session => app.bangumi;
  late final int _epoch;
  bool _private = false, _running = false, _stop = false;
  int _page = 0, _pages = 1, _checked = 0, _total = 0;
  Timer? _timer;
  late DateTime _today;
  final _order = <int, int>{};
  final _records = <int, BangumiRecord?>{};
  final _failed = <int>{};
  late List<BangumiEntry> _visible;

  bool _allowed(BangumiEntry e) =>
      !e.isPrivate || session.viewer == null || _private;

  @override
  void initState() {
    super.initState();
    _epoch = session.epoch;
    WidgetsBinding.instance.addObserver(this);
    _updateDay();
    _selectPage();
  }

  @override
  void didUpdateWidget(_Watching old) {
    super.didUpdateWidget(old);
    _selectPage();
  }

  void _updateDay() {
    _timer?.cancel();
    final day = bangumiDay(widget.now());
    _today = day.date;
    _timer = Timer(day.untilTomorrow, () => setState(_updateDay));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(_updateDay);
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Changes to updated_at during a refresh must not reshuffle the batch.
  void _selectPage() {
    final entries = widget.entries.where(_allowed).toList();
    for (final e in entries) {
      _order.putIfAbsent(e.subjectId, () => _order.length);
    }
    entries.sort(
      (a, b) => _order[a.subjectId]!.compareTo(_order[b.subjectId]!),
    );
    _pages = math.max(1, (entries.length + _size - 1) ~/ _size);
    _page = math.min(_pages - 1, _page);
    _visible = entries.skip(_page * _size).take(_size).toList();
    final ids = _visible.map((e) => e.subjectId).toSet();
    _records.removeWhere((id, _) => !ids.contains(id));
    _failed.retainAll(ids);
    for (final id in ids) {
      final record = app.catalog.memory(id);
      if (record != null || !_records.containsKey(id)) {
        _records[id] = record;
        if (record == null) unawaited(_read(id));
      }
    }
  }

  Future<void> _read(int id) async {
    final hit = await app.catalog.cached(id);
    if (hit != null &&
        mounted &&
        _records.containsKey(id) &&
        _records[id] == null) {
      setState(() => _records[id] = hit);
    }
  }

  Future<void> _update() async {
    if (_running) return;
    final route = ModalRoute.of(context);
    final queue = _visible.map((e) => e.subjectId).toList();
    setState(() {
      _stop = false;
      _running = true;
      _checked = 0;
      _total = queue.length;
      _failed.clear();
    });
    bool active() =>
        mounted &&
        !_stop &&
        (route?.isActive ?? true) &&
        session.epoch == _epoch;
    bool current(int id) {
      if (!active()) return false;
      final e = session.entry(id);
      return e != null && _watching(e) && _allowed(e);
    }

    var cursor = 0;
    Future<void> worker() async {
      while (active() && cursor < queue.length) {
        final id = queue[cursor++];
        if (!current(id)) continue;
        try {
          if (session.viewer != null && !session.pending(id)) {
            final before = session.entry(id);
            if (session.authenticated) {
              await session.refreshSubject(id, manual: true);
              if (!current(id)) continue;
            }
            if (!session.authenticated ||
                !session.hasEpisodeHistory(id) ||
                session.lastError != null &&
                    identical(before, session.entry(id))) {
              _failed.add(id);
            }
          }
          // Recheck consent between requests. Closing the route or changing
          // accounts must stop the next request even during a pop animation.
          final catalog = app.catalog;
          final subject = await catalog.client.subject(id);
          if (!current(id)) continue;
          if (subject.type != 2 ||
              subject.id != id ||
              subject.nsfw ||
              subject.locked) {
            _failed.add(id);
            continue;
          }
          final episodes = await catalog.client.episodes(id);
          if (!current(id)) continue;
          _records[id] = catalog.remember(subject, episodes);
        } catch (_) {
          if (current(id)) _failed.add(id);
        } finally {
          if (active()) setState(() => _checked++);
        }
      }
    }

    await Future.wait([worker(), worker()]);
    if (mounted) setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = [
      for (final entry in _visible)
        _Show(
          key: ValueKey(entry.subjectId),
          app: app,
          entry: entry,
          today: _today,
          record: _records[entry.subjectId],
          failed: _failed.contains(entry.subjectId),
        ),
    ];
    final behind = rows.where((e) => e.airing.past.isNotEmpty).length;
    final scheduled = rows.where((e) => e.airing.scheduled.isNotEmpty).length;
    final missing = rows
        .where((e) => !e.airing.historyKnown || !e.airing.hasDates)
        .length;
    rows.sort((a, b) {
      final order = a.rank.compareTo(b.rank);
      if (order != 0) return order;
      if (a.rank == 2) {
        final byDate = a.airing.next!.date.compareTo(b.airing.next!.date);
        if (byDate != 0) return byDate;
      }
      return _order[a.id]!.compareTo(_order[b.id]!);
    });
    return ListView(
      padding: bgmPadding(context, top: 6),
      children: [
        if (session.viewer != null && widget.entries.any((e) => e.isPrivate))
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(
              context.tr('本次包含私密在看', 'Include private shows this time'),
            ),
            value: _private,
            onChanged: _running
                ? null
                : (v) => setState(() {
                    _private = v;
                    _page = 0;
                    _selectPage();
                  }),
          ),
        if (rows.isEmpty)
          BgmMessage(
            widget.entries.isEmpty
                ? context.tr(
                    '本机还没有「在看」的动画。',
                    'No shows marked Watching on this device.',
                  )
                : context.tr('私密在看已隐藏。', 'Private shows are hidden.'),
          )
        else ...[
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                context.tr(
                  '待看 $behind 部 · 今日 $scheduled 部',
                  '$behind to catch up on · $scheduled scheduled today',
                ),
                style: theme.textTheme.titleMedium,
              ),
              if (_running)
                TextButton.icon(
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: Text(
                    _stop
                        ? context.tr('正在停止', 'Stopping')
                        : context.tr(
                            '停止 $_checked/$_total',
                            'Stop $_checked/$_total',
                          ),
                  ),
                  onPressed: _stop ? null : () => setState(() => _stop = true),
                )
              else
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(
                    context.tr(
                      '更新本页 ${rows.length} 部',
                      'Check this page (${rows.length})',
                    ),
                  ),
                  onPressed: _update,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.tr(
              '更新仅查询 Bangumi 官网 · 排期按日本日期',
              'Updates come directly from Bangumi. Dates are in JST.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (missing > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.tr(
                  '$missing 部缺少日期或逐集记录，未计入待看。',
                  missing == 1
                      ? 'One show needs dates or marks before it can be counted.'
                      : '$missing shows need dates or marks before they can be counted.',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.nouveau.accentInk,
                ),
              ),
            ),
          if (_running)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(value: _checked / _total),
            ),
          if (_pages > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final step in [-1, 1]) ...[
                  if (step == 1) Text('${_page + 1} / $_pages'),
                  IconButton(
                    tooltip: step < 0
                        ? context.tr('上一页', 'Previous page')
                        : context.tr('下一页', 'Next page'),
                    icon: Icon(
                      step < 0 ? Icons.chevron_left : Icons.chevron_right,
                    ),
                    onPressed:
                        _running || _page + step < 0 || _page + step >= _pages
                        ? null
                        : () => setState(() {
                            _page += step;
                            _selectPage();
                          }),
                  ),
                ],
              ],
            ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, bounds) {
              final wide =
                  bounds.maxWidth >= 740 &&
                  MediaQuery.textScalerOf(context).scale(16) <= 22;
              final width = wide ? (bounds.maxWidth - 12) / 2 : bounds.maxWidth;
              return Wrap(
                spacing: 12,
                children: [
                  for (final row in rows) SizedBox(width: width, child: row),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class _Show extends StatelessWidget {
  _Show({
    super.key,
    required this.app,
    required this.entry,
    required this.today,
    required this.record,
    required this.failed,
  });
  final AppController app;
  final BangumiEntry entry;
  final DateTime today;
  final BangumiRecord? record;
  final bool failed;
  List<BangumiEpisode> get episodes => record?.episodes ?? const [];
  BangumiSubject get subject => record?.subject ?? entry.subject;
  int get id => entry.subjectId;
  late final airing = BangumiAiring(
    entry: entry,
    episodes: episodes,
    today: today,
    hasHistory:
        app.bangumi.hasEpisodeHistory(id) &&
        !app.bangumi.conflicts.contains(id),
    stateOf: app.bangumi.episodeState,
    progress: app.progressFor(entry.subject.slug),
  );

  int get rank => airing.play != null
      ? 0
      : airing.scheduled.isNotEmpty
      ? 1
      : airing.next != null
      ? 2
      : 3;

  void _play(BuildContext context, int number) {
    final detail = subject.playback(
      episodes,
      extraAliases: app.catalog.index.aliasesFor(subject.id),
    );
    final item = detail.episodes.where((e) => e.number == number).firstOrNull;
    if (item != null) playBgmEpisode(context, app, detail, item);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.nouveau;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final next = airing.next;
    String numbers(List<int> values) {
      final text = values.take(4).join(context.tr('、', ', '));
      final end = values.length > 4 ? '…' : '';
      return context.tr('第 $text$end 集', 'EP $text$end');
    }

    final dates = MaterialLocalizations.of(context);
    String date(DateTime day) => day.year == today.year
        ? dates.formatShortMonthDay(day)
        : dates.formatShortDate(day);
    Widget line(IconData icon, String text, {bool primary = false}) {
      final color = primary
          ? palette.accentInk
          : theme.colorScheme.onSurfaceVariant;
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: color,
                  fontWeight: primary ? FontWeight.w700 : null,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final count = airing.past.length;
    final time = airing.scheduled.isEmpty
        ? null
        : app.catalog.index.broadcast(
            id,
            today.weekday,
            today.subtract(bangumiJstOffset),
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: NouveauVineCard(
        showVine: count > 0,
        radius: 20,
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => openBgmSubject(context, app, subject),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    if (entry.isPrivate && app.bangumi.viewer != null) ...[
                      const Icon(Icons.lock_outline_rounded, size: 16),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        bgmTitle(app, subject),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
            ),
            if (failed)
              Text(
                context.tr(
                  '更新未完成，保留本机记录',
                  'Check incomplete. Using saved data.',
                ),
                style: muted,
              ),
            if (app.bangumi.pending(id))
              Text(
                context.tr('有待同步的本机修改', 'Local edits waiting to sync'),
                style: muted,
              ),
            if (episodes.isEmpty)
              line(
                Icons.cloud_download_outlined,
                context.tr(
                  '本机暂无分集，更新后再查看',
                  'No episodes saved. Check for dates.',
                ),
              )
            else if (!airing.hasDates)
              line(
                Icons.event_busy_outlined,
                context.tr('暂无明确的正片日期', 'No confirmed episode dates'),
              )
            else if (!airing.historyKnown)
              line(
                Icons.help_outline_rounded,
                context.tr('逐集记录待核对', 'Episode marks need review'),
              )
            else if (count > 0)
              line(
                Icons.playlist_play_rounded,
                context.tr(
                  '待看 $count 集 · ${numbers(airing.past)}',
                  '$count to catch up on · ${numbers(airing.past)}',
                ),
                primary: true,
              )
            else if (airing.scheduled.isEmpty && next == null)
              line(
                Icons.check_circle_outline_rounded,
                context.tr(
                  '已知排期中暂无待看',
                  'No unmarked episodes with known dates',
                ),
              ),
            if (airing.scheduled.isNotEmpty)
              line(
                Icons.today_rounded,
                context.tr(
                  '今天排期 · ${numbers(airing.scheduled)}',
                  'Scheduled today · ${numbers(airing.scheduled)}',
                ),
                primary: true,
              ),
            if (time != null && bangumiDay(time).date == today)
              Text(bgmBroadcastTime(context, time), style: muted),
            if (next != null)
              line(
                Icons.event_outlined,
                context.tr(
                  '下次排期 · ${date(next.date)} · 第 ${next.number} 集',
                  'Next date · ${date(next.date)} · EP ${next.number}',
                ),
              ),
            if (episodes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (airing.play case final int number)
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.play_arrow_rounded),
                        onPressed: () => _play(context, number),
                        label: Text(
                          airing.resume != null
                              ? context.tr('续看第 $number 集', 'Resume EP $number')
                              : context.tr('看第 $number 集', 'Play EP $number'),
                        ),
                      ),
                    TextButton(
                      onPressed: () => pushBgm<void>(
                        context,
                        BgmEpisodeList(
                          controller: app,
                          subject: subject,
                          episodes: episodes,
                        ),
                      ),
                      child: Text(context.tr('分集', 'Episodes')),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
