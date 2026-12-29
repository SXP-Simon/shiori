import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/sources/source_matching.dart'
    show sourceEpisodeNumber;
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/revisions.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';

/// Opening the source manager is explicit. Returning without enabling any
/// sources leaves the viewer on the same episode, with local downloads usable.
Future<void> playBgmEpisode(
  BuildContext context,
  AppController app,
  AnimeDetail detail,
  EpisodeItem item,
) async {
  bool available() =>
      app.sources.enabledCount > 0 ||
      app.downloads.isEpisodeCached(
        detail.slug,
        item.number,
        AudioTrack.sub,
        watchUrl: item.watchUrl,
      );
  if (!available()) {
    await openSources(context, app);
    if (!context.mounted || !available()) return;
  }
  final progress = app.progressFor(detail.slug);
  await pushBgm<void>(
    context,
    TheaterScreen(
      controller: app,
      watchUrl: item.watchUrl,
      infoUrl: detail.infoUrl,
      animeDetail: detail,
      initialAudio: AudioTrack.sub,
      initialProgress:
          progress != null &&
              progress.episodeNumber == item.number &&
              compatibleEpisodeUrls(progress.episodeWatchUrl, item.watchUrl)
          ? progress
          : null,
    ),
  );
}

EpisodeItem? nextBgmEpisode(AppController app, AnimeDetail detail) {
  final episodes = detail.episodes;
  if (episodes.isEmpty) return null;
  final resume = app.progressFor(detail.slug);
  if (resume != null) {
    final i = episodes.indexWhere(
      (v) =>
          v.number == resume.episodeNumber &&
          compatibleEpisodeUrls(resume.episodeWatchUrl, v.watchUrl),
    );
    if (i >= 0) {
      if (resume.progressRatio >= .95 &&
          i + 1 < episodes.length &&
          episodes[i + 1].number == resume.episodeNumber + 1) {
        return episodes[i + 1];
      }
      return episodes[i];
    }
  }
  for (final ep in episodes) {
    final id = bangumiWatch(ep.watchUrl)?.episode;
    if (id == null ||
        id == 0 ||
        app.bangumi.episodeState(id) != BangumiEpisodeState.watched) {
      return ep;
    }
  }
  return episodes.first;
}

String _number(double value) =>
    value == value.truncateToDouble() ? value.toInt().toString() : '$value';

String _label(BangumiEpisode episode) {
  final prefix = switch (episode.type) {
    0 => 'EP',
    1 => 'SP',
    2 => 'OP',
    3 => 'ED',
    4 => 'PV',
    5 => 'MAD',
    6 => 'MV',
    _ => '#',
  };
  return '$prefix ${_number(episode.number)}';
}

String _spoken(BuildContext context, BangumiEpisode e) {
  final n = _number(e.number);
  return switch (e.type) {
    0 => context.tr('第 $n 话', 'Episode $n'),
    1 => context.tr('特别篇 $n', 'Special $n'),
    _ => _label(e),
  };
}

String _stateName(BuildContext context, BangumiEpisodeState state) =>
    switch (state) {
      BangumiEpisodeState.none => context.tr('未标记', 'Unmarked'),
      BangumiEpisodeState.wish => context.tr('想看', 'Planned'),
      BangumiEpisodeState.watched => context.tr('看过', 'Watched'),
      BangumiEpisodeState.dropped => context.tr('抛弃', 'Dropped'),
    };

IconData _stateIcon(BangumiEpisodeState state) => switch (state) {
  BangumiEpisodeState.none => Icons.radio_button_unchecked_rounded,
  BangumiEpisodeState.wish => Icons.watch_later_outlined,
  BangumiEpisodeState.watched => Icons.check_circle_rounded,
  BangumiEpisodeState.dropped => Icons.remove_circle_outline_rounded,
};

