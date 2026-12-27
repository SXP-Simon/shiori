import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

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

String _label(BangumiEpisode episode) {
  final number = episode.number;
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
  return '$prefix ${number == number.truncateToDouble() ? number.toInt() : number}';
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
  await bgmAction(context, () => session.setEpisodes(subject, episodes, state));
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
  int tab = 0;
  bool reverse = false;
  String query = '';
  @override
  Widget build(BuildContext context) {
    final app = widget.controller;
    final subject = widget.subject;
    final session = app.bangumi;
    final all = widget.episodes;
    final kinds = all.map((v) => v.type).toSet();
    final main = playbackEpisodes(subject.id, all);
    final detail = subject.playback(all);
    final byId = {
      for (final item in detail.episodes)
        bangumiWatch(item.watchUrl)!.episode: item,
    };
    final record = (subject: subject, episodes: all);
    final validTab = kinds.contains(tab) ? tab : kinds.firstOrNull ?? 0;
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
        listenable: session,
        builder: (context, _) {
          final rows =
              all
                  .where(
                    (v) =>
                        v.type == validTab &&
                        (query.isEmpty ||
                            [v.nameCn, v.name, _label(v)].any(
                              (name) => name.toLowerCase().contains(query),
                            )),
                  )
                  .toList()
                ..sort(
                  (a, b) => reverse
                      ? b.sort.compareTo(a.sort)
                      : a.sort.compareTo(b.sort),
                );
          final x = bgmInset(context);
          return Column(
            children: [
              if (kinds.length > 1)
                BgmTabs<int>(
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
                              decoration: InputDecoration(
                                prefixIcon: const Icon(Icons.search_rounded),
                                hintText: context.tr(
                                  '查找集数或标题',
                                  'Find an episode',
                                ),
                              ),
                              onChanged: (v) => setState(
                                () => query = v.trim().toLowerCase(),
                              ),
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

class BgmEpisodePage extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final session = controller.bangumi;
    return BgmScaffold(
      title: initial == null
          ? context.tr('章节详情', 'Episode details')
          : _label(initial!),
      url: 'https://bgm.tv/ep/$id',
      child: ListView(
        padding: bgmPadding(context),
        children: [
          BgmRead<BangumiEpisode>(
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
                    load: () async {
                      final info =
                          record ??
                          await controller.catalog.playbackInfo(e.subjectId);
                      if (info == null || info.subject.id != e.subjectId) {
                        throw StateError('Missing subject');
                      }
                      await session.refreshSubject(e.subjectId);
                      return info;
                    },
                    builder: (data) {
                      final subject = data.subject;
                      final detail = subject.playback(data.episodes);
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
                                BgmTabs<BangumiEpisodeState>(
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
                    BgmComments(controller: controller, episode: e),
                  ),
                  icon: const Icon(Icons.forum_outlined),
                  label: Text(context.tr('本集讨论', 'Episode discussion')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