Future<void> _mark(
  BuildContext context,
  AppController app,
  BangumiSubject subject,
  List<BangumiEpisode> episodes,
  BangumiEpisodeState state,
) async {
  final session = app.bangumi;
  final epoch = session.epoch;
  if (episodes.isEmpty) return;
  if (session.viewer != null && session.entry(subject.id) == null) {
    await showBangumiTracking(context, session, subject);
    if (!context.mounted ||
        epoch != session.epoch ||
        session.entry(subject.id) == null) {
      return;
    }
  }
  if (episodes.length > 1) {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('标记为看过', 'Mark as watched')),
        content: Text(
          ctx.tr(
            '将「${subject.title}」的 ${episodes.length} 集正片标为看过？特别篇和未编号章节保持原样。',
            'Mark ${episodes.length} main episodes of “${subject.title}” as watched? Specials and unnumbered episodes will stay unchanged.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('确认', 'Confirm')),
          ),
        ],
      ),
    );
    if (accepted != true || !context.mounted || epoch != session.epoch) return;
  }
  await bgmAction(context, () async {
    await session.setEpisodes(subject, episodes, state);
    if (!context.mounted || epoch != session.epoch) return;
    final count = episodes.length;
    final target = count == 1
        ? _spoken(context, episodes.single)
        : context.tr('$count 集正片', '$count episodes');
    final label = _stateName(context, state);
    final pending = session.pending(subject.id);
    showSuccessToast(
      context,
      [
        state == BangumiEpisodeState.none
            ? context.tr('$target 已取消标记', '$target unmarked')
            : context.tr('$target 已标为$label', '$target · $label'),
        if (pending) context.tr('等待同步', 'Sync pending'),
      ].join(' · '),
    );
  });
}

class BgmEpisodeList extends StatefulWidget {
  const BgmEpisodeList({
    super.key,
    required this.controller,
    required this.subject,
    required this.episodes,
  });
  final AppController controller;
  final BangumiSubject subject;
  final List<BangumiEpisode> episodes;
  @override
  State<BgmEpisodeList> createState() => _BgmEpisodeListState();
}

class _BgmEpisodeListState extends State<BgmEpisodeList> {
  // Keep bare digits and phrases such as "第12话 桥" as substring searches.
  static final _numbered = RegExp(r'^(?:[第#＃]|ep|ｅｐ)[^话話集回]*$|[话話集回]$');
  int tab = 0;
  bool reverse = false;
  final _queryController = TextEditingController();
  final _filter = ValueNotifier('');

  @override
  void dispose() {
    _filter.dispose();
    _queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.controller;
    final subject = widget.subject;
    final session = app.bangumi;
    final all = widget.episodes;
    final kinds = all.map((v) => v.type).toSet();
    final main = playbackEpisodes(subject.id, all);
    final aliases = app.catalog.index.aliasesFor(subject.id);
    final detail = subject.playback(all, extraAliases: aliases);
    final byId = {
      for (final item in detail.episodes)
        bangumiWatch(item.watchUrl)!.episode: item,
    };
    final record = (subject: subject, episodes: all);
    final validTab = kinds.contains(tab) ? tab : kinds.firstOrNull ?? 0;

    void filter(String value) {
      _filter.value = value.trim().toLowerCase();
      // An index loaded since the last page build can add playback aliases.
      if (aliases.isEmpty &&
          app.catalog.index.aliasesFor(subject.id).isNotEmpty) {
        setState(() {});
      }
    }

    return BgmScaffold(
      title: bgmTitle(app, subject),
      actions: [
        IconButton(
          tooltip: reverse
              ? context.tr('升序', 'Ascending')
              : context.tr('降序', 'Descending'),
          icon: Icon(
            reverse ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
          ),
          onPressed: () => setState(() => reverse = !reverse),
        ),
      ],
      child: ListenableBuilder(
        listenable: Listenable.merge([session, _filter]),
        builder: (context, _) {
          final query = _filter.value;
          final number =
              validTab == 0 && query.isNotEmpty && _numbered.hasMatch(query)
              ? sourceEpisodeNumber(query)
              : null;
          final rows =
              all.where((e) {
                if (e.type != validTab) return false;
                if (query.isEmpty ||
                    e.nameCn.toLowerCase().contains(query) ||
                    e.name.toLowerCase().contains(query)) {
                  return true;
                }
                return number == null
                    ? _label(e).toLowerCase().contains(query)
                    : e.number == number;
              }).toList()..sort(
                (a, b) => reverse
                    ? b.sort.compareTo(a.sort)
                    : a.sort.compareTo(b.sort),
              );
          final x = bgmInset(context);
          return Column(
            children: [
              if (kinds.length > 1)
                NouveauTabs<int>.segmented(
                  padding: EdgeInsets.symmetric(horizontal: x, vertical: 6),
                  options: {
                    for (final t in kinds.toList()..sort())
                      t: switch (t) {
                        0 => context.tr('正片', 'Main'),
                        1 => context.tr('特别篇', 'Specials'),
                        2 => 'OP',
                        3 => 'ED',
                        4 => 'PV',
                        5 => 'MAD',
                        6 => 'MV',
                        _ => '#$t',
                      },
                  },
                  selected: validTab,
                  onSelect: (v) => setState(() => tab = v),
                ),
              Expanded(
                child: ListView.builder(
                  padding: EdgeInsets.fromLTRB(x, 6, x, 52),
                  itemCount: rows.length + 1,
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (all.length > 12)
                            TextField(
                              controller: _queryController,
                              decoration: InputDecoration(
                                prefixIcon: const Icon(Icons.search_rounded),
                                hintText: context.tr(
                                  '查找集数或标题',
                                  'Find an episode',
                                ),
                                suffixIcon: query.isNotEmpty
                                    ? IconButton(
                                        tooltip: context.tr('清空', 'Clear'),
                                        icon: const Icon(Icons.close_rounded),
                                        onPressed: () {
                                          _queryController.clear();
                                          filter('');
                                        },
                                      )
                                    : null,
                              ),
                              onChanged: filter,
                            ),
                          BgmLabel(
                            context.tr('分集进度', 'Episodes'),
                            count: rows.length,
                          ),
                          if (rows.isEmpty)
                            BgmMessage(
                              context.tr('没有符合的章节', 'No matching episodes.'),
                            ),
                        ],
                      );
                    }
                    final e = rows[i - 1], item = byId[rows[i - 1].id];
                    final status = session.episodeState(e.id);
                    final name =
                        app.titleLanguage == TitleLanguage.jp &&
                            e.name.isNotEmpty
                        ? e.name
                        : e.title;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Card(
                        margin: EdgeInsets.zero,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => pushBgm<void>(
                            context,
                            BgmEpisodePage(
                              controller: app,
                              id: e.id,
                              initial: e,
                              record: record,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 4, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _label(e),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium
                                            ?.copyWith(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.primary,
                                            ),
                                      ),
                                      if (name.isNotEmpty)
                                        Text(
                                          name,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleMedium,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      Text(
                                        [
                                              e.airdate,
                                              e.duration,
                                              if (e.comments > 0)
                                                context.tr(
                                                  '${e.comments} 条讨论',
                                                  '${e.comments} comments',
                                                ),
                                            ]
                                            .where((s) => s.isNotEmpty)
                                            .join(' · '),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                if (item != null)
                                  IconButton(
                                    onPressed: () => playBgmEpisode(
                                      context,
                                      app,
                                      detail,
                                      item,
                                    ),
                                    icon: const Icon(
                                      Icons.play_circle_outline_rounded,
                                    ),
                                    tooltip: context.tr('播放', 'Play'),
                                  ),
                                PopupMenuButton<int>(
                                  tooltip: _stateName(context, status),
                                  icon: Icon(
                                    _stateIcon(status),
                                    color: status == BangumiEpisodeState.watched
                                        ? Theme.of(context).colorScheme.primary
                                        : null,
                                  ),
                                  onSelected: (choice) {
                                    if (choice < 0) {
                                      final through = main.entries
                                          .where(
                                            (v) =>
                                                v.key <= e.number &&
                                                session.episodeState(
                                                      v.value.id,
                                                    ) !=
                                                    BangumiEpisodeState.watched,
                                          )
                                          .map((v) => v.value)
                                          .toList();
                                      if (through.isNotEmpty) {
                                        _mark(
                                          context,
                                          app,
                                          subject,
                                          through,
                                          BangumiEpisodeState.watched,
                                        );
                                      }
                                    } else {
                                      _mark(
                                        context,
                                        app,
                                        subject,
                                        [e],
                                        BangumiEpisodeState.values[choice],
                                      );
                                    }
                                  },
                                  itemBuilder: (context) => [
                                    for (final v in BangumiEpisodeState.values)
                                      CheckedPopupMenuItem<int>(
                                        value: v.index,
                                        checked: status == v,
                                        child: Text(_stateName(context, v)),
                                      ),
                                    if (item != null)
                                      PopupMenuItem<int>(
                                        value: -1,
                                        child: Text(
                                          context.tr(
                                            '看到这里',
                                            'Watched through here',
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class BgmEpisodePage extends StatefulWidget {
  const BgmEpisodePage({
    super.key,
    required this.controller,
    required this.id,
    this.initial,
    this.record,
  });
  final AppController controller;
  final int id;
  final BangumiEpisode? initial;
  final BangumiRecord? record;

  @override
  State<BgmEpisodePage> createState() => _BgmEpisodePageState();
}

class _BgmEpisodePageState extends State<BgmEpisodePage> {
  // A deep link can open the discussion before the season finishes loading.
  // Share that one lookup, including its offline fallback, with the new route.
  Future<BangumiRecord?>? _season;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final id = widget.id, initial = widget.initial, record = widget.record;
    final session = controller.bangumi;
    return BgmScaffold(
      title: initial == null
          ? context.tr('章节详情', 'Episode details')
          : _label(initial),
      url: 'https://bgm.tv/ep/$id',
      child: ListView(
        padding: bgmPadding(context),
        children: [
          BgmRead<BangumiEpisode>(
            identity: (controller, id, initial),
            load: () async => initial ?? await session.client.episode(id),
            builder: (e) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  e.title.isEmpty ? _label(e) : e.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                if (e.name != e.title && e.name.isNotEmpty) Text(e.name),
                const SizedBox(height: 8),
                Text(
                  [
                    _label(e),
                    e.airdate,
                    e.duration,
                  ].where((s) => s.isNotEmpty).join(' · '),
                ),
                const SizedBox(height: 14),
                if (e.subjectId > 0)
                  BgmRead<BangumiRecord>(
                    identity: (e.subjectId, record),
                    load: () async {
                      final info =
                          record ??
                          await (_season = controller.catalog.playbackInfo(
                            e.subjectId,
                          ));
                      if (info == null || info.subject.id != e.subjectId) {
                        throw StateError('Missing subject');
                      }
                      await session.refreshSubject(e.subjectId);
                      return info;
                    },
                    builder: (data) {
                      final subject = data.subject;
                      final detail = subject.playback(
                        data.episodes,
                        extraAliases: controller.catalog.index.aliasesFor(
                          subject.id,
                        ),
                      );
                      final ep = detail.episodes
                          .where(
                            (v) => bangumiWatch(v.watchUrl)?.episode == e.id,
                          )
                          .firstOrNull;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: BgmFace(
                              url: subject.coverUrl,
                              size: 38,
                              poster: true,
                            ),
                            title: Text(bgmTitle(controller, subject)),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () =>
                                openBgmSubject(context, controller, subject),
                          ),
                          if (ep != null)
                            FilledButton.icon(
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text(context.tr('播放这一集', 'Play episode')),
                              onPressed: () => playBgmEpisode(
                                context,
                                controller,
                                detail,
                                ep,
                              ),
                            ),
                          BgmLabel(context.tr('观看状态', 'Watch status')),
                          ListenableBuilder(
                            listenable: session,
                            builder: (context, _) =>
                                NouveauTabs<BangumiEpisodeState>.segmented(
                                  options: {
                                    for (final state
                                        in BangumiEpisodeState.values)
                                      state: _stateName(context, state),
                                  },
                                  selected: session.episodeState(e.id),
                                  onSelect: (state) => _mark(
                                    context,
                                    controller,
                                    subject,
                                    [e],
                                    state,
                                  ),
                                ),
                          ),
                        ],
                      );
                    },
                  ),
                if (e.description.isNotEmpty) ...[
                  BgmLabel(context.tr('简介', 'Synopsis')),
                  NouveauExpandableText(
                    text: e.description,
                    collapsedMaxLines: 6,
                  ),
                ],
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: () => pushBgm<void>(
                    context,
                    FutureBuilder<BangumiRecord?>(
                      initialData: record,
                      future: record == null && e.subjectId > 0
                          ? _season
                          : null,
                      builder: (_, season) => BgmEpisodeDiscussion(
                        controller: controller,
                        episode: e,
                        record: season.data,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.forum_outlined),
                  label: Text(context.tr('本集讨论', 'Episode discussion')),
                ),
                BgmRevisionsButton(
                  app: controller,
                  kind: BangumiWiki.episode,
                  id: e.id,
                  title: e.title.isEmpty ? _label(e) : e.title,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A read-only snapshot of the same season. Never derive a discussion ID from
/// a player slot, and never let a duplicate label pick an arbitrary chapter.
List<BangumiEpisode> _discussionOrder(
  BangumiRecord? record,
  BangumiEpisode start,
) {
  if (record == null ||
      start.subjectId < 1 ||
      start.subjectId != record.subject.id ||
      record.subject.type != 2) {
    return const [];
  }
  final ids = <int>{};
  final labels = <(int, double), BangumiEpisode?>{};
  for (final e in record.episodes) {
    if (e.subjectId != start.subjectId || e.id <= 0 || !ids.add(e.id)) {
      return const [];
    }
    if (e.type < 0 ||
        e.type > 6 ||
        !e.number.isFinite ||
        e.number < 0 ||
        e.number > 999999) {
      continue;
    }
    labels.update((e.type, e.number), (_) => null, ifAbsent: () => e);
  }
  if (labels[(start.type, start.number)]?.id != start.id) {
    return const [];
  }
  return labels.values.nonNulls.toList()..sort(
    (a, b) => a.type == b.type
        ? a.number.compareTo(b.number)
        : a.type.compareTo(b.type),
  );
}

class BgmEpisodeDiscussion extends StatefulWidget {
  const BgmEpisodeDiscussion({
    super.key,
    required this.controller,
    required this.episode,
    required this.record,
    this.fromPlayer = false,
  });
  final AppController controller;
  final BangumiEpisode episode;
  final BangumiRecord? record;
  final bool fromPlayer;

  @override
  State<BgmEpisodeDiscussion> createState() => _BgmEpisodeDiscussionState();
}

class _BgmEpisodeDiscussionState extends State<BgmEpisodeDiscussion> {
  late List<BangumiEpisode> _order = _discussionOrder(
    widget.record,
    widget.episode,
  );
  late int _index = _order.indexWhere((e) => e.id == widget.episode.id);

  @override
  void didUpdateWidget(BgmEpisodeDiscussion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.episode != oldWidget.episode ||
        widget.record != oldWidget.record ||
        widget.controller != oldWidget.controller) {
      _order = _discussionOrder(widget.record, widget.episode);
      _index = _order.indexWhere((e) => e.id == widget.episode.id);
    }
  }

  String get _pickLabel => context.tr('选择分集讨论', 'Choose a discussion');

  Future<void> _pick() async {
    final order = _order;
    final current = _index;
    final player = widget.fromPlayer
        ? order.indexWhere((e) => e.id == widget.episode.id)
        : -1;
    final ranges = <int, String>{};
    var page = 0;
    for (var i = 0; i < order.length;) {
      final start = i++;
      while (i < order.length &&
          order[i].type == order[start].type &&
          i - start < 20) {
        i++;
      }
      if (start <= current && current < i) page = start;
      final first = _label(order[start]);
      ranges[start] = i == start + 1
          ? first
          : '$first–${_number(order[i - 1].number)}';
    }
    final selected = await showNouveauGlassBottomSheet<int>(
      context: context,
      title: _pickLabel,
      titleIcon: Icons.forum_outlined,
      child: StatefulBuilder(
        builder: (context, refresh) {
          final end = ranges.keys.firstWhere(
            (i) => i > page,
            orElse: () => order.length,
          );
          return SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (player >= 0)
                  TextButton.icon(
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    label: Text(
                      context.tr(
                        '播放器 · ${_label(order[player])}',
                        'In player · ${_label(order[player])}',
                      ),
                    ),
                    onPressed: () => Navigator.pop(context, player),
                  ),
                if (ranges.length > 1) ...[
                  NouveauTabs<int>.segmented(
                    options: ranges,
                    selected: page,
                    onSelect: (first) => refresh(() => page = first),
                  ),
                  const SizedBox(height: 8),
                ],
                Wrap(
                  spacing: 8,
                  children: [
                    for (int i = page; i < end; i++)
                      ChoiceChip(
                        label: Text(
                          _label(order[i]),
                          semanticsLabel: _spoken(context, order[i]),
                        ),
                        selected: current == i,
                        onSelected: (_) => Navigator.pop(context, i),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted ||
        !identical(order, _order) ||
        selected == null ||
        selected == _index ||
        selected < 0 ||
        selected >= order.length) {
      return;
    }
    setState(() => _index = selected);
  }

  @override
  Widget build(BuildContext context) {
    final current = _index < 0 ? widget.episode : _order[_index];
    final comments = BgmComments(
      key: ValueKey((widget.controller, current.id)),
      controller: widget.controller,
      episode: current,
    );
    final canSwitch = _order.length > 1;

    Widget move(int delta) {
      final index = _index + delta;
      final target = index < 0 || index >= _order.length ? null : _order[index];
      // Cross a gap or switch between main episodes and specials only via an
      // explicit selection. Never silently wrap around at the ends.
      final available =
          target != null &&
          target.type == current.type &&
          (target.number - current.number).abs() <= 1;
      final label = delta > 0
          ? context.tr('下一集讨论', 'Next discussion')
          : context.tr('上一集讨论', 'Previous discussion');
      return IconButton(
        tooltip: available ? '$label · ${_label(target)}' : label,
        icon: Icon(
          delta > 0 ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
        ),
        onPressed: available ? () => setState(() => _index = index) : null,
      );
    }

    return Column(
      children: [
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: canSwitch,
            child: comments,
          ),
        ),
        if (canSwitch)
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Row(
                    children: [
                      move(-1),
                      Expanded(
                        child: Tooltip(
                          message: _pickLabel,
                          child: FilledButton.tonalIcon(
                            onPressed: _pick,
                            icon: const Icon(Icons.view_module_rounded),
                            label: Semantics(
                              liveRegion: true,
                              child: Text(
                                _label(current),
                                semanticsLabel: _spoken(context, current),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                      move(1),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
